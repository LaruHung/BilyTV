import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

/// Verifies OpenSSH "SSHSIG" signatures made with FIDO security keys
/// (sk-ssh-ed25519@openssh.com), as produced by `ssh-keygen -Y sign`.
///
/// References: OpenSSH PROTOCOL.sshsig and PROTOCOL.u2f.
/// Only sk-ssh-ed25519 is accepted on purpose: release manifests must be
/// signed with a hardware key that requires a physical touch.
class SshSigVerifier {
  static const String skEd25519 = 'sk-ssh-ed25519@openssh.com';
  static const List<int> _magic = [0x53, 0x53, 0x48, 0x53, 0x49, 0x47]; // "SSHSIG"

  /// Trusted public keys as authorized_keys lines.
  final List<String> trustedKeys;
  final String namespace;
  final String application;

  SshSigVerifier({
    required this.trustedKeys,
    required this.namespace,
    required this.application,
  });

  /// Returns the comment of the trusted key that signed [message],
  /// or throws [SshSigException] explaining why verification failed.
  Future<String> verify(List<int> message, String armoredSignature) async {
    if (trustedKeys.isEmpty) throw SshSigException('no trusted keys');
    final blob = _dearmor(armoredSignature);
    final r = _Reader(blob);
    final magic = r.raw(6);
    if (!_eq(magic, _magic)) throw SshSigException('bad magic');
    if (r.u32() != 1) throw SshSigException('unsupported version');
    final pubBlob = r.string();
    final ns = r.string();
    final reserved = r.string();
    final hashAlg = utf8.decode(r.string());
    final sigBlob = r.string();
    if (!r.done) throw SshSigException('trailing data');

    if (utf8.decode(ns) != namespace) throw SshSigException('wrong namespace');

    // Public key must be one of the trusted keys (exact blob match).
    String? signer;
    for (final line in trustedKeys) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 2 || parts[0] != skEd25519) continue;
      if (_eq(base64.decode(parts[1]), pubBlob)) {
        signer = parts.length > 2 ? parts.sublist(2).join(' ') : parts[1].substring(0, 12);
        break;
      }
    }
    if (signer == null) throw SshSigException('untrusted key');

    final pk = _Reader(pubBlob);
    if (utf8.decode(pk.string()) != skEd25519) throw SshSigException('key type');
    final pubKey = pk.string();
    final app = utf8.decode(pk.string());
    if (!pk.done || pubKey.length != 32) throw SshSigException('bad public key');
    if (app != application) throw SshSigException('wrong application');

    final List<int> digest;
    if (hashAlg == 'sha512') {
      digest = crypto.sha512.convert(message).bytes;
    } else if (hashAlg == 'sha256') {
      digest = crypto.sha256.convert(message).bytes;
    } else {
      throw SshSigException('hash algorithm');
    }

    final s = _Reader(sigBlob);
    if (utf8.decode(s.string()) != skEd25519) throw SshSigException('signature type');
    final sig = s.string();
    final flags = s.byte();
    final counter = s.raw(4);
    if (!s.done || sig.length != 64) throw SshSigException('bad signature blob');
    if (flags & 0x01 == 0) throw SshSigException('user presence not asserted');

    // Data covered by SSHSIG.
    final toSign = BytesBuilder()
      ..add(_magic)
      ..add(_str(ns))
      ..add(_str(reserved))
      ..add(_str(utf8.encode(hashAlg)))
      ..add(_str(digest));
    // Data actually signed by the FIDO authenticator.
    final signed = BytesBuilder()
      ..add(crypto.sha256.convert(utf8.encode(app)).bytes)
      ..addByte(flags)
      ..add(counter)
      ..add(crypto.sha256.convert(toSign.toBytes()).bytes);

    final ok = await Ed25519().verify(
      signed.toBytes(),
      signature: Signature(sig, publicKey: SimplePublicKey(pubKey, type: KeyPairType.ed25519)),
    );
    if (!ok) throw SshSigException('signature mismatch');
    return signer;
  }

  static Uint8List _dearmor(String armored) {
    final lines = armored.replaceAll('\r', '').split('\n').map((l) => l.trim()).toList();
    final start = lines.indexOf('-----BEGIN SSH SIGNATURE-----');
    final end = lines.indexOf('-----END SSH SIGNATURE-----');
    if (start < 0 || end <= start) throw SshSigException('armor');
    return base64.decode(lines.sublist(start + 1, end).join());
  }

  static List<int> _str(List<int> b) {
    final len = b.length;
    return [(len >> 24) & 0xff, (len >> 16) & 0xff, (len >> 8) & 0xff, len & 0xff, ...b];
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}

class SshSigException implements Exception {
  final String reason;
  SshSigException(this.reason);
  @override
  String toString() => 'SshSigException: $reason';
}

class _Reader {
  final Uint8List _b;
  int _p = 0;
  _Reader(List<int> b) : _b = Uint8List.fromList(b);

  bool get done => _p == _b.length;

  List<int> raw(int n) {
    if (_p + n > _b.length) throw SshSigException('truncated');
    final out = _b.sublist(_p, _p + n);
    _p += n;
    return out;
  }

  int byte() => raw(1)[0];

  int u32() {
    final b = raw(4);
    return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
  }

  List<int> string() {
    final n = u32();
    if (n > 1 << 20) throw SshSigException('length');
    return raw(n);
  }
}
