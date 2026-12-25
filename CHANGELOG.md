# Changelog

Modified from [Hyper-Beast/BiliTV](https://github.com/Hyper-Beast/BiliTV) @ 01d324a (MIT).

## v5
- New application id `io.github.laruhung.bilytv` and a new release signing key. Android treats it as a different app: uninstall the old BilyTV, install v5 and sign in again. Older installs no longer receive updates.
- Update manifests can be signed with either of two security keys.

## v4
- Code cleanup: commented-out debug output and an unused font removed.

## v3 (first public release)
- Renamed to BilyTV; single integer versions (vN); armeabi-v7a only.
- Signed in-app update via GitHub Releases: update manifest signed with a FIDO Security Key (SSHSIG), APK checked for SHA-256, package name, higher versionCode and identical signing certificate before the system installer is shown.
- Player releases the decoder immediately on exit; lazy tab loading, lighter startup, bounded caches.

## 1.2.2 (2026-12-06)

### Security / privacy
- Player no longer sends the login cookie to media CDNs; DASH manifest emits HTTPS-only URLs with full XML escaping.
- LAN management web UI / plugin REST API removed; MPD server is loopback-only, random port, per-playback token path, GET/HEAD, Host check, no CORS.
- Upstream in-app updater removed (no storage permissions, no FileProvider); replaced by the signed updater in v3.
- Own application id, own release signing (kept outside the repo), not debuggable, R8 enabled.
- Cleartext traffic only to 127.0.0.1; app data excluded from backup and device transfer.
- Login session stored in Keystore-backed encrypted storage; serialized writes, account generations, tombstone logout.
- SponsorBlock (third-party BVID lookups) removed.
- Logging: warnings/errors by default, optional verbose mode, redaction, 2×512 KB rotating file.

### Fixes
- Device `buvid3/buvid4` obtained from the official fingerprint endpoint and sent with API requests (fixes "failed to get video info" from history, risk-control HTML responses).
- Dynamic feed: video-only request and type-tolerant parsing.
- Home category tabs: `dynamic/region` (now 404) replaced with `newlist`.
- Followed live rooms: three fallback endpoints with normalized fields.

### Features / changes
- "My Favorites" tab (folders + paged videos).
- Traditional Chinese UI.
- Minimalist splash / launcher icon / TV banner (generated; Poppins, SIL OFL); 6 MB 4K splash video removed.
- Single APK with armeabi-v7a + arm64-v8a (v3: armeabi-v7a only).
- Build: Gradle 9.5 / AGP 9.3.1 / Kotlin 2.4.20; JDK 21 required.
