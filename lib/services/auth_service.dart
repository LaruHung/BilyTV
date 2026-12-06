import 'dart:async';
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

  /// 帳號世代：每次登入／登出遞增。非同步帳號更新需帶入發出請求時的世代，
  /// 世代不同（期間已登出或換帳號）就丟棄，避免 A 的資料寫進 B。
  static int _generation = 0;
  static int get generation => _generation;

  /// 登入、資料更新、登出全部排入同一序列，避免寫入交錯。
  static Future<void> _queue = Future.value();

  static Future<T> _serial<T>(Future<T> Function() op) {
    final done = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await op());
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  /// 未完成登出的持久標記：設定後啟動時不載入／不遷移舊憑證，先補完清除。
  static const String _logoutPendingKey = 'auth_logout_pending';

  /// 初始化（可重複呼叫；失敗後可重試）
  static Future<void> init() {
    if (_initialized) return Future.value();
    return _initFuture ??= _serial(() async {
      try {
        await _init();
      } catch (e) {
        AppLog.w('Auth: init failed; will retry', e.runtimeType);
        _session = const _Session.empty();
        _initFuture = null;
      }
    });
  }

  static Future<bool> _isLogoutPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_logoutPendingKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _setLogoutPending(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (value) {
        await prefs.setBool(_logoutPendingKey, true);
      } else {
        await prefs.remove(_logoutPendingKey);
      }
    } catch (_) {}
  }

  /// 清除加密記錄與舊鍵；全部成功才解除未完成登出標記。
  static Future<bool> _wipeStores() async {
    var ok = true;
    try {
      await _storage.delete(key: _secureKey);
    } catch (e) {
      ok = false;
      // 刪不掉時至少以「已登出」墓碑覆蓋，避免下次啟動還原
      try {
        await _storage.write(
          key: _secureKey,
          value: '{"v":2,"logged_out":true}',
        );
      } catch (_) {}
      AppLog.e('Auth: secure delete failed', e.runtimeType);
    }
    if (!await _cleanupLegacy()) ok = false;
    if (ok) await _setLogoutPending(false);
    return ok;
  }

  static Future<void> _init() async {
    if (await _isLogoutPending()) {
      // 上次登出未完成：不載入、不遷移，先補完清除
      _session = const _Session.empty();
      await _wipeStores();
      _initialized = true;
      return;
    }
    String? raw;
    try {
      raw = await _storage.read(key: _secureKey);
    } catch (e) {
      // 讀取失敗（可能是暫時性 Keystore 錯誤）：本次視為未登入，但不刪除記錄
      AppLog.w('Auth: secure read failed; record kept', e.runtimeType);
      _initialized = true;
      return;
    }

    if (raw != null && raw.isNotEmpty) {
      try {
        _session = _Session.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (e) {
        // 已確認內容損毀：清除並要求重登
        AppLog.w('Auth: secure record corrupt; cleared', e.runtimeType);
        _session = const _Session.empty();
        try {
          await _storage.delete(key: _secureKey);
        } catch (_) {}
      }
      // 上次遷移可能在清理舊鍵前中斷：每次啟動都補清（失敗不影響加密記錄）
      await _cleanupLegacy();
    } else {
      await _migrateLegacy();
    }
    _initialized = true;
  }

  /// 從舊版明文偏好遷移：先寫入加密記錄成功，再刪除舊鍵。
  static Future<void> _migrateLegacy() async {
    SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      return;
    }
    String? sess;
    try {
      sess = prefs.getString('sessdata');
    } catch (_) {
      sess = null;
    }
    if (sess == null || sess.isEmpty) {
      await _cleanupLegacy();
      return;
    }
    T? safe<T>(T? Function() read) {
      try {
        return read();
      } catch (_) {
        return null; // 舊資料型別不符：略過該欄位
      }
    }

    final legacy = _Session(
      sessdata: sess,
      biliJct: safe(() => prefs.getString('bili_jct')),
      accessToken: safe(() => prefs.getString('access_token')),
      mid: safe(() => prefs.getInt('mid')),
      face: safe(() => prefs.getString('face')),
      uname: safe(() => prefs.getString('uname')),
      isVip: safe(() => prefs.getBool('is_vip')) ?? false,
    );
    try {
      await _storage.write(key: _secureKey, value: jsonEncode(legacy.toJson()));
    } catch (e) {
      // 寫入失敗：保留舊鍵不刪（下次再試），本次仍可使用登入狀態
      AppLog.w('Auth: migration write failed; will retry', e.runtimeType);
      _session = legacy;
      return;
    }
    _session = legacy;
    AppLog.i('Auth: migrated legacy session to secure storage');
    await _cleanupLegacy();
  }

  /// 刪除所有舊版明文鍵；回傳是否全部成功。不會動到加密記錄。
  static Future<bool> _cleanupLegacy() async {
    var ok = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final k in _legacyKeys) {
        if (!prefs.containsKey(k)) continue;
        try {
          if (!await prefs.remove(k)) ok = false;
        } catch (_) {
          ok = false;
        }
      }
    } catch (_) {
      ok = false;
    }
    if (!ok) AppLog.w('Auth: legacy key cleanup incomplete; will retry');
    return ok;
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
  }) {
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
      return Future.error(const FormatException('登入回應缺少會話資料'));
    }
    final next = _Session(
      sessdata: sess,
      biliJct: jct,
      accessToken: accessToken.isEmpty ? null : accessToken,
      mid: mid,
    );
    return _serial(() async {
      await _storage.write(key: _secureKey, value: jsonEncode(next.toJson()));
      await _cleanupLegacy(); // 新登入不保留任何舊明文鍵
      await _setLogoutPending(false);
      _generation++;
      _session = next;
    });
  }

  /// 儲存使用者資訊（nav 介面）。[generation] 為發出請求時的帳號世代。
  static Future<void> saveUserInfo({
    required String face,
    required String uname,
    required int generation,
    bool? isVip,
  }) {
    return _serial(() async {
      if (generation != _generation || !isLoggedIn) return; // 已登出或換帳號
      final next = _session.copyWith(
        face: face,
        uname: uname,
        isVip: isVip ?? _session.isVip,
      );
      await _storage.write(key: _secureKey, value: jsonEncode(next.toJson()));
      _session = next;
    });
  }

  /// 退出登入：清除記憶體、加密記錄與所有舊版鍵。
  /// 回傳 false 表示有儲存區清除失敗（記憶體已清，可再呼叫重試）。
  static Future<bool> logout() {
    return _serial(() async {
      _generation++;
      _session = const _Session.empty();
      await _setLogoutPending(true);
      return _wipeStores();
    });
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
