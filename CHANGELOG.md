# Changelog

Modified from [Hyper-Beast/BiliTV](https://github.com/Hyper-Beast/BiliTV) @ 01d324a (MIT).

## v6
- Comments: read-only comment view from the player control bar. The video keeps playing in the top third; up/down scrolls, OK expands replies, left/right switches hot/newest, Back returns to full screen.
- Card preview (Interface settings, off by default): after 1.5 s of focus a video card shows thumbnails or a muted 360P clip; history cards resume where you left off. A single shared preview player is always released before the main player or a live stream starts; preview pauses itself for 30 minutes if the API starts rate-limiting.
- Default quality (Playback settings, 1080P by default) now works as a real cap: the manifest only contains the chosen codec at or below the chosen quality, so the player can still step down on slow networks but never goes above it. Switching quality in the player now actually changes the stream. Automatic codec choice is HEVC then H.264.
- Volume balance (off by default): uses Bilibili loudness data to turn loud videos down to about -20 LUFS (never up); videos without data and live streams get a fixed -6 dB.
- Search: voice input (system speech recognizer, no microphone permission) and system keyboard input; queries and suggestions are converted to Simplified Chinese before sending while the search box and history stay Traditional (OpenCC table, Apache-2.0).
- Player: text labels on the control bar, autoplay toggle in the in-player settings, remote play/pause/fast-forward/rewind keys.
- Fixes: single-file (durl) videos play again; closest-quality pick no longer chooses the farthest one; uploader panel is filled when opened from search or autoplay; all API requests time out after 10 s; empty search is ignored.
- Less work while playing: the player screen no longer rebuilds 10 times per second when no progress UI is visible.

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
