import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_log.dart';

/// 本地播放進度快取管理器
///
/// 用於在退出播放器時儲存進度，並在下次進入時恢復。
/// 這解決了 B站 API 的 `history` 欄位不總是返回的問題。
///
/// 一個影片只儲存一個最新進度（和 B站 API 行為一致）。
///
/// 儲存方式：單一 JSON key，最多 [maxEntries] 筆，超過時丟掉最久沒更新的
/// （LRU）。舊版每部影片寫兩個 key（`playback_progress_v3_*`、
/// `playback_cid_v3_*`），第一次初始化時會搬進新格式並刪除舊 key。
class PlaybackProgressCache {
  static const int maxEntries = 200;

  static const String _storeKey = 'playback_progress_v4';
  static const String _oldProgressPrefix = 'playback_progress_v3_';
  static const String _oldCidPrefix = 'playback_cid_v3_';

  static SharedPreferences? _prefs;
  static Future<void>? _initFuture;

  /// bvid -> (cid, progress)；插入順序即新舊順序（最舊在最前）。
  static final Map<String, ({int cid, int progress})> _entries = {};

  /// 初始化（可重複呼叫；失敗後下次會重試）
  static Future<void> init() => _initFuture ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _entries
        ..clear()
        ..addAll(_decode(prefs.getString(_storeKey)));
      _prefs = prefs;
      await _migrateOldKeys(prefs);
    } catch (e) {
      AppLog.w('PlaybackProgressCache: init failed', e.runtimeType);
      _initFuture = null;
    }
  }

  static Map<String, ({int cid, int progress})> _decode(String? raw) {
    final result = <String, ({int cid, int progress})>{};
    if (raw == null || raw.isEmpty) return result;
    try {
      final list = jsonDecode(raw);
      if (list is! List) return result;
      for (final item in list) {
        if (item is List &&
            item.length >= 3 &&
            item[0] is String &&
            item[1] is int &&
            item[2] is int) {
          result[item[0] as String] = (
            cid: item[1] as int,
            progress: item[2] as int,
          );
        }
      }
    } catch (_) {
      // 內容損壞就當作沒有快取
    }
    return result;
  }

  /// 把舊版逐片 key 搬進新格式。先寫入新 key 成功，才刪舊 key。
  static Future<void> _migrateOldKeys(SharedPreferences prefs) async {
    final oldKeys = prefs
        .getKeys()
        .where(
          (k) =>
              k.startsWith(_oldProgressPrefix) || k.startsWith(_oldCidPrefix),
        )
        .toList();
    if (oldKeys.isEmpty) return;

    // 舊資料沒有時間順序，一律視為比新格式裡的紀錄更舊
    final merged = <String, ({int cid, int progress})>{};
    for (final key in oldKeys) {
      if (!key.startsWith(_oldProgressPrefix)) continue;
      final bvid = key.substring(_oldProgressPrefix.length);
      if (bvid.isEmpty || _entries.containsKey(bvid)) continue;
      final progress = prefs.get(key);
      final cid = prefs.get('$_oldCidPrefix$bvid');
      if (progress is int && cid is int && progress > 0 && cid > 0) {
        merged[bvid] = (cid: cid, progress: progress);
      }
    }
    merged.addAll(_entries);
    _entries
      ..clear()
      ..addAll(merged);
    _trim();

    if (!await _persist()) return; // 寫入失敗：保留舊 key，下次再試
    for (final key in oldKeys) {
      await prefs.remove(key);
    }
    AppLog.i('PlaybackProgressCache: migrated ${oldKeys.length} old keys');
  }

  static void _trim() {
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  static Future<bool> _persist() async {
    final prefs = _prefs;
    if (prefs == null) return false;
    final list = [
      for (final e in _entries.entries) [e.key, e.value.cid, e.value.progress],
    ];
    return prefs.setString(_storeKey, jsonEncode(list));
  }

  /// 儲存播放進度（覆蓋之前的進度）
  ///
  /// [bvid] 影片 BVID
  /// [cid] 當前分P的 CID
  /// [progress] 播放進度（秒）
  static Future<void> saveProgress(String bvid, int cid, int progress) async {
    await init();
    _entries.remove(bvid); // 重新插入到最後＝最新
    _entries[bvid] = (cid: cid, progress: progress);
    _trim();
    await _persist();
  }

  /// 獲取快取的完整記錄（CID 和進度）
  ///
  /// [bvid] 影片 BVID
  /// 返回 (cid, progress)，如果沒有快取則返回 null
  static Future<({int cid, int progress})?> getCachedRecord(String bvid) async {
    await init();
    final record = _entries[bvid];
    if (record != null && record.cid > 0 && record.progress > 0) {
      return record;
    }
    return null;
  }

  /// 清除指定影片的進度快取（播放完成時呼叫）
  static Future<void> clearProgress(String bvid) async {
    await init();
    if (_entries.remove(bvid) != null) await _persist();
  }

  /// 測試用：丟掉記憶體狀態，下次呼叫會重新從 SharedPreferences 載入。
  @visibleForTesting
  static void resetForTest() {
    _prefs = null;
    _initFuture = null;
    _entries.clear();
  }
}
