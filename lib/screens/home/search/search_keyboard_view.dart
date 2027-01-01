import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:fluttertoast/fluttertoast.dart';
import '../../../services/bilibili_api.dart';
import '../../../services/search_history_service.dart';
import '../../../widgets/tv_keyboard_button.dart';

class SearchKeyboardView extends StatefulWidget {
  final FocusNode? sidebarFocusNode;
  final VoidCallback? onBackToHome;
  final ValueChanged<String> onSearch;

  const SearchKeyboardView({
    super.key,
    this.sidebarFocusNode,
    this.onBackToHome,
    required this.onSearch,
  });

  @override
  State<SearchKeyboardView> createState() => _SearchKeyboardViewState();
}

class _SearchKeyboardViewState extends State<SearchKeyboardView> {
  String _searchText = '';
  List<String> _suggestions = [];
  Timer? _suggestDebounce;
  int _suggestSeq = 0;
  static const _speech = MethodChannel('io.github.laruhung.bilytv/speech');

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    super.dispose();
  }

  /// 語音輸入：辨識結果只填進搜尋框，按「搜尋」才送出
  Future<void> _voiceInput() async {
    try {
      final text = await _speech.invokeMethod<String>('listen');
      if (!mounted || text == null || text.trim().isEmpty) return;
      setState(() => _searchText = text.trim());
      _fetchSuggestions();
    } on PlatformException catch (e) {
      if (e.code == 'UNSUPPORTED') {
        Fluttertoast.showToast(msg: '這台電視不支援語音');
      } else {
        Fluttertoast.showToast(msg: '語音辨識失敗');
      }
    }
  }

  /// 系統鍵盤：開一個臨時輸入框，關閉後把文字帶回搜尋框
  Future<void> _systemKeyboardInput() async {
    final controller = TextEditingController(text: _searchText);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF252525),
        title: const Text('輸入搜尋內容', style: TextStyle(color: Colors.white)),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(color: Colors.white, fontSize: 22),
            textInputAction: TextInputAction.done,
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
        ),
      ),
    );
    controller.dispose();
    if (!mounted || result == null) return;
    setState(() => _searchText = result.trim());
    _fetchSuggestions();
  }

  final List<String> _gridKeys = [
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '8',
    '9',
    '0',
  ];

  @override
  void initState() {
    super.initState();
    SearchHistoryService.init(); // Initialize history
  }

  void _handleKeyboardTap(String key) {
    if (key == '後退') {
      if (_searchText.isNotEmpty) {
        setState(() {
          _searchText = _searchText.substring(0, _searchText.length - 1);
        });
        _fetchSuggestions();
      }
    } else if (key == '清空') {
      setState(() {
        _searchText = '';
        _suggestions = [];
      });
    } else if (key == '搜尋') {
      // 空白不送出
      if (_searchText.trim().isEmpty) return;
      SearchHistoryService.add(_searchText.trim());
      widget.onSearch(_searchText);
    } else {
      setState(() {
        _searchText += key;
      });
      _fetchSuggestions();
    }
  }

  /// 取搜尋建議：250ms 防抖，並丟掉過期的回應（快速連按時舊結果不蓋新結果）
  void _fetchSuggestions() {
    _suggestDebounce?.cancel();
    final seq = ++_suggestSeq;
    if (_searchText.isEmpty) {
      setState(() => _suggestions = []);
      return;
    }
    _suggestDebounce = Timer(const Duration(milliseconds: 250), () async {
      final suggestions = await BilibiliApi.getSearchSuggestions(_searchText);
      if (!mounted || seq != _suggestSeq) return;
      setState(() => _suggestions = suggestions);
    });
  }

  void _selectSuggestion(String suggestion) {
    setState(() {
      _searchText = suggestion;
    });
    SearchHistoryService.add(suggestion);
    widget.onSearch(suggestion);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 左側鍵盤區
        SizedBox(
          width: 380,
          child: Container(
            color: const Color(0xFF252525),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  // 搜尋輸入框
                  Container(
                    height: 50,
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    decoration: BoxDecoration(
                      color: Colors.white10,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white12),
                    ),
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _searchText.isEmpty ? '輸入關鍵詞搜尋...' : _searchText,
                      style: TextStyle(
                        fontSize: 22,
                        color: _searchText.isEmpty
                            ? Colors.white24
                            : Colors.white,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 15),
                  // 語音／系統鍵盤／清空／後退
                  SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        Expanded(
                          child: FocusTraversalOrder(
                            order: const NumericFocusOrder(0.8),
                            child: TvKeyboardButton(
                              label: '語音',
                              onTap: _voiceInput,
                              onMoveLeft: () =>
                                  widget.sidebarFocusNode?.requestFocus(),
                              onBack: widget.onBackToHome,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FocusTraversalOrder(
                            order: const NumericFocusOrder(0.9),
                            child: TvKeyboardButton(
                              label: '鍵盤',
                              onTap: _systemKeyboardInput,
                              onBack: widget.onBackToHome,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FocusTraversalOrder(
                            order: const NumericFocusOrder(1.0),
                            child: TvKeyboardButton(
                              label: '清空',
                              onTap: () => _handleKeyboardTap('清空'),
                              onBack: widget.onBackToHome,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FocusTraversalOrder(
                            order: const NumericFocusOrder(1.1),
                            child: TvKeyboardButton(
                              label: '後退',
                              onTap: () => _handleKeyboardTap('後退'),
                              onBack: widget.onBackToHome,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  // 字母數字鍵盤
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 6,
                          childAspectRatio: 1.1,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                    itemCount: _gridKeys.length,
                    itemBuilder: (context, index) => FocusTraversalOrder(
                      order: NumericFocusOrder(2.0 + (index * 0.001)),
                      child: TvKeyboardButton(
                        label: _gridKeys[index],
                        onTap: () => _handleKeyboardTap(_gridKeys[index]),
                        onMoveLeft: (index % 6 == 0)
                            ? () => widget.sidebarFocusNode?.requestFocus()
                            : null,
                        onBack: widget.onBackToHome,
                      ),
                    ),
                  ),
                  const SizedBox(height: 15),
                  // 搜尋按鈕
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(3.0),
                    child: SizedBox(
                      height: 48,
                      width: double.infinity,
                      child: TvActionButton(
                        label: '搜尋',
                        color: const Color(0xFFfb7299),
                        onTap: () => _handleKeyboardTap('搜尋'),
                        onMoveLeft: () =>
                            widget.sidebarFocusNode?.requestFocus(),
                        onBack: widget.onBackToHome,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // 右側建議區
        Expanded(child: _buildSuggestions()),
      ],
    );
  }

  /// 構建搜尋建議列表
  Widget _buildSuggestions() {
    // 如果沒有建議，顯示搜尋歷史
    if (_suggestions.isEmpty) {
      final history = SearchHistoryService.getAll();
      if (history.isEmpty) {
        return Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SvgPicture.asset(
                'assets/icons/search.svg',
                width: 80,
                height: 80,
                colorFilter: ColorFilter.mode(
                  Colors.white.withValues(alpha: 0.2),
                  BlendMode.srcIn,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                '輸入關鍵詞開始搜尋',
                style: TextStyle(color: Colors.white38, fontSize: 16),
              ),
            ],
          ),
        );
      }

      // 顯示搜尋歷史
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 30),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '搜尋歷史',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 15),
            Expanded(
              child: ListView.builder(
                itemCount: history.length + 1, // +1 為清除按鈕
                itemBuilder: (context, index) {
                  if (index == history.length) {
                    // 清除搜尋記錄按鈕
                    return Padding(
                      padding: const EdgeInsets.only(top: 15),
                      child: _SuggestionItem(
                        text: '清除搜尋記錄',
                        icon: Icons.delete_outline,
                        onTap: () async {
                          await SearchHistoryService.clear();
                          setState(() {});
                        },
                        onBack: widget.onBackToHome,
                      ),
                    );
                  }
                  final item = history[index];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _SuggestionItem(
                      text: item,
                      icon: Icons.history,
                      onTap: () => _selectSuggestion(item),
                      onBack: widget.onBackToHome,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 30),
      child: ListView.builder(
        itemCount: _suggestions.length,
        itemBuilder: (context, index) {
          final suggestion = _suggestions[index];
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SuggestionItem(
              text: suggestion,
              onTap: () => _selectSuggestion(suggestion),
              onBack: widget.onBackToHome,
            ),
          );
        },
      ),
    );
  }
}

/// 搜尋建議項
class _SuggestionItem extends StatefulWidget {
  final String text;
  final VoidCallback onTap;
  final VoidCallback? onBack;
  final IconData? icon;

  const _SuggestionItem({
    required this.text,
    required this.onTap,
    this.onBack,
    this.icon,
  });

  @override
  State<_SuggestionItem> createState() => _SuggestionItemState();
}

class _SuggestionItemState extends State<_SuggestionItem> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: Focus(
        onFocusChange: (focused) => setState(() => _isFocused = focused),
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            // 返回鍵
            if ((event.logicalKey == LogicalKeyboardKey.escape ||
                    event.logicalKey == LogicalKeyboardKey.goBack ||
                    event.logicalKey == LogicalKeyboardKey.browserBack) &&
                widget.onBack != null) {
              widget.onBack!();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.select) {
              widget.onTap();
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: _isFocused ? Colors.white : Colors.white12,
            borderRadius: BorderRadius.circular(8),
            border: _isFocused
                ? Border.all(color: Colors.white, width: 2)
                : null,
          ),
          child: Row(
            children: [
              if (widget.icon != null) ...[
                Icon(
                  widget.icon,
                  size: 18,
                  color: _isFocused ? Colors.black54 : Colors.white54,
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  widget.text,
                  style: TextStyle(
                    color: _isFocused ? Colors.black : Colors.white70,
                    fontSize: 16,
                    fontWeight: _isFocused
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
