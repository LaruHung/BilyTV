import '../app_log.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'http_timeout.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../auth_service.dart';

/// Bilibili API 基礎類 - 提供共享工具方法
class BaseApi {
  static const String apiBase = 'https://api.bilibili.com';
  static const String passportBase = 'https://passport.bilibili.com';

  // WBI keys 快取
  static String? imgKey;
  static String? subKey;
  static DateTime? wbiKeysTime;
  static bool _wbiLoaded = false;

  /// 獲取通用請求頭
  // ── 裝置識別（buvid3/buvid4）──────────────────────────────────────
  // B 站多數 API（影片資訊、動態、直播關注…）沒有 buvid3 會被風控（-352 或
  // 回傳網頁）。啟動時向官方 /x/frontend/finger/spi 取得一次並保存；只代表
  // 這台裝置，不含帳號資訊。
  static String? _buvid3;
  static String? _buvid4;

  static Future<void> initBuvid() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _buvid3 = prefs.getString('buvid3');
      _buvid4 = prefs.getString('buvid4');
      if (_buvid3 != null && _buvid3!.isNotEmpty) return;
      final res = await http
          .get(
            Uri.parse('$apiBase/x/frontend/finger/spi'),
            headers: {
              'User-Agent': _ua,
              'Referer': 'https://www.bilibili.com/',
            },
          )
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final json = jsonDecode(res.body);
        final data = json['data'];
        if (json['code'] == 0 && data is Map) {
          _buvid3 = data['b_3'] as String?;
          _buvid4 = data['b_4'] as String?;
          if (_buvid3 != null) await prefs.setString('buvid3', _buvid3!);
          if (_buvid4 != null) await prefs.setString('buvid4', _buvid4!);
          AppLog.i('BaseApi: device buvid obtained');
          return;
        }
      }
      AppLog.w('BaseApi: buvid request failed (HTTP ${res.statusCode})');
    } catch (e) {
      AppLog.w('BaseApi: buvid request error', e.runtimeType);
    }
  }

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36';

  /// 獲取通用請求頭（一律帶裝置 buvid；[withCookie] 時再帶登入 Cookie）
  static Map<String, String> getHeaders({bool withCookie = false}) {
    final headers = {'User-Agent': _ua, 'Referer': 'https://www.bilibili.com/'};

    final parts = <String>[];
    if (_buvid3 != null && _buvid3!.isNotEmpty) parts.add('buvid3=$_buvid3');
    if (_buvid4 != null && _buvid4!.isNotEmpty) parts.add('buvid4=$_buvid4');
    if (withCookie) {
      final sessdata = AuthService.sessdata;
      final biliJct = AuthService.biliJct;
      if (sessdata != null && sessdata.isNotEmpty) {
        parts.add('SESSDATA=$sessdata');
        if (biliJct != null && biliJct.isNotEmpty) {
          parts.add('bili_jct=$biliJct');
        }
      }
    }
    if (parts.isNotEmpty) headers['Cookie'] = parts.join('; ');
    return headers;
  }

  /// 解析回應：HTTP 200 且頂層 code == 0 才回傳 JSON，否則記錄失敗並回傳 null。
  static Map<String, dynamic>? okJson(String api, http.Response res) {
    if (res.statusCode == 200) {
      try {
        final json = jsonDecode(res.body);
        if (json is Map<String, dynamic> && json['code'] == 0) return json;
      } catch (_) {}
    }
    logApiFailure(api, res);
    return null;
  }

  /// 記錄 API 失敗原因：只記 API 名稱、HTTP 狀態、數字 code 或回應類別，不記訊息與內容。
  static void logApiFailure(String api, http.Response res) {
    String detail;
    try {
      final json = jsonDecode(res.body);
      final code = json is Map ? json['code'] : null;
      detail = code is int ? 'code=$code' : 'JSON without code';
    } catch (_) {
      detail = res.body.trimLeft().startsWith('<')
          ? 'HTML (likely risk control)'
          : 'non-JSON';
    }
    AppLog.w('API $api failed: HTTP ${res.statusCode} $detail');
  }

  /// 從本地儲存載入 WBI keys
  static Future<void> _loadWbiFromStorage() async {
    if (_wbiLoaded) return;
    _wbiLoaded = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      imgKey = prefs.getString('wbi_img_key');
      subKey = prefs.getString('wbi_sub_key');
      final timeMs = prefs.getInt('wbi_keys_time');
      if (timeMs != null) {
        wbiKeysTime = DateTime.fromMillisecondsSinceEpoch(timeMs);
      }
    } catch (e) {
      // 忽略載入錯誤
    }
  }

  /// 儲存 WBI keys 到本地儲存
  static Future<void> _saveWbiToStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (imgKey != null) prefs.setString('wbi_img_key', imgKey!);
      if (subKey != null) prefs.setString('wbi_sub_key', subKey!);
      if (wbiKeysTime != null) {
        prefs.setInt('wbi_keys_time', wbiKeysTime!.millisecondsSinceEpoch);
      }
    } catch (e) {
      // 忽略儲存錯誤
    }
  }

  /// 獲取 WBI keys (從 nav 介面)
  /// 快取2小時，失敗時繼續使用舊值
  static Future<void> ensureWbiKeys() async {
    // 首次啟動時從本地載入
    await _loadWbiFromStorage();

    // 快取2小時
    if (imgKey != null && subKey != null && wbiKeysTime != null) {
      if (DateTime.now().difference(wbiKeysTime!).inMinutes < 120) {
        return;
      }
    }

    try {
      final response = await apiGet(
        Uri.parse('$apiBase/x/web-interface/nav'),
        headers: getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final wbiImg = json['data']['wbi_img'];
          if (wbiImg != null) {
            final imgUrl = wbiImg['img_url'] as String? ?? '';
            final subUrl = wbiImg['sub_url'] as String? ?? '';

            imgKey = imgUrl.split('/').last.split('.').first;
            subKey = subUrl.split('/').last.split('.').first;
            wbiKeysTime = DateTime.now();

            // 儲存到本地儲存
            _saveWbiToStorage();
          }
        }
      }
    } catch (e) {
      // 重新整理失敗時繼續使用舊值（如果有的話）
    }
  }

  /// 修復圖片 URL
  static String fixPicUrl(String url) {
    if (url.startsWith('//')) return 'https:$url';
    // 本機版禁止外部明文：http 圖片一律升級為 https
    if (url.startsWith('http://')) return 'https://${url.substring(7)}';
    return url;
  }

  /// 轉換為整數 (支援 "1.2萬" 格式)
  static int toInt(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    if (value is String) {
      final direct = int.tryParse(value);
      if (direct != null) return direct;

      if (value.endsWith('万')) {
        final num = double.tryParse(value.replaceAll('万', ''));
        if (num != null) return (num * 10000).round();
      }
      if (value.endsWith('亿')) {
        final num = double.tryParse(value.replaceAll('亿', ''));
        if (num != null) return (num * 100000000).round();
      }
    }
    return 0;
  }

  /// 解析時長 (支援 "1:23" 和 "1:23:45" 格式)
  static int parseDuration(dynamic value) {
    if (value is int) return value;
    if (value is String) {
      final parts = value.split(':');
      if (parts.length == 2) {
        return (int.tryParse(parts[0]) ?? 0) * 60 +
            (int.tryParse(parts[1]) ?? 0);
      }
      if (parts.length == 3) {
        return (int.tryParse(parts[0]) ?? 0) * 3600 +
            (int.tryParse(parts[1]) ?? 0) * 60 +
            (int.tryParse(parts[2]) ?? 0);
      }
    }
    return 0;
  }
}
