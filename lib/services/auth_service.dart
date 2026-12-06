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

  /// 未完成登出的備援標記（僅在加密區無法寫入墓碑時使用）。
  static const String _logoutPendingKey = 'auth_logout_pending';

  /// 登出墓碑：覆寫加密記錄，讀到即視為已登出且不遷移舊明文。
  static const String _tombstone = '{"v":2,"logged_out":true}';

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

  /// 備援標記三態：true／false／null（讀取失敗，視同未完成登出）。
  static Future<bool?> _readLogoutPending() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_logoutPendingKey) ?? false;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _setLogoutPending(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return value
          ? await prefs.setBool(_logoutPendingKey, true)
          : await prefs.remove(_logoutPendingKey);
    } catch (_) {
      return false;
    }
  }

  static Future<void> _init() async {
    String? raw;
    try {
      raw = await _storage.read(key: _secureKey);
    } catch (e) {
      // 讀取失敗（可能暫時性）：本次視為未登入、不遷移、不刪記錄；下次啟動再試
      AppLog.w('Auth: secure read failed; record kept', e.runtimeType);
      _initialized = true;
      return;
    }

    if (raw != null && raw.isNotEmpty) {
      Map<String, dynamic>? json;
      try {
        json = jsonDecode(raw) as Map<String, dynamic>;
      } catch (e) {
        AppLog.w('Auth: secure record corrupt; replaced', e.runtimeType);
      }
      if (json == null || json['logged_out'] == true) {
        // 已登出（墓碑）或損毀：不載入、不遷移，只補清舊明文
        _session = const _Session.empty();
        if (json == null) {
          try {
            await _storage.write(key: _secureKey, value: _tombstone);
          } catch (_) {}
        }
        await _cleanupLegacy();
      } else {
        try {
          _session = _Session.fromJson(json);
        } catch (e) {
          _session = const _Session.empty();
          AppLog.w('Auth: secure record invalid', e.runtimeType);
        }
        await _cleanupLegacy();
      }
      _initialized = true;
      return;
    }

    // 加密區沒有記錄：只有在「確定沒有未完成登出」時才遷移舊明文
    final pending = await _readLogoutPending();
    if (pending == false) {
      await _migrateLegacy();
    } else {
      _session = const _Session.empty();
      if (await _cleanupLegacy()) await _setLogoutPending(false);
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
      await _setLogoutPending(false); // 盡力清除；新記錄已覆蓋墓碑，標記殘留不影響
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
      var ok = true;
      var tombstoned = false;
      try {
        await _storage.write(key: _secureKey, value: _tombstone);
        tombstoned = true;
      } catch (e) {
        AppLog.e('Auth: tombstone write failed', e.runtimeType);
        try {
          await _storage.delete(key: _secureKey);
        } catch (e2) {
          ok = false;
          AppLog.e('Auth: secure delete failed on logout', e2.runtimeType);
        }
      }
      if (!tombstoned && !await _setLogoutPending(true)) ok = false;
      if (!await _cleanupLegacy()) ok = false;
      return ok;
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
