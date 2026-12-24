import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:bili_tv_app/models/video.dart';
import 'home/home_tab.dart';
import 'home/history_tab.dart';
import 'home/search_tab.dart';
import 'home/login_tab.dart';
import 'home/dynamic_tab.dart';
import 'home/live_tab.dart';
import 'home/favorites_tab.dart';
import '../widgets/tv_focusable_item.dart';
import '../services/auth_service.dart';
import '../services/settings_service.dart';
import '../services/update/update_service.dart';
import '../services/update/update_ui.dart';

/// 主頁框架 - 完全按照 animeone_tv_app 的方式
class HomeScreen extends StatefulWidget {
  final List<Video>? preloadedVideos;

  const HomeScreen({super.key, this.preloadedVideos});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _selectedTabIndex = 1; // 預設選中首頁
  DateTime? _lastBackPressed;
  DateTime? _backFromSearchHandled; // 防止搜尋鍵盤返回鍵重複處理

  // Tab 順序: 搜尋、首頁、動態、歷史、收藏、直播、登入
  final List<String> _tabIcons = [
    'assets/icons/search.svg',
    'assets/icons/home.svg',
    'assets/icons/dynamic.svg',
    'assets/icons/history.svg',
    'assets/icons/favorite.svg', // 我的收藏
    'assets/icons/live.svg', // 新增直播圖示
    'assets/icons/user.svg',
  ];

  late List<FocusNode> _sideBarFocusNodes;

  // 用於訪問 SearchTab 狀態
  final GlobalKey<SearchTabState> _searchTabKey = GlobalKey<SearchTabState>();
  // 用於訪問 HomeTab 狀態 (重新整理功能)
  final GlobalKey<HomeTabState> _homeTabKey = GlobalKey<HomeTabState>();
  // 動態和歷史記錄 Tab - 每次切換時重新整理
  final GlobalKey<DynamicTabState> _dynamicTabKey =
      GlobalKey<DynamicTabState>();
  final GlobalKey<HistoryTabState> _historyTabKey =
      GlobalKey<HistoryTabState>();
  final GlobalKey<LoginTabState> _loginTabKey = GlobalKey<LoginTabState>();
  // 收藏 Tab
  final GlobalKey<FavoritesTabState> _favoritesTabKey =
      GlobalKey<FavoritesTabState>();
  // 直播 Tab
  final GlobalKey<LiveTabState> _liveTabKey = GlobalKey<LiveTabState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 自動檢查更新：啟動後稍等，避免與首頁載入搶資源（每 24 小時最多一次成功檢查）
    Future.delayed(const Duration(seconds: 8), _autoCheckUpdate);
    _sideBarFocusNodes = List.generate(
      _tabIcons.length,
      (index) => FocusNode(),
    );

    // 可以在這裡做一些初始化，但不再強制請求 sidebar 焦點
    // 而是等待 HomeTab 載入完成後請求內容焦點
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 確保 Highlight 策略正確
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 電視從待機回到前景時也檢查（Home 鍵退出後行程常不會被結束）
    if (state == AppLifecycleState.resumed) {
      Future.delayed(const Duration(seconds: 5), _autoCheckUpdate);
    }
  }

  Future<void> _autoCheckUpdate() async {
    if (!mounted || UpdateService.instance.busy) return;
    try {
      final info = await UpdateService.instance.check();
      // 只在首頁位於最上層時提示（播放中不打擾）
      if (info == null || !mounted) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      await showUpdateFlow(context, info);
    } catch (_) {
      // 自動檢查失敗不打擾使用者（已記日誌）
    }
  }

  // 啟用焦點系統
  void _activateFocusSystem() {
    if (!mounted) return;

    // 強制設定高亮策略為傳統模式 (TV 模式)
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;

    final currentFocusNode = _sideBarFocusNodes[_selectedTabIndex];
    if (!currentFocusNode.hasFocus) {
      currentFocusNode.requestFocus();
    }

    // 首頁載入完成後，延遲後臺預載入動態和歷史記錄
    _preloadOtherTabs();
  }

  // 後臺預載入動態和歷史記錄
  void _preloadOtherTabs() {
    // 延遲 500ms 後開始預載入，避免影響首頁渲染
    Future.delayed(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      // 預載入動態頁面（如果使用者已登入）
      if (AuthService.isLoggedIn) {
        _dynamicTabKey.currentState?.refresh();
      }
    });

    // 再延遲 1 秒後預載入歷史記錄
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      // 預載入歷史記錄（如果使用者已登入）
      if (AuthService.isLoggedIn) {
        _historyTabKey.currentState?.refresh();
      }
    });

    // 預載入直播
    Future.delayed(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      _liveTabKey.currentState?.refresh();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (var node in _sideBarFocusNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _handleSideBarTap(int index) {
    // 如果已經在當前標籤，點選重新整理
    if (index == _selectedTabIndex) {
      if (index == 1) {
        _homeTabKey.currentState?.refreshCurrentCategory();
      } else if (index == 2) {
        _dynamicTabKey.currentState?.refresh();
      } else if (index == 3) {
        _historyTabKey.currentState?.refresh();
      } else if (index == 4) {
        _favoritesTabKey.currentState?.refresh();
      } else if (index == 5) {
        _liveTabKey.currentState?.refresh();
      }
      return;
    }

    setState(() => _selectedTabIndex = index);
    _sideBarFocusNodes[index].requestFocus();

    // 動態和歷史記錄、直播標籤: 切換時也重新整理
    if (index == 2) {
      _dynamicTabKey.currentState?.refresh();
    } else if (index == 3) {
      _historyTabKey.currentState?.refresh();
    } else if (index == 4) {
      _favoritesTabKey.currentState?.refresh();
    } else if (index == 5) {
      _liveTabKey.currentState?.refresh();
    }
  }

  void _refreshCurrentTab() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        // 檢查是否剛剛被搜尋鍵盤的返回鍵處理過
        if (_backFromSearchHandled != null &&
            DateTime.now().difference(_backFromSearchHandled!) <
                const Duration(milliseconds: 200)) {
          return; // 已被處理，忽略
        }

        // 只有在主頁標籤 (index=1) 才顯示退出提示
        // 搜尋標籤需要特殊處理：結果介面返回鍵盤，鍵盤返回主頁
        if (_selectedTabIndex == 0) {
          // 搜尋標籤
          final handled = _searchTabKey.currentState?.handleBack() ?? false;
          if (!handled) {
            // 鍵盤介面 → 回主頁
            setState(() => _selectedTabIndex = 1);
            _sideBarFocusNodes[1].requestFocus();
          }
          return;
        }

        if (_selectedTabIndex != 1) {
          // 其他標籤（歷史、直播、登入）按返回鍵都回到主頁
          setState(() => _selectedTabIndex = 1);
          _sideBarFocusNodes[1].requestFocus();
          return;
        }

        // 主頁標籤：按兩次退出
        final now = DateTime.now();
        if (_lastBackPressed == null ||
            now.difference(_lastBackPressed!) > const Duration(seconds: 2)) {
          _lastBackPressed = now;

          Fluttertoast.showToast(
            msg: '再按一次返回鍵退出應用',
            toastLength: Toast.LENGTH_SHORT,
            gravity: ToastGravity.CENTER,
            backgroundColor: Colors.black.withValues(alpha: 0.7),
            textColor: Colors.white,
            fontSize: 18.0,
          );
        } else {
          // 退出前清理快取
          await SettingsService.clearImageCache();
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 左側邊欄
            Expanded(
              flex: 8,
              child: Container(
                color: const Color(0xFF1E1E1E),
                padding: const EdgeInsets.only(top: 40),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: List.generate(_tabIcons.length, (index) {
                    final isUserTab = index == 6; // User tab is now at index 6
                    final avatarUrl = isUserTab && AuthService.isLoggedIn
                        ? AuthService.face
                        : null;

                    return TvFocusableItem(
                      iconPath: _tabIcons[index],
                      avatarUrl: avatarUrl,
                      isSelected: _selectedTabIndex == index,
                      focusNode: _sideBarFocusNodes[index],
                      onFocus: () {
                        // 焦點移動時只切換標籤頁，不重新整理任何內容
                        setState(() => _selectedTabIndex = index);
                      },
                      onTap: () => _handleSideBarTap(index), // 按確定鍵才重新整理
                      // 使用者標籤按右鍵導航到設定分類標籤
                      onMoveRight: index == 4
                          ? () => _favoritesTabKey.currentState?.focusFirst()
                          : index == 5
                          ? () {
                              _liveTabKey.currentState?.focusFirstItem();
                            }
                          : isUserTab && AuthService.isLoggedIn
                          ? () =>
                                _loginTabKey.currentState?.focusFirstCategory()
                          : null,
                    );
                  }),
                ),
              ),
            ),
            // 右側內容區
            Expanded(flex: 92, child: _buildRightContent()),
          ],
        ),
      ),
    );
  }

  Widget _buildRightContent() {
    // 使用 IndexedStack 保持所有 Tab 狀態，避免切換時重新載入
    return IndexedStack(
      index: _selectedTabIndex,
      children: [
        // 0: 搜尋
        SearchTab(
          key: _searchTabKey,
          sidebarFocusNode: _sideBarFocusNodes[0],
          onBackToHome: () {
            _backFromSearchHandled = DateTime.now(); // 記錄處理時間
            setState(() => _selectedTabIndex = 1);
            _sideBarFocusNodes[1].requestFocus();
          },
        ),
        // 1: 首頁
        HomeTab(
          key: _homeTabKey,
          sidebarFocusNode: _sideBarFocusNodes[1],
          onFirstLoadComplete: _activateFocusSystem,
          preloadedVideos: widget.preloadedVideos,
        ),
        // 2: 動態
        DynamicTab(
          key: _dynamicTabKey,
          sidebarFocusNode: _sideBarFocusNodes[2],
          isVisible: _selectedTabIndex == 2,
        ),
        // 3: 歷史
        HistoryTab(
          key: _historyTabKey,
          sidebarFocusNode: _sideBarFocusNodes[3],
          isVisible: _selectedTabIndex == 3,
        ),
        // 4: 收藏
        FavoritesTab(
          key: _favoritesTabKey,
          sidebarFocusNode: _sideBarFocusNodes[4],
          isVisible: _selectedTabIndex == 4,
        ),
        // 5: 直播
        LiveTab(
          key: _liveTabKey,
          sidebarFocusNode: _sideBarFocusNodes[5],
          isVisible: _selectedTabIndex == 5,
        ),
        // 6: 登入/使用者
        LoginTab(
          key: _loginTabKey,
          sidebarFocusNode: _sideBarFocusNodes[6],
          onLoginSuccess: _refreshCurrentTab,
        ),
      ],
    );
  }
}
