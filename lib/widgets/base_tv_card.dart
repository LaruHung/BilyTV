import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../core/focus/focus_navigation.dart';
import '../models/video.dart';
import '../services/preview_service.dart';
import '../screens/player/widgets/seek_preview_thumbnail.dart';

/// TV 影片卡片基類
///
/// 使用統一的焦點管理系統，支援網格導航模式
class BaseTvCard extends StatefulWidget {
  final VoidCallback onTap;
  final VoidCallback onFocus;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onBack;
  final bool autofocus;
  final FocusNode? focusNode;

  /// The main image content (usually CachedNetworkImage)
  /// This will be wrapped in AspectRatio and Stack for glow/border
  final Widget imageContent;

  /// The information content below the image, aware of focus state
  final Widget Function(BuildContext context, bool isFocused)
  infoContentBuilder;

  /// Grid boundary flags
  final bool isFirst;
  final bool isLast;

  /// 設定了就支援影片預覽（設定「影片預覽」非關閉時）
  final Video? previewVideo;

  const BaseTvCard({
    super.key,
    required this.onTap,
    required this.onFocus,
    required this.imageContent,
    required this.infoContentBuilder,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveUp,
    this.onMoveDown,
    this.onBack,
    this.autofocus = false,
    this.focusNode,
    this.isFirst = false,
    this.isLast = false,
    this.previewVideo,
  });

  @override
  State<BaseTvCard> createState() => _BaseTvCardState();
}

class _BaseTvCardState extends State<BaseTvCard>
    with SingleTickerProviderStateMixin {
  bool _isFocused = false;
  late AnimationController _animController;
  late Animation<double> _scaleAnim;
  late Animation<double> _glowAnim;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );

    _scaleAnim = Tween<double>(begin: 1.0, end: 1.08).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutBack),
    );

    _glowAnim = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _animController, curve: Curves.easeOut));
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  void _onFocusChange(bool focused) {
    setState(() => _isFocused = focused);
    final pv = widget.previewVideo;
    if (focused) {
      widget.onFocus();
      _animController.forward();
      if (pv != null) PreviewService.instance.onFocus(pv);
    } else {
      _animController.reverse();
      if (pv != null) PreviewService.instance.onBlur(pv.bvid);
    }
  }

  @override
  void deactivate() {
    // 卡片被捲出或換頁：正在預覽的是這張就停掉
    final pv = widget.previewVideo;
    if (pv != null) PreviewService.instance.onBlur(pv.bvid);
    super.deactivate();
  }

  Widget _buildPreview(Video pv) {
    return ValueListenableBuilder<PreviewState?>(
      valueListenable: PreviewService.instance.state,
      builder: (context, s, _) {
        if (s == null || s.bvid != pv.bvid) return const SizedBox.shrink();
        final c = s.controller;
        if (c != null) {
          if (!c.value.isInitialized) return const SizedBox.shrink();
          return ColoredBox(
            color: Colors.black,
            child: FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: c.value.size.width,
                height: c.value.size.height,
                child: VideoPlayer(c),
              ),
            ),
          );
        }
        final shots = s.shots;
        if (shots == null) return const SizedBox.shrink();
        return _ThumbCycler(shots: shots, durationSec: s.durationSec);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusScope(
      pattern: FocusPattern.grid,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: _onFocusChange,
      onExitLeft: widget.onMoveLeft,
      onExitRight: widget.onMoveRight,
      onExitUp: widget.onMoveUp,
      onExitDown: widget.onMoveDown,
      onSelect: widget.onTap,
      isFirst: widget.isFirst,
      isLast: widget.isLast,
      enableKeyRepeat: true, // 網格導航支援按住快速移動
      child: ScaleTransition(
        scale: _scaleAnim,
        child: RepaintBoundary(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 封面區域
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 陰影層
                    Positioned.fill(
                      top: 10,
                      child: FadeTransition(
                        opacity: _glowAnim,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(
                                  0xFFfb7299,
                                ).withValues(alpha: 0.4),
                                blurRadius: 20,
                                spreadRadius: 2,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // 圖片與內容層
                    Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: widget.imageContent,
                        ),
                        if (widget.previewVideo != null)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: _buildPreview(widget.previewVideo!),
                          ),
                        // 聚焦時的邊框
                        if (_isFocused)
                          IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 3,
                                  strokeAlign: BorderSide.strokeAlignOutside,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // 底部資訊區域
              widget.infoContentBuilder(context, _isFocused),
            ],
          ),
        ),
      ),
    );
  }
}

/// 縮圖輪播：每秒換一張，依影片長度平均取 20 個時間點
class _ThumbCycler extends StatefulWidget {
  final dynamic shots;
  final int durationSec;
  const _ThumbCycler({required this.shots, required this.durationSec});

  @override
  State<_ThumbCycler> createState() => _ThumbCyclerState();
}

class _ThumbCyclerState extends State<_ThumbCycler> {
  int _i = 0;
  late final Stream<int> _tick = Stream.periodic(
    const Duration(seconds: 1),
    (n) => n,
  );

  @override
  Widget build(BuildContext context) {
    final dur = widget.durationSec > 0 ? widget.durationSec : 60;
    return StreamBuilder<int>(
      stream: _tick,
      builder: (context, snap) {
        _i = (snap.data ?? 0) % 20;
        final pos = Duration(seconds: (dur * (_i + 0.5) / 20).floor());
        return ColoredBox(
          color: Colors.black,
          child: FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SeekPreviewThumbnail(
              videoshotData: widget.shots,
              previewPosition: pos,
              scale: 1.0,
            ),
          ),
        );
      },
    );
  }
}
