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
import 'services/local_server.dart';
import 'services/update/update_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppLog.init();
  // 清掉上次中斷的更新暫存（不等待，避免拖慢啟動）
  unawaited(UpdateService.instance.cleanupStale());

  // 🔥 增大圖片記憶體快取，防止播放影片時主頁圖片被回收
  PaintingBinding.instance.imageCache.maximumSize = 500; // 500張圖片
  PaintingBinding.instance.imageCache.maximumSizeBytes = 200 << 20; // 200MB

  // 初始化外掛管理器並註冊外掛（本機版已移除空降助手 SponsorBlock）
  final pluginManager = PluginManager();
  await pluginManager.init();
  pluginManager.register(AdFilterPlugin());
  pluginManager.register(DanmakuEnhancePlugin());

  // 僅供播放器使用的回環 MPD 服務（127.0.0.1，無區網管理 API）
  await LocalServer.instance.start();

  await AuthService.init();
  // 裝置識別（buvid3），避免 B 站 API 風控；最多等 5 秒
  await BaseApi.initBuvid();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  runApp(const BiliTvApp());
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
      home: const SplashScreen(),
    );
  }
}
