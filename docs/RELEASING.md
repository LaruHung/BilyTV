# BilyTV 更新驗證

BilyTV 的 App 內更新只接受**用實體 Security Key 簽章**的版本說明檔，安裝前還會核對 APK 的 SHA-256、套件名稱、版本號與簽章憑證。

## 信任鏈
1. 電視讀 `https://github.com/LaruHung/BilyTV/releases/latest/download/update.json`。
2. `update.json` = `{"payload": base64(manifest.json), "signature": SSHSIG}`。簽章必須是 `lib/services/update/release_keys.dart` 內任一把 `sk-ssh-ed25519` 公鑰（namespace `bilytv-release`、application `ssh:bilytv`、需觸碰）。
3. manifest 的 APK 網址必須在本 repo 的 releases 底下；大小與 SHA-256 必須一致。
4. Android 回報的套件名稱 `io.github.laruhung.bilytv`、versionCode（必須更大）、簽章憑證（必須與已安裝版本相同）全部吻合，才交給系統安裝程式（一定會出現系統確認畫面）。
5. 每個 release tag 都用同一批 Security Key 以 SSH 簽章（GitHub 顯示 Verified）。
