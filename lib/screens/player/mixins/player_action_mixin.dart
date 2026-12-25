import 'dart:async';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../models/video.dart' as models;
import '../../../services/bilibili_api.dart';
import '../../../services/settings_service.dart';
import '../../../services/auth_service.dart';
import '../../../services/mpd_generator.dart';
import '../../../services/local_server.dart';
import '../../../services/player_headers.dart';
import '../../../services/api/videoshot_api.dart';
import '../widgets/settings_panel.dart';
import '../player_screen.dart';
import '../widgets/quality_picker_sheet.dart';
import 'player_state_mixin.dart';
import '../../../core/plugin/plugin_manager.dart';
import '../../../core/plugin/plugin_types.dart';
import '../../../services/playback_progress_cache.dart';
import 'package:bili_tv_app/services/app_log.dart';

/// 播放器邏輯 Mixin
mixin PlayerActionMixin on PlayerStateMixin {
  /// URL of the MPD this player published on the loopback server.
  String? publishedMpdUrl;

  // 初始化
  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      danmakuEnabled = prefs.getBool('danmaku_enabled') ?? true;
      danmakuOpacity = prefs.getDouble('danmaku_opacity') ?? 0.6;
      danmakuFontSize = prefs.getDouble('danmaku_font_size') ?? 17.0;
      danmakuArea = prefs.getDouble('danmaku_area') ?? 0.25;
      danmakuSpeed = prefs.getDouble('danmaku_speed') ?? 10.0;
      hideTopDanmaku = prefs.getBool('hide_top_danmaku') ?? false;
      hideBottomDanmaku = prefs.getBool('hide_bottom_danmaku') ?? false;
      // 根據設定決定是否顯示控制欄
      showControls = !SettingsService.hideControlsOnStart;
      updateDanmakuOption();
    });
  }

  Future<void> saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('danmaku_enabled', danmakuEnabled);
    await prefs.setDouble('danmaku_opacity', danmakuOpacity);
    await prefs.setDouble('danmaku_font_size', danmakuFontSize);
    await prefs.setDouble('danmaku_area', danmakuArea);
    await prefs.setDouble('danmaku_speed', danmakuSpeed);
    await prefs.setBool('hide_top_danmaku', hideTopDanmaku);
    await prefs.setBool('hide_bottom_danmaku', hideBottomDanmaku);
  }

  // ===== 開流（初次載入／切分集／切畫質共用） =====

  /// 開流世代。每開始一次新的開流、或釋放播放器時 +1。
  /// 進行中的舊流程在每個 await 之後比對，不一致就收手，
  /// 並釋放自己剛建立的 controller 與 MPD。
  int _openGeneration = 0;

  /// 已進入退出流程（disposePlayer 已執行過）。
  bool _playerReleased = false;
  Future<void>? _releaseFuture;

  /// 已建立但 initialize 尚未完成的 controller（退出時要能一併釋放）。
  VideoPlayerController? _pendingController;

  /// 換頁（相關影片／自動連播）進行中，避免重複觸發。
  bool _navigatingAway = false;

  /// 退出時改報的進度（-1 = 已看完）。只給自動連播換頁用。
  int? _exitProgressOverride;

  // Home 鍵（App 進背景）狀態
  bool _appInBackground = false;
  bool _resumeOnForeground = false;
  bool _backgroundProgressReported = false;

  static const int _maxInitRetries = 3;
  static const Duration _initRetryDelay = Duration(milliseconds: 1500);

  bool _isOpenStale(int gen) =>
      !mounted || _playerReleased || gen != _openGeneration;

  Future<void> _disposeQuietly(VideoPlayerController? controller) async {
    if (controller == null) return;
    try {
      await controller.dispose();
    } catch (e) {
      AppLog.w('controller dispose failed: $e');
    }
  }

  /// 釋放指定的 MPD；若它就是目前登記的那一份，欄位一併清掉。
  void _dropMpd(String? url) {
    if (url == null) return;
    LocalServer.instance.release(url);
    if (publishedMpdUrl == url) publishedMpdUrl = null;
  }

  /// 釋放目前的播放器（含尚未初始化完的）與已發布的 MPD。
  /// 欄位先設為 null 再 dispose，畫面不會拿到已銷毀的 controller。
  Future<void> _releaseCurrentPlayer() async {
    final controller = videoController;
    final pending = _pendingController;
    final mpdUrl = publishedMpdUrl;
    videoController = null;
    _pendingController = null;
    publishedMpdUrl = null;

    if (pending != null) {
      // 還沒初始化完的不等它，背景釋放即可
      unawaited(_disposeQuietly(pending));
    }
    if (controller != null) {
      controller.removeListener(_onPlayerStateChange);
      unawaited(controller.pause().catchError((_) {}));
      await _disposeQuietly(controller);
    }
    LocalServer.instance.release(mpdUrl);
  }

  /// 開流完成後開始播放；App 在背景時先不播，回到前景再播。
  Future<void> _startPlayback(VideoPlayerController controller) async {
    if (_appInBackground) {
      _resumeOnForeground = true;
      return;
    }
    await controller.play();
  }

  /// 編碼器回退列表:
  /// 1. null = 使用者設定優先（自動則按硬體最優 AV1>HEVC>AVC）
  /// 2. 失敗後按相容性降級: AVC > HEVC > AV1
  List<VideoCodec?> _codecFallbackList() {
    final userCodec = SettingsService.preferredCodec;
    const codecRetryList = <VideoCodec?>[
      null, // 首次：使用者設定（自動=智慧硬解）
      VideoCodec.avc, // H.264 (相容性最好)
      VideoCodec.hevc, // HEVC
      VideoCodec.av1, // AV1
    ];

    // 去重（跳過和使用者設定相同的，因為首次已經用過）
    final uniqueCodecs = <VideoCodec?>[];
    final seen = <String>{};
    for (final codec in codecRetryList) {
      final key = codec?.name ?? 'user_setting';
      if (codec != null && userCodec != VideoCodec.auto && codec == userCodec) {
        continue;
      }
      if (seen.add(key)) {
        uniqueCodecs.add(codec);
      }
    }
    return uniqueCodecs;
  }

  /// 統一的開流函式：初次載入、切分集、切畫質都走這裡。
  ///
  /// 回傳 true = 已開好，videoController／currentQuality／currentCodec 已更新。
  /// 回傳 false = 這次開流已過期（被新的開流取代，或已退出），資源已自行釋放。
  /// 所有編碼器都失敗時丟出 [_OpenStreamException]。
  ///
  /// 舊播放器在「拿到可用的播放地址之後、建立新播放器之前」才釋放：
  /// 新舊解碼器不會同時存在，而 API 取址失敗時舊播放器仍保留。
  Future<bool> _openStream({
    required int gen,
    required int targetCid,
    required int qn,
    required int fallbackQuality,
    bool vipUpgrade = false,
    bool replaceQualities = true,
  }) async {
    String? lastError;

    codecLoop:
    for (final tryCodec in _codecFallbackList()) {
      // 1. 先用指定畫質請求，拿到影片實際支援的畫質列表
      var playInfo = await BilibiliApi.getVideoPlayUrl(
        bvid: widget.video.bvid,
        cid: targetCid,
        qn: qn,
        forceCodec: tryCodec,
      );
      if (_isOpenStale(gen)) return false;

      // 2. 智慧升級 (僅初次載入、僅 VIP)：有更高畫質就改請求最高畫質
      if (vipUpgrade &&
          AuthService.isVip &&
          playInfo != null &&
          playInfo['error'] == null &&
          playInfo['qualities'] != null) {
        final supportedQns = (playInfo['qualities'] as List)
            .map((e) => e['qn'] as int)
            .toList();
        if (supportedQns.isNotEmpty) {
          final maxQn = supportedQns.reduce(
            (curr, next) => curr > next ? curr : next,
          );
          final currentQn = playInfo['currentQuality'] as int? ?? 0;
          if (maxQn > currentQn) {
            AppLog.d(
              '🎬 [SmartQuality] VIP detected. Upgrading from $currentQn to $maxQn',
            );
            final upgradePlayInfo = await BilibiliApi.getVideoPlayUrl(
              bvid: widget.video.bvid,
              cid: targetCid,
              qn: maxQn, // 精確請求最高畫質
              forceCodec: tryCodec,
            );
            if (_isOpenStale(gen)) return false;
            // 升級請求成功才採用
            if (upgradePlayInfo != null && upgradePlayInfo['error'] == null) {
              playInfo = upgradePlayInfo;
            }
          }
        }
      }

      if (playInfo == null) {
        lastError = '解析播放地址失敗';
        continue codecLoop;
      }
      if (playInfo['error'] != null) {
        lastError = playInfo['error'].toString();
        continue codecLoop;
      }

      // 3. 決定播放 URL。到這裡確定有地址可用，才釋放舊播放器。
      String? playUrl;
      String? mpdUrl;
      if (playInfo['dashData'] != null) {
        final mpdContent = await MpdGenerator.generate(playInfo['dashData']);
        if (_isOpenStale(gen)) return false;
        if (mpdContent != null) {
          await _releaseCurrentPlayer();
          if (_isOpenStale(gen)) return false;
          mpdUrl = await LocalServer.instance.publish(mpdContent);
          if (_isOpenStale(gen)) {
            LocalServer.instance.release(mpdUrl);
            return false;
          }
          publishedMpdUrl = mpdUrl;
          playUrl = mpdUrl;
        }
      } else {
        // 回退到直接 URL (mp4/flv)
        playUrl = MpdGenerator.forceHttps(playInfo['url']);
        if (playUrl != null) {
          await _releaseCurrentPlayer();
          if (_isOpenStale(gen)) return false;
        }
      }

      if (playUrl == null) {
        lastError = '找不到可用的安全（HTTPS）影片來源';
        continue codecLoop;
      }

      // 4. 建立 VideoPlayerController (帶重試)
      VideoPlayerController? ready;
      Object? initError;
      for (int attempt = 1; attempt <= _maxInitRetries; attempt++) {
        final controller = VideoPlayerController.networkUrl(
          Uri.parse(playUrl),
          httpHeaders: kPlayerHttpHeaders,
          viewType: VideoViewType.platformView,
        );
        _pendingController = controller;

        try {
          await controller.initialize();
        } catch (e) {
          initError = e;
          if (identical(_pendingController, controller)) {
            _pendingController = null;
          }
          await _disposeQuietly(controller);
          if (_isOpenStale(gen)) {
            _dropMpd(mpdUrl);
            return false;
          }
          if (attempt < _maxInitRetries) {
            AppLog.w('影片初始化失敗 (嘗試 $attempt/$_maxInitRetries): $e');
            await Future.delayed(_initRetryDelay);
            if (_isOpenStale(gen)) {
              _dropMpd(mpdUrl);
              return false;
            }
          }
          continue;
        }

        if (_isOpenStale(gen)) {
          // 初始化期間已退出或被新的開流取代：釋放剛建好的這一個
          if (identical(_pendingController, controller)) {
            _pendingController = null;
          }
          await _disposeQuietly(controller);
          _dropMpd(mpdUrl);
          return false;
        }

        _pendingController = null;
        ready = controller;
        break;
      }

      if (ready == null) {
        // 這個編碼器重試用盡，換下一個
        AppLog.w('Codec execution failed: $initError');
        lastError = '播放器初始化失敗: $initError';
        _dropMpd(mpdUrl);
        continue codecLoop;
      }

      // 5. 成功：一次更新所有狀態
      videoController = ready;
      final newQualities = List<Map<String, dynamic>>.from(
        playInfo['qualities'] ?? [],
      );
      if (replaceQualities || newQualities.isNotEmpty) {
        qualities = newQualities;
      }
      currentQuality = playInfo['currentQuality'] ?? fallbackQuality;
      currentCodec = playInfo['codec'] ?? '';
      currentAudioUrl = playInfo['audioUrl'];
      _setupPlayerListeners();
      return true;
    }

    throw _OpenStreamException(lastError ?? '影片載入失敗');
  }

  String _openErrorText(Object e) => e is _OpenStreamException
      ? e.message
      : e.toString().replaceFirst('Exception: ', '');

  Future<void> initializePlayer() async {
    if (!mounted || _playerReleased) return;
    final gen = ++_openGeneration;
    final bvid = widget.video.bvid;

    setState(() {
      isLoading = true;
      errorMessage = null;
      hasHandledVideoComplete = false; // 重置播放完成標誌
    });

    try {
      final videoInfo = await BilibiliApi.getVideoInfo(bvid);
      if (_isOpenStale(gen)) return;

      // 🔥 預先獲取本地快取（在 setState 外部執行 async 操作）
      final cachedRecord = await PlaybackProgressCache.getCachedRecord(bvid);
      if (_isOpenStale(gen)) return;

      if (videoInfo != null) {
        setState(() {
          fullVideoInfo = videoInfo; // 儲存完整影片資訊
          episodes = videoInfo['pages'] ?? [];

          // 優先檢查歷史記錄中的 cid
          if (videoInfo['history'] != null &&
              videoInfo['history']['cid'] != null) {
            cid = videoInfo['history']['cid'];
            AppLog.d('🎬 [Init] Using API history cid: $cid');
          }

          // 🔥 如果 API 沒有返回歷史記錄，檢查本地快取
          if (cid == null && cachedRecord != null) {
            cid = cachedRecord.cid;
            AppLog.d('🎬 [Init] Using LOCAL CACHE cid: $cid');
          }

          cid ??= videoInfo['cid'];
          aid = videoInfo['aid']; // 儲存 aid 用於操作 API
        });
        if (cid == null && episodes.isNotEmpty) {
          cid = episodes[0]['cid'];
        }

        // 獲取線上人數（首次獲取 + 每60秒更新）
        _fetchOnlineCount();
        onlineCountTimer?.cancel();
        onlineCountTimer = Timer.periodic(
          const Duration(seconds: 60),
          (_) => _fetchOnlineCount(),
        );
      }

      if (cid == null) {
        final fetchedCid = await BilibiliApi.getVideoCid(bvid);
        if (_isOpenStale(gen)) return;
        cid = fetchedCid;
      }

      if (cid == null) {
        setState(() {
          errorMessage = '獲取影片資訊失敗';
          isLoading = false;
        });
        return;
      }

      // 啟動快照資料預載入 (並行執行；「快進預覽」關閉時不會發出任何請求)
      loadVideoshot();

      // Initialize focus index based on cid
      if (episodes.isNotEmpty) {
        final idx = episodes.indexWhere((e) => e['cid'] == cid);
        if (idx != -1) focusedEpisodeIndex = idx;
      }

      // 非同步載入相關影片 (用於自動連播)
      BilibiliApi.getRelatedVideos(bvid).then((videos) {
        if (mounted) {
          relatedVideos = videos
              .map(
                (v) => {
                  'bvid': v.bvid,
                  'title': v.title,
                  'pic': v.pic,
                  'duration': v.duration,
                  'pubdate': v.pubdate,
                  'owner': {'name': v.ownerName, 'face': v.ownerFace},
                  'stat': {'view': v.view},
                },
              )
              .toList();
        }
      });

      final opened = await _openStream(
        gen: gen,
        targetCid: cid!,
        qn: currentQuality,
        fallbackQuality: 80,
        vipUpgrade: true,
      );
      if (!opened) return;
      final controller = videoController!;

      // 初始化外掛
      final plugins = PluginManager().getEnabledPlugins<PlayerPlugin>();
      for (var plugin in plugins) {
        plugin.onVideoLoad(bvid, cid!);
      }

      setState(() {
        isLoading = false;
      });

      // 自動續播:
      // 1. 如果 API 返回了歷史記錄，無條件使用歷史記錄的進度 (解決多端同步和本地列表過期問題)
      // 2. 如果沒有 API 歷史，才使用本地列表傳進來的 progress
      int historyProgress = 0;
      if (videoInfo != null && videoInfo['history'] != null) {
        final historyData = videoInfo['history'];
        AppLog.d(
          '🎬 [Resume] API History: cid=${historyData['cid']}, progress=${historyData['progress']}',
        );
        historyProgress = historyData['progress'] as int? ?? 0;
        // 再次確認 CID 匹配 (一般都匹配，因為前面已經強行切換 CID 了)
        final historyCid = historyData['cid'] as int?;
        if (historyCid != null && historyCid != cid) {
          // 如果歷史記錄的 CID 和當前 CID 不一致（理論上不該發生，防止萬一），不自動跳轉進度以防錯亂
          AppLog.d(
            '🎬 [Resume] CID mismatch: historyCid=$historyCid, cid=$cid - resetting progress',
          );
          historyProgress = 0;
        }
      } else {
        AppLog.d('🎬 [Resume] No API history available');
      }

      // 2. 🔥 優先使用本地快取（比列表資料更新鮮）
      if (historyProgress == 0 &&
          cachedRecord != null &&
          cachedRecord.cid == cid) {
        AppLog.d(
          '🎬 [Resume] Using LOCAL CACHE: cid=${cachedRecord.cid}, progress=${cachedRecord.progress}',
        );
        historyProgress = cachedRecord.progress;
      }

      // 3. 最後兜底：使用列表傳入的 progress（可能是舊資料）
      if (historyProgress == 0 && widget.video.progress > 0) {
        AppLog.d(
          '🎬 [Resume] Using list progress (fallback): ${widget.video.progress}',
        );
        historyProgress = widget.video.progress;
      }

      if (historyProgress > 0) {
        // 🔥 如果進度接近影片總時長（最後5秒內），說明影片已播完，從頭開始
        final videoDuration = controller.value.duration.inSeconds;
        if (videoDuration > 0 && historyProgress >= videoDuration - 5) {
          AppLog.d(
            '🎬 [Resume] Video was completed (progress $historyProgress >= duration $videoDuration - 5), starting from beginning',
          );
          // 不 seek，直接從頭開始播放
        } else {
          initialProgress = historyProgress;

          final seekPos = Duration(seconds: historyProgress);
          await controller.seekTo(seekPos);
          if (_isOpenStale(gen)) return;
          resetDanmakuIndex(seekPos);

          final min = historyProgress ~/ 60;
          final sec = historyProgress % 60;
          Fluttertoast.showToast(
            msg:
                '從${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}繼續播放',
            toastLength: Toast.LENGTH_SHORT,
          );
        }
      }

      await _startPlayback(controller);
      if (_isOpenStale(gen)) return;
      startHideTimer();

      await loadDanmaku();
    } catch (e) {
      if (_isOpenStale(gen)) return;
      setState(() {
        errorMessage = _openErrorText(e);
        isLoading = false;
      });
    }
  }

  Future<void> loadDanmaku() async {
    final requestCid = cid;
    if (requestCid == null) return;
    try {
      final danmaku = await BilibiliApi.getDanmaku(requestCid);
      // 已退出，或期間又切了分集：這份彈幕不要了
      if (!mounted || _playerReleased || requestCid != cid) return;
      setState(() {
        danmakuList = danmaku;
        danmakuList.sort(
          (a, b) => (a['time'] as double).compareTo(b['time'] as double),
        );
        lastDanmakuIndex = 0;
      });
    } catch (e) {
      AppLog.w('Failed to load danmaku: $e');
    }
  }

  /// 設定播放器監聽器
  void _setupPlayerListeners() {
    if (videoController == null) return;

    videoController!.addListener(_onPlayerStateChange);
  }

  void _onPlayerStateChange() {
    if (videoController == null || !mounted) return;

    final value = videoController!.value;

    // 同步彈幕
    if (danmakuEnabled && danmakuController != null) {
      syncDanmaku(value.position.inSeconds.toDouble());
    }

    // 檢查是否需要預載入下一張雪碧圖
    _checkSpritePreload(value.position);

    // 檢查播放完成
    if (value.position >= value.duration &&
        value.duration > Duration.zero &&
        !value.isPlaying) {
      // 透過位置判斷播放結束
      onVideoComplete();
    }

    // 觸發重繪以更新 UI (進度條等)
    setState(() {});

    // 外掛處理 (Debounce logic internal to plugin, but we update UI here)
    _handlePlugins(value.position);
  }

  void _handlePlugins(Duration position) async {
    final plugins = PluginManager().getEnabledPlugins<PlayerPlugin>();
    if (plugins.isEmpty) return;

    final positionMs = position.inMilliseconds;
    SkipAction? newAction;

    for (var plugin in plugins) {
      final action = await plugin.onPositionUpdate(positionMs);
      if (action is SkipActionSkipTo) {
        if (!mounted) return;
        videoController?.seekTo(Duration(milliseconds: action.positionMs));
        resetDanmakuIndex(Duration(milliseconds: action.positionMs));
        Fluttertoast.showToast(msg: action.reason);
        // 跳過也可能需要清除之前的按鈕
        newAction = null;
        break; // 優先處理跳過
      } else if (action is SkipActionShowButton) {
        newAction = action;
      }
    }

    // 更新 UI 狀態
    if (mounted && currentSkipAction != newAction) {
      // 簡單的去重，如果是同一個片段ID則不更新
      if (currentSkipAction is SkipActionShowButton &&
          newAction is SkipActionShowButton) {
        if (currentSkipAction.segmentId == newAction.segmentId) {
          return;
        }
      }
      setState(() {
        currentSkipAction = newAction;
      });
    } else if (mounted && newAction == null && currentSkipAction != null) {
      setState(() {
        currentSkipAction = null;
      });
    }
  }

  /// 清理播放器監聽器
  void cancelPlayerListeners() {
    videoController?.removeListener(_onPlayerStateChange);
  }

  /// 釋放播放器（退出、或換頁到另一部影片之前呼叫）。可重複呼叫，只會執行一次。
  ///
  /// 順序：先抄出 position／bvid／cid → 本地進度快取與網路心跳都丟背景
  /// → 立刻 pause、dispose controller、release MPD。
  /// 第一個 await 之前的部分都是同步執行，所以從 State.dispose() 呼叫時，
  /// 解碼器的釋放不會被任何網路或磁碟動作擋住。
  Future<void> disposePlayer() {
    return _releaseFuture ??= _releasePlayerOnce();
  }

  Future<void> _releasePlayerOnce() async {
    _playerReleased = true;
    _openGeneration++; // 讓進行中的開流全部失效

    // 1. 先把需要的值抄出來
    final controller = videoController;
    final pending = _pendingController;
    final mpdUrl = publishedMpdUrl;
    final bvid = widget.video.bvid;
    final exitCid = cid;
    final initialized = controller != null && controller.value.isInitialized;
    final positionSec = initialized
        ? controller.value.position.inSeconds
        : null;
    final reportSec = _exitProgressOverride ?? positionSec;

    // 2. 欄位清空、停掉計時器與監聽
    videoController = null;
    _pendingController = null;
    publishedMpdUrl = null;
    controller?.removeListener(_onPlayerStateChange);
    seekIndicatorTimer?.cancel();
    onlineCountTimer?.cancel(); // 取消線上人數定時器
    _clearSpritesFromMemory(); // 清理雪碧圖記憶體快取

    // 通知外掛影片結束
    final plugins = PluginManager().getEnabledPlugins<PlayerPlugin>();
    for (var plugin in plugins) {
      plugin.onVideoEnd();
    }

    // 3. 🔥 本地進度快取（解決 B站 API history 欄位不可靠的問題），不擋釋放
    if (exitCid != null && positionSec != null && positionSec > 5) {
      // 只有播放超過 5 秒才快取
      unawaited(
        PlaybackProgressCache.saveProgress(bvid, exitCid, positionSec)
            .then((_) => AppLog.d('🎬 [Cache] Saved progress'))
            .catchError((Object e) {
              AppLog.w('Save progress cache failed: $e');
            }),
      );
    }

    // 4. 網路心跳：整個退出流程只報這一次，不等它，最多 5 秒
    if (exitCid != null && initialized && reportSec != null) {
      unawaited(
        BilibiliApi.reportProgress(
              bvid: bvid,
              cid: exitCid,
              progress: reportSec,
            )
            .timeout(const Duration(seconds: 5), onTimeout: () => false)
            .catchError((Object _) => false),
      );
    }

    // 5. 立刻暫停並釋放播放器與 MPD
    if (pending != null) {
      unawaited(_disposeQuietly(pending));
    }
    if (controller != null) {
      unawaited(controller.pause().catchError((_) {}));
      await _disposeQuietly(controller);
    }
    LocalServer.instance.release(mpdUrl);
  }

  /// 換到另一部影片（相關影片／UP 主影片／自動連播）。
  /// 先暫停並釋放目前的播放器，等釋放完成才換頁，
  /// 新舊兩個解碼器不會同時存在。
  Future<void> replaceWithVideo(models.Video video) async {
    if (_navigatingAway || !mounted) return;
    _navigatingAway = true;
    hideTimer?.cancel();
    // 畫面先回到載入狀態，不再引用即將釋放的 controller
    setState(() => isLoading = true);

    await disposePlayer().timeout(const Duration(seconds: 2), onTimeout: () {});
    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => PlayerScreen(video: video)),
    );
  }

  /// App 生命週期（Home 鍵）：
  /// 進背景時記下是否正在播放並暫停；回前景時，原本在播才恢復。
  void handleAppLifecycle(AppLifecycleState state) {
    if (_playerReleased) return;

    if (state == AppLifecycleState.resumed) {
      final shouldResume = _resumeOnForeground;
      _appInBackground = false;
      _resumeOnForeground = false;
      _backgroundProgressReported = false;
      final controller = videoController;
      if (shouldResume &&
          controller != null &&
          controller.value.isInitialized) {
        controller.play();
        startHideTimer();
      }
      return;
    }

    // 進背景時上報一次進度 (inactive 與 paused 會連續出現，只報一次)
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (!_backgroundProgressReported) {
        _backgroundProgressReported = true;
        reportPlaybackProgress();
      }
    }

    if (state == AppLifecycleState.paused && !_appInBackground) {
      _appInBackground = true;
      final controller = videoController;
      if (controller != null &&
          controller.value.isInitialized &&
          controller.value.isPlaying) {
        _resumeOnForeground = true;
        controller.pause();
      }
      // 若此刻還在開流：_startPlayback 會改成等回到前景再播
    }
  }

  /// 獲取線上觀看人數
  Future<void> _fetchOnlineCount() async {
    if (aid == null || cid == null) return;

    final result = await BilibiliApi.getOnlineCount(aid: aid!, cid: cid!);
    if (mounted && result != null) {
      setState(() {
        onlineCount = result['total'] ?? result['count'];
      });
    }
  }

  /// 獲取用於顯示的影片資訊（優先使用 API 獲取的完整資訊）
  models.Video getDisplayVideo() {
    if (fullVideoInfo == null) {
      return widget.video;
    }

    final info = fullVideoInfo!;
    final owner = info['owner'] ?? {};
    final stat = info['stat'] ?? {};

    var displayTitle = info['title'] ?? widget.video.title;

    // 多P影片，在標題後追加分P名稱
    if (episodes.length > 1 && cid != null) {
      final currentEp = episodes.firstWhere(
        (e) => e['cid'] == cid,
        orElse: () => {},
      );
      if (currentEp.isNotEmpty) {
        final partName = currentEp['part'] ?? currentEp['title'] ?? '';
        final pageIndex = currentEp['page'] ?? episodes.indexOf(currentEp) + 1;
        if (partName.isNotEmpty) {
          displayTitle = '$displayTitle - P$pageIndex $partName';
        }
      }
    }

    return models.Video(
      bvid: widget.video.bvid,
      title: displayTitle,
      pic: info['pic'] ?? widget.video.pic,
      ownerName: owner['name'] ?? widget.video.ownerName,
      ownerFace: owner['face'] ?? widget.video.ownerFace,
      ownerMid: owner['mid'] ?? widget.video.ownerMid,
      view: stat['view'] ?? widget.video.view,
      danmaku: stat['danmaku'] ?? widget.video.danmaku,
      pubdate: info['pubdate'] ?? widget.video.pubdate,
      duration: info['duration'] ?? widget.video.duration,
      // 關鍵：保留從列表傳入的播放進度和觀看時間，否則會丟失進度導致從頭播放
      progress: widget.video.progress,
      viewAt: widget.video.viewAt,
    );
  }

  /// 影片播放完成回撥
  void onVideoComplete() {
    // 防止重複觸發
    if (hasHandledVideoComplete) return;
    hasHandledVideoComplete = true;

    hideTimer?.cancel();
    setState(() => showControls = true);

    // 檢查是否開啟自動連播
    if (!SettingsService.autoPlay) return;

    // 暫停當前影片
    if (videoController != null && videoController!.value.isPlaying) {
      videoController!.pause();
    }

    // 1. 檢查是否有下一集
    if (episodes.length > 1 && cid != null) {
      final currentIndex = episodes.indexWhere((ep) => ep['cid'] == cid);
      if (currentIndex >= 0 && currentIndex < episodes.length - 1) {
        // 有下一集，自動播放
        final nextEp = episodes[currentIndex + 1];
        final nextCid = nextEp['cid'] as int;
        Fluttertoast.showToast(
          msg:
              '自動播放下一集: ${nextEp['title'] ?? nextEp['part'] ?? 'P${currentIndex + 2}'}',
          toastLength: Toast.LENGTH_SHORT,
          gravity: ToastGravity.TOP,
        );
        switchEpisode(nextCid);
        return;
      }
    }

    // 2. 所有集數播完，檢查相關影片
    if (relatedVideos.isNotEmpty) {
      final nextVideo = relatedVideos.first;
      Fluttertoast.showToast(
        msg: '自動播放推薦影片',
        toastLength: Toast.LENGTH_SHORT,
        gravity: ToastGravity.TOP,
      );
      // 🔥 釋放時順便上報一次"已看完"（取代原本換頁後的那次上報）
      _exitProgressOverride = -1;
      // 先釋放目前的播放器，再導航到新影片
      replaceWithVideo(
        models.Video(
          bvid: nextVideo['bvid'] ?? '',
          title: nextVideo['title'] ?? '',
          pic: nextVideo['pic'] ?? '',
          ownerName: nextVideo['owner']?['name'] ?? '',
          ownerFace: nextVideo['owner']?['face'] ?? '',
          duration: nextVideo['duration'] ?? 0,
          pubdate: nextVideo['pubdate'] ?? 0,
          view: nextVideo['stat']?['view'] ?? 0,
        ),
      );
      return;
    }

    // 🔥 3. 沒有後續影片：強制上報一次"已看完"
    reportPlaybackProgress(overrideProgress: -1);
  }

  /// 上報播放進度 (暫停／按 Home／播完時呼叫；退出時的上報在 disposePlayer)
  Future<void> reportPlaybackProgress({int? overrideProgress}) async {
    final controller = videoController;
    final reportCid = cid;
    if (_playerReleased ||
        controller == null ||
        reportCid == null ||
        (overrideProgress == null && !controller.value.isInitialized)) {
      return;
    }

    final progress = overrideProgress ?? controller.value.position.inSeconds;

    // 上報到B站 (API 內含 5 秒 timeout，失敗只回傳 false)
    await BilibiliApi.reportProgress(
      bvid: widget.video.bvid,
      cid: reportCid,
      progress: progress,
    );
  }

  void syncDanmaku(double currentTime) {
    if (danmakuController == null || !danmakuEnabled) return;

    if (lastDanmakuIndex < danmakuList.length) {
      final nextDmTime = danmakuList[lastDanmakuIndex]['time'] as double;
      // 檢測跳轉 (Seek)
      if (currentTime - nextDmTime > 5.0) {
        resetDanmakuIndex(Duration(seconds: currentTime.toInt()));
        return;
      }
    }

    // 獲取已啟用的彈幕外掛
    final plugins = PluginManager().getEnabledPlugins<DanmakuPlugin>();

    while (lastDanmakuIndex < danmakuList.length) {
      final dm = danmakuList[lastDanmakuIndex];
      final time = dm['time'] as double;

      if (time <= currentTime) {
        if (currentTime - time < 1.0) {
          // 構造外掛傳遞物件 (目前簡單用 Map 傳遞)
          // 真實專案中建議定義 DanmakuItem 模型
          Map<String, dynamic>? dmItem = {
            'content': dm['content'],
            'color': dm['color'],
          };

          DanmakuStyle? style;

          // 外掛過濾管道
          for (var plugin in plugins) {
            if (dmItem == null) break;
            dmItem = plugin.filterDanmaku(dmItem);
            if (dmItem != null) {
              final s = plugin.styleDanmaku(dmItem);
              if (s != null) style = s;
            }
          }

          if (dmItem != null) {
            Color color = Color(dmItem['color'] as int).withValues(alpha: 255);
            if (style != null && style.borderColor != null) {
              // 高亮樣式暫時用顏色替代，或如果庫支援邊框則設定
              // 這裡簡單將文字變色，並加粗（如果庫支援）
              color = style.borderColor!;
            }

            danmakuController!.addDanmaku(
              DanmakuContentItem(dmItem['content'] as String, color: color),
            );
          }
        }
        lastDanmakuIndex++;
      } else {
        break;
      }
    }
  }

  void resetDanmakuIndex(Duration position) {
    if (danmakuList.isEmpty) return;
    final seconds = position.inSeconds.toDouble();
    int index = danmakuList.indexWhere(
      (dm) => (dm['time'] as double) >= seconds,
    );
    if (index == -1) {
      index = danmakuList.length;
    }
    lastDanmakuIndex = index;
  }

  void toggleControls() {
    setState(() => showControls = true);
    if (!showSettingsPanel) {
      startHideTimer();
    }
  }

  void startHideTimer() {
    hideTimer?.cancel();
    if (showSettingsPanel) return;

    if (videoController?.value.isPlaying ?? false) {
      hideTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) {
          setState(() {
            showControls = false;
            showActionButtons = false;
          });
        }
      });
    }
  }

  void togglePlayPause() {
    if (videoController == null) return;

    if (videoController!.value.isPlaying) {
      videoController!.pause();
      hideTimer?.cancel();
      // 暫停時上報進度
      reportPlaybackProgress();
      // 暫停時只顯示暫停符號，不顯示控制欄
    } else {
      videoController!.play();
      startHideTimer();
    }
    setState(() {});
  }

  void seekForward() {
    if (videoController == null) return;
    final current = videoController!.value.position;
    final total = videoController!.value.duration;
    final newPos = current + const Duration(seconds: 10);
    final target = newPos < total ? newPos : total;

    // 檢查是否開啟預覽模式且有快照資料
    if (SettingsService.seekPreviewMode && videoshotData != null) {
      // 預覽模式: 暫停影片，只更新預覽位置
      videoController?.pause();

      // 時間吸附
      final alignedTarget = videoshotData!.getClosestTimestamp(target);

      setState(() {
        isSeekPreviewMode = true;
        previewPosition = alignedTarget;
      });
      _showSeekIndicator();
    } else {
      // 直接跳轉模式 (預設)
      // 如果使用者開啟了預覽模式但雪碧圖載入失敗，顯示提示
      if (SettingsService.seekPreviewMode && !hasShownVideoshotFailToast) {
        hasShownVideoshotFailToast = true;
        Fluttertoast.showToast(
          msg: '預覽圖載入失敗，已切換到預設快進模式',
          toastLength: Toast.LENGTH_SHORT,
        );
      }
      videoController!.seekTo(target);
      resetDanmakuIndex(target);
      _showSeekIndicator();
    }
  }

  void seekBackward() {
    if (videoController == null) return;
    final current = videoController!.value.position;
    final newPos = current - const Duration(seconds: 10);
    final target = newPos > Duration.zero ? newPos : Duration.zero;

    // 檢查是否開啟預覽模式且有快照資料
    if (SettingsService.seekPreviewMode && videoshotData != null) {
      // 預覽模式: 暫停影片，只更新預覽位置
      videoController?.pause();

      // 時間吸附
      final alignedTarget = videoshotData!.getClosestTimestamp(target);

      setState(() {
        isSeekPreviewMode = true;
        previewPosition = alignedTarget;
      });
      _showSeekIndicator();
    } else {
      // 直接跳轉模式 (預設)
      // 如果使用者開啟了預覽模式但雪碧圖載入失敗，顯示提示
      if (SettingsService.seekPreviewMode && !hasShownVideoshotFailToast) {
        hasShownVideoshotFailToast = true;
        Fluttertoast.showToast(
          msg: '預覽圖載入失敗，已切換到預設快進模式',
          toastLength: Toast.LENGTH_SHORT,
        );
      }
      videoController!.seekTo(target);
      resetDanmakuIndex(target);
      _showSeekIndicator();
    }
  }

  /// 預覽模式下繼續快進/快退
  void seekPreviewForward() {
    if (videoController == null || previewPosition == null) return;
    final total = videoController!.value.duration;

    // 基於當前預覽位置增加
    final nextPos = previewPosition! + const Duration(seconds: 10);
    var target = nextPos < total ? nextPos : total;

    // 時間吸附
    if (videoshotData != null) {
      // 如果有時間戳，確保每次切換到下一個關鍵幀
      // 這裡簡單地對新位置進行吸附
      target = videoshotData!.getClosestTimestamp(target);

      // 如果吸附後時間沒變（因為間隔大），強制移動到下一幀
      if (target <= previewPosition! && target < total) {
        target =
            previewPosition! + const Duration(seconds: 1); // 增加一點再吸附，嘗試找到下一幀
        target = videoshotData!.getClosestTimestamp(target);
      }
    }

    setState(() {
      previewPosition = target;
    });
    _showSeekIndicator();
  }

  void seekPreviewBackward() {
    if (videoController == null || previewPosition == null) return;

    final nextPos = previewPosition! - const Duration(seconds: 10);
    var target = nextPos > Duration.zero ? nextPos : Duration.zero;

    // 時間吸附
    if (videoshotData != null) {
      target = videoshotData!.getClosestTimestamp(target);

      // 如果吸附後時間沒變，強制移動到上一幀
      if (target >= previewPosition! && target > Duration.zero) {
        target = previewPosition! - const Duration(seconds: 1);
        target = videoshotData!.getClosestTimestamp(target);
      }
    }

    setState(() {
      previewPosition = target;
    });
    _showSeekIndicator();
  }

  /// 確認預覽跳轉
  void confirmPreviewSeek() {
    if (previewPosition != null && videoController != null) {
      videoController!.seekTo(previewPosition!);
      videoController!.play(); // 確認後恢復播放
      resetDanmakuIndex(previewPosition!);
    }
    _endPreviewMode();
  }

  /// 取消預覽跳轉
  void cancelPreviewSeek() {
    // 取消預覽，恢復播放 (根據使用者習慣，通常取消預覽意味著繼續觀看)
    if (videoController != null && !videoController!.value.isPlaying) {
      videoController!.play();
    }
    _endPreviewMode();
  }

  void _endPreviewMode() {
    setState(() {
      isSeekPreviewMode = false;
      previewPosition = null;
      showSeekIndicator = false;
    });
    seekIndicatorTimer?.cancel();
  }

  void _showSeekIndicator() {
    seekIndicatorTimer?.cancel();
    setState(() => showSeekIndicator = true);
    // 預覽模式下不自動隱藏
    if (!isSeekPreviewMode) {
      seekIndicatorTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() => showSeekIndicator = false);
        }
      });
    }
  }

  /// 載入影片快照(雪碧圖)資料
  Future<void> loadVideoshot() async {
    // 只有開啟「快進預覽」才載入：關閉時完全不打 videoshot API，
    // 也不下載、不預載任何雪碧圖（設定只能在播放器外面改，下一部影片生效）
    if (!SettingsService.seekPreviewMode) return;
    final requestCid = cid;
    try {
      final data = await BilibiliApi.getVideoshot(
        bvid: widget.video.bvid,
        cid: requestCid,
      );
      // 已退出，或期間又切了分集：不要再把雪碧圖放進記憶體
      if (!mounted || _playerReleased || requestCid != cid) return;
      if (data != null) {
        setState(() => videoshotData = data);
        precachedSpriteIndex = -1;
        // 預快取第一張雪碧圖到 GPU
        _precacheNextSprite(0);
      }
    } catch (e) {
      AppLog.w('Failed to load videoshot: $e');
    }
  }

  /// 預快取指定索引的雪碧圖 (滑動視窗: 只保留當前 + 下一張)
  void _precacheNextSprite(int index) {
    if (videoshotData == null || index >= videoshotData!.images.length) return;
    if (index <= precachedSpriteIndex) return; // 已快取

    // 清理更早的雪碧圖 (保留 index-1 和 index)
    if (index > 1) {
      VideoshotApi.evictSprite(videoshotData!.images[index - 2]);
    }

    // 預快取新的雪碧圖
    VideoshotApi.precacheSprite(context, videoshotData!.images[index]);
    precachedSpriteIndex = index;
  }

  /// 檢查是否需要預載入下一張雪碧圖 (播放過程中呼叫)
  void _checkSpritePreload(Duration position) {
    if (videoshotData == null || !SettingsService.seekPreviewMode) return;

    final l = videoshotData!.framesPerImage;
    final frame = videoshotData!.getIndex(position);
    final spriteIdx = frame ~/ l;

    // 如果當前幀已超過該雪碧圖的 80%，預載入下一張
    if (frame % l > l * 0.8 && spriteIdx + 1 < videoshotData!.images.length) {
      _precacheNextSprite(spriteIdx + 1);
    }
  }

  /// 清理所有雪碧圖的記憶體快取
  void _clearSpritesFromMemory() {
    if (videoshotData == null) return;
    for (final url in videoshotData!.images) {
      VideoshotApi.evictSprite(url);
    }
    videoshotData = null;
    precachedSpriteIndex = -1;
  }

  // ========== 進度條拖動控制 (Feature 4) ==========

  void enterProgressBarMode() {
    if (videoController == null) return;
    setState(() {
      isProgressBarFocused = true;
      previewPosition = null; // 初始無預覽，顯示當前位置
    });
    hideTimer?.cancel();
  }

  void exitProgressBarMode({bool commit = false}) {
    if (commit && previewPosition != null && videoController != null) {
      videoController!.seekTo(previewPosition!);
      resetDanmakuIndex(previewPosition!);
    }
    setState(() {
      isProgressBarFocused = false;
      previewPosition = null;
    });
    startHideTimer();
  }

  /// 開始調整進度 - 設定初始預覽位置
  void startAdjustProgress(int seconds) {
    if (videoController == null) return;
    previewPosition ??= videoController!.value.position;
    adjustProgress(seconds);
  }

  /// 結束調整進度 - 跳轉到預覽位置
  void commitProgress() {
    if (previewPosition != null && videoController != null) {
      videoController!.seekTo(previewPosition!);
      resetDanmakuIndex(previewPosition!);
      setState(() => previewPosition = null);
    }
  }

  void adjustProgress(int seconds) {
    if (videoController == null || previewPosition == null) return;
    final total = videoController!.value.duration;
    final newPos = previewPosition! + Duration(seconds: seconds);
    setState(() {
      if (newPos < Duration.zero) {
        previewPosition = Duration.zero;
      } else if (newPos > total) {
        previewPosition = total;
      } else {
        previewPosition = newPos;
      }
    });
  }

  void toggleDanmaku() {
    setState(() {
      danmakuEnabled = !danmakuEnabled;
    });
    Fluttertoast.showToast(msg: danmakuEnabled ? '彈幕已開啟' : '彈幕已關閉');
    toggleControls();
  }

  void updateDanmakuOption() {
    danmakuController?.updateOption(
      DanmakuOption(
        opacity: danmakuOpacity,
        fontSize: danmakuFontSize,
        // 彈幕飛行速度隨播放倍速同步調整
        duration: danmakuSpeed / playbackSpeed,
        area: danmakuArea,
        hideTop: hideTopDanmaku,
        hideBottom: hideBottomDanmaku,
      ),
    );
  }

  void adjustDanmakuSetting(int direction) {
    setState(() {
      switch (focusedSettingIndex) {
        case 0:
          danmakuEnabled = !danmakuEnabled;
          break;
        case 1:
          danmakuOpacity = (danmakuOpacity + 0.1 * direction).clamp(0.1, 1.0);
          break;
        case 2:
          danmakuFontSize = (danmakuFontSize + 2.0 * direction).clamp(
            10.0,
            50.0,
          );
          break;
        case 3:
          final areas = [0.25, 0.5, 0.75, 1.0];
          int currentIndex = areas.indexOf(danmakuArea);
          if (currentIndex == -1) currentIndex = 1;
          int newIndex = (currentIndex + direction).clamp(0, areas.length - 1);
          danmakuArea = areas[newIndex];
          break;
        case 4:
          danmakuSpeed = (danmakuSpeed + 1.0 * direction).clamp(4.0, 20.0);
          break;
        case 5:
          hideTopDanmaku = !hideTopDanmaku;
          break;
        case 6:
          hideBottomDanmaku = !hideBottomDanmaku;
          break;
      }
      updateDanmakuOption();
      saveSettings();
    });
  }

  Future<void> switchEpisode(int newCid) async {
    if (newCid == cid || !mounted || _playerReleased) return;
    final gen = ++_openGeneration;

    setState(() {
      cid = newCid;
      isLoading = true;
      errorMessage = null;
      showEpisodePanel = false;
      lastDanmakuIndex = 0;
      danmakuList = [];
      hasHandledVideoComplete = false; // 重置播放完成標誌，確保下一集播完後能繼續觸發自動播放
    });

    // 清理舊播放器 (欄位會先設為 null)
    await _releaseCurrentPlayer();
    if (_isOpenStale(gen)) return;

    try {
      final opened = await _openStream(
        gen: gen,
        targetCid: newCid,
        qn: currentQuality,
        fallbackQuality: 80,
      );
      if (!opened) return;
      final controller = videoController!;

      await _startPlayback(controller);
      if (_isOpenStale(gen)) return;

      // 恢復倍速
      controller.setPlaybackSpeed(playbackSpeed);

      setState(() => isLoading = false);

      startHideTimer();
      await loadDanmaku();
      if (_isOpenStale(gen)) return;

      // 🔥 重新載入當前 P 的雪碧圖資料
      _clearSpritesFromMemory();
      loadVideoshot();

      final idx = episodes.indexWhere((e) => e['cid'] == cid);
      if (idx != -1) setState(() => focusedEpisodeIndex = idx);
    } catch (e) {
      if (_isOpenStale(gen)) return;
      setState(() {
        errorMessage = '切換失敗: ${_openErrorText(e)}';
        isLoading = false;
      });
    }
  }

  void activateSetting() {
    if (settingsMenuType == SettingsMenuType.main) {
      switch (focusedSettingIndex) {
        case 0:
          showQualityPicker();
          break;
        case 1:
          setState(() {
            settingsMenuType = SettingsMenuType.danmaku;
            focusedSettingIndex = 0;
          });
          break;
        case 2:
          setState(() {
            settingsMenuType = SettingsMenuType.speed;
            focusedSettingIndex = 0;
          });
          break;
      }
    } else if (settingsMenuType == SettingsMenuType.danmaku) {
      if (focusedSettingIndex == 0 ||
          focusedSettingIndex == 5 ||
          focusedSettingIndex == 6) {
        adjustDanmakuSetting(1);
      }
    } else if (settingsMenuType == SettingsMenuType.speed) {
      final speed = availableSpeeds[focusedSettingIndex];
      setState(() => playbackSpeed = speed);
      videoController?.setPlaybackSpeed(speed);
      Fluttertoast.showToast(msg: '倍速已設定為 ${speed}x');
    }
  }

  Future<void> switchQuality(int qn) async {
    final targetCid = cid;
    if (targetCid == null || !mounted || _playerReleased) return;
    final gen = ++_openGeneration;

    final position = videoController?.value.position ?? Duration.zero;

    setState(() => isLoading = true);

    try {
      // 舊播放器由 _openStream 在拿到新地址後釋放 (並把欄位設為 null)
      final opened = await _openStream(
        gen: gen,
        targetCid: targetCid,
        qn: qn,
        fallbackQuality: qn,
        replaceQualities: false,
      );
      if (!opened) return;
      final controller = videoController!;

      await controller.seekTo(position);
      if (_isOpenStale(gen)) return;
      resetDanmakuIndex(position);

      await _startPlayback(controller);
      if (_isOpenStale(gen)) return;

      // 恢復倍速
      controller.setPlaybackSpeed(playbackSpeed);

      setState(() => isLoading = false);

      Fluttertoast.showToast(msg: '已切換到 $currentQualityDesc');
    } catch (e) {
      if (_isOpenStale(gen)) return;
      if (videoController != null) {
        // 取址階段就失敗：原本的播放器還在，維持原畫質繼續播
        Fluttertoast.showToast(msg: '切換畫質失敗');
        setState(() => isLoading = false);
      } else {
        setState(() {
          errorMessage = '切換失敗: ${_openErrorText(e)}';
          isLoading = false;
        });
      }
    }
  }

  void showQualityPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF2D2D2D),
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.5,
      ),
      builder: (context) {
        return QualityPickerSheet(
          qualities: qualities,
          currentQuality: currentQuality,
          onSelect: (qn) {
            Navigator.pop(context);
            if (qn != currentQuality) {
              switchQuality(qn);
            }
          },
        );
      },
    );
  }
}

/// 開流失敗（所有編碼器都試過）
class _OpenStreamException implements Exception {
  final String message;
  const _OpenStreamException(this.message);

  @override
  String toString() => message;
}
