import 'dart:convert';
import 'package:http/http.dart' as http;
import '../auth_service.dart';
import 'base_api.dart';
import 'package:bili_tv_app/services/app_log.dart';

/// Bilibili 直播 API
class LiveApi {
  /// 獲取直播間資訊 (包含真實 RoomID)
  static Future<Map<String, dynamic>?> getRoomInfo(int roomId) async {
    try {
      final url =
          'https://api.live.bilibili.com/room/v1/Room/get_info?room_id=$roomId';
      final response = await http.get(
        Uri.parse(url),
        headers: BaseApi.getHeaders(),
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          return json['data'];
        }
      }
    } catch (e) {
      // ignore
    }
    return null;
  }

  /// 獲取直播播放地址 (New API)
  /// [roomId] 房間號
  /// [qn] 畫質 10000=原畫
  static Future<Map<String, dynamic>?> getPlayUrl(
    int roomId, {
    int qn = 10000,
  }) async {
    try {
      final url =
          'https://api.live.bilibili.com/xlive/web-room/v1/playUrl/playUrl?cid=$roomId&qn=$qn&platform=web&https_url_req=1&ptype=16';

      final response = await http.get(
        Uri.parse(url),
        headers: BaseApi.getHeaders(withCookie: true),
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0 && json['data'] != null) {
          return json['data'];
        }
      }
    } catch (e) {
      // ignore
    }
    return null;
  }

  /// 獲取彈幕伺服器配置
  static Future<Map<String, dynamic>?> getDanmakuConf(int roomId) async {
    // 1. Try XLIVE API (New)
    try {
      final url =
          'https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo?id=$roomId&type=0';
      final headers = BaseApi.getHeaders(withCookie: true);
      headers['Referer'] = 'https://live.bilibili.com/$roomId';

      final response = await http.get(Uri.parse(url), headers: headers);
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          AppLog.d('LiveApi: XLIVE Danmaku Conf Success');
          return json['data'];
        } else {
          AppLog.w(
            'LiveApi: XLIVE API Error: ${json['message']} (${json['code']}) - Trying Fallback...',
          );
        }
      }
    } catch (e) {
      AppLog.w('LiveApi: XLIVE Exception: $e');
    }

    // 2. Try Legacy API (V1) - Fallback for -352 or other errors
    try {
      final url =
          'https://api.live.bilibili.com/room/v1/Danmu/getConf?room_id=$roomId&platform=pc&player=web';
      final headers = BaseApi.getHeaders(withCookie: true);
      headers['Referer'] = 'https://live.bilibili.com/$roomId';

      final response = await http.get(Uri.parse(url), headers: headers);
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          AppLog.d('LiveApi: Legacy Danmaku Conf Success');
          final data = json['data'];
          // Normalize field names
          if (data['host_server_list'] != null) {
            data['host_list'] = data['host_server_list'];
          }
          return data;
        } else {
          AppLog.w(
            'LiveApi: Legacy API Error: ${json['message']} (${json['code']})',
          );
        }
      }
    } catch (e) {
      AppLog.w('LiveApi: Legacy Exception: $e');
    }

    return null;
  }

  /// 獲取推薦直播列表
  static Future<List<dynamic>> getRecommended({
    int page = 1,
    int pageSize = 30,
    int parentId = 0,
    int areaId = 0,
  }) async {
    try {
      if (parentId > 0) {
        // 使用 v3 介面獲取指定父分割槽的內容 (v1 介面忽略 parent_area_id)
        final url =
            'https://api.live.bilibili.com/room/v3/area/getRoomList?parent_area_id=$parentId&area_id=$areaId&sort_type=online&page=$page&page_size=$pageSize';

        final response = await http.get(
          Uri.parse(url),
          headers: BaseApi.getHeaders(),
        );
        if (response.statusCode == 200) {
          final json = jsonDecode(response.body);
          if (json['code'] == 0 && json['data'] != null) {
            return json['data']['list'] as List;
          }
        }
      } else {
        // 使用 v1 介面獲取推薦 (全部/預設)
        final url =
            'https://api.live.bilibili.com/room/v1/Area/getListByAreaID?areaId=$areaId&sort=online&pageSize=$pageSize&page=$page&parent_area_id=$parentId';

        final response = await http.get(
          Uri.parse(url),
          headers: BaseApi.getHeaders(),
        );
        if (response.statusCode == 200) {
          final json = jsonDecode(response.body);
          if (json['code'] == 0 && json['data'] != null) {
            return json['data'] as List;
          }
        }
      }
    } catch (e) {
      // ignore
    }
    return [];
  }

  /// 獲取我的關注正在直播
  /// 依序嘗試三個來源，第一個「成功且有資料」者為準；回傳統一欄位：
  /// roomid, title, cover, uname, face, online
  static Future<List<dynamic>> getFollowedLive({
    int page = 1,
    int pageSize = 20,
  }) async {
    Map<String, dynamic> norm(Map r) => {
      'roomid': BaseApi.toInt(r['roomid'] ?? r['room_id']),
      'title': (r['title'] ?? '').toString(),
      'cover': BaseApi.fixPicUrl(
        (r['room_cover'] ??
                r['cover_from_user'] ??
                r['cover'] ??
                r['keyframe'] ??
                r['pic'] ??
                '')
            .toString(),
      ),
      'uname': (r['uname'] ?? r['username'] ?? '').toString(),
      'face': BaseApi.fixPicUrl((r['face'] ?? '').toString()),
      'online': BaseApi.toInt(r['online'] ?? r['text_small']),
    };

    final sources = <String, String>{
      'feed_list':
          'https://api.live.bilibili.com/relation/v1/feed/feed_list?page=$page&pagesize=$pageSize',
      'xfetter':
          'https://api.live.bilibili.com/xlive/web-ucenter/v1/xfetter/GetWebList?page=$page&page_size=$pageSize',
      'following':
          'https://api.live.bilibili.com/xlive/web-ucenter/user/following?page=$page&page_size=$pageSize&ignoreRecord=1&hit_ab=true',
    };
    for (final e in sources.entries) {
      try {
        final response = await http.get(
          Uri.parse(e.value),
          headers: {
            ...BaseApi.getHeaders(withCookie: true),
            'Referer': 'https://live.bilibili.com/',
            'Origin': 'https://live.bilibili.com',
          },
        );
        final json = BaseApi.okJson('getFollowedLive/${e.key}', response);
        if (json == null) continue;
        final data = json['data'];
        List raw = const [];
        if (data is Map) {
          raw = (data['list'] ?? data['rooms'] ?? const []) as List;
        }
        final rooms = <Map<String, dynamic>>[];
        for (final r in raw) {
          if (r is! Map) continue;
          // following 來源包含未開播者，只留開播中
          if (e.key == 'following' && BaseApi.toInt(r['live_status']) != 1) {
            continue;
          }
          final n = norm(r);
          if ((n['roomid'] as int) > 0) rooms.add(n);
        }
        AppLog.w(
          'API getFollowedLive/${e.key}: raw=${raw.length} live=${rooms.length}',
        );
        if (rooms.isNotEmpty) return rooms;
      } catch (err) {
        AppLog.w('getFollowedLive/${e.key} error', err.runtimeType);
      }
    }
    return [];
  }

  /// 獲取直播分割槽列表 (父分割槽)
  /// 如: 網遊, 手遊, 單機, 娛樂
  static Future<List<dynamic>> getParentAreas() async {
    // 簡化版：手動定義幾個常用分割槽，或者呼叫 API
    // https://api.live.bilibili.com/room/v1/Area/getList?need_entrance=1&parent_area_id=0
    try {
      final url =
          'https://api.live.bilibili.com/room/v1/Area/getList?need_entrance=1&parent_area_id=0';
      final response = await http.get(
        Uri.parse(url),
        headers: BaseApi.getHeaders(),
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          return json['data'] as List;
        }
      }
    } catch (e) {
      // ignore
    }
    return [];
  }

  /// 獲取與使用者的關係 (關注狀態)
  /// [fid] 目標使用者 UID
  static Future<Map<String, dynamic>?> getRelation(int fid) async {
    try {
      final url = 'https://api.bilibili.com/x/relation?fid=$fid';
      final response = await http.get(
        Uri.parse(url),
        headers: BaseApi.getHeaders(withCookie: true),
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          return json['data'];
        }
      }
    } catch (e) {
      AppLog.w('LiveApi: Get Relation Error: $e');
    }
    return null;
  }

  /// 修改關注關係
  /// [fid] 目標使用者 UID
  /// [act] 1=關注, 2=取消關注
  static Future<bool> modifyRelation(int fid, int act) async {
    try {
      final url = 'https://api.bilibili.com/x/relation/modify';
      final body = {
        'fid': fid.toString(),
        'act': act.toString(),
        're_src': '11',
        'csrf': AuthService.biliJct ?? '',
      };

      final response = await http.post(
        Uri.parse(url),
        headers: BaseApi.getHeaders(withCookie: true),
        body: body,
      );

      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        if (json['code'] == 0) {
          return true;
        } else {
          AppLog.w('LiveApi: Modify Relation Failed: ${json['message']}');
        }
      }
    } catch (e) {
      AppLog.w('LiveApi: Modify Relation Error: $e');
    }
    return false;
  }
}
