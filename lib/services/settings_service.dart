import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/material.dart';
import 'api/videoshot_api.dart';

/// 影片編解碼器列舉
enum VideoCodec {
  auto('自動', ''),
  avc('H.264', 'avc'),
  hevc('H.265', 'hev'),
  av1('AV1', 'av01');

  final String label;
  final String prefix; // codecs 欄位字首
  const VideoCodec(this.label, this.prefix);
}

/// 封面／頭像的磁碟快取管理器（最多 350 個檔案、7 天過期）
class BiliCacheManager {
  static const key = 'biliTvCache';
  static CacheManager? _instance;

  static CacheManager get instance {
    _instance ??= CacheManager(
      Config(
        key,
        stalePeriod: const Duration(days: 7), // 7天過期
        maxNrOfCacheObjects: 350, // 最多350個快取物件
      ),
    );
    return _instance!;
  }
}

/// 設定服務
class SettingsService {
  static SharedPreferences? _prefs;

  /// 初始化
  static Future<void> init() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  /// 顯示 Toast 提示
  static void toast(BuildContext? context, String msg) {
    Fluttertoast.showToast(
      msg: msg,
      toastLength: Toast.LENGTH_SHORT,
      gravity: ToastGravity.CENTER,
      timeInSecForIosWeb: 2,
      backgroundColor: const Color(0xFF333333),
      textColor: Colors.white,
      fontSize: 16.0,
    );
  }

  /// 圖片快取在暫存目錄底下的資料夾（flutter_cache_manager 以 key 命名）
  static const List<String> _imageCacheDirNames = [
    BiliCacheManager.key,
    VideoshotApi.cacheKey,
  ];

  /// 獲取圖片快取大小 (MB)
  ///
  /// 只計算 [clearImageCache] 會清掉的東西（封面／頭像快取與雪碧圖快取），
  /// 不含暫存目錄裡的其他檔案（例如更新暫存 update/）。
  static Future<double> getImageCacheSizeMB() async {
    double totalSize = 0;

    try {
      final tempDir = await getTemporaryDirectory();
      for (final name in _imageCacheDirNames) {
        totalSize += await _getDirectorySize(
          Directory('${tempDir.path}/$name'),
        );
      }
    } catch (e) {
      // 忽略錯誤
    }

    // 轉換為 MB
    return totalSize / (1024 * 1024);
  }

  /// 計算目錄大小
  static Future<double> _getDirectorySize(Directory dir) async {
    double size = 0;
    try {
      if (await dir.exists()) {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            size += await entity.length();
          }
        }
      }
    } catch (e) {
      // 忽略許可權錯誤等
    }
    return size;
  }

  /// 清除圖片磁碟快取（設定頁「清除快取」用）。
  ///
  /// 只清兩個圖片快取管理器：封面／頭像（[BiliCacheManager]）與預覽雪碧圖
  /// （[VideoshotApi.cacheManager]）。**不可**刪整個暫存目錄：裡面有
  /// App 內更新的暫存檔（update/）。播放進度、設定、登入資料都不受影響。
  static Future<void> clearImageCache() async {
    for (final manager in [
      BiliCacheManager.instance,
      VideoshotApi.cacheManager,
    ]) {
      try {
        await manager.emptyCache();
      } catch (e) {
        // 單一快取清除失敗不影響另一個
      }
    }
  }

  // 自動連播設定
  static const String _autoPlayKey = 'auto_play';

  /// 是否自動連播
  static bool get autoPlay {
    return _prefs?.getBool(_autoPlayKey) ?? true; // 預設開啟
  }

  /// 設定自動連播
  static Future<void> setAutoPlay(bool value) async {
    await init();
    await _prefs!.setBool(_autoPlayKey, value);
  }

  // 預設畫質（上限）。值為 B 站 qn：127=最高、120=4K、112=1080P 高碼率、80=1080P、64=720P
  static const String _maxQualityKey = 'max_quality';
  static const List<int> maxQualityOptions = [127, 120, 112, 80, 64];

  static int get maxQuality {
    final v = _prefs?.getInt(_maxQualityKey) ?? 80;
    return maxQualityOptions.contains(v) ? v : 80;
  }

  static Future<void> setMaxQuality(int qn) async {
    await init();
    await _prefs!.setInt(_maxQualityKey, qn);
  }

  static String maxQualityLabel(int qn) {
    switch (qn) {
      case 127:
        return '最高';
      case 120:
        return '4K';
      case 112:
        return '1080P 高碼率';
      case 64:
        return '720P';
      default:
        return '1080P';
    }
  }

  // 影片預覽：0=關 1=縮圖輪播 2=影片（預設關）
  static const String _previewModeKey = 'preview_mode';
  static const List<int> previewModeOptions = [0, 1, 2];

  static int get previewMode {
    final v = _prefs?.getInt(_previewModeKey) ?? 0;
    return previewModeOptions.contains(v) ? v : 0;
  }

  static Future<void> setPreviewMode(int v) async {
    await init();
    await _prefs!.setInt(_previewModeKey, v);
  }

  static String previewModeLabel(int v) =>
      v == 1 ? '縮圖輪播' : (v == 2 ? '影片' : '關');

  // 音量平衡：依 B 站響度資料把過響的影片調小（只調小，不放大）
  static const String _volumeBalanceKey = 'volume_balance';

  static bool get volumeBalance => _prefs?.getBool(_volumeBalanceKey) ?? false;

  static Future<void> setVolumeBalance(bool value) async {
    await init();
    await _prefs!.setBool(_volumeBalanceKey, value);
  }

  // 啟動動畫設定
  static const String _splashAnimationKey = 'splash_animation';

  /// 是否顯示啟動動畫
  static bool get splashAnimationEnabled {
    return _prefs?.getBool(_splashAnimationKey) ?? true; // 預設開啟
  }

  /// 設定啟動動畫
  static Future<void> setSplashAnimationEnabled(bool value) async {
    await init();
    await _prefs!.setBool(_splashAnimationKey, value);
  }

  // 首選編解碼器設定
  static const String _preferredCodecKey = 'preferred_codec';

  /// 獲取首選編解碼器
  static VideoCodec get preferredCodec {
    final index = _prefs?.getInt(_preferredCodecKey) ?? 0; // 預設自動 (index 0)
    return VideoCodec.values[index.clamp(0, VideoCodec.values.length - 1)];
  }

  /// 設定首選編解碼器
  static Future<void> setPreferredCodec(VideoCodec codec) async {
    await init();
    await _prefs!.setInt(_preferredCodecKey, codec.index);
  }

  // 迷你進度條設定
  static const String _showMiniProgressKey = 'show_mini_progress';

  /// 是否顯示迷你進度條
  static bool get showMiniProgress {
    return _prefs?.getBool(_showMiniProgressKey) ?? false; // 預設關閉
  }

  /// 設定迷你進度條
  static Future<void> setShowMiniProgress(bool value) async {
    await init();
    await _prefs!.setBool(_showMiniProgressKey, value);
  }

  // 預設隱藏控制欄設定
  static const String _hideControlsOnStartKey = 'hide_controls_on_start';

  /// 是否預設隱藏控制欄
  static bool get hideControlsOnStart {
    // 相容直播 (User request: hide live controls by default setting)
    return _prefs?.getBool(_hideControlsOnStartKey) ?? false;
  }

  /// 設定預設隱藏控制欄
  static Future<void> setHideControlsOnStart(bool value) async {
    await init();
    await _prefs!.setBool(_hideControlsOnStartKey, value);
  }

  // 播放器右上角時間顯示設定
  static const String _alwaysShowPlayerTimeKey = 'always_show_player_time';

  /// 是否在播放器右上角常駐顯示時間
  static bool get alwaysShowPlayerTime {
    return _prefs?.getBool(_alwaysShowPlayerTimeKey) ?? false; // 預設關閉
  }

  /// 設定是否在播放器右上角常駐顯示時間
  static Future<void> setAlwaysShowPlayerTime(bool value) async {
    await init();
    await _prefs!.setBool(_alwaysShowPlayerTimeKey, value);
  }

  // 分割槽順序設定
  static const String _categoryOrderKey = 'home_category_order';

  // 預設分割槽順序 (使用列舉名稱字串)
  static const List<String> _defaultCategoryOrder = [
    'recommend',
    'popular',
    'anime',
    'movie',
    'game',
    'knowledge',
    'tech',
    'music',
    'dance',
    'life',
    'food',
    'douga',
  ];

  /// 獲取分割槽順序
  static List<String> get categoryOrder {
    final saved = _prefs?.getStringList(_categoryOrderKey);
    if (saved != null && saved.isNotEmpty) {
      // 確保所有分割槽都在列表中 (防止新增分割槽丟失)
      final result = List<String>.from(saved);
      for (final cat in _defaultCategoryOrder) {
        if (!result.contains(cat)) {
          result.add(cat);
        }
      }
      return result;
    }
    return List<String>.from(_defaultCategoryOrder);
  }

  /// 設定分割槽順序
  static Future<void> setCategoryOrder(List<String> order) async {
    await init();
    await _prefs!.setStringList(_categoryOrderKey, order);
  }

  // 分割槽啟用設定
  static const String _enabledCategoriesKey = 'enabled_categories';

  /// 獲取啟用的分割槽 (預設全部啟用)
  static Set<String> get enabledCategories {
    final saved = _prefs?.getStringList(_enabledCategoriesKey);
    if (saved != null) {
      return saved.toSet();
    }
    // 預設全部啟用
    return _defaultCategoryOrder.toSet();
  }

  /// 設定啟用的分割槽
  static Future<void> setEnabledCategories(Set<String> categories) async {
    await init();
    await _prefs!.setStringList(_enabledCategoriesKey, categories.toList());
  }

  /// 檢查分割槽是否啟用
  static bool isCategoryEnabled(String name) {
    return enabledCategories.contains(name);
  }

  /// 切換分割槽啟用狀態
  static Future<void> toggleCategory(String name, bool enabled) async {
    final current = enabledCategories;
    if (enabled) {
      current.add(name);
    } else {
      current.remove(name);
    }
    await setEnabledCategories(current);
  }

  // 快進預覽模式設定
  static const String _seekPreviewModeKey = 'seek_preview_mode';

  /// 是否開啟快進預覽模式 (顯示縮圖)
  static bool get seekPreviewMode {
    return _prefs?.getBool(_seekPreviewModeKey) ?? false; // 預設關閉
  }

  /// 設定快進預覽模式
  static Future<void> setSeekPreviewMode(bool value) async {
    await init();
    await _prefs!.setBool(_seekPreviewModeKey, value);
  }

  // ==================== 直播分割槽設定 ====================

  static const Map<String, String> liveCategoryLabels = {
    'online_games': '網遊',
    'mobile_games': '手遊',
    'console_games': '單機',
    'virtual': '虛擬主播',
    'entertainment': '娛樂',
    'radio': '電臺',
    'match': '賽事',
    'chat': '聊天室',
    'lifestyle': '生活',
    'knowledge': '知識',
    'interactive': '互動玩法',
  };

  static const Map<String, int> liveCategoryIds = {
    'online_games': 2,
    'mobile_games': 3,
    'console_games': 6,
    'virtual': 9,
    'entertainment': 1,
    'radio': 5,
    'match': 13,
    'chat': 14,
    'lifestyle': 10,
    'knowledge': 11,
    'interactive': 15,
  };

  static const List<String> _defaultLiveCategoryOrder = [
    'online_games',
    'mobile_games',
    'console_games',
    'virtual',
    'entertainment',
    'radio',
    'match',
    'chat',
    'lifestyle',
    'knowledge',
    'interactive',
  ];

  static const String _liveCategoryOrderKey = 'live_category_order';
  static const String _enabledLiveCategoriesKey = 'enabled_live_categories';

  /// 獲取直播分割槽順序
  static List<String> get liveCategoryOrder {
    final saved = _prefs?.getStringList(_liveCategoryOrderKey);
    if (saved != null && saved.isNotEmpty) {
      final result = List<String>.from(saved);
      for (final cat in _defaultLiveCategoryOrder) {
        if (!result.contains(cat)) {
          result.add(cat);
        }
      }
      return result;
    }
    return List<String>.from(_defaultLiveCategoryOrder);
  }

  /// 設定直播分割槽順序
  static Future<void> setLiveCategoryOrder(List<String> order) async {
    await init();
    await _prefs!.setStringList(_liveCategoryOrderKey, order);
  }

  /// 獲取啟用的直播分割槽
  static Set<String> get enabledLiveCategories {
    final saved = _prefs?.getStringList(_enabledLiveCategoriesKey);
    if (saved != null) {
      return saved.toSet();
    }
    return _defaultLiveCategoryOrder.toSet();
  }

  /// 設定啟用的直播分割槽
  static Future<void> setEnabledLiveCategories(Set<String> categories) async {
    await init();
    await _prefs!.setStringList(_enabledLiveCategoriesKey, categories.toList());
  }

  /// 檢查直播分割槽是否啟用
  static bool isLiveCategoryEnabled(String name) {
    return enabledLiveCategories.contains(name);
  }

  /// 切換直播分割槽啟用狀態
  static Future<void> toggleLiveCategory(String name, bool enabled) async {
    final current = enabledLiveCategories;
    if (enabled) {
      current.add(name);
    } else {
      current.remove(name);
    }
    await setEnabledLiveCategories(current);
  }
}
