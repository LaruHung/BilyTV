import 'dart:async';

import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/auth_service.dart';
import '../services/settings_service.dart'; // 包含 BiliCacheManager
import '../services/bilibili_api.dart';
import '../models/video.dart';
import 'home_screen.dart';
import '../utils/image_url_utils.dart';
import 'package:bili_tv_app/services/app_log.dart';

/// 啟動畫面：顯示靜態品牌圖，同時初始化服務。
///
/// 本機版以靜態圖取代原 4K 開機動畫（省 6MB、免解碼）。
/// 「啟動畫面」設定開啟時，會在最多 [_maxPreloadWait] 內預載首頁推薦與封面。
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  static const Duration _minDisplay = Duration(milliseconds: 600);
  static const Duration _maxPreloadWait = Duration(milliseconds: 1500);

  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    final shownAt = DateTime.now();
    List<Video> preloadedVideos = [];

    await Future.wait([
      AuthService.init(),
      SettingsService.init(),
    ]);

    if (AuthService.isLoggedIn) {
      BilibiliApi.fetchAndSaveUserInfo().catchError((e) {
        AppLog.w('Failed to update user info on splash', e);
      });
    }

    if (SettingsService.splashAnimationEnabled) {
      final preload = () async {
        try {
          final videos = await BilibiliApi.getRecommendVideos(idx: 0);
          preloadedVideos = videos;
          if (!mounted || videos.isEmpty) return;
          final tasks = <Future<void>>[];
          for (final v in videos) {
            if (v.pic.isEmpty) continue;
            final optimizedUrl = ImageUrlUtils.getResizedUrl(
              v.pic,
              width: 640,
              height: 360,
            );
            // 引數須與 TvVideoCard 完全一致，快取才能命中
            final provider = CachedNetworkImageProvider(
              optimizedUrl,
              maxWidth: 360,
              maxHeight: 200,
              cacheManager: BiliCacheManager.instance,
            );
            tasks.add(precacheImage(provider, context).catchError((_) {}));
          }
          await Future.wait(tasks);
        } catch (e) {
          AppLog.w('Preload videos failed', e);
        }
      }();
      try {
        await preload.timeout(_maxPreloadWait);
      } catch (_) {
        // 逾時就先進首頁，已取得的資料照用
      }
    }

    final elapsed = DateTime.now().difference(shownAt);
    if (elapsed < _minDisplay) {
      await Future.delayed(_minDisplay - elapsed);
    }

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        pageBuilder: (context, a1, a2) =>
            HomeScreen(preloadedVideos: preloadedVideos),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      body: SizedBox.expand(
        child: Image.asset(
          'assets/branding/startup_frame.jpg',
          fit: BoxFit.cover,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}
