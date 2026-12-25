/// Trusted release-manifest signing keys (public keys of FIDO
/// security keys, created with
/// `ssh-keygen -t ed25519-sk -O resident -O application=ssh:bilytv`).
///
/// Release builds refuse to start without at least one key
/// (checked by the release build). Public keys only; never put secrets here.
const List<String> kReleaseSigningKeys = <String>[
  // Key A
  'sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIMYnOZlfJHqbO5A+dSzkzWuyHI6W8BMQv5JqCF2pn/e4AAAACnNzaDpiaWx5dHY= BilyTV release A',
  // Key B
  'sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIDxEmPtP64fT5DGIJy4FwllIri0X87DBiWnwQgUUbWWHAAAACnNzaDpiaWx5dHY= BilyTV release B',
];

/// SSHSIG namespace for release manifests (git tags use "git").
const String kReleaseSigNamespace = 'bilytv-release';

/// FIDO application string bound into the keys.
const String kReleaseSigApplication = 'ssh:bilytv';
