import 'dart:async';
import 'dart:convert';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import '../models/video.dart';
import '../models/videoshot.dart';
import 'api/base_api.dart';
import 'api/http_timeout.dart';
import 'api/sign_utils.dart';
import 'api/videoshot_api.dart';
import 'app_log.dart';
import 'local_server.dart';
import 'mpd_generator.dart';
import 'player_headers.dart';
import 'settings_service.dart';

/// 目前正在預覽的內容（同一時間只有一個）
class PreviewState {
  final String bvid;
  final VideoPlayerController? controller; // 影片模式
  final VideoshotData? shots; // 縮圖輪播模式
  final int durationSec;
  const PreviewState(this.bvid, {this.controller, this.shots, this.durationSec = 0});
}

/// 影片卡預覽（設定「影片預覽」：關／縮圖輪播／影片）。
///
/// * 焦點停留 1.5 秒才開始；焦點離開、換頁、App 進背景就立刻釋放。
/// * 全域只有一個預覽播放器；正片／直播開始前會先等預覽釋放完（解碼器不並存）。
/// * 影片模式：360P、H.264、只有影像（靜音）。
/// * 防風控：API 請求至少間隔 3 秒、結果快取 1 小時；遇到風控錯誤自動停用 30 分鐘。
class PreviewService with WidgetsBindingObserver {
  PreviewService._() {
    WidgetsBinding.instance.addObserver(this);
  }
  static final PreviewService instance = PreviewService._();

  final ValueNotifier<PreviewState?> state = ValueNotifier(null);

  Timer? _delay;
  String? _pendingBvid;
  int _gen = 0;
  String? _mpdUrl;
  DateTime _lastFetch = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _disabledUntil;
  final Map<String, int> _cidCache = {};
  final Map<String, (DateTime, Map<String, dynamic>)> _dashCache = {};
  Future<void>? _stopping;

  static const _focusDelay = Duration(milliseconds: 1500);
  static const _minGap = Duration(seconds: 3);
  static const _cacheTtl = Duration(hours: 1);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) stop();
  }

  /// 卡片取得焦點
  void onFocus(Video v) {
    final mode = SettingsService.previewMode;
    if (mode == 0 || v.bvid.isEmpty || v.isLive) return;
    stop();
    _pendingBvid = v.bvid;
    final gen = _gen;
    _delay = Timer(_focusDelay, () => _start(v, mode, gen));
  }

  /// 卡片失去焦點
  void onBlur(String bvid) {
    if (_pendingBvid == bvid || state.value?.bvid == bvid) stop();
  }

  /// 立刻停止並釋放預覽播放器；可重複呼叫。正片開播前請 await。
  Future<void> stop() {
    _gen++;
    _delay?.cancel();
    _delay = null;
    _pendingBvid = null;
    final cur = state.value;
    final mpd = _mpdUrl;
    _mpdUrl = null;
    if (cur != null) state.value = null;
    final c = cur?.controller;
    if (c == null) {
      LocalServer.instance.release(mpd);
      return _stopping ?? Future.value();
    }
    final f = () async {
      try {
        await c.pause();
      } catch (_) {}
      try {
        await c.dispose();
      } catch (_) {}
      LocalServer.instance.release(mpd);
    }();
    _stopping = f.whenComplete(() => _stopping = null);
    return _stopping!;
  }

  bool _stale(int gen) => gen != _gen;

  Future<void> _start(Video v, int mode, int gen) async {
    if (_stale(gen)) return;
    if (_disabledUntil != null && DateTime.now().isBefore(_disabledUntil!)) return;
    try {
      if (mode == 1) {
        final shots = await VideoshotApi.getVideoshot(bvid: v.bvid);
        if (_stale(gen) || shots == null) return;
        state.value = PreviewState(v.bvid, shots: shots, durationSec: v.duration);
        return;
      }
      await _startVideo(v, gen);
    } catch (e) {
      AppLog.d('preview failed: ${e.runtimeType}');
    }
  }

  Future<void> _throttle(int gen) async {
    final wait = _minGap - DateTime.now().difference(_lastFetch);
    if (wait > Duration.zero) await Future.delayed(wait);
    _lastFetch = DateTime.now();
  }

  /// 風控或被拒：停用預覽 30 分鐘（正片不受影響的機率較高）
  bool _checkRisk(int httpStatus, dynamic code) {
    if (httpStatus == 412 || code == -352 || code == -412 || code == -403) {
      _disabledUntil = DateTime.now().add(const Duration(minutes: 30));
      AppLog.w('preview disabled for 30 min (risk control)');
      return true;
    }
    return false;
  }

  Future<void> _startVideo(Video v, int gen) async {
    // 1. cid
    var cid = v.cid > 0 ? v.cid : (_cidCache[v.bvid] ?? 0);
    if (cid == 0) {
      await _throttle(gen);
      if (_stale(gen)) return;
      final res = await apiGet(
        Uri.parse('${BaseApi.apiBase}/x/web-interface/view?bvid=${v.bvid}'),
        headers: BaseApi.getHeaders(withCookie: true),
      );
      final json = res.statusCode == 200 ? jsonDecode(res.body) : null;
      if (_checkRisk(res.statusCode, json?['code'])) return;
      cid = (json?['data']?['cid'] as num?)?.toInt() ?? 0;
      if (cid == 0) return;
      _cidCache[v.bvid] = cid;
    }
    if (_stale(gen)) return;

    // 2. 360P H.264 影像軌
    Map<String, dynamic>? track;
    Map<String, dynamic>? dash;
    final cached = _dashCache[v.bvid];
    if (cached != null && DateTime.now().difference(cached.$1) < _cacheTtl) {
      dash = cached.$2;
    } else {
      await _throttle(gen);
      if (_stale(gen)) return;
      await BaseApi.ensureWbiKeys();
      if (BaseApi.imgKey == null || BaseApi.subKey == null) return;
      final params = SignUtils.signWithWbi(
        {'bvid': v.bvid, 'cid': '$cid', 'qn': '16', 'fnval': '16', 'fnver': '0'},
        BaseApi.imgKey!,
        BaseApi.subKey!,
      );
      final q = params.entries
          .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
          .join('&');
      final res = await apiGet(
        Uri.parse('${BaseApi.apiBase}/x/player/wbi/playurl?$q'),
        headers: BaseApi.getHeaders(withCookie: true),
      );
      final json = res.statusCode == 200 ? jsonDecode(res.body) : null;
      if (_checkRisk(res.statusCode, json?['code'])) return;
      dash = (json?['data']?['dash'] as Map?)?.cast<String, dynamic>();
      if (dash == null) return;
      _dashCache[v.bvid] = (DateTime.now(), dash);
      if (_dashCache.length > 30) _dashCache.remove(_dashCache.keys.first);
    }
    if (_stale(gen)) return;
    final avc = (dash['video'] as List? ?? [])
        .whereType<Map>()
        .map((e) => e.cast<String, dynamic>())
        .where((e) => (e['codecs'] as String? ?? '').startsWith('avc'))
        .toList()
      ..sort((a, b) => ((a['id'] as int? ?? 0) - 16).abs().compareTo(((b['id'] as int? ?? 0) - 16).abs()));
    if (avc.isEmpty) return;
    track = avc.first;
    final mpd = await MpdGenerator.generate({
      ...dash,
      'video': [track],
      'audio': const [],
    });
    if (mpd == null || _stale(gen)) return;

    // 3. 先確認沒有別的預覽播放器，再建立
    await (_stopping ?? Future.value());
    if (_stale(gen)) return;
    final url = await LocalServer.instance.publish(mpd);
    if (url == null) return;
    if (_stale(gen)) {
      LocalServer.instance.release(url);
      return;
    }
    _mpdUrl = url;
    final c = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: kPlayerHttpHeaders,
      viewType: VideoViewType.textureView,
    );
    try {
      await c.initialize();
    } catch (_) {
      await c.dispose();
      if (_mpdUrl == url) {
        LocalServer.instance.release(url);
        _mpdUrl = null;
      }
      return;
    }
    if (_stale(gen)) {
      await c.dispose();
      LocalServer.instance.release(url);
      return;
    }
    await c.setVolume(0);
    // 歷史卡從上次看到的地方播（已看完則從頭）
    final start = v.progress > 0 && v.progress < v.duration - 5 ? v.progress : 0;
    if (start > 0) await c.seekTo(Duration(seconds: start));
    if (_stale(gen)) {
      await c.dispose();
      LocalServer.instance.release(url);
      return;
    }
    await c.play();
    state.value = PreviewState(v.bvid, controller: c, durationSec: v.duration);
  }
}
