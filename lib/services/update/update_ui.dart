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
      title: Text('發現新版本 ${info.versionName.isEmpty ? info.versionCode : info.versionName}',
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
  final service = UpdateService.instance;
  // Whole percent (0–100); only changes, and so only rebuilds, 101 times at most.
  final percent = ValueNotifier<int>(0);
  final waiting = service.awaitingInstallConfirm;
  final dialogDone = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      // Back does nothing while downloading or verifying. Once the APK is with
      // the system installer, Back gives up this update.
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) service.cancelInstall();
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([percent, waiting]),
        builder: (_, _) {
          final p = percent.value;
          final isWaiting = waiting.value;
          return AlertDialog(
            backgroundColor: const Color(0xFF1E1E1E),
            title: Text(isWaiting ? '等待安裝確認' : '正在下載更新',
                style: const TextStyle(color: Colors.white)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                LinearProgressIndicator(
                    value: !isWaiting && p > 0 && p < 100 ? p / 100 : null, color: _pink),
                const SizedBox(height: 12),
                Text(
                    isWaiting
                        ? '請在系統安裝畫面按「安裝」。\n不想更新的話，按返回鍵可以取消。'
                        : p >= 100
                            ? '驗證中，稍後會出現系統安裝畫面…'
                            : '$p%',
                    style: const TextStyle(color: Colors.white70)),
              ],
            ),
          );
        },
      ),
    ),
  );
  String? error;
  bool needPermission = false;
  bool cancelled = false;
  try {
    await service.downloadAndInstall(info, onProgress: (v) {
      final p = (v * 100).floor().clamp(0, 100).toInt();
      if (p != percent.value) percent.value = p;
    });
  } on UpdateException catch (e) {
    error = e.message;
    needPermission = e.needsInstallPermission;
    cancelled = e.cancelled;
  } catch (e) {
    error = '更新失敗';
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  await dialogDone;
  percent.dispose();
  if (error == null || !context.mounted) return;
  if (needPermission) {
    await _permissionHelp(context);
  } else if (cancelled) {
    await _message(context, '已取消', '這次更新沒有安裝。');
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
