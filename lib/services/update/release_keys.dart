/// Trusted release-manifest signing keys (public keys of FIDO
/// security keys, created with
/// `ssh-keygen -t ed25519-sk -O resident -O application=ssh:bilytv`).
///
/// Release builds refuse to start without at least one key
/// (checked by the release build). Public keys only; never put secrets here.
const List<String> kReleaseSigningKeys = <String>[
];

/// SSHSIG namespace for release manifests (git tags use "git").
const String kReleaseSigNamespace = 'bilytv-release';

/// FIDO application string bound into the keys.
const String kReleaseSigApplication = 'ssh:bilytv';
