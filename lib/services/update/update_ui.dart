import 'package:flutter/material.dart';

import 'update_service.dart';

const _pink = Color(0xFFfb7299);

/// Shows the "new version" dialog and runs the update if the user accepts.
/// Safe to call from anywhere with a mounted [context].
Future<void> showUpdateFlow(BuildContext context, UpdateInfo info) async {
  final choice = await showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: Text('發現新版本 ${info.versionName}',
          style: const TextStyle(color: Colors.white)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 320),
        child: SingleChildScrollView(
          child: Text(
            info.notes.isEmpty ? '有新的 BilyTV 版本可以安裝。' : info.notes,
            style: const TextStyle(color: Colors.white70, fontSize: 16),
          ),
        ),
      ),
      actions: [
        _DialogButton(label: '略過此版', onTap: () => Navigator.pop(ctx, 'skip')),
        _DialogButton(label: '稍後', onTap: () => Navigator.pop(ctx, 'later')),
        _DialogButton(label: '立即更新', autofocus: true, onTap: () => Navigator.pop(ctx, 'update')),
      ],
    ),
  );
  if (!context.mounted) return;
  if (choice == 'skip') {
    await UpdateService.instance.skip(info);
    return;
  }
  if (choice != 'update') return;
  await _runInstall(context, info);
}

Future<void> _runInstall(BuildContext context, UpdateInfo info) async {
  final progress = ValueNotifier<double>(0);
  final dialogDone = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text('正在下載更新', style: TextStyle(color: Colors.white)),
        content: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (_, v, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(value: v > 0 ? v.clamp(0, 1) : null, color: _pink),
              const SizedBox(height: 12),
              Text(v >= 1 ? '驗證中，稍後會出現系統安裝畫面…' : '${(v * 100).clamp(0, 100).toStringAsFixed(0)}%',
                  style: const TextStyle(color: Colors.white70)),
            ],
          ),
        ),
      ),
    ),
  );
  String? error;
  bool needPermission = false;
  try {
    await UpdateService.instance.downloadAndInstall(info, onProgress: (p) => progress.value = p);
  } on UpdateException catch (e) {
    error = e.message;
    needPermission = e.needsInstallPermission;
  } catch (e) {
    error = '更新失敗';
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  await dialogDone;
  progress.dispose();
  if (error == null || !context.mounted) return;
  if (needPermission) {
    await _permissionHelp(context);
  } else {
    await _message(context, '更新沒有完成', error);
  }
}

Future<void> _permissionHelp(BuildContext context) async {
  final open = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E1E1E),
      title: const Text('需要允許安裝', style: TextStyle(color: Colors.white)),
      content: const Text(
        '第一次更新前，請允許 BilyTV 安裝應用程式：\n'
        '設定 → 裝置偏好設定 → 安全性與限制 → 不明來源 → 開啟 BilyTV。\n'
        '完成後回到 BilyTV 再按一次「立即更新」。',
        style: TextStyle(color: Colors.white70, fontSize: 16),
      ),
      actions: [
        _DialogButton(label: '關閉', onTap: () => Navigator.pop(ctx, false)),
        _DialogButton(label: '前往設定', autofocus: true, onTap: () => Navigator.pop(ctx, true)),
      ],
    ),
  );
  if (open == true) {
    final ok = await UpdateService.instance.openInstallSettings();
    if (!ok && context.mounted) {
      await _message(context, '無法自動開啟設定', '請依上述路徑手動到電視設定中開啟。');
    }
  }
}

Future<void> _message(BuildContext context, String title, String body) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: Text(body, style: const TextStyle(color: Colors.white70, fontSize: 16)),
        actions: [_DialogButton(label: '確定', autofocus: true, onTap: () => Navigator.pop(ctx))],
      ),
    );

class _DialogButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool autofocus;
  const _DialogButton({required this.label, required this.onTap, this.autofocus = false});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      autofocus: autofocus,
      onPressed: onTap,
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.all(Colors.white),
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused) ? _pink : Colors.white10),
        padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
      ),
      child: Text(label, style: const TextStyle(fontSize: 16)),
    );
  }
}
