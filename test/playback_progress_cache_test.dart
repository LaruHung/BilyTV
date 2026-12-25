import 'dart:convert';

import 'package:bili_tv_app/services/playback_progress_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(PlaybackProgressCache.resetForTest);

  test('save then read back', () async {
    SharedPreferences.setMockInitialValues({});
    await PlaybackProgressCache.saveProgress('BV1', 11, 120);
    final r = await PlaybackProgressCache.getCachedRecord('BV1');
    expect(r, (cid: 11, progress: 120));
    expect(await PlaybackProgressCache.getCachedRecord('BV2'), isNull);

    // 重新載入後仍在
    PlaybackProgressCache.resetForTest();
    expect(await PlaybackProgressCache.getCachedRecord('BV1'), (
      cid: 11,
      progress: 120,
    ));
  });

  test('keeps at most maxEntries, dropping least recently saved', () async {
    SharedPreferences.setMockInitialValues({});
    const max = PlaybackProgressCache.maxEntries;
    for (var i = 0; i < max; i++) {
      await PlaybackProgressCache.saveProgress('BV$i', i + 1, 10);
    }
    // 重新儲存最舊的一筆，讓它變成最新
    await PlaybackProgressCache.saveProgress('BV0', 1, 99);
    await PlaybackProgressCache.saveProgress('BVnew', 7, 30);

    expect(await PlaybackProgressCache.getCachedRecord('BV0'), (
      cid: 1,
      progress: 99,
    ));
    expect(await PlaybackProgressCache.getCachedRecord('BV1'), isNull);
    expect(await PlaybackProgressCache.getCachedRecord('BVnew'), isNotNull);

    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString('playback_progress_v4')!) as List;
    expect(stored.length, max);
  });

  test('migrates old per-video keys and removes them', () async {
    SharedPreferences.setMockInitialValues({
      'playback_progress_v3_BVold1': 300,
      'playback_cid_v3_BVold1': 5,
      'playback_progress_v3_BVold2': 40,
      'playback_cid_v3_BVold2': 6,
      // 殘缺的舊資料：沒有 cid
      'playback_progress_v3_BVbroken': 50,
      'unrelated_key': 'keep',
      'playback_progress_v4': jsonEncode([
        ['BVold1', 9, 999], // 新格式已有的紀錄優先
      ]),
    });

    expect(await PlaybackProgressCache.getCachedRecord('BVold1'), (
      cid: 9,
      progress: 999,
    ));
    expect(await PlaybackProgressCache.getCachedRecord('BVold2'), (
      cid: 6,
      progress: 40,
    ));
    expect(await PlaybackProgressCache.getCachedRecord('BVbroken'), isNull);

    final prefs = await SharedPreferences.getInstance();
    final leftovers = prefs.getKeys().where((k) => k.contains('_v3_'));
    expect(leftovers, isEmpty);
    expect(prefs.getString('unrelated_key'), 'keep');
  });

  test('migration caps at maxEntries', () async {
    final initial = <String, Object>{};
    for (var i = 0; i < PlaybackProgressCache.maxEntries + 50; i++) {
      initial['playback_progress_v3_BV$i'] = 10 + i;
      initial['playback_cid_v3_BV$i'] = 1 + i;
    }
    SharedPreferences.setMockInitialValues(initial);
    await PlaybackProgressCache.init();

    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString('playback_progress_v4')!) as List;
    expect(stored.length, PlaybackProgressCache.maxEntries);
    expect(prefs.getKeys().where((k) => k.contains('_v3_')), isEmpty);
  });

  test('clearProgress removes the record', () async {
    SharedPreferences.setMockInitialValues({});
    await PlaybackProgressCache.saveProgress('BV1', 11, 120);
    await PlaybackProgressCache.clearProgress('BV1');
    expect(await PlaybackProgressCache.getCachedRecord('BV1'), isNull);
  });

  test('corrupted store is treated as empty', () async {
    SharedPreferences.setMockInitialValues({'playback_progress_v4': '{oops'});
    expect(await PlaybackProgressCache.getCachedRecord('BV1'), isNull);
    await PlaybackProgressCache.saveProgress('BV1', 2, 3);
    expect(await PlaybackProgressCache.getCachedRecord('BV1'), isNotNull);
  });
}
