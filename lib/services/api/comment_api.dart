import 'dart:convert';
import 'http_timeout.dart';
import 'base_api.dart';
import '../app_log.dart';

/// 一則評論（只讀）
class CommentItem {
  final int rpid;
  final String uname;
  final String message;
  final int like;
  final int replyCount;
  final int ctime;

  const CommentItem({
    required this.rpid,
    required this.uname,
    required this.message,
    required this.like,
    required this.replyCount,
    required this.ctime,
  });

  factory CommentItem.fromJson(Map<String, dynamic> j) => CommentItem(
    rpid: (j['rpid'] as num?)?.toInt() ?? 0,
    uname: (j['member']?['uname'] ?? '').toString(),
    // 表情在原文裡就是 [doge] 這類文字，直接顯示
    message: (j['content']?['message'] ?? '').toString(),
    like: (j['like'] as num?)?.toInt() ?? 0,
    replyCount: (j['rcount'] as num?)?.toInt() ?? 0,
    ctime: (j['ctime'] as num?)?.toInt() ?? 0,
  );
}

class CommentPage {
  final List<CommentItem> items;
  final bool isEnd;
  final int next;
  final String? error;
  const CommentPage(this.items, {this.isEnd = true, this.next = 0, this.error});
}

/// 影片評論 API（只讀，不發表）
class CommentApi {
  /// 主評論。[mode] 3=熱門、2=最新；[next] 由上一頁的回傳值帶入（第一頁 0）。
  static Future<CommentPage> getComments(
    int aid, {
    int mode = 3,
    int next = 0,
  }) async {
    try {
      final uri = Uri.parse(
        'https://api.bilibili.com/x/v2/reply/main?oid=$aid&type=1&mode=$mode&next=$next&ps=20',
      );
      final res = await apiGet(uri, headers: BaseApi.getHeaders(withCookie: true));
      if (res.statusCode != 200) {
        return CommentPage(const [], error: '載入失敗（HTTP ${res.statusCode}）');
      }
      final json = jsonDecode(utf8.decode(res.bodyBytes));
      final code = json['code'];
      if (code != 0) {
        AppLog.w('getComments code=$code');
        final msg = code == 12002 || code == 12061 ? '評論區已關閉' : '無法載入評論';
        return CommentPage(const [], error: msg);
      }
      final data = json['data'] ?? {};
      final list = <CommentItem>[];
      // 第一頁把置頂評論放最前面
      if (next == 0 && data['top_replies'] is List) {
        for (final r in data['top_replies']) {
          if (r is Map<String, dynamic>) list.add(CommentItem.fromJson(r));
        }
      }
      for (final r in (data['replies'] as List? ?? [])) {
        if (r is Map<String, dynamic>) list.add(CommentItem.fromJson(r));
      }
      final cursor = data['cursor'] ?? {};
      return CommentPage(
        list,
        isEnd: cursor['is_end'] == true || list.isEmpty,
        next: (cursor['next'] as num?)?.toInt() ?? 0,
      );
    } catch (e) {
      AppLog.w('getComments failed: ${e.runtimeType}');
      return const CommentPage([], error: '無法載入評論');
    }
  }

  /// 某則評論底下的回覆，每頁 10 筆，[page] 從 1 開始。
  static Future<CommentPage> getReplies(int aid, int root, int page) async {
    try {
      final uri = Uri.parse(
        'https://api.bilibili.com/x/v2/reply/reply?oid=$aid&type=1&root=$root&ps=10&pn=$page',
      );
      final res = await apiGet(uri, headers: BaseApi.getHeaders(withCookie: true));
      if (res.statusCode != 200) return const CommentPage([], error: '載入失敗');
      final json = jsonDecode(utf8.decode(res.bodyBytes));
      if (json['code'] != 0) return const CommentPage([], error: '無法載入回覆');
      final data = json['data'] ?? {};
      final list = <CommentItem>[
        for (final r in (data['replies'] as List? ?? []))
          if (r is Map<String, dynamic>) CommentItem.fromJson(r),
      ];
      final total = (data['page']?['count'] as num?)?.toInt() ?? 0;
      return CommentPage(list, isEnd: list.isEmpty || page * 10 >= total);
    } catch (e) {
      return const CommentPage([], error: '無法載入回覆');
    }
  }
}
