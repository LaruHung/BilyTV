import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/splash_screen.dart';
import 'package:bili_tv_app/core/plugin/plugin_manager.dart';
import 'package:bili_tv_app/plugins/ad_filter_plugin.dart';
import 'package:bili_tv_app/plugins/danmaku_enhance_plugin.dart';
import 'services/app_log.dart';
import 'services/auth_service.dart';
import 'services/api/base_api.dart';
import 'services/playback_progress_cache.dart';
import 'services/route_tracker.dart';
import 'services/settings_service.dart';
import 'services/update/update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLog.init();
  // 清掉上次中斷的更新暫存（不等待，避免拖慢啟動）
  unawaited(UpdateService.instance.cleanupStale());

  // 圖片記憶體快取：讓播放影片時主頁封面不被回收。
  // 卡片封面解碼後約 0.3MB／張；面板圖片也已改成縮圖，300 張／100MB 足夠。
  PaintingBinding.instance.imageCache.maximumSize = 300; // 300張圖片
  PaintingBinding.instance.imageCache.maximumSizeBytes = 100 << 20; // 100MB

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  // 以下互不相依，並行初始化；全部完成（或確定失敗）後才 runApp，
  // 所以第一個 API 呼叫發出前：
  // * 裝置識別 buvid 已就緒或確定失敗（避免 B 站 API 風控；最多等 5 秒）
  // * 外掛（廣告過濾等）的啟用狀態與設定已載入
  // 回環 MPD 服務（LocalServer）改為第一次播放 publish 時才啟動。
  await Future.wait([
    _guard('plugins', _initPlugins()),
    _guard('auth', AuthService.init()),
    _guard('buvid', BaseApi.initBuvid()),
    _guard('settings', SettingsService.init()),
  ]);

  // 播放進度快取：背景載入並遷移舊格式（第一次使用前也會自動等它）
  unawaited(PlaybackProgressCache.init());

  runApp(const BiliTvApp());
}

/// 初始化外掛管理器並註冊外掛（本機版已移除空降助手 SponsorBlock）
Future<void> _initPlugins() async {
  final pluginManager = PluginManager();
  await pluginManager.init();
  await pluginManager.register(AdFilterPlugin());
  await pluginManager.register(DanmakuEnhancePlugin());
}

/// 單項初始化失敗只記錄，不擋啟動。
Future<void> _guard(String name, Future<void> task) async {
  try {
    await task;
  } catch (e) {
    AppLog.w('Startup: $name init failed', e.runtimeType);
  }
}

class BiliTvApp extends StatelessWidget {
  const BiliTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BilyTV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF121212),
        primaryColor: const Color(0xFFfb7299), // Bilibili 粉色
        useMaterial3: true,
        focusColor: Colors.white.withValues(alpha: 0.1),
      ),
      navigatorObservers: [RouteTracker.instance],
      home: const SplashScreen(),
    );
  }
}
