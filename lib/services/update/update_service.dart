import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_log.dart';
import 'release_keys.dart';
import 'sshsig.dart';

/// Information about an available, signature-verified release.
class UpdateInfo {
  final int versionCode;
  final String versionName;
  final String apkUrl;
  final String apkSha256;
  final int apkSize;
  final String notes;
  final String signer;

  UpdateInfo({
    required this.versionCode,
    required this.versionName,
    required this.apkUrl,
    required this.apkSha256,
    required this.apkSize,
    required this.notes,
    required this.signer,
  });
}

class UpdateException implements Exception {
  /// Short Traditional Chinese message for the TV screen.
  final String message;
  final bool needsInstallPermission;

  /// The user backed out while the system installer was waiting for them.
  final bool cancelled;
  UpdateException(this.message, {this.needsInstallPermission = false, this.cancelled = false});
  @override
  String toString() => message;
}

/// BilyTV in-app update.
///
/// Trust chain (all must pass before the system installer is called):
///  1. update.json fetched over HTTPS from the GitHub release "latest" link;
///  2. its payload carries an SSHSIG made by one of the owner's FIDO Security
///     Keys (touch required) – see release_keys.dart;
///  3. manifest fields are sane (package, HTTPS URL inside the release repo);
///  4. downloaded APK matches size + SHA-256 from the signed manifest;
///  5. Android reports the APK's package name, versionCode and signing
///     certificate: same package, higher versionCode, identical signer.
class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const String repo = 'LaruHung/BilyTV';
  static const String updateUrl =
      'https://github.com/$repo/releases/latest/download/update.json';
  static const String apkUrlPrefix = 'https://github.com/$repo/releases/download/';
  static const String packageName = 'io.github.laruhung.bilytv';
  static const Duration checkInterval = Duration(hours: 24);
  static const int maxApkBytes = 200 * 1024 * 1024;

  static const _channel = MethodChannel('io.github.laruhung.bilytv/update');
  static const _prefLastCheck = 'update_last_success_ms';
  static const _prefSkipped = 'update_skipped_version_code';

  bool _busy = false;
  Completer<Map>? _installWait;
  bool _cancelRequested = false;

  // One check at a time; callers asking for the same kind share the result.
  Future<UpdateInfo?>? _checkInFlight;
  bool _checkInFlightManual = false;

  // Found by an automatic check but not shown yet (memory only).
  UpdateInfo? _pending;

  bool get busy => _busy;

  /// True while the APK is with the system installer and we are waiting for
  /// the user to confirm; only then can [cancelInstall] do anything.
  final ValueNotifier<bool> awaitingInstallConfirm = ValueNotifier<bool>(false);

  /// Returns the update an automatic check found but nobody has shown yet,
  /// and forgets it, so it is shown exactly once.
  UpdateInfo? takePending() {
    final info = _pending;
    _pending = null;
    return info;
  }

  void _ensureHandler() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'installStatus') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final status = args['status'] as int? ?? 1;
        AppLog.i('update: install status $status');
        // -1 = STATUS_PENDING_USER_ACTION (system confirmation shown).
        if (status != -1) {
          final w = _installWait;
          if (w != null && !w.isCompleted) w.complete(args);
        }
      }
    });
  }

  /// Called once at startup: drop leftovers from interrupted updates.
  Future<void> cleanupStale() async {
    _ensureHandler();
    try {
      final n = await _channel.invokeMethod<int>('abandonStaleSessions') ?? 0;
      if (n > 0) AppLog.i('update: abandoned $n stale session(s)');
      final dir = await _updateDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (e) {
      AppLog.w('update: cleanup failed', e);
    }
  }

  Future<Directory> _updateDir() async {
    final tmp = await getTemporaryDirectory();
    return Directory('${tmp.path}/update');
  }

  Future<int> _installedVersionCode() async {
    final info = await PackageInfo.fromPlatform();
    return int.tryParse(info.buildNumber) ?? 0;
  }

  /// Checks for a newer release.
  /// Automatic checks run at most once per [checkInterval] (only successful
  /// checks count) and respect "skip this version"; manual checks do neither.
  ///
  /// Only one check runs at a time. A second call of the same kind gets the
  /// running check's future; a call of the other kind waits for it to end
  /// first. What an automatic check finds is also kept for [takePending], so
  /// the caller can show it later if the home screen is not on top right now.
  Future<UpdateInfo?> check({bool manual = false}) {
    final running = _checkInFlight;
    if (running != null && _checkInFlightManual == manual) return running;
    late final Future<UpdateInfo?> mine;
    mine = () async {
      if (running != null) {
        try {
          await running;
        } catch (_) {}
      }
      final info = await _check(manual: manual);
      // A manual caller shows its result itself; an automatic one may not be
      // able to right now.
      _pending = manual ? null : (info ?? _pending);
      return info;
    }()
        .whenComplete(() {
      if (identical(_checkInFlight, mine)) _checkInFlight = null;
    });
    _checkInFlight = mine;
    _checkInFlightManual = manual;
    return mine;
  }

  Future<UpdateInfo?> _check({required bool manual}) async {
    if (kReleaseSigningKeys.isEmpty) {
      if (manual) throw UpdateException('此版本未設定更新簽章金鑰，無法檢查更新');
      return null;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!manual) {
      final last = prefs.getInt(_prefLastCheck) ?? 0;
      final age = DateTime.now().millisecondsSinceEpoch - last;
      if (age >= 0 && age < checkInterval.inMilliseconds) return null;
    }

    final http.Response res;
    try {
      res = await http
          .get(Uri.parse(updateUrl), headers: {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      AppLog.w('update: fetch failed', e);
      if (manual) throw UpdateException('無法連線到更新伺服器，請確認網路與電視時間');
      return null;
    }
    if (res.statusCode == 404) {
      // No release published yet.
      await prefs.setInt(_prefLastCheck, DateTime.now().millisecondsSinceEpoch);
      return null;
    }
    if (res.statusCode != 200) {
      AppLog.w('update: HTTP ${res.statusCode}');
      if (manual) throw UpdateException('更新伺服器回應異常（${res.statusCode}）');
      return null;
    }

    final UpdateInfo info;
    try {
      info = await parseAndVerify(res.bodyBytes);
    } on UpdateException {
      rethrow;
    } catch (e) {
      AppLog.e('update: manifest rejected', e);
      throw UpdateException('更新資訊驗證失敗，已忽略（可能遭竄改）');
    }
    await prefs.setInt(_prefLastCheck, DateTime.now().millisecondsSinceEpoch);

    final current = await _installedVersionCode();
    if (info.versionCode <= current) return null;
    if (!manual && prefs.getInt(_prefSkipped) == info.versionCode) return null;
    AppLog.i('update: ${info.versionName} (${info.versionCode}) available, signed by ${info.signer}');
    return info;
  }

  /// Parses update.json ({"payload": base64(manifest), "signature": armored SSHSIG})
  /// and verifies the signature and manifest fields. Exposed for tests.
  static Future<UpdateInfo> parseAndVerify(List<int> body,
      {List<String>? trustedKeys}) async {
    final outer = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    final payload = base64.decode(outer['payload'] as String);
    final signature = outer['signature'] as String;
    final verifier = SshSigVerifier(
      trustedKeys: trustedKeys ?? kReleaseSigningKeys,
      namespace: kReleaseSigNamespace,
      application: kReleaseSigApplication,
    );
    final signer = await verifier.verify(payload, signature);

    final m = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    if (m['schema'] != 1) throw FormatException('schema');
    if (m['packageName'] != packageName) throw FormatException('packageName');
    final vc = m['versionCode'];
    if (vc is! int || vc <= 0) throw FormatException('versionCode');
    final url = m['apkUrl'];
    if (url is! String || !url.startsWith(apkUrlPrefix) || url.contains('..')) {
      throw FormatException('apkUrl');
    }
    final sha = m['apkSha256'];
    if (sha is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha)) {
      throw FormatException('apkSha256');
    }
    final size = m['apkSize'];
    if (size is! int || size <= 0 || size > maxApkBytes) throw FormatException('apkSize');
    return UpdateInfo(
      versionCode: vc,
      versionName: (m['versionName'] ?? '').toString(),
      apkUrl: url,
      apkSha256: sha,
      apkSize: size,
      notes: (m['notes'] ?? '').toString(),
      signer: signer,
    );
  }

  Future<void> skip(UpdateInfo info) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefSkipped, info.versionCode);
  }

  Future<bool> canRequestInstall() async =>
      await _channel.invokeMethod<bool>('canRequestInstall') ?? false;

  Future<bool> openInstallSettings() async =>
      await _channel.invokeMethod<bool>('openInstallSettings') ?? false;

  /// Downloads, verifies and hands the APK to the system installer.
  /// Completes when the installer reports a final status; on success Android
  /// replaces the app (this process ends).
  Future<void> downloadAndInstall(UpdateInfo info,
      {void Function(double progress)? onProgress}) async {
    if (_busy) throw UpdateException('更新已在進行中');
    _busy = true;
    _ensureHandler();
    File? file;
    try {
      if (!await canRequestInstall()) {
        throw UpdateException('需要允許 BilyTV 安裝應用程式', needsInstallPermission: true);
      }
      final free = await _channel.invokeMethod<int>('freeBytes') ?? -1;
      final need = info.apkSize * 3 + 64 * 1024 * 1024;
      if (free >= 0 && free < need) {
        throw UpdateException(
            '儲存空間不足：需要約 ${(need / 1048576).ceil()} MB，剩 ${(free / 1048576).floor()} MB');
      }

      final dir = await _updateDir();
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      file = File('${dir.path}/BilyTV-${info.versionCode}.apk');

      await _download(info, file, onProgress);

      final inspect = await _channel.invokeMapMethod<String, dynamic>('inspect', {'path': file.path});
      if (inspect == null) throw UpdateException('下載的檔案不是有效的 APK');
      final signers = List<String>.from(inspect['signers'] as List? ?? const []);
      final installedSigners = List<String>.from(inspect['installedSigners'] as List? ?? const []);
      final vc = (inspect['versionCode'] as num?)?.toInt() ?? -1;
      final installedVc = (inspect['installedVersionCode'] as num?)?.toInt() ?? 0;
      if (inspect['packageName'] != packageName || inspect['installedPackage'] != packageName) {
        throw UpdateException('APK 套件名稱不符，已拒絕安裝');
      }
      if (vc != info.versionCode || vc <= installedVc) {
        throw UpdateException('APK 版本號不符，已拒絕安裝');
      }
      if (signers.isEmpty || signers.join(',') != installedSigners.join(',')) {
        throw UpdateException('APK 簽章與目前安裝的版本不同，已拒絕安裝');
      }

      _cancelRequested = false;
      _installWait = Completer<Map>();
      await _channel.invokeMethod('install', {'path': file.path});
      awaitingInstallConfirm.value = true;
      final result = await _installWait!.future.timeout(const Duration(minutes: 10));
      final status = result['status'] as int? ?? 1;
      if (status == 0) return; // STATUS_SUCCESS
      if (_cancelRequested) throw UpdateException('已取消', cancelled: true);
      if (status == 3) throw UpdateException('已取消安裝'); // STATUS_FAILURE_ABORTED
      if (status == 6) throw UpdateException('儲存空間不足，安裝失敗'); // STATUS_FAILURE_STORAGE
      throw UpdateException('安裝失敗（代碼 $status）');
    } on TimeoutException {
      throw UpdateException('等待安裝逾時');
    } on PlatformException catch (e) {
      AppLog.e('update: platform error ${e.code}', e.message);
      throw UpdateException('安裝程式發生錯誤');
    } finally {
      _busy = false;
      _installWait = null;
      awaitingInstallConfirm.value = false;
      try {
        if (file != null && await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Gives up an update that is waiting on the system confirmation screen:
  /// abandons the installer session and makes [downloadAndInstall] end with a
  /// "cancelled" [UpdateException]. Does nothing at any other stage.
  Future<void> cancelInstall() async {
    final wait = _installWait;
    if (!awaitingInstallConfirm.value || wait == null || wait.isCompleted) return;
    _cancelRequested = true;
    awaitingInstallConfirm.value = false;
    try {
      await _channel.invokeMethod<int>('abandonStaleSessions');
    } catch (e) {
      AppLog.w('update: abandon on cancel failed', e);
    }
    AppLog.i('update: cancelled by user while waiting for confirmation');
    if (!wait.isCompleted) wait.complete(const {'status': 3});
  }

  Future<void> _download(UpdateInfo info, File file, void Function(double)? onProgress) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(info.apkUrl));
      final res = await client.send(req).timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) throw UpdateException('下載失敗（HTTP ${res.statusCode}）');
      final sink = file.openWrite();
      final digestOut = _DigestSink();
      final hasher = crypto.sha256.startChunkedConversion(digestOut);
      var received = 0;
      try {
        await for (final chunk in res.stream.timeout(const Duration(seconds: 60))) {
          received += chunk.length;
          if (received > info.apkSize) throw UpdateException('下載的檔案大小不符');
          hasher.add(chunk);
          sink.add(chunk);
          onProgress?.call(received / info.apkSize);
        }
      } finally {
        await sink.close();
      }
      hasher.close();
      if (received != info.apkSize) throw UpdateException('下載不完整，請稍後再試');
      if (digestOut.value.toString() != info.apkSha256) {
        throw UpdateException('檔案校驗失敗（SHA-256 不符），已拒絕安裝');
      }
    } on TimeoutException {
      throw UpdateException('下載逾時，請稍後再試');
    } on SocketException {
      throw UpdateException('下載中斷，請確認網路');
    } finally {
      client.close();
    }
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? _value;
  crypto.Digest get value => _value!;
  @override
  void add(crypto.Digest data) => _value = data;
  @override
  void close() {}
}
