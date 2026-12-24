import 'dart:convert';
import 'dart:io';

import 'package:bili_tv_app/services/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final v = jsonDecode(File('test/fixtures/sshsig_vectors.json').readAsStringSync())
      as Map<String, dynamic>;
  final trusted = List<String>.from(v['trusted'] as List);

  Future<UpdateInfo> parse(String key) =>
      UpdateService.parseAndVerify(utf8.encode(v[key] as String), trustedKeys: trusted);

  test('valid sk-ssh-ed25519 manifest (sha512) is accepted', () async {
    final info = await parse('valid');
    expect(info.versionCode, 99);
    expect(info.versionName, '9.9.9');
    expect(info.signer, 'test-A');
  });

  test('valid manifest with sha256 hash is accepted', () async {
    expect((await parse('valid_sha256')).versionCode, 99);
  });

  for (final bad in [
    'tampered',
    'wrong_namespace',
    'no_user_presence',
    'untrusted_key',
    'wrong_application',
  ]) {
    test('$bad is rejected', () async {
      await expectLater(parse(bad), throwsA(anything));
    });
  }

  test('no trusted keys rejects everything', () async {
    await expectLater(
        UpdateService.parseAndVerify(utf8.encode(v['valid'] as String), trustedKeys: const []),
        throwsA(anything));
  });
}
