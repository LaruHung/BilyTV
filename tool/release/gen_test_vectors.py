#!/usr/bin/env python3
"""Generate synthetic sk-ssh-ed25519 SSHSIG test vectors (software key that
mimics a FIDO authenticator, per OpenSSH PROTOCOL.sshsig / PROTOCOL.u2f).
Test-only: these keys are NOT trusted by release builds."""
import base64, hashlib, json, struct, sys
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization

SK = b"sk-ssh-ed25519@openssh.com"

def s(b): return struct.pack(">I", len(b)) + b

def pubblob(pk, app): return s(SK) + s(pk) + s(app)

def sign(priv, app, msg, ns, flags=0x01, counter=7, hash_alg=b"sha512"):
    pk = priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    h = hashlib.sha512(msg).digest() if hash_alg == b"sha512" else hashlib.sha256(msg).digest()
    to_sign = b"SSHSIG" + s(ns) + s(b"") + s(hash_alg) + s(h)
    data = hashlib.sha256(app).digest() + bytes([flags]) + struct.pack(">I", counter) + hashlib.sha256(to_sign).digest()
    sig = priv.sign(data)
    sigblob = s(SK) + s(sig) + bytes([flags]) + struct.pack(">I", counter)
    blob = b"SSHSIG" + struct.pack(">I", 1) + s(pubblob(pk, app)) + s(ns) + s(b"") + s(hash_alg) + s(sigblob)
    b64 = base64.b64encode(blob).decode()
    lines = [b64[i:i+70] for i in range(0, len(b64), 70)]
    return "-----BEGIN SSH SIGNATURE-----\n" + "\n".join(lines) + "\n-----END SSH SIGNATURE-----\n"

def authorized(priv, app, comment):
    pk = priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return SK.decode() + " " + base64.b64encode(pubblob(pk, app)).decode() + " " + comment

seed_a = hashlib.sha256(b"bilytv-test-key-A").digest()
seed_x = hashlib.sha256(b"bilytv-test-key-untrusted").digest()
a = Ed25519PrivateKey.from_private_bytes(seed_a)
x = Ed25519PrivateKey.from_private_bytes(seed_x)
APP = b"ssh:bilytv"; NS = b"bilytv-release"
manifest = json.dumps({"schema": 1, "packageName": "io.github.laruhung.bilytv", "versionCode": 99,
    "versionName": "9.9.9", "apkUrl": "https://github.com/LaruHung/BilyTV/releases/download/v9.9.9/BilyTV-9.9.9.apk",
    "apkSha256": "0" * 64, "apkSize": 123456, "notes": "測試"}, ensure_ascii=False).encode()

def wrap(payload, sig): return json.dumps({"payload": base64.b64encode(payload).decode(), "signature": sig})

out = {
  "trusted": [authorized(a, APP, "test-A")],
  "valid": wrap(manifest, sign(a, APP, manifest, NS)),
  "valid_sha256": wrap(manifest, sign(a, APP, manifest, NS, hash_alg=b"sha256")),
  "tampered": wrap(manifest.replace(b"9.9.9", b"6.6.6"), sign(a, APP, manifest, NS)),
  "wrong_namespace": wrap(manifest, sign(a, APP, manifest, b"git")),
  "no_user_presence": wrap(manifest, sign(a, APP, manifest, NS, flags=0x00)),
  "untrusted_key": wrap(manifest, sign(x, APP, manifest, NS)),
  "wrong_application": wrap(manifest, sign(a, b"ssh:other", manifest, NS)),
}
json.dump(out, sys.stdout, ensure_ascii=False, indent=1)
