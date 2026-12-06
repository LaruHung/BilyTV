import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../../services/app_log.dart';
import '../widgets/setting_action_row.dart';

/// 關於：顯示版本與詳細日誌開關。
///
/// 本機版已移除 App 內更新；更新由管理電腦以 adb 安裝新版 APK。
class AboutSettings extends StatefulWidget {
  final VoidCallback onMoveUp;
  final FocusNode? sidebarFocusNode;

  const AboutSettings({
    super.key,
    required this.onMoveUp,
    this.sidebarFocusNode,
  });

  @override
  State<AboutSettings> createState() => _AboutSettingsState();
}

class _AboutSettingsState extends State<AboutSettings> {
  String _currentVersion = '';
  bool _verbose = AppLog.verbose;
  final FocusNode _versionFocusNode = FocusNode();
  final FocusNode _logFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _loadCurrentVersion();
  }

  @override
  void dispose() {
    _versionFocusNode.dispose();
    _logFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _currentVersion = '${info.version}+${info.buildNumber}');
      }
    } catch (_) {}
  }

  Future<void> _toggleVerbose() async {
    final next = !_verbose;
    await AppLog.setVerbose(next);
    if (mounted) setState(() => _verbose = next);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingActionRow(
          label: '版本',
          value: '${_currentVersion.isEmpty ? '-' : _currentVersion}（更新：由管理電腦以 adb 安裝）',
          buttonLabel: '—',
          autofocus: true,
          focusNode: _versionFocusNode,
          isFirst: true,
          onMoveUp: widget.onMoveUp,
          sidebarFocusNode: widget.sidebarFocusNode,
          onTap: null,
        ),
        SettingActionRow(
          label: '詳細日誌',
          value: _verbose ? '已開啟（排查問題用，平常建議關閉）' : '已關閉（只記錄警告與錯誤）',
          buttonLabel: _verbose ? '關閉' : '開啟',
          focusNode: _logFocusNode,
          isLast: true,
          sidebarFocusNode: widget.sidebarFocusNode,
          onTap: _toggleVerbose,
        ),
      ],
    );
  }
}
