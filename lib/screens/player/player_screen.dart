import 'package:flutter/material.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../models/video.dart';
import '../../services/settings_service.dart';
import 'widgets/comment_panel.dart';
import 'widgets/video_layer.dart';
import 'widgets/danmaku_layer.dart';
import 'widgets/controls_overlay.dart';
import 'widgets/settings_panel.dart';
import 'widgets/episode_panel.dart';
import 'widgets/pause_indicator.dart';
import 'widgets/action_buttons.dart';
import 'widgets/up_panel.dart';
import 'widgets/related_panel.dart';
import 'widgets/mini_progress_bar.dart';
import 'widgets/seek_preview_thumbnail.dart';
import '../../widgets/time_display.dart';
import 'mixins/player_state_mixin.dart';
import 'mixins/player_action_mixin.dart';
import 'mixins/player_event_mixin.dart';

/// 影片播放器頁面 (使用 Mixin 重構)
class PlayerScreen extends StatefulWidget {
  final Video video;

  const PlayerScreen({super.key, required this.video});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with
        PlayerStateMixin,
        PlayerActionMixin,
        PlayerEventMixin,
        WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 保持螢幕常亮，防止電視待機
    WakelockPlus.enable();
    loadSettings();
    initializePlayer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // 按主頁鍵進背景：上報進度、記下是否正在播放並暫停；
    // 回到前景：原本在播才恢復 (邏輯在 PlayerActionMixin)
    handleAppLifecycle(state);
  }

  @override
  void dispose() {
    // 恢復螢幕休眠
    WakelockPlus.disable();
    WidgetsBinding.instance.removeObserver(this);
    hideTimer?.cancel();

    // 透過 mixin 方法銷燬播放器：
    // 內部會先抄出進度、立刻釋放解碼器，進度只上報一次且不擋釋放
    disposePlayer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: onPopInvoked,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          autofocus: true,
          onKeyEvent: handleGlobalKeyEvent,
          child: Stack(
            children: [
              // 影片層（評論模式縮到上方 1/3；固定用 Positioned 包著，
              // 切換時影片元件在樹中的位置不變，播放畫面不會重建）
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: showCommentPanel
                    ? MediaQuery.of(context).size.height / 3
                    : MediaQuery.of(context).size.height,
                child: VideoLayer(
                  controller: videoController,
                  isLoading: isLoading,
                  errorMessage: errorMessage,
                ),
              ),

              // 評論面板（下方 2/3）
              if (showCommentPanel && aid != null)
                Positioned(
                  top: MediaQuery.of(context).size.height / 3,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: CommentPanel(aid: aid!),
                ),

              // 彈幕層（評論模式暫時隱藏）
              if (!isLoading &&
                  videoController != null &&
                  danmakuEnabled &&
                  !showCommentPanel)
                DanmakuLayer(
                  onCreated: (c) => danmakuController = c,
                  option: DanmakuOption(
                    opacity: danmakuOpacity,
                    fontSize: danmakuFontSize,
                    // 彈幕飛行速度隨播放倍速同步調整
                    duration: danmakuSpeed / playbackSpeed,
                    area: danmakuArea,
                    hideTop: hideTopDanmaku,
                    hideBottom: hideBottomDanmaku,
                  ),
                ),

              // 暫停指示器
              if (!isLoading && videoController != null && !showCommentPanel)
                PauseIndicator(controller: videoController),

              // 迷你進度條 (控制欄隱藏時顯示)
              if (!isLoading &&
                  videoController != null &&
                  !showControls &&
                  !showCommentPanel &&
                  SettingsService.showMiniProgress)
                MiniProgressBar(
                  position: videoController!.value.position,
                  duration: videoController!.value.duration,
                ),

              // 快進快退指示器 (含預覽縮圖)
              if (showSeekIndicator && videoController != null)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 預覽模式: 顯示縮圖
                        if (isSeekPreviewMode &&
                            previewPosition != null &&
                            videoshotData != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: SeekPreviewThumbnail(
                              videoshotData: videoshotData!,
                              previewPosition: previewPosition!,
                              scale: 0.6,
                            ),
                          ),
                        // 時間指示器
                        Text(
                          isSeekPreviewMode && previewPosition != null
                              ? '${_formatSeekTime(previewPosition!)} / ${_formatSeekTime(videoController!.value.duration)}'
                              : '${_formatSeekTime(videoController!.value.position)} / ${_formatSeekTime(videoController!.value.duration)}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            shadows: [
                              Shadow(
                                blurRadius: 4,
                                color: Colors.black,
                                offset: Offset(0, 1),
                              ),
                            ],
                          ),
                        ),
                        // 預覽模式提示
                        if (isSeekPreviewMode)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                              '按確定跳轉',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),

              // 控制介面
              if (!isLoading && videoController != null)
                AnimatedOpacity(
                  opacity: showControls ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 300),
                  child: ControlsOverlay(
                    video: getDisplayVideo(),
                    controller: videoController!,
                    showControls: showControls,
                    focusedIndex: focusedButtonIndex,
                    onPlayPause: togglePlayPause,
                    onSettings: () {
                      setState(() {
                        showSettingsPanel = true;
                        hideTimer?.cancel();
                      });
                    },
                    onEpisodes: () {
                      setState(() {
                        showEpisodePanel = true;
                        hideTimer?.cancel();
                      });
                    },
                    isDanmakuEnabled: danmakuEnabled,
                    onToggleDanmaku: toggleDanmaku,
                    currentQuality: currentQualityDesc,
                    onQualityClick: showQualityPicker,
                    previewPosition: previewPosition,
                    alwaysShowPlayerTime: SettingsService.alwaysShowPlayerTime,
                    onlineCount: onlineCount,
                    danmakuCount: danmakuList.length,
                  ),
                ),

              // 常駐時間顯示 (當啟用且不顯示控制欄時，或 controlsOverlay 隱藏了其內部時間時)
              // 注意：ControlsOverlay 在 alwaysShowPlayerTime=true 時會隱藏內部時間但保留佔位
              // 常駐時間顯示 (當啟用且不顯示控制欄時，或 controlsOverlay 隱藏了其內部時間時)
              // 注意：ControlsOverlay 在 alwaysShowPlayerTime=true 時會隱藏內部時間但保留佔位
              if (SettingsService.alwaysShowPlayerTime)
                const Positioned(top: 20, right: 30, child: TimeDisplay()),

              // 點贊/投幣/收藏按鈕
              if (showActionButtons && !isLoading && videoController != null)
                Positioned(
                  bottom: 100,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: ActionButtons(
                      video: widget.video,
                      aid: aid ?? 0,
                      isFocused: showActionButtons,
                      onFocusExit: () {
                        setState(() => showActionButtons = false);
                        startHideTimer();
                      },
                      onUserInteraction: () {
                        startHideTimer();
                      },
                    ),
                  ),
                ),

              // 選集面板
              if (showEpisodePanel)
                EpisodePanel(
                  episodes: episodes,
                  currentCid: cid ?? 0,
                  focusedIndex: focusedEpisodeIndex,
                  onEpisodeSave: switchEpisode,
                  onClose: () {
                    setState(() {
                      showEpisodePanel = false;
                      showControls = true;
                    });
                    startHideTimer();
                  },
                ),

              // 設定面板
              if (showSettingsPanel)
                SettingsPanel(
                  menuType: settingsMenuType,
                  focusedIndex: focusedSettingIndex,
                  qualityDesc: currentQualityDesc,
                  playbackSpeed: playbackSpeed,
                  availableSpeeds: availableSpeeds,
                  danmakuEnabled: danmakuEnabled,
                  danmakuOpacity: danmakuOpacity,
                  danmakuFontSize: danmakuFontSize,
                  danmakuArea: danmakuArea,
                  danmakuSpeed: danmakuSpeed,
                  hideTopDanmaku: hideTopDanmaku,
                  hideBottomDanmaku: hideBottomDanmaku,
                  onNavigate: (type, index) {
                    setState(() {
                      settingsMenuType = type;
                      focusedSettingIndex = index;
                    });
                  },
                  onQualityPicker: showQualityPicker,
                ),

              // UP主面板
              if (showUpPanel)
                UpPanel(
                  // 用 API 取得的完整資訊：從搜尋／自動連播進入時列表資料沒有 UP 主 ID
                  upName: getDisplayVideo().ownerName,
                  upFace: getDisplayVideo().ownerFace,
                  upMid: getDisplayVideo().ownerMid,
                  // 先釋放目前的播放器再換頁 (新舊解碼器不並存)
                  onVideoSelect: replaceWithVideo,
                  onClose: () {
                    setState(() {
                      showUpPanel = false;
                      showControls = true;
                    });
                    startHideTimer();
                  },
                ),

              // 更多影片面板
              if (showRelatedPanel)
                RelatedPanel(
                  bvid: widget.video.bvid,
                  // 先釋放目前的播放器再換頁 (新舊解碼器不並存)
                  onVideoSelect: replaceWithVideo,
                  onClose: () {
                    setState(() {
                      showRelatedPanel = false;
                      showControls = true;
                    });
                    startHideTimer();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatSeekTime(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}
