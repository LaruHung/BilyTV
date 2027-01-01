import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import '../../../../services/app_log.dart';
import '../../../../services/update/update_service.dart';
import '../../../../services/update/update_ui.dart';
import '../widgets/setting_action_row.dart';

/// 關於：版本、手動檢查更新與詳細日誌開關。
///
/// 更新來源：GitHub LaruHung/BilyTV 的最新 release（說明檔需實體金鑰簽章）。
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
  bool _checking = false;
  String _checkResult = '';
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
        setState(() => _currentVersion = 'v${info.version}');
      }
    } catch (_) {}
  }

  Future<void> _manualCheck() async {
    if (_checking || UpdateService.instance.busy) return;
    setState(() {
      _checking = true;
      _checkResult = '檢查中…';
    });
    try {
      final info = await UpdateService.instance.check(manual: true);
      if (!mounted) return;
      setState(() => _checkResult = info == null ? '已是最新版本' : '有新版本 ${info.versionName}');
      if (info != null) await showUpdateFlow(context, info);
    } on UpdateException catch (e) {
      if (mounted) setState(() => _checkResult = e.message);
    } catch (_) {
      if (mounted) setState(() => _checkResult = '檢查失敗');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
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
          value: '${_currentVersion.isEmpty ? '-' : _currentVersion}'
              '${_checkResult.isEmpty ? '' : '　$_checkResult'}',
          buttonLabel: _checking ? '檢查中' : '檢查更新',
          autofocus: true,
          focusNode: _versionFocusNode,
          isFirst: true,
          onMoveUp: widget.onMoveUp,
          sidebarFocusNode: widget.sidebarFocusNode,
          onTap: _manualCheck,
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
        const Padding(
          padding: EdgeInsets.fromLTRB(15, 24, 15, 0),
          child: Text(
            'BilyTV 修改自 Hyper-Beast/BiliTV（MIT License，原作者 kirin）\n'
            '本版重點：安全強化、程式啟動輕量化、針對低階硬體優化\n'
            '與原作者及 bilibili 官方無關\n'
            '搜尋繁簡轉換表取自 OpenCC（Apache License 2.0）',
            style: TextStyle(color: Colors.white38, fontSize: 13, height: 1.5),
          ),
        ),
      ],
    );
  }
}
