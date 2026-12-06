import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../models/video.dart';
import '../../services/api/video_api.dart';
import '../../services/auth_service.dart';
import '../../widgets/tv_video_card.dart';
import '../../widgets/time_display.dart';
import '../player/player_screen.dart';

/// 我的收藏 Tab：上方一排收藏夾，下方為該收藏夾的影片（每頁 20，捲到底自動載入）。
class FavoritesTab extends StatefulWidget {
  final FocusNode? sidebarFocusNode;
  final bool isVisible;

  const FavoritesTab({
    super.key,
    this.sidebarFocusNode,
    this.isVisible = false,
  });

  @override
  State<FavoritesTab> createState() => FavoritesTabState();
}

class FavoritesTabState extends State<FavoritesTab> {
  List<Map<String, dynamic>> _folders = [];
  int _folderIndex = 0;
  List<Video> _videos = [];
  int _page = 1;
  bool _hasMore = false;
  bool _loadingFolders = false;
  bool _loadingVideos = false;
  bool _hasLoaded = false;
  int _loadToken = 0;

  final ScrollController _scrollController = ScrollController();
  final Map<int, FocusNode> _folderNodes = {};
  final Map<int, FocusNode> _videoNodes = {};

  static const int _cols = 4;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    if (widget.isVisible) refresh();
  }

  @override
  void didUpdateWidget(FavoritesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isVisible && !oldWidget.isVisible && !_hasLoaded) refresh();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    for (final n in _folderNodes.values) {
      n.dispose();
    }
    for (final n in _videoNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  FocusNode _folderNode(int i) =>
      _folderNodes.putIfAbsent(i, () => FocusNode());
  FocusNode _videoNode(int i) => _videoNodes.putIfAbsent(i, () => FocusNode());

  void _onScroll() {
    if (_loadingVideos || !_hasMore || !_scrollController.hasClients) return;
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      _loadVideos(reset: false);
    }
  }

  /// 公開的重新整理方法 - 供外部呼叫
  Future<void> refresh() async {
    _hasLoaded = true;
    if (!AuthService.isLoggedIn) {
      if (mounted) setState(() {});
      return;
    }
    setState(() => _loadingFolders = true);
    final folders = await VideoApi.getFavFolders();
    if (!mounted) return;
    setState(() {
      _folders = folders;
      _loadingFolders = false;
      if (_folderIndex >= _folders.length) _folderIndex = 0;
    });
    await _loadVideos(reset: true);
  }

  Future<void> _selectFolder(int i) async {
    if (i == _folderIndex && _videos.isNotEmpty) return;
    setState(() => _folderIndex = i);
    await _loadVideos(reset: true);
  }

  Future<void> _loadVideos({required bool reset}) async {
    if (_folders.isEmpty) {
      setState(() {
        _videos = [];
        _hasMore = false;
      });
      return;
    }
    final token = ++_loadToken; // 切換收藏夾時丟棄舊回應
    final page = reset ? 1 : _page + 1;
    setState(() {
      _loadingVideos = true;
      if (reset) {
        _videos = [];
        _page = 1;
      }
    });
    final result = await VideoApi.getFavVideos(
      mediaId: _folders[_folderIndex]['id'] as int,
      pn: page,
    );
    if (!mounted || token != _loadToken) return;
    final list = result['list'] as List<Video>;
    setState(() {
      final existing = _videos.map((v) => v.bvid).toSet();
      _videos.addAll(list.where((v) => !existing.contains(v.bvid)));
      _page = page;
      _hasMore = result['hasMore'] == true && list.isNotEmpty;
      _loadingVideos = false;
    });
    if (reset && _scrollController.hasClients) _scrollController.jumpTo(0);
  }

  void _openVideo(Video video) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => PlayerScreen(video: video)));
  }

  KeyEventResult _onFolderKey(int i, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (i == 0) {
        widget.sidebarFocusNode?.requestFocus();
      } else {
        _folderNode(i - 1).requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (i + 1 < _folders.length) _folderNode(i + 1).requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_videos.isNotEmpty) _videoNode(0).requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) return KeyEventResult.handled;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.gameButtonA) {
      _selectFolder(i);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildFolderChip(int i) {
    final f = _folders[i];
    final selected = i == _folderIndex;
    return Focus(
      focusNode: _folderNode(i),
      onKeyEvent: (_, e) => _onFolderKey(i, e),
      onFocusChange: (_) => setState(() {}),
      child: Builder(
        builder: (ctx) {
          final focused = Focus.of(ctx).hasFocus;
          return GestureDetector(
            onTap: () => _selectFolder(i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: const EdgeInsets.only(right: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: selected
                    ? const Color(0xFFfb7299)
                    : Colors.white.withValues(alpha: focused ? 0.2 : 0.08),
                borderRadius: BorderRadius.circular(20),
                border: focused
                    ? Border.all(color: Colors.white, width: 2)
                    : Border.all(color: Colors.transparent, width: 2),
              ),
              child: Text(
                '${f['title']}（${f['count']}）',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _empty(String title, String subtitle) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SvgPicture.asset(
            'assets/icons/favorite.svg',
            width: 80,
            height: 80,
            colorFilter: ColorFilter.mode(
              Colors.white.withValues(alpha: 0.3),
              BlendMode.srcIn,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            style: const TextStyle(color: Colors.white70, fontSize: 20),
          ),
          if (subtitle.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              subtitle,
              style: const TextStyle(color: Colors.white38, fontSize: 14),
            ),
          ],
        ],
      ),
    );
  }

  void _revealCard(BuildContext ctx) {
    if (!_scrollController.hasClients) return;
    final object = ctx.findRenderObject();
    if (object is! RenderBox) return;
    final viewport = RenderAbstractViewport.of(object);
    final offset = viewport.getOffsetToReveal(object, 0.0).offset;
    final target = (offset - 120).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    if ((_scrollController.offset - target).abs() > 50) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AuthService.isLoggedIn) return _empty('請先登入', '登入後可檢視我的收藏');
    if (_loadingFolders && _folders.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_folders.isEmpty) return _empty('沒有收藏夾', '或讀取失敗，請按確定鍵重新整理');

    return Stack(
      children: [
        Positioned.fill(
          top: 120,
          child: _videos.isEmpty
              ? (_loadingVideos
                    ? const Center(child: CircularProgressIndicator())
                    : _empty('這個收藏夾沒有可播放的影片', ''))
              : CustomScrollView(
                  controller: _scrollController,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(30, 10, 30, 80),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: _cols,
                              childAspectRatio: 320 / 280,
                              crossAxisSpacing: 20,
                              mainAxisSpacing: 30,
                            ),
                        delegate: SliverChildBuilderDelegate((context, i) {
                          final video = _videos[i];
                          return Builder(
                            builder: (ctx) => TvVideoCard(
                              video: video,
                              focusNode: _videoNode(i),
                              onTap: () => _openVideo(video),
                              onFocus: () => _revealCard(ctx),
                              onMoveLeft: (i % _cols == 0)
                                  ? () =>
                                        widget.sidebarFocusNode?.requestFocus()
                                  : () => _videoNode(i - 1).requestFocus(),
                              onMoveRight: (i + 1 < _videos.length)
                                  ? () => _videoNode(i + 1).requestFocus()
                                  : null,
                              onMoveUp: i >= _cols
                                  ? () => _videoNode(i - _cols).requestFocus()
                                  : () => _folderNode(
                                      _folderIndex,
                                    ).requestFocus(),
                              onMoveDown: (i + _cols < _videos.length)
                                  ? () => _videoNode(i + _cols).requestFocus()
                                  : null,
                            ),
                          );
                        }, childCount: _videos.length),
                      ),
                    ),
                    if (_loadingVideos)
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      ),
                  ],
                ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Container(
            color: const Color(0xFF121212),
            padding: const EdgeInsets.fromLTRB(30, 20, 30, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '我的收藏',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 44,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: _folders.length,
                    itemBuilder: (_, i) => _buildFolderChip(i),
                  ),
                ),
              ],
            ),
          ),
        ),
        const Positioned(top: 20, right: 30, child: TimeDisplay()),
      ],
    );
  }
}
