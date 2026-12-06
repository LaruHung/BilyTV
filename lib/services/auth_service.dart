import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// 登入認證服務（本機版）
///
/// * 登入狀態以「單一記錄」存放於 Android Keystore 保護的加密儲存
///   (flutter_secure_storage)，不再明文放在 SharedPreferences。
/// * 新登入整筆取代舊記錄，不沿用前一帳號的 Cookie。
/// * 登出清除記憶體、加密記錄與所有舊版明文鍵（含 is_vip）。
/// * refresh_token 目前無使用者，不持久化。
class AuthService {
  static const String _secureKey = 'bili_session_v2';

  // 舊版（明文 SharedPreferences）鍵名：只用於遷移與清除
  static const List<String> _legacyKeys = [
    'access_token',
    'refresh_token',
    'sessdata',
    'bili_jct',
    'mid',
    'face',
    'uname',
    'is_vip',
  ];

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static bool _initialized = false;
  static Future<void>? _initFuture;

  static _Session _session = const _Session.empty();

  /// 初始化（可重複呼叫）
  static Future<void> init() {
    if (_initialized) return Future.value();
    return _initFuture ??= _init();
  }

  static Future<void> _init() async {
    try {
      final raw = await _storage.read(key: _secureKey);
      if (raw != null && raw.isNotEmpty) {
        _session = _Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } else {
        await _migrateLegacy();
      }
    } catch (e) {
      // 加密記錄損毀或 Keystore 金鑰失效（例如還原到另一臺裝置）：清除並要求重登
      AppLog.w('Auth: secure session unreadable, cleared', e);
      _session = const _Session.empty();
      try {
        await _storage.delete(key: _secureKey);
      } catch (_) {}
    }
    _initialized = true;
  }

  /// 從舊版明文偏好遷移：先寫入加密記錄成功，再刪除舊鍵。
  static Future<void> _migrateLegacy() async {
    final prefs = await SharedPreferences.getInstance();
    final sess = prefs.getString('sessdata');
    if (sess != null && sess.isNotEmpty) {
      final legacy = _Session(
        sessdata: sess,
        biliJct: prefs.getString('bili_jct'),
        accessToken: prefs.getString('access_token'),
        mid: prefs.getInt('mid'),
        face: prefs.getString('face'),
        uname: prefs.getString('uname'),
        isVip: prefs.getBool('is_vip') ?? false,
      );
      await _storage.write(key: _secureKey, value: jsonEncode(legacy.toJson()));
      _session = legacy;
      AppLog.i('Auth: migrated legacy session to secure storage');
    }
    for (final k in _legacyKeys) {
      await prefs.remove(k);
    }
  }

  static Future<void> _persist(_Session next) async {
    await _storage.write(key: _secureKey, value: jsonEncode(next.toJson()));
    _session = next;
  }

  /// 是否已登入
  static bool get isLoggedIn =>
      _session.sessdata != null && _session.sessdata!.isNotEmpty;

  static String? get sessdata => _session.sessdata;
  static String? get biliJct => _session.biliJct;
  static int? get mid => _session.mid;
  static String? get accessToken => _session.accessToken;
  static String? get face => _session.face;
  static String? get uname => _session.uname;
  static bool get isVip => _session.isVip;

  /// 儲存 TV 登入憑證：只由這次登入回應建構，整筆取代舊記錄。
  static Future<void> saveLoginCredentials({
    required String accessToken,
    required String refreshToken, // 不持久化（目前無使用者）
    required int mid,
    Map<String, dynamic>? cookieInfo,
  }) async {
    String? sess;
    String? jct;
    final cookies = cookieInfo?['cookies'] as List? ?? const [];
    for (final cookie in cookies) {
      if (cookie is! Map) continue;
      final name = cookie['name'] as String? ?? '';
      final value = cookie['value'] as String? ?? '';
      if (name == 'SESSDATA') {
        sess = value;
      } else if (name == 'bili_jct') {
        jct = value;
      }
    }
    if (sess == null || sess.isEmpty) {
      throw const FormatException('登入回應缺少會話資料');
    }
    await _persist(
      _Session(
        sessdata: sess,
        biliJct: jct,
        accessToken: accessToken.isEmpty ? null : accessToken,
        mid: mid,
      ),
    );
  }

  /// 儲存使用者資訊 (從 nav 介面獲取)
  static Future<void> saveUserInfo({
    required String face,
    required String uname,
    bool? isVip,
  }) async {
    if (!isLoggedIn) return;
    await _persist(
      _session.copyWith(face: face, uname: uname, isVip: isVip ?? _session.isVip),
    );
  }

  /// 退出登入：清除記憶體、加密記錄與所有舊版鍵。
  static Future<void> logout() async {
    _session = const _Session.empty();
    await _storage.delete(key: _secureKey);
    final prefs = await SharedPreferences.getInstance();
    for (final k in _legacyKeys) {
      await prefs.remove(k);
    }
  }
}

class _Session {
  final String? sessdata;
  final String? biliJct;
  final String? accessToken;
  final int? mid;
  final String? face;
  final String? uname;
  final bool isVip;

  const _Session({
    this.sessdata,
    this.biliJct,
    this.accessToken,
    this.mid,
    this.face,
    this.uname,
    this.isVip = false,
  });

  const _Session.empty()
      : sessdata = null,
        biliJct = null,
        accessToken = null,
        mid = null,
        face = null,
        uname = null,
        isVip = false;

  _Session copyWith({String? face, String? uname, bool? isVip}) => _Session(
        sessdata: sessdata,
        biliJct: biliJct,
        accessToken: accessToken,
        mid: mid,
        face: face ?? this.face,
        uname: uname ?? this.uname,
        isVip: isVip ?? this.isVip,
      );

  Map<String, dynamic> toJson() => {
        'v': 2,
        'sessdata': sessdata,
        'bili_jct': biliJct,
        'access_token': accessToken,
        'mid': mid,
        'face': face,
        'uname': uname,
        'is_vip': isVip,
      };

  factory _Session.fromJson(Map<String, dynamic> j) => _Session(
        sessdata: j['sessdata'] as String?,
        biliJct: j['bili_jct'] as String?,
        accessToken: j['access_token'] as String?,
        mid: (j['mid'] as num?)?.toInt(),
        face: j['face'] as String?,
        uname: j['uname'] as String?,
        isVip: j['is_vip'] as bool? ?? false,
      );
}
