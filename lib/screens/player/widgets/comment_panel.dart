import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../services/api/comment_api.dart';
import '../../../services/auth_service.dart';

/// 評論面板（畫面下方 2/3）。上下鍵捲動、確定鍵展開回覆、左右鍵切換熱門／最新。
/// 返回鍵由播放頁處理（關閉面板、影片恢復全螢幕）。
class CommentPanel extends StatefulWidget {
  final int aid;

  const CommentPanel({super.key, required this.aid});

  @override
  State<CommentPanel> createState() => _CommentPanelState();
}

/// 清單中的一列：主評論、回覆、或「更多回覆」
class _Row {
  final CommentItem? item;
  final bool isReply;
  final int? moreFor; // 「更多回覆」列：所屬主評論 rpid
  const _Row.comment(this.item) : isReply = false, moreFor = null;
  const _Row.reply(this.item) : isReply = true, moreFor = null;
  const _Row.more(this.moreFor) : item = null, isReply = true;
}

class _CommentPanelState extends State<CommentPanel> {
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _keys = {};

  int _mode = 3; // 3=熱門 2=最新
  final List<_Row> _rows = [];
  int _focused = 0;
  int _next = 0;
  bool _isEnd = false;
  bool _loading = false;
  String? _error;
  final Map<int, int> _replyPage = {}; // rpid → 已載入到第幾頁
  final Set<int> _expanded = {};
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _reload();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final seq = ++_loadSeq;
    setState(() {
      _rows.clear();
      _keys.clear();
      _expanded.clear();
      _replyPage.clear();
      _focused = 0;
      _next = 0;
      _isEnd = false;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    await _loadMore(seq);
  }

  Future<void> _loadMore([int? seq]) async {
    if (_loading || _isEnd) return;
    final mySeq = seq ?? _loadSeq;
    _loading = true;
    final page = await CommentApi.getComments(widget.aid, mode: _mode, next: _next);
    _loading = false;
    if (!mounted || mySeq != _loadSeq) return;
    setState(() {
      if (page.error != null && _rows.isEmpty) _error = page.error;
      for (final c in page.items) {
        _rows.add(_Row.comment(c));
      }
      _next = page.next;
      _isEnd = page.isEnd || page.error != null;
    });
  }

  Future<void> _toggleReplies(int index) async {
    final row = _rows[index];
    final c = row.item;
    if (c == null || row.isReply) return;
    if (_expanded.contains(c.rpid)) {
      // 收合：移除這則底下的所有回覆列
      setState(() {
        _expanded.remove(c.rpid);
        var i = index + 1;
        while (i < _rows.length && _rows[i].isReply) {
          _rows.removeAt(i);
        }
      });
      return;
    }
    setState(() => _expanded.add(c.rpid));
    if (c.replyCount > 0) await _loadReplies(c.rpid, index + 1);
  }

  Future<void> _loadReplies(int rpid, int insertAt) async {
    final pageNo = (_replyPage[rpid] ?? 0) + 1;
    final page = await CommentApi.getReplies(widget.aid, rpid, pageNo);
    if (!mounted || !_expanded.contains(rpid)) return;
    setState(() {
      _replyPage[rpid] = pageNo;
      // 先拿掉原本的「更多回覆」列
      if (insertAt < _rows.length && _rows[insertAt].moreFor == rpid) {
        _rows.removeAt(insertAt);
      }
      final newRows = [for (final r in page.items) _Row.reply(r)];
      if (!page.isEnd) newRows.add(_Row.more(rpid));
      _rows.insertAll(insertAt, newRows);
    });
  }

  void _moveFocus(int delta) {
    if (_rows.isEmpty) return;
    final n = (_focused + delta).clamp(0, _rows.length - 1);
    if (n == _focused) return;
    setState(() => _focused = n);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[_focused]?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx, alignment: 0.3, duration: Duration.zero);
      } else if (_scroll.hasClients) {
        _scroll.jumpTo((_focused * 90.0).clamp(0, _scroll.position.maxScrollExtent));
      }
    });
    // 捲到接近底部就自動載入下一頁
    if (_focused >= _rows.length - 4) _loadMore();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.arrowDown) {
      _moveFocus(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp) {
      _moveFocus(-1);
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight)) {
      _mode = _mode == 3 ? 2 : 3;
      _reload();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        (k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter)) {
      if (_rows.isEmpty) return KeyEventResult.handled;
      final row = _rows[_focused];
      if (row.moreFor != null) {
        _loadReplies(row.moreFor!, _focused);
      } else {
        _toggleReplies(_focused);
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _ago(int ctime) {
    if (ctime <= 0) return '';
    final d = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(ctime * 1000),
    );
    if (d.inMinutes < 60) return '${d.inMinutes}分鐘前';
    if (d.inHours < 24) return '${d.inHours}小時前';
    if (d.inDays < 30) return '${d.inDays}天前';
    final t = DateTime.fromMillisecondsSinceEpoch(ctime * 1000);
    return '${t.year}-${t.month}-${t.day}';
  }

  Widget _tab(String label, bool selected) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    decoration: BoxDecoration(
      color: selected ? const Color(0xFFfb7299) : Colors.white10,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 16)),
  );

  Widget _buildRow(int i) {
    final row = _rows[i];
    final focused = i == _focused;
    final key = _keys.putIfAbsent(i, () => GlobalKey());
    final deco = BoxDecoration(
      color: focused ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      border: focused ? Border.all(color: const Color(0xFFfb7299), width: 2) : null,
    );
    if (row.moreFor != null) {
      return Container(
        key: key,
        margin: const EdgeInsets.only(left: 48, bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: deco,
        child: const Text('更多回覆…', style: TextStyle(color: Color(0xFFfb7299), fontSize: 16)),
      );
    }
    final c = row.item!;
    final expanded = _expanded.contains(c.rpid);
    return Container(
      key: key,
      margin: EdgeInsets.only(left: row.isReply ? 48 : 0, bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: deco,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  c.uname,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Color(0xFFfb7299), fontSize: 15),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${_ago(c.ctime)}  👍${c.like}',
                style: const TextStyle(color: Colors.white38, fontSize: 13),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            c.message,
            maxLines: focused || expanded ? 12 : 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 18, height: 1.35),
          ),
          if (!row.isReply && c.replyCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                expanded ? '收合回覆' : '${c.replyCount} 則回覆（按確定展開）',
                style: const TextStyle(color: Colors.white54, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _onKey,
      child: Container(
        color: const Color(0xF0141414),
        padding: const EdgeInsets.fromLTRB(40, 12, 40, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text('評論', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(width: 16),
                _tab('熱門', _mode == 3),
                const SizedBox(width: 8),
                _tab('最新', _mode == 2),
                const SizedBox(width: 16),
                const Text('←→ 切換　返回鍵關閉', style: TextStyle(color: Colors.white38, fontSize: 13)),
                const Spacer(),
                if (!AuthService.isLoggedIn)
                  const Text('登入後可看更多', style: TextStyle(color: Colors.white54, fontSize: 14)),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _rows.isEmpty
                  ? Center(
                      child: Text(
                        _error ?? (_loading || !_isEnd ? '載入中…' : '還沒有評論'),
                        style: const TextStyle(color: Colors.white54, fontSize: 18),
                      ),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      itemCount: _rows.length + 1,
                      itemBuilder: (ctx, i) {
                        if (i == _rows.length) {
                          return Padding(
                            padding: const EdgeInsets.all(12),
                            child: Center(
                              child: Text(
                                _isEnd
                                    ? (AuthService.isLoggedIn ? '沒有更多了' : '登入後可看更多評論')
                                    : '載入中…',
                                style: const TextStyle(color: Colors.white38, fontSize: 14),
                              ),
                            ),
                          );
                        }
                        return _buildRow(i);
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
