import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../models/video.dart';
import 'base_tv_card.dart';
import 'staggered_image.dart';
import 'conditional_marquee.dart';
import '../services/settings_service.dart'; // 包含 BiliCacheManager
import '../utils/image_url_utils.dart';

class TvVideoCard extends StatelessWidget {
  final Video video;
  final VoidCallback onTap;
  final VoidCallback onFocus;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onBack;
  final bool autofocus;
  final bool disableCache;
  final FocusNode? focusNode;
  final int? staggerIndex;

  const TvVideoCard({
    super.key,
    required this.video,
    required this.onTap,
    required this.onFocus,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveUp,
    this.onMoveDown,
    this.onBack,
    this.autofocus = false,
    this.disableCache = false,
    this.focusNode,
    this.staggerIndex,
  });

  String get _durationText => video.durationFormatted;

  @override
  Widget build(BuildContext context) {
    return BaseTvCard(
      focusNode: focusNode,
      autofocus: autofocus,
      onTap: onTap,
      onFocus: onFocus,
      onMoveLeft: onMoveLeft,
      onMoveRight: onMoveRight,
      onMoveUp: onMoveUp,
      onMoveDown: onMoveDown,
      onBack: onBack,
      imageContent: Stack(
        fit: StackFit.expand,
        children: [
          _buildImage(),
          // 角標 (付費/充電專屬)
          if (video.badge.isNotEmpty)
            Positioned(
              right: 4,
              top: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFfb7299),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  video.badge,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          // 漸變遮罩
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 60,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.9),
                  ],
                ),
              ),
            ),
          ),
          // 底部資訊
          Positioned(
            left: 6,
            right: 6,
            bottom: 6,
            child: Row(
              children: [
                const Icon(
                  Icons.play_arrow_rounded,
                  size: 14,
                  color: Colors.white70,
                ),
                Text(
                  video.viewFormatted,
                  style: const TextStyle(color: Colors.white, fontSize: 11),
                ),
                const Spacer(),
                Text(
                  _durationText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      infoContentBuilder: (context, isFocused) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 標題區域
            SizedBox(
              height: 20,
              child: isFocused
                  ? ConditionalMarquee(
                      text: video.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                      blankSpace: 30.0,
                      velocity: 30.0, // 稍微慢一點
                    )
                  : Text(
                      video.title,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),

            // UP主資訊 + 釋出時間
            const SizedBox(height: 4),
            Row(
              children: [
                const Icon(
                  Icons.person_outline,
                  size: 12,
                  color: Colors.white38,
                ),
                const SizedBox(width: 4),
                // UP主名字 - 可省略
                Expanded(
                  child: Text(
                    video.ownerName,
                    style: const TextStyle(color: Colors.white38, fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // 釋出時間 - 固定位置，不省略
                if (video.pubdateFormatted.isNotEmpty)
                  Text(
                    video.pubdateFormatted,
                    style: const TextStyle(color: Colors.white38, fontSize: 12),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildImage() {
    // 封面一律用 360x200 的縮圖網址與解碼尺寸（同一張圖只會有一份快取）
    const int targetWidth = 360;
    const int targetHeight = 200;

    // 交錯載入邏輯
    if (staggerIndex != null) {
      return StaggeredImage(
        imageUrl: ImageUrlUtils.getResizedUrl(
          video.pic,
          width: 360,
          height: 200,
        ),
        delayMs: staggerIndex! * 80,
        fit: BoxFit.cover,
        cacheWidth: targetWidth,
        cacheHeight: targetHeight,
      );
    }

    // 標準載入邏輯 (用於預載入過的資料或不需要交錯的資料)
    return CachedNetworkImage(
      imageUrl: ImageUrlUtils.getResizedUrl(video.pic, width: 360, height: 200),
      fit: BoxFit.cover,
      memCacheWidth: targetWidth,
      memCacheHeight: targetHeight,
      cacheManager: BiliCacheManager.instance,
      // 淡入時間設為 0：從播放器返回時圖片多半還在記憶體裡，不需要動畫
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,

      placeholder: (context, url) => Container(color: const Color(0xFF2d2d2d)),
      errorWidget: (context, url, error) => Container(
        color: Colors.grey[900],
        child: const Icon(Icons.broken_image, size: 20, color: Colors.white24),
      ),
    );
  }
}
