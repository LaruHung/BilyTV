import 'dart:convert';
import 'http_timeout.dart';
import '../../utils/t2s.dart';
import 'base_api.dart';
import '../app_log.dart';
import 'sign_utils.dart';
import '../auth_service.dart';
import '../../models/video.dart';

/// 影片列表和搜尋相關 API
class VideoApi {
  /// 獲取熱門影片 (無需登入)
  static Future<List<Video>> getPopularVideos({int page = 1}) async {
    try {
      final uri = Uri.parse(
        '${BaseApi.apiBase}/x/web-interface/popular',
      ).replace(queryParameters: {'pn': page.toString(), 'ps': '20'});

      final response = await apiGet(uri, headers: BaseApi.getHeaders());

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final list = json['data']['list'] as List? ?? [];
          return list.map((item) => Video.fromRecommend(item)).toList();
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }

  /// 獲取推薦影片 (需要 WBI 簽名)
  static Future<List<Video>> getRecommendVideos({int idx = 0}) async {
    try {
      await BaseApi.ensureWbiKeys();

      Map<String, String> params = {
        'fresh_idx': idx.toString(),
        'fresh_type': '4',
        'ps': '20',
      };

      if (BaseApi.imgKey != null && BaseApi.subKey != null) {
        params = SignUtils.signWithWbi(
          params,
          BaseApi.imgKey!,
          BaseApi.subKey!,
        );
      }

      final uri = Uri.parse(
        '${BaseApi.apiBase}/x/web-interface/wbi/index/top/feed/rcmd',
      ).replace(queryParameters: params);

      final response = await apiGet(
        uri,
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final items = json['data']['item'] as List? ?? [];
          return items
              .where((item) => item['bvid'] != null)
              .map((item) => Video.fromRecommend(item))
              .toList();
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }

  /// 獲取分割槽影片 (按 tid)
  static Future<List<Video>> getRegionVideos({
    required int tid,
    int page = 1,
  }) async {
    try {
      // dynamic/region 已停用（-404）；改用 newlist（同樣回傳 data.archives）
      final uri = Uri.parse('${BaseApi.apiBase}/x/web-interface/newlist')
          .replace(
            queryParameters: {
              'rid': tid.toString(),
              'pn': page.toString(),
              'ps': '20',
            },
          );

      final response = await apiGet(uri, headers: BaseApi.getHeaders());
      final json = BaseApi.okJson('getRegionVideos', response);
      if (json != null && json['data'] is Map) {
        final archives = json['data']['archives'] as List? ?? [];
        final out = <Video>[];
        for (final item in archives) {
          try {
            if (item is Map<String, dynamic>) {
              out.add(Video.fromRecommend(item));
            }
          } catch (_) {}
        }
        if (archives.isNotEmpty && out.isEmpty) {
          AppLog.w(
            'API getRegionVideos: ${archives.length} items but 0 parsed',
          );
        }
        return out;
      }
    } catch (e) {
      AppLog.w('getRegionVideos error', e.runtimeType);
    }
    return [];
  }

  /// 獲取我建立的收藏夾（需要登入）
  /// 返回 [{'id': int, 'title': String, 'count': int}]
  /// 失敗回傳 null（可重試），成功但沒有收藏夾回傳空清單。
  static Future<List<Map<String, dynamic>>?> getFavFolders() async {
    final mid = AuthService.mid;
    if (!AuthService.isLoggedIn || mid == null) return [];
    try {
      final response = await apiGet(
        Uri.parse(
          '${BaseApi.apiBase}/x/v3/fav/folder/created/list-all?up_mid=$mid&type=2',
        ),
        headers: BaseApi.getHeaders(withCookie: true),
      );
      final json = BaseApi.okJson('getFavFolders', response);
      if (json == null) return null;
      final list = json['data']?['list'] as List? ?? [];
      return list
          .whereType<Map>()
          .map(
            (f) => {
              'id': BaseApi.toInt(f['id']),
              'title': (f['title'] ?? '').toString(),
              'count': BaseApi.toInt(f['media_count']),
            },
          )
          .where((f) => (f['id'] as int) > 0)
          .toList();
    } catch (e) {
      AppLog.w('getFavFolders error', e.runtimeType);
      return null;
    }
  }

  /// 獲取收藏夾內影片（需要登入），每頁 20 筆
  /// 返回 {'list': List<Video>, 'hasMore': bool}
  static Future<Map<String, dynamic>> getFavVideos({
    required int mediaId,
    int pn = 1,
  }) async {
    if (!AuthService.isLoggedIn) return {'list': <Video>[], 'hasMore': false};
    try {
      final response = await apiGet(
        Uri.parse(
          '${BaseApi.apiBase}/x/v3/fav/resource/list?media_id=$mediaId&pn=$pn&ps=20&platform=web',
        ),
        headers: BaseApi.getHeaders(withCookie: true),
      );
      final json = BaseApi.okJson('getFavVideos', response);
      if (json == null) {
        return {'list': <Video>[], 'hasMore': true, 'error': true};
      }
      final data = json['data'] as Map<String, dynamic>? ?? {};
      final medias = data['medias'] as List? ?? [];
      final videos = <Video>[];
      for (final m in medias) {
        if (m is! Map) continue;
        // type 2 = 影片；attr != 0 通常為已失效
        if (BaseApi.toInt(m['type']) != 2) continue;
        final bvid = (m['bvid'] ?? m['bv_id'] ?? '').toString();
        final title = (m['title'] ?? '').toString();
        if (bvid.isEmpty || title == '已失效视频' || title == '已失效影片') continue;
        final upper = m['upper'] as Map? ?? {};
        final cnt = m['cnt_info'] as Map? ?? {};
        videos.add(
          Video(
            bvid: bvid,
            title: title,
            pic: BaseApi.fixPicUrl((m['cover'] ?? '').toString()),
            ownerName: (upper['name'] ?? '').toString(),
            ownerFace: BaseApi.fixPicUrl((upper['face'] ?? '').toString()),
            ownerMid: BaseApi.toInt(upper['mid']),
            view: BaseApi.toInt(cnt['play']),
            danmaku: BaseApi.toInt(cnt['danmaku']),
            duration: BaseApi.toInt(m['duration']),
            pubdate: BaseApi.toInt(m['pubtime']),
          ),
        );
      }
      return {'list': videos, 'hasMore': data['has_more'] == true};
    } catch (e) {
      AppLog.w('getFavVideos error', e.runtimeType);
      return {'list': <Video>[], 'hasMore': true, 'error': true};
    }
  }

  /// 獲取觀看歷史 (需要登入)
  /// 返回 { 'list': List<Video>, 'viewAt': int, 'max': int, 'hasMore': bool }
  static Future<Map<String, dynamic>> getHistory({
    int ps = 30,
    int viewAt = 0,
    int max = 0,
  }) async {
    if (!AuthService.isLoggedIn) {
      return {'list': <Video>[], 'hasMore': false};
    }

    try {
      final params = {'ps': ps.toString()};
      if (viewAt > 0) params['view_at'] = viewAt.toString();
      if (max > 0) params['max'] = max.toString();

      final uri = Uri.parse(
        '${BaseApi.apiBase}/x/web-interface/history/cursor',
      ).replace(queryParameters: params);

      final response = await apiGet(
        uri,
        headers: BaseApi.getHeaders(withCookie: true),
      );
      if (BaseApi.okJson('getHistory', response) == null) {
        // 失敗已記錄（只記 HTTP 狀態與錯誤碼）
      }

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final listData = json['data']['list'] as List? ?? [];
          final list = listData.map((item) => Video.fromHistory(item)).toList();

          final cursor = json['data']['cursor'];
          int nextViewAt = 0;
          int nextMax = 0;
          bool hasMore = false;

          if (cursor != null) {
            nextViewAt = cursor['view_at'] ?? 0;
            nextMax = cursor['max'] ?? 0;
            hasMore = list.isNotEmpty;
          }

          return {
            'list': list,
            'viewAt': nextViewAt,
            'max': nextMax,
            'hasMore': hasMore,
          };
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return {'list': <Video>[], 'hasMore': false};
  }

  /// 獲取搜尋建議
  static Future<List<String>> getSearchSuggestions(String keyword) async {
    if (keyword.isEmpty) return [];

    try {
      final uri = Uri.parse('https://s.search.bilibili.com/main/suggest')
          .replace(
            queryParameters: {
              'term': toSimplified(keyword),
              'main_ver': 'v1',
              'highlight': '',
            },
          );

      final response = await apiGet(uri, headers: BaseApi.getHeaders());

      if (response.statusCode == 200) {
        final json = jsonDecode(utf8.decode(response.bodyBytes));
        if (json['code'] == 0 && json['result'] != null) {
          final tags = json['result']['tag'] as List? ?? [];
          return tags
              .map((tag) => tag['value'] as String? ?? '')
              .where((v) => v.isNotEmpty)
              .toList();
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }

  /// 搜尋影片 (需要 WBI 簽名)
  static Future<List<Video>> searchVideos(
    String keyword, {
    int page = 1,
    String order = 'totalrank',
  }) async {
    if (keyword.isEmpty) return [];

    try {
      await BaseApi.ensureWbiKeys();

      Map<String, String> params = {
        // 搜尋框與紀錄保留繁體，送出時才轉簡體
        'keyword': toSimplified(keyword),
        'search_type': 'video',
        'page': page.toString(),
        'pagesize': '20',
        'order': order,
      };

      if (BaseApi.imgKey != null && BaseApi.subKey != null) {
        params = SignUtils.signWithWbi(
          params,
          BaseApi.imgKey!,
          BaseApi.subKey!,
        );
      }

      final uri = Uri.parse(
        '${BaseApi.apiBase}/x/web-interface/wbi/search/type',
      ).replace(queryParameters: params);

      final response = await apiGet(
        uri,
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final result = json['data']['result'] as List? ?? [];
          return result.map((item) => Video.fromSearch(item)).toList();
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }

  /// 獲取動態影片列表
  static Future<DynamicFeed> getDynamicFeed({String offset = ''}) async {
    try {
      await BaseApi.ensureWbiKeys();

      final response = await apiGet(
        Uri.parse(
          '${BaseApi.apiBase}/x/polymer/web-dynamic/v1/feed/all?type=video&offset=$offset',
        ),
        headers: BaseApi.getHeaders(withCookie: true),
      );
      if (BaseApi.okJson('getDynamicFeed', response) == null) {
        // 失敗已記錄（只記 HTTP 狀態與錯誤碼）
      }

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final data = json['data'];
          final items = data['items'] as List? ?? [];
          final newOffset = data['offset'] as String? ?? '';
          final hasMore = data['has_more'] as bool? ?? false;

          final videos = <Video>[];

          var parseErrors = 0;
          String? firstError;
          for (final item in items) {
            try {
              if (item['visible'] == false) continue; // 缺欄位時不要整批濾掉

              Map<String, dynamic> m(Object? v) =>
                  v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
              String str(Object? v) => v == null ? '' : v.toString();

              final modules = m(item['modules']);
              final major = m(m(modules['module_dynamic'])['major']);
              if (str(major['type']) != 'MAJOR_TYPE_ARCHIVE' ||
                  major['archive'] is! Map) {
                continue;
              }
              final archive = m(major['archive']);
              final author = m(modules['module_author']);
              final stat = m(archive['stat']);
              final bvid = str(archive['bvid']);
              if (bvid.isEmpty) continue;

              videos.add(
                Video(
                  bvid: bvid,
                  title: str(archive['title']),
                  pic: BaseApi.fixPicUrl(str(archive['cover'])),
                  ownerName: str(author['name']),
                  ownerFace: BaseApi.fixPicUrl(str(author['face'])),
                  ownerMid: BaseApi.toInt(author['mid']),
                  view: BaseApi.toInt(stat['play'] ?? stat['view']),
                  danmaku: BaseApi.toInt(stat['danmaku']),
                  duration: BaseApi.parseDuration(
                    str(archive['duration_text']),
                  ),
                  pubdate: BaseApi.toInt(author['pub_ts']),
                  badge: str(m(archive['badge'])['text']),
                ),
              );
            } catch (e) {
              parseErrors++;
              firstError ??= e.toString().split('\n').first; // 只含型別資訊
              continue;
            }
          }

          if (items.isNotEmpty && videos.isEmpty) {
            AppLog.w(
              'API getDynamicFeed: ${items.length} items but 0 videos (parseErrors=$parseErrors first=$firstError)',
            );
          } else {
            AppLog.d(
              'API getDynamicFeed: items=${items.length} videos=${videos.length}',
            );
          }
          return DynamicFeed(
            videos: videos,
            offset: newOffset,
            hasMore: hasMore,
          );
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return DynamicFeed(videos: [], offset: '', hasMore: false);
  }

  /// 獲取相關影片
  static Future<List<Video>> getRelatedVideos(String bvid) async {
    try {
      final uri = Uri.parse(
        '${BaseApi.apiBase}/x/web-interface/archive/related',
      ).replace(queryParameters: {'bvid': bvid});
      final response = await apiGet(
        uri,
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final list = json['data'] as List? ?? [];
          return list.map((item) => Video.fromRecommend(item)).toList();
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }

  /// 獲取 UP主 投稿影片列表 (需要 WBI 簽名)
  static Future<List<Video>> getSpaceVideos({
    required int mid,
    int page = 1,
    String order = 'pubdate',
  }) async {
    try {
      await BaseApi.ensureWbiKeys();

      Map<String, String> params = {
        'mid': mid.toString(),
        'pn': page.toString(),
        'ps': '30',
        'order': order,
      };

      if (BaseApi.imgKey != null && BaseApi.subKey != null) {
        params = SignUtils.signWithWbi(
          params,
          BaseApi.imgKey!,
          BaseApi.subKey!,
        );
      }

      final uri = Uri.parse(
        '${BaseApi.apiBase}/x/space/wbi/arc/search',
      ).replace(queryParameters: params);
      final response = await apiGet(
        uri,
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          final list = json['data']['list']?['vlist'] as List? ?? [];
          return list.map((item) => Video.fromSpaceVideo(item)).toList();
        }
      }
    } catch (e) {
      // 忽略錯誤
    }
    return [];
  }
}

/// 動態 Feed 資料結構
class DynamicFeed {
  final List<Video> videos;
  final String offset;
  final bool hasMore;

  DynamicFeed({
    required this.videos,
    required this.offset,
    required this.hasMore,
  });
}
