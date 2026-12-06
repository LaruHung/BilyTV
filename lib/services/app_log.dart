import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lightweight, privacy-preserving app log.
///
/// * Default: only warnings / errors are recorded. Debug/info lines are
///   recorded only when the "verbose log" setting is enabled.
/// * Output 1: logcat (via debugPrint), readable with "adb logcat".
/// * Output 2: small rotating file in app-private storage
///   (2 files x 512 KB), written in batches (every 5 s, or immediately on
///   error) to avoid flash wear.
/// * Every line is sanitised: URL query strings, cookies / tokens, BV ids
///   and user ids are redacted before output.
class AppLog {
  AppLog._();

  static const String _prefKey = 'verbose_log';
  static const int _maxFileBytes = 512 * 1024;
  static const Duration _flushInterval = Duration(seconds: 5);

  static bool _verbose = false;
  static File? _file;
  static File? _oldFile;
  static final List<String> _pending = [];
  static Timer? _timer;
  static bool _flushing = false;

  static bool get verbose => _verbose;

  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _verbose = prefs.getBool(_prefKey) ?? false;
      final dir = Directory(
        '${(await getApplicationSupportDirectory()).path}/logs',
      );
      if (!await dir.exists()) await dir.create(recursive: true);
      _file = File('${dir.path}/app.log');
      _oldFile = File('${dir.path}/app.1.log');
    } catch (_) {
      // Logging must never break the app.
    }
  }

  static Future<void> setVerbose(bool value) async {
    _verbose = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefKey, value);
    } catch (_) {}
  }

  static void d(String msg) {
    if (_verbose) _add('D', msg);
  }

  static void i(String msg) {
    if (_verbose) _add('I', msg);
  }

  static void w(String msg, [Object? error]) => _add('W', msg, error);

  static void e(String msg, [Object? error]) {
    _add('E', msg, error);
    unawaited(flush());
  }

  static final List<MapEntry<RegExp, String>> _rules = [
    // loopback MPD token path
    MapEntry(RegExp(r'/[a-z0-9]{24}\.mpd'), '/<redacted>.mpd'),
    // JSON style secrets: "access_token":"..."
    MapEntry(
      RegExp(
        r'"(SESSDATA|bili_jct|access_key|access_token|refresh_token|auth_code|csrf|sign)"\s*:\s*"(?:[^"\\]|\\.)*"',
        caseSensitive: false,
      ),
      r'"$1":"<redacted>"',
    ),
    // query strings of URLs (signed CDN URLs, api params)
    MapEntry(RegExp(r'(https?://[^\s?#]+)\?[^\s]*'), r'$1?<redacted>'),
    MapEntry(
      RegExp(
        r'(SESSDATA|bili_jct|DedeUserID\w*|access_key|access_token|refresh_token|auth_code|csrf|buvid\d*)\s*[=:]\s*[^&;,\s]+',
        caseSensitive: false,
      ),
      r'$1=<redacted>',
    ),
    MapEntry(RegExp(r'BV[0-9A-Za-z]{10}'), 'BV<redacted>'),
    MapEntry(
      RegExp(
        r'\b(mid|uid|cid|aid|room_?id)\s*[=:]\s*\d+',
        caseSensitive: false,
      ),
      r'$1=<redacted>',
    ),
  ];

  static String sanitize(String input) {
    var s = input;
    for (final r in _rules) {
      s = s.replaceAllMapped(r.key, (m) {
        var out = r.value;
        for (var g = 1; g <= m.groupCount; g++) {
          out = out.replaceAll('\$$g', m.group(g) ?? '');
        }
        return out;
      });
    }
    return s.length > 600 ? '${s.substring(0, 600)}…' : s;
  }

  static void _add(String level, String msg, [Object? error]) {
    final text = sanitize(error == null ? msg : '$msg: $error');
    final line = '${DateTime.now().toIso8601String()} $level $text';
    debugPrint('BiliTV $level $text');
    _pending.add(line);
    if (_pending.length > 500) _pending.removeRange(0, _pending.length - 500);
    _timer ??= Timer(_flushInterval, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Write buffered lines to the rotating file (each file <= 512 KiB).
  static Future<void> flush() async {
    final file = _file;
    if (file == null || _flushing || _pending.isEmpty) return;
    _flushing = true;
    try {
      final lines = List<String>.from(_pending);
      _pending.clear();
      for (final line in lines) {
        var text = line;
        // cap a single line on a character boundary, keeping the newline
        while (utf8.encode(text).length > _maxFileBytes - 1) {
          final runes = text.runes.toList();
          text = String.fromCharCodes(runes.take((runes.length * 0.9).floor()));
        }
        final chunk = utf8.encode('$text\n');
        final current = await file.exists() ? await file.length() : 0;
        if (current + chunk.length > _maxFileBytes) {
          if (await _oldFile!.exists()) await _oldFile!.delete();
          if (await file.exists()) await file.rename(_oldFile!.path);
        }
        await file.writeAsBytes(chunk, mode: FileMode.append);
      }
    } catch (_) {
      // ignore
    } finally {
      _flushing = false;
    }
  }
}
