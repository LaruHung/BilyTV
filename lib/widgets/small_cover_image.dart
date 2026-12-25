import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/settings_service.dart';
import '../utils/image_url_utils.dart';

/// 側邊面板列表用的小封面（預設 140x80）。
///
/// 向 B 站要縮圖（顯示尺寸的 2 倍）而不是原圖，走 [BiliCacheManager] 的磁碟
/// 快取，並限制解碼尺寸，避免一張 1920x1080 原圖解成約 8MB 只為了顯示小圖。
class SmallCoverImage extends StatelessWidget {
  final String url;
  final double width;
  final double height;

  const SmallCoverImage({
    super.key,
    required this.url,
    this.width = 140,
    this.height = 80,
  });

  Widget _fallback(IconData? icon) => Container(
    width: width,
    height: height,
    color: Colors.grey[800],
    child: icon == null ? null : Icon(icon, color: Colors.grey),
  );

  @override
  Widget build(BuildContext context) {
    if (url.isEmpty) return _fallback(Icons.error);
    final cacheWidth = (width * 2).round();
    final cacheHeight = (height * 2).round();
    return CachedNetworkImage(
      imageUrl: ImageUrlUtils.getResizedUrl(
        url,
        width: cacheWidth,
        height: cacheHeight,
      ),
      cacheManager: BiliCacheManager.instance,
      width: width,
      height: height,
      fit: BoxFit.cover,
      memCacheWidth: cacheWidth,
      memCacheHeight: cacheHeight,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, _) => _fallback(null),
      errorWidget: (_, _, _) => _fallback(Icons.error),
    );
  }
}
