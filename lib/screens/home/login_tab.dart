import 'package:fluttertoast/fluttertoast.dart';
import 'package:flutter/material.dart';
import '../../services/auth_service.dart';
import 'login/login_view.dart';
import 'settings/settings_view.dart';

/// 登入 Tab / 使用者設定 Tab
class LoginTab extends StatefulWidget {
  final FocusNode? sidebarFocusNode;
  final VoidCallback? onLoginSuccess;
  final bool isVisible;

  const LoginTab({
    super.key,
    this.sidebarFocusNode,
    this.onLoginSuccess,
    this.isVisible = false,
  });

  @override
  State<LoginTab> createState() => LoginTabState();
}

class LoginTabState extends State<LoginTab> {
  final GlobalKey<SettingsViewState> _settingsKey =
      GlobalKey<SettingsViewState>();

  // 第一次可見之前不建立內容：未登入時不會先去要登入 QR code 並輪詢，
  // 已登入時設定頁（含硬體解碼偵測、快取大小計算）也延後到真的打開才做。
  bool _activated = false;

  @override
  void initState() {
    super.initState();
    _activated = widget.isVisible;
  }

  @override
  void didUpdateWidget(LoginTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isVisible) _activated = true;
  }

  /// 請求第一個分類標籤的焦點（用於從側邊欄導航）
  void focusFirstCategory() {
    if (AuthService.isLoggedIn) {
      _settingsKey.currentState?.focusFirstCategory();
    }
  }

  void _handleLoginSuccess() {
    setState(() {}); // Refresh to show SettingsView
    widget.onLoginSuccess?.call();
  }

  Future<void> _handleLogout() async {
    final ok = await AuthService.logout();
    if (!ok) {
      Fluttertoast.showToast(msg: '登出時有資料未完全清除，請再按一次登出');
    }
    if (mounted) {
      setState(() {}); // Refresh to show LoginView
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_activated) return const SizedBox.shrink();
    if (AuthService.isLoggedIn) {
      return SettingsView(
        key: _settingsKey,
        sidebarFocusNode: widget.sidebarFocusNode,
        onLogout: _handleLogout,
      );
    }

    return LoginView(
      sidebarFocusNode: widget.sidebarFocusNode,
      onLoginSuccess: _handleLoginSuccess,
    );
  }
}
