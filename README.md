# BilyTV 📺

專為 Android TV 設計的 bilibili 第三方用戶端，修改自 [Hyper-Beast/BiliTV](https://github.com/Hyper-Beast/BiliTV)。
A third-party bilibili client for Android TV, forked from [Hyper-Beast/BiliTV](https://github.com/Hyper-Beast/BiliTV).

重點是安全強化、啟動輕量化，以及在低階電視盒上也能順暢使用。
It focuses on security hardening, a lightweight startup, and smooth performance on low-end TV devices.

**⬇️ 下載最新版：[Releases](https://github.com/LaruHung/BilyTV/releases/latest)**
**⬇️ Download the latest version: [Releases](https://github.com/LaruHung/BilyTV/releases/latest)**

### 📸 截圖
### 📸 Screenshots

> 以下截圖取自原專案，介面為簡體中文、側欄分頁較少；BilyTV 的版面相同，但介面文字為繁體中文、圖示也不同。
> These screenshots are from the original project and show its Simplified Chinese interface with fewer sidebar tabs. BilyTV has the same layout, but its interface is in Traditional Chinese and uses a different icon.

<img width="1193" height="666" alt="首頁 Home" src="https://github.com/user-attachments/assets/7d779704-6709-49a3-957a-4253403bd71e" />
<img width="1203" height="668" alt="畫面 Screen" src="https://github.com/user-attachments/assets/b6784e77-96c5-40da-b567-9e8c6574b704" />
<img width="1069" height="569" alt="畫面 Screen" src="https://github.com/user-attachments/assets/209de939-bc94-4dc3-a8fd-1d9c57c4378d" />
<img width="1080" height="558" alt="畫面 Screen" src="https://github.com/user-attachments/assets/aeb84e09-7388-4ab6-b9be-b0da0340ddde" />

---

## ✨ 與原版的差別
## ✨ What's different from the original

- **啟動輕量化**：分頁第一次開啟時才載入，開機只做必要的初始化。
  **Lightweight startup**: tabs load only when first opened, and startup runs only the essential initialization.
- **低階硬體優化**：圖片記憶體與快取設有上限，離開影片時立即釋放播放器，修正多處記憶體洩漏。
  **Optimized for low-end hardware**: capped image memory and cache, the player is released immediately when you leave a video, and several memory leaks are fixed.
- **簽章驗證的 App 內更新**：只接受以實體安全金鑰簽章的更新資訊，安裝前再核對檔案雜湊、套件名稱、版本號與 APK 簽章。
  **Signature-verified in-app updates**: only update information signed with a hardware security key is accepted, and the file hash, package name, version and APK signature are checked before installing.
- **安全強化**：播放器不會把登入 Cookie 送到 CDN，移除區域網路管理介面，登入資料以 Android Keystore 加密保存。
  **Security hardening**: the player never sends your login cookie to CDNs, the LAN management interface is removed, and login data is encrypted with the Android Keystore.
- **繁體中文介面**，並移除第三方的空降助手（SponsorBlock）服務。
  **Traditional Chinese interface**, with the third-party SponsorBlock service removed.

## 🎬 功能
## 🎬 Features

- 首頁推薦、熱門與分區瀏覽，可自訂分區順序。
  Home recommendations, trending and category browsing, with customizable category order.
- 動態、觀看歷史、我的收藏、直播。
  Following feed, watch history, favorites and live streams.
- 搜尋：遙控器鍵盤、語音或系統鍵盤輸入，繁體輸入自動轉簡體搜尋，並保留搜尋紀錄。
  Search by on-screen keyboard, voice or system keyboard; Traditional input is converted to Simplified for searching, with search history.
- 影片評論（唯讀）：影片縮到上方繼續播，下方瀏覽熱門／最新評論與回覆。
  Read-only comments: the video keeps playing at the top while you browse hot/newest comments and replies.
- 影片卡預覽（可選縮圖輪播或靜音短片），歷史紀錄從上次看到的地方預覽。
  Optional card preview (thumbnails or a muted clip); history cards resume where you left off.
- 手機掃描 QR Code 登入。
  Sign in by scanning a QR code with your phone.
- H.264／H.265／AV1 硬體解碼，可指定偏好的解碼器。
  H.264 / H.265 / AV1 hardware decoding, with a selectable preferred codec.
- 4K／1080P+／1080P／720P 等多種畫質切換，可設定預設畫質上限。
  Multiple quality options such as 4K / 1080P+ / 1080P / 720P, with a default quality cap.
- 音量平衡：依 B 站響度資料把太大聲的影片調小。
  Volume balance: turns loud videos down using Bilibili loudness data.
- 即時彈幕，可調整透明度、字體大小與顯示區域，並可依關鍵字遮蔽。
  Live danmaku (bullet comments) with adjustable opacity, font size and display area, plus keyword blocking.
- 播放進度記憶、自動連播、快轉預覽。
  Resume playback, autoplay next and seek preview.
- 影片過濾：依關鍵字或 UP 主遮蔽不想看的影片。
  Video filter: hide videos by keyword or uploader.
- 完整支援遙控器操作。
  Full remote-control navigation.

## 📦 安裝
## 📦 Installation

**系統需求**：Android TV／Google TV，32 位元 ARM（armeabi-v7a）。多數電視與電視盒都支援。
**Requirements**: Android TV / Google TV with 32-bit ARM (armeabi-v7a) support, which most TVs and TV boxes have.

1. 到 [Releases](https://github.com/LaruHung/BilyTV/releases/latest) 下載 `BilyTV-版本.apk`。
   Download `BilyTV-<version>.apk` from [Releases](https://github.com/LaruHung/BilyTV/releases/latest).
2. 用隨身碟、檔案管理 App 或 adb 安裝到電視上：`adb install BilyTV-<版本>.apk`。
   Install it on your TV with a USB drive, a file manager app, or adb: `adb install BilyTV-<version>.apk`.
3. 開啟 BilyTV，到「我的」分頁用 bilibili 手機 App 掃碼登入。
   Open BilyTV and sign in from the "我的" (Me) tab by scanning the QR code with the bilibili mobile app.

**從 v4 以前升級**：v5 起 App ID 與簽章金鑰都已更換，Android 會把它當成另一個 App，舊版無法自動更新。請先解除安裝舊版，再安裝新版並重新登入。舊版檢查更新時若出現「更新資訊驗證失敗」，屬正常現象。
**Upgrading from v4 or earlier**: v5 uses a new application id and signing key, so Android treats it as a different app and old versions cannot update automatically. Uninstall the old app, install the new one and sign in again. If an old version reports that the update information failed verification, that is expected.

## 🔄 更新與安全
## 🔄 Updates and security

- BilyTV 每天最多自動檢查一次新版，也可以在「設定 → 關於」手動檢查。
  BilyTV checks for a new version at most once a day; you can also check manually in Settings → About.
- 第一次更新前，電視會要求允許 BilyTV「安裝不明來源的應用程式」。
  Before the first update, your TV will ask you to allow BilyTV to install apps from unknown sources.
- 每個版本的更新資訊都以實體安全金鑰簽章，release tag 也有簽章，GitHub 會顯示「Verified」。
  Each release's update information is signed with a hardware security key, and release tags are signed too, so GitHub shows them as "Verified".
- 任何一項驗證不通過，App 都會拒絕安裝。更新驗證方式詳見 [docs/RELEASING.md](docs/RELEASING.md)。
  If any check fails, the app refuses to install the update. See [docs/RELEASING.md](docs/RELEASING.md) for how updates are verified.

## ✅ 已測試裝置
## ✅ Tested devices

- Android TV／Google TV（Android 9–14）
  Android TV / Google TV (Android 9–14)

## 🛠️ 自行編譯
## 🛠️ Building from source

```bash
flutter pub get
flutter build apk --release --target-platform android-arm
```

正式版需要你自己的簽章金鑰，設定方式請見 `android/app/build.gradle.kts` 的說明。
Release builds require your own signing key; see the notes in `android/app/build.gradle.kts`.

## 🙏 致謝與授權
## 🙏 Credits and license

- 本專案修改自 [Hyper-Beast/BiliTV](https://github.com/Hyper-Beast/BiliTV)，原作者 kirin，MIT License。
  This project is a fork of [Hyper-Beast/BiliTV](https://github.com/Hyper-Beast/BiliTV) by kirin, under the MIT License.
- 原版又以 [BiliPai](https://github.com/jay3-yy/BiliPai) 為基礎，在此一併致謝。
  The original was itself based on [BiliPai](https://github.com/jay3-yy/BiliPai); many thanks to its author as well.
- 原作者的 README 保存在 [docs/UPSTREAM_README.md](docs/UPSTREAM_README.md)。
  The original author's README is archived at [docs/UPSTREAM_README.md](docs/UPSTREAM_README.md).
- 授權條款見 [LICENSE](LICENSE)。
  See [LICENSE](LICENSE) for the license terms.

## ⚠️ 免責聲明
## ⚠️ Disclaimer

本專案與原作者及 bilibili 官方無關，僅供學習交流使用，請勿用於商業用途。
This project is not affiliated with the original author or with bilibili, and is intended for learning and personal use only, not for commercial purposes.

影片內容的版權歸 bilibili 及各內容創作者所有。
All video content is copyrighted by bilibili and the respective creators.
