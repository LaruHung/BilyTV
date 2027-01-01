import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'http_timeout.dart';
import 'base_api.dart';
import 'sign_utils.dart';
import '../auth_service.dart';
import '../codec_service.dart';
import '../settings_service.dart';
import 'package:bili_tv_app/services/app_log.dart';

/// 播放相關 API (影片詳情、播放地址、彈幕、進度上報)
class PlaybackApi {
  /// 獲取影片詳情（包含分P資訊和播放歷史）
  static Future<Map<String, dynamic>?> getVideoInfo(String bvid) async {
    try {
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final url =
          'https://api.bilibili.com/x/web-interface/view?bvid=$bvid&_=$timestamp';
      final headers = BaseApi.getHeaders(withCookie: true);
      AppLog.d(
        '🎬 [API] getVideoInfo headers: ${headers['Cookie'] != null ? 'Cookie present' : 'NO COOKIE'}',
      );

      final response = await apiGet(Uri.parse(url), headers: headers);
      if (BaseApi.okJson('getVideoInfo', response) == null) {
        // 失敗已記錄（只記 HTTP 狀態與錯誤碼）
      }
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          return json['data'];
        }
      }
    } catch (e) {
      AppLog.d('getVideoInfo failed: $e');
    }
    return null;
  }

  /// 獲取影片的 cid (用於播放和彈幕)
  static Future<int?> getVideoCid(String bvid) async {
    try {
      final url = 'https://api.bilibili.com/x/web-interface/view?bvid=$bvid';

      final response = await apiGet(
        Uri.parse(url),
        headers: BaseApi.getHeaders(),
      );
      if (BaseApi.okJson('getVideoCid', response) == null) {
        // 失敗已記錄（只記 HTTP 狀態與錯誤碼）
      }

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          return json['data']['cid'];
        }
      }
    } catch (e) {
      AppLog.d('getVideoCid failed: $e');
    }
    return null;
  }

  /// 獲取影片播放地址
  /// 返回 {'url': String, 'audioUrl': String?, 'qualities': List<Map>, 'currentQuality': int, 'isDash': bool}
  /// [forceCodec] 強制指定編碼器 (用於失敗重試)
  static Future<Map<String, dynamic>?> getVideoPlayUrl({
    required String bvid,
    required int cid,
    int qn = 80,
    VideoCodec? forceCodec,
  }) async {
    try {
      await BaseApi.ensureWbiKeys();

      final params = {
        'bvid': bvid,
        'cid': cid.toString(),
        'qn': qn.toString(),
        'fnval': '4048', // 請求 DASH + HEVC + AV1 + HDR 等全格式
        'fnver': '0',
        'fourk': '1',
      };
      // 音量平衡：只有開啟時才要求響度資訊，關閉時請求與 v5 相同
      if (SettingsService.volumeBalance) params['voice_balance'] = '1';

      final signedParams = SignUtils.signWithWbi(
        params,
        BaseApi.imgKey!,
        BaseApi.subKey!,
      );
      final queryString = signedParams.entries
          .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
          .join('&');
      final url = 'https://api.bilibili.com/x/player/wbi/playurl?$queryString';

      final response = await apiGet(
        Uri.parse(url),
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final data = json['data'];

          final qualities = <Map<String, dynamic>>[];
          final acceptQuality = data['accept_quality'] as List? ?? [];
          final acceptDesc = data['accept_description'] as List? ?? [];
          for (int i = 0; i < acceptQuality.length; i++) {
            qualities.add({
              'qn': acceptQuality[i],
              'desc': i < acceptDesc.length
                  ? acceptDesc[i]
                  : '${acceptQuality[i]}P',
            });
          }

          String? videoUrl;
          String? audioUrl;
          bool isDash = false;

          if (data['dash'] != null) {
            isDash = true;
            final dash = data['dash'];
            final videos = dash['video'] as List? ?? [];
            final audios = dash['audio'] as List? ?? [];

            if (videos.isNotEmpty) {
              final videosByQuality = <int, List<dynamic>>{};
              for (final v in videos) {
                final id = v['id'] as int? ?? 0;
                videosByQuality.putIfAbsent(id, () => []).add(v);
              }

              final targetQn = qn;
              var candidateVideos = videosByQuality[targetQn];
              if (candidateVideos == null || candidateVideos.isEmpty) {
                // 取「不超過目標的最高畫質」；全部都高於目標時取最低的
                final keys = videosByQuality.keys.toList()..sort();
                final notAbove = keys.where((k) => k <= targetQn).toList();
                if (keys.isNotEmpty) {
                  candidateVideos =
                      videosByQuality[notAbove.isNotEmpty
                          ? notAbove.last
                          : keys.first];
                }
              }
              candidateVideos ??= videos;

              dynamic selectedVideo;

              // 獲取硬體解碼器支援列表
              final hwDecoders = await CodecService.getHardwareDecoders();
              final hasHevcHw = hwDecoders.contains('hevc');
              final hasAvcHw = hwDecoders.contains('avc');

              // 1. 如果指定了 forceCodec（失敗回退時），優先使用
              if (forceCodec != null && forceCodec != VideoCodec.auto) {
                selectedVideo = candidateVideos.firstWhere((v) {
                  final codecs = v['codecs'] as String? ?? '';
                  return codecs.startsWith(forceCodec.prefix);
                }, orElse: () => null);
              }

              // 2. 首次嘗試（forceCodec==null），使用使用者設定
              if (selectedVideo == null && forceCodec == null) {
                final userCodec = SettingsService.preferredCodec;

                if (userCodec != VideoCodec.auto) {
                  // 使用者指定了具體編碼器
                  selectedVideo = candidateVideos.firstWhere((v) {
                    final codecs = v['codecs'] as String? ?? '';
                    return codecs.startsWith(userCodec.prefix);
                  }, orElse: () => null);
                } else {
                  // 使用者設定是"自動"：HEVC > AVC（AV1 暫不自動選用）
                  if (hasHevcHw) {
                    selectedVideo = candidateVideos.firstWhere((v) {
                      final codecs = v['codecs'] as String? ?? '';
                      return codecs.startsWith('hev') ||
                          codecs.startsWith('hvc');
                    }, orElse: () => null);
                  }

                  if (selectedVideo == null && hasAvcHw) {
                    selectedVideo = candidateVideos.firstWhere((v) {
                      final codecs = v['codecs'] as String? ?? '';
                      return codecs.startsWith('avc');
                    }, orElse: () => null);
                  }
                }
              }

              // 3. 兜底：確保有影片（可能會用軟解）
              selectedVideo ??= candidateVideos.first;

              videoUrl = selectedVideo['baseUrl'] ?? selectedVideo['base_url'];
              final selectedCodec = selectedVideo['codecs'] as String? ?? '';

              if (audios.isNotEmpty) {
                var sortedAudios = List.from(audios);
                sortedAudios.sort(
                  (a, b) =>
                      (b['bandwidth'] ?? 0).compareTo(a['bandwidth'] ?? 0),
                );
                audioUrl =
                    sortedAudios.first['baseUrl'] ??
                    sortedAudios.first['base_url'];
              }

              if (videoUrl != null) {
                final selectedId = selectedVideo['id'] as int? ?? qn;
                return {
                  'url': videoUrl,
                  'audioUrl': audioUrl,
                  'qualities': qualities,
                  'currentQuality': selectedId,
                  'isDash': isDash,
                  'codec': selectedCodec,
                  'dashData': _capDash(dash, selectedId, selectedCodec),
                  'volume': data['volume'],
                };
              }
            }
          } else if (data['durl'] != null) {
            final durls = data['durl'] as List;
            if (durls.isNotEmpty) {
              videoUrl = durls[0]['url'];
            }
            if (videoUrl != null) {
              return {
                'url': videoUrl,
                'audioUrl': null,
                'qualities': qualities,
                'currentQuality': data['quality'] ?? qn,
                'isDash': false,
                'codec': '',
                'dashData': null,
                'volume': data['volume'],
              };
            }
          }
        } else {
          // API 返回錯誤碼
          throw Exception(
            'API錯誤: ${json['code']} - ${json['message'] ?? '未知錯誤'}',
          );
        }
      } else {
        // HTTP 錯誤
        throw Exception('HTTP ${response.statusCode}');
      }
    } catch (e) {
      // 返回錯誤資訊而不是 null
      return {'error': e.toString()};
    }
    return null;
  }

  /// 編碼家族：hev1／hvc1 視為同一種。
  static String _codecFamily(String codecs) {
    if (codecs.startsWith('hev') || codecs.startsWith('hvc')) return 'hevc';
    if (codecs.startsWith('avc')) return 'avc';
    if (codecs.startsWith('av01')) return 'av1';
    if (codecs.startsWith('dvh') || codecs.startsWith('dva')) return 'dolby';
    return codecs;
  }

  /// 只留「所選編碼、畫質不超過所選」的影片軌，讓播放器不會自行升到更高畫質；
  /// 網路慢時仍可往下降。HDR／杜比（id ≥ 125）不和一般畫質混放。
  static Map<String, dynamic> _capDash(
    Map<String, dynamic> dash,
    int selectedId,
    String selectedCodec,
  ) {
    final family = _codecFamily(selectedCodec);
    final videos = (dash['video'] as List? ?? []).where((v) {
      final id = v['id'] as int? ?? 0;
      final fam = _codecFamily(v['codecs'] as String? ?? '');
      if (fam != family) return false;
      if (selectedId >= 125) return id == selectedId;
      return id <= selectedId && id < 125;
    }).toList();
    return Map<String, dynamic>.from(dash)..['video'] = videos;
  }

  /// 獲取彈幕資料 (XML 格式，支援 deflate/gzip/raw)
  static Future<List<Map<String, dynamic>>> getDanmaku(int cid) async {
    try {
      final url = 'https://comment.bilibili.com/$cid.xml';

      final response = await apiGet(
        Uri.parse(url),
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36',
          'Accept-Encoding': 'gzip, deflate',
        },
      );

      if (response.statusCode == 200) {
        String xmlString;
        final bytes = response.bodyBytes;

        if (bytes.isEmpty) return [];

        try {
          if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
            final decompressed = gzip.decode(bytes);
            xmlString = utf8.decode(decompressed);
          } else if (bytes.length >= 2 && bytes[0] == 0x78) {
            final decompressed = zlib.decode(bytes);
            xmlString = utf8.decode(decompressed);
          } else if (bytes.isNotEmpty && bytes[0] == 0x3c) {
            xmlString = utf8.decode(bytes);
          } else {
            final decompressed = ZLibDecoder(raw: true).convert(bytes);
            xmlString = utf8.decode(decompressed);
          }
        } catch (e) {
          xmlString = utf8.decode(bytes, allowMalformed: true);
        }

        final danmakuList = <Map<String, dynamic>>[];

        final regex = RegExp(r'<d p="([^"]+)">([^<]*)</d>');
        for (final match in regex.allMatches(xmlString)) {
          final pAttr = match.group(1)!;
          final content = match.group(2)!;

          final parts = pAttr.split(',');
          if (parts.length >= 4) {
            danmakuList.add({
              'time': double.tryParse(parts[0]) ?? 0.0,
              'type': int.tryParse(parts[1]) ?? 1,
              'fontSize': double.tryParse(parts[2]) ?? 25.0,
              'color': int.tryParse(parts[3]) ?? 0xFFFFFF,
              'content': content,
            });
          }
        }

        return danmakuList;
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }

  static const Duration _heartbeatTimeout = Duration(seconds: 5);

  /// 上報播放進度 (Heartbeat)
  static Future<bool> reportProgress({
    required String bvid,
    required int cid,
    required int progress,
  }) async {
    if (!AuthService.isLoggedIn) return false;

    try {
      final startTs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final queryParams = {
        'bvid': bvid,
        'cid': cid.toString(),
        'played_time': progress.toString(),
        'real_played_time': progress.toString(),
        'start_ts': startTs.toString(),
        'csrf': AuthService.biliJct ?? '',
      };

      final queryString = queryParams.entries
          .map(
            (e) =>
                '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
          )
          .join('&');

      final url =
          'https://api.bilibili.com/x/click-interface/web/heartbeat?$queryString';

      // 心跳不重要到值得久等：5 秒沒回就放棄 (TimeoutException 由下方 catch 吃掉)
      final response = await http
          .post(Uri.parse(url), headers: BaseApi.getHeaders(withCookie: true))
          .timeout(_heartbeatTimeout);

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          return true;
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return false;
  }

  /// 獲取影片線上觀看人數
  /// 返回 { 'total': 總人數字串, 'count': 本影片線上人數字串 }
  static Future<Map<String, String>?> getOnlineCount({
    required int aid,
    required int cid,
  }) async {
    try {
      final url =
          'https://api.bilibili.com/x/player/online/total?aid=$aid&cid=$cid';
      final response = await apiGet(
        Uri.parse(url),
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final data = json['data'];
          return {'total': data['total'] ?? '', 'count': data['count'] ?? ''};
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return null;
  }
}
