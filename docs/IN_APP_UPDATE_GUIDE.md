# Hướng Dẫn Hệ Thống In-App APK Update — Paws Music

Tài liệu này mô tả cấu hình, quy trình phát hành bản cập nhật mới qua **GitHub Releases + `update/manifest.json`**, cơ chế cập nhật bắt buộc và cách xử lý sự cố cho ứng dụng **Paws Music** (`com.example.paws_music`).

---

## A. Cấu hình hệ thống cập nhật

### 1. Repository & URL Manifest mặc định
- **Repository GitHub**: `https://github.com/quocdv-cat/paws_music`
- **File manifest mặc định**: [`update/manifest.json`](../update/manifest.json)
- **URL mặc định trong app** (`AppUpdateService.defaultManifestUrl`):
  ```
  https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json
  ```
- Người dùng/quản trị viên có thể thay đổi URL manifest ngay trong mục **Cài đặt → Cập nhật ứng dụng → URL Manifest cập nhật** (chỉ chấp nhận URL `https://` trực tiếp, không chấp nhận link rút gọn).

### 2. Cấu trúc `update/manifest.json`
```json
{
  "versionCode": 3,
  "versionName": "1.2.0",
  "minimumSupportedVersionCode": 2,
  "downloadUrl": "https://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app-release.apk",
  "sha256": "64_HEX_CHARACTERS_UPPERCASE_OR_LOWERCASE",
  "fileSize": 69360071,
  "releaseDate": "2026-12-10",
  "changelog": [
    "Mô tả thay đổi 1",
    "Mô tả thay đổi 2"
  ]
}
```
Trong đó:
- `versionCode` *(int > 0)*: Số build nguyên (`+3` trong `pubspec.yaml`). App **chỉ so sánh số nguyên `versionCode`**, không so sánh chuỗi `versionName`.
- `versionName` *(String)*: Chuỗi hiển thị cho người dùng (ví dụ `"1.2.0"`).
- `minimumSupportedVersionCode` *(int, `1 <= min <= versionCode`)*: Ngưỡng phiên bản tối thiểu được hỗ trợ. Nếu `currentVersionCode < minimumSupportedVersionCode`, bản cập nhật là **bắt buộc**.
- `downloadUrl` *(HTTPS URL)*: Link tải trực tiếp file APK từ GitHub Releases.
- `sha256` *(64 ký tự hex)*: Mã băm SHA-256 của chính file APK đó để xác minh toàn vẹn trước khi cài đặt.
- `fileSize` *(int > 0, bytes)*: Dung lượng chính xác của file APK (dùng để kiểm tra bộ nhớ trống và hiển thị tiến trình).

### 3. Lưu ý quan trọng về Signing Key (Chữ ký APK)
- `android/app/build.gradle.kts` hiện áp dụng cơ chế **fail-closed release signing**: các bản `release` (`flutter build apk --release`, `flutter build appbundle --release`) **bắt buộc** phải có cấu hình keystore hợp lệ qua file cục bộ `android/key.properties` (`storeFile`, `storePassword`, `keyAlias`, `keyPassword`) hoặc 4 biến môi trường CI (`PAWS_KEYSTORE_PATH`, `PAWS_KEYSTORE_PASSWORD`, `PAWS_KEY_ALIAS`, `PAWS_KEY_PASSWORD`) — tuyệt đối **không fallback sang `debug` signing**.
- Quy tắc bảo mật & duy trì chữ ký cho các bản phát hành dài hạn:
  1. Lưu trữ file keystore production (ví dụ `paws-music-release.jks`) **ngoài thư mục Git repository** và sao lưu an toàn — `.gitignore` / `android/.gitignore` đã chặn `key.properties`, `*.jks`, `*.keystore`, `*.p12`, `*.pfx`, `*.pepk`, `*.pk8`.
  2. Khai báo `android/key.properties` cục bộ (hoặc 4 GitHub Secrets tương ứng cho workflow [`.github/workflows/android-release.yml`](../.github/workflows/android-release.yml)).
  3. Dùng **cùng một production keystore** cho mọi bản phát hành về sau để Android xác nhận chữ ký hợp lệ và giữ nguyên toàn bộ dữ liệu người dùng (Drift SQLite, Playlists, Favorites, Lyrics, Settings).
  4. Luôn kiểm tra chữ ký trước khi phát hành bằng `apksigner verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk`, đảm bảo chứng chỉ **không phải** `CN=Android Debug` và khớp đúng SHA-256 certificate digest đã cố định.
- **Lưu ý chuyển đổi một lần từ các bản cũ (`<= 1.8.1`):** Các bản release phát hành trước khi áp dụng production keystore đã dùng chữ ký `debug` mặc định; người dùng nâng cấp từ bản debug-signed cũ lên bản production-signed mới cần gỡ cài đặt bản cũ một lần duy nhất trước khi cài bản mới. Từ bản production-signed trở đi, mọi bản cập nhật sau đều cài đè mượt mà.

---

## B. Quy trình phát hành bản cập nhật mới (9 bước)

1. **Chỉnh sửa source code** cho tính năng/sửa lỗi mới và kiểm tra test (`dart analyze`, `flutter test`).
2. **Tăng `versionCode` và `versionName`** trong `pubspec.yaml`:
   - Ví dụ từ `version: 1.1.0+2` lên `version: 1.2.0+3` (`versionName = 1.2.0`, `versionCode = 3`).
3. **Build và xác minh chữ ký APK Release** (yêu cầu đã cấu hình `android/key.properties` hoặc `PAWS_KEYSTORE_*` / `PAWS_KEY_*`):
   ```powershell
   flutter build apk --release
   & "$env:LOCALAPPDATA\Android\Sdk\build-tools\37.0.0\apksigner.bat" verify --verbose --print-certs build\app\outputs\flutter-apk\app-release.apk
   ```
   File xuất ra tại: `build/app/outputs/flutter-apk/app-release.apk` (hoặc dùng workflow GitHub Actions `.github/workflows/android-release.yml` khi push tag `v*`). Kiểm tra `apksigner` xác nhận `Verifies` và đúng `certificate SHA-256 digest` production.
4. **Tính mã SHA-256 và lấy `fileSize` chính xác** (trên Windows PowerShell):
   ```powershell
   Get-FileHash build\app\outputs\flutter-apk\app-release.apk -Algorithm SHA256
   (Get-Item build\app\outputs\flutter-apk\app-release.apk).Length
   ```
5. **Upload file `app-release.apk` lên GitHub Releases** với tag tương ứng (ví dụ `v1.2.0`):
   ```bash
   git tag -a v1.2.0 -m "Paws Music v1.2.0"
   git push origin v1.2.0
   gh release create v1.2.0 build/app/outputs/flutter-apk/app-release.apk --title "Paws Music v1.2.0"
   ```
6. **Cập nhật `update/manifest.json`** với đúng `versionCode`, `versionName`, `minimumSupportedVersionCode`, `downloadUrl`, `sha256`, `fileSize`, `releaseDate` và `changelog`.
7. **Commit & push `update/manifest.json`** lên nhánh `main` của repository:
   ```bash
   git add pubspec.yaml update/manifest.json
   git commit -m "chore(release): update manifest for v1.2.0"
   git push origin main
   ```
8. **Kiểm tra lại URL manifest**: Mở `https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json` đảm bảo trả về JSON hợp lệ và `downloadUrl` tải được trực tiếp.
9. **Người dùng nhận cập nhật**: Khi mở app hoặc nhấn **Kiểm tra cập nhật** trong Cài đặt, app tự phát hiện bản mới, tải APK về cache nội bộ, xác minh SHA-256 + package/signature, và mở trình cài đặt Android để cài đè giữ nguyên dữ liệu.

---

## C. Cấu hình cập nhật tùy chọn vs Cập nhật bắt buộc

| Tình huống | `current` | `versionCode` | `minimumSupportedVersionCode` | Hành vi trong app |
| :--- | :---: | :---: | :---: | :--- |
| **Đã mới nhất** | `3` | `3` | `1` | Hiển thị *"Bạn đang sử dụng phiên bản mới nhất"*. |
| **Cập nhật tùy chọn** | `2` | `3` | `2` | Hiện dialog với nút **Cập nhật ngay** và **Để sau**; cho phép hủy khi đang tải. |
| **Cập nhật bắt buộc** | `1` | `3` | `2` | Hiện nhãn **Cập nhật bắt buộc**, ẩn nút **Để sau** và **Hủy**; không cho đóng dialog bằng nút Back. |

> **An toàn khi mất mạng / lỗi server**: Nếu `isMandatory = true` nhưng bước kiểm tra hoặc tải xuống gặp lỗi mạng, dialog vẫn cho phép **Thử lại** hoặc đóng lỗi để không khóa chết app vĩnh viễn khi GitHub tạm thời gián đoạn.

---

## D. Khắc phục lỗi thường gặp

1. **Không kiểm tra được phiên bản (`noInternet` / `timeout` / `manifestNotFound`)**
   - Kiểm tra kết nối Internet trên điện thoại.
   - Đảm bảo `update/manifest.json` đã được push lên đúng nhánh `main` và URL là `https://raw.githubusercontent.com/...`.
2. **Không tải được APK (`downloadFailed` / `downloadInterrupted`)**
   - Kiểm tra tên file asset trên GitHub Releases có khớp chính xác với `downloadUrl` trong `manifest.json` (ví dụ `app-release.apk`).
   - Nếu dung lượng máy còn dưới `fileSize + 20 MB`, app sẽ báo thiếu dung lượng (`insufficientStorage`).
3. **SHA-256 không khớp (`checksumMismatch`)**
   - File APK bị hỏng khi truyền tải hoặc người phát hành quên cập nhật mã `sha256` trong `manifest.json` sau khi build lại APK.
   - App tự động xóa file APK lỗi; hãy tính lại `Get-FileHash` của đúng file đã upload lên Release và cập nhật `manifest.json`.
4. **Android không cho phép cài APK (`awaitingPermission`)**
   - Trên Android 8.0+, nhấn **Mở Cài đặt** trong dialog để bật **"Cho phép từ nguồn này"** cho Paws Music, sau đó quay lại app — app sẽ tự tiếp tục mở bộ cài đặt.
5. **APK không tương thích (`incompatibleApk` - package name / signature)**
   - Xảy ra nếu APK mới có `applicationId` khác `com.example.paws_music` hoặc được ký bằng keystore khác với bản đang cài trên máy.
   - Đảm bảo **không đổi `applicationId`** và luôn ký bằng **cùng một keystore**.
6. **Lỗi Android: *"App not installed as package conflicts with an existing package"***
   - Nguyên nhân: Bản trên máy được ký bằng key khác (ví dụ debug key từ máy tính A) còn bản mới ký bằng key khác (máy tính B hoặc release keystore mới). Cần giữ thống nhất một signing key ngay từ đầu.
7. **VersionCode không tăng**
   - Nếu `manifest.versionCode <= currentVersionCode`, app coi là đang ở bản mới nhất. Nếu APK thực tế có `versionCode` thấp hơn hoặc không khớp với `manifest.versionCode`, bước `verifyApkPackage` sẽ chặn để tránh hạ cấp sai phiên bản.
8. **Người dùng hủy cài đặt trên màn hình hệ thống Android**
   - Khi người dùng bấm *Cancel* trên Android Package Installer rồi quay lại app, trạng thái chuyển về `updateCancelled`, giữ nguyên file APK đã xác minh để người dùng nhấn **Cài đặt ngay** mà không phải tải lại.
9. **Cập nhật xong nhưng không mở được ứng dụng**
   - Kiểm tra `flutter build apk --release` trên đúng thiết bị/ABI (`arm64-v8a` / `universal`), kiểm tra `adb logcat` cho Drift migration (`schemaVersion` trong `AppDatabase`) đảm bảo mọi bảng/cột mới đều có bước `onUpgrade` an toàn.
