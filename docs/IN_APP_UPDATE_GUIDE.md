# Hướng Dẫn Hệ Thống In-App APK Update & Quản Trị Khóa OTA — Paws Music

Tài liệu này mô tả kiến trúc, quy trình ký số **Ed25519**, luân chuyển/thu hồi khóa OTA và quy trình xử lý sự cố/rollback cho ứng dụng **Paws Music** (`com.example.paws_music`) trên kênh phân phối **GitHub Releases + `update/manifest.json`** (theo [`ADR-001`](decisions/ADR-001-APPLICATION-IDENTITY.md)).

---

## A. Cấu Hình Hệ Thống & Bảo Mật Cập Nhật

### 1. Repository, URL Manifest & Allowlist
- **Repository GitHub:** `https://github.com/quocdv-cat/paws_music`
- **File manifest chuẩn:** [`update/manifest.json`](../update/manifest.json)
- **URL mặc định trong app (`AppUpdateService.defaultManifestUrl`):**
  ```
  https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json
  ```
- **Fail-closed URL & TLS Validation (`UpdateManifest.isValidUpdateUrl`):**
  - Chỉ chấp nhận `HTTPS` cổng mặc định (`443`), không chứa `userInfo`, không dùng URL shortener, không chứa path traversal (`..`, `%2e`, `%2f`, `\`).
  - Host cho phép: `github.com` và `raw.githubusercontent.com` (bắt buộc prefix `/quocdv-cat/paws_music/`), `api.github.com` (bắt buộc prefix `/repos/quocdv-cat/paws_music/`), `objects.githubusercontent.com`, `release-assets.githubusercontent.com`.
  - Mọi HTTP redirect (tối đa `5` hop) đều được kiểm tra lại theo đúng allowlist trước khi gửi request tiếp.
  - Ở bản **Release** (`kReleaseMode == true`), app luôn cố định dùng `defaultManifestUrl`, bắt buộc `requireManifestSignature = true`, và bỏ qua khóa `--dart-define` (`OtaKeyRing.production()` chỉ tin cậy `OtaKeyRing.pinnedProductionKeys` biên dịch trong binary).

### 2. Schema `update/manifest.json` (`schemaVersion: 1` + Ed25519)
```json
{
  "schemaVersion": 1,
  "versionCode": 16,
  "versionName": "1.8.4",
  "minimumSupportedVersionCode": 1,
  "downloadUrl": "https://github.com/quocdv-cat/paws_music/releases/download/v1.8.4/app-release.apk",
  "sha256": "64_HEX_CHARACTERS_UPPERCASE_OR_LOWERCASE",
  "fileSize": 78278794,
  "releaseDate": "2026-12-15",
  "expiresAt": "2027-03-15T00:00:00Z",
  "changelog": [
    "Mô tả thay đổi 1",
    "Mô tả thay đổi 2"
  ],
  "signatureAlgorithm": "ed25519",
  "signingKeyId": "paws-ota-2026-01",
  "manifestSignature": "<Base64-Ed25519-Signature>"
}
```
Trong đó:
- `schemaVersion` *(int, `1`)*: Phiên bản schema manifest được hỗ trợ.
- `versionCode` *(int > 0)*: Số build trong `pubspec.yaml`. App **chỉ so sánh số nguyên `versionCode`** và lưu ngưỡng `maxSeenVersionCode` trong `SharedPreferences` để từ chối replay manifest cũ hơn.
- `minimumSupportedVersionCode` *(int, `1 <= min <= versionCode`)*: Ngưỡng tối thiểu; nếu `currentVersionCode < minimumSupportedVersionCode`, hộp thoại chuyển sang **cập nhật bắt buộc**.
- `expiresAt` *(UTC ISO-8601 `YYYY-MM-DDTHH:MM:SSZ`, tối đa **90 ngày** kể từ `releaseDate`)*: Giới hạn thời gian hiệu lực của chữ ký manifest chống tấn công đóng băng/replay dài hạn.
- `signatureAlgorithm`, `signingKeyId`, `manifestSignature`: Siêu dữ liệu và chữ ký Ed25519 phủ lên chuỗi canonical JSON tiền tố `PAWS_MUSIC_OTA_MANIFEST_V1\n` (`OtaCanonicalPayload`).

### 3. Khóa Ký APK Production vs Khóa Ký OTA Manifest
Hai lớp khóa tách biệt độc lập:
1. **APK/AAB Signing Certificate (Android OS & `MainActivity.verifyApkInternal`):**
   - Keystore `.jks` lưu **ngoài repository** (cục bộ qua `android/key.properties` hoặc GitHub Secrets trong môi trường deployment `production-release` của [`.github/workflows/android-release.yml`](../.github/workflows/android-release.yml)).
   - Chứng thư production được ghim cứng SHA-256 trong CI:
     `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`.
   - Gradle chặn build `release` nếu thiếu keystore (không fallback về debug key). Workflow CI từ chối chạy nếu tồn tại `android/key.properties` trong workspace và kiểm tra đồng nhất chữ ký giữa `app-release.apk` (`apksigner`) và `app-release.aab` (`jarsigner`/`keytool`).
2. **OTA Manifest Signing Key (Ed25519 — `OtaKeyRing`):**
   - Private seed (`.ed25519.key`) **tuyệt đối không đưa vào Git repository** (lưu offline ở thư mục bảo mật ngoài repo).
   - Khóa public hiện hành được ghim trong `lib/core/services/update/ota_manifest_verifier.dart`:
     - `keyId`: `paws-ota-2026-01`
     - `publicKeyBase64`: `ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=`

---

## B. Quy Trình Phát Hành Bản Cập Nhật Chuẩn

1. **Hoàn thiện code & kiểm thử:** Đảm bảo `flutter analyze --no-pub`, `flutter test --no-pub -j 2` và `./gradlew :app:testDebugUnitTest` đều **PASS**.
2. **Tăng `versionName+versionCode`** trong `pubspec.yaml` (ví dụ `1.8.4+16`) — giữ nguyên `applicationId = "com.example.paws_music"` theo [`ADR-001`](decisions/ADR-001-APPLICATION-IDENTITY.md).
3. **Build & xác minh APK/AAB ký production:**
   - **Cách ưu tiên (CI):** Push tag `v1.8.4` (`git tag -a v1.8.4 -m "Paws Music v1.8.4" && git push origin v1.8.4`) để [`.github/workflows/android-release.yml`](../.github/workflows/android-release.yml) chạy trong deployment environment `production-release`, xác minh pinned cert SHA-256 `1d8fce67...2274`, tạo `SHA256SUMS.txt` và tải tài sản lên GitHub Release.
   - **Lấy `sha256` và `fileSize` chính xác của đúng file `app-release.apk` trên GitHub Release:**
     ```powershell
     Get-FileHash build\app\outputs\flutter-apk\app-release.apk -Algorithm SHA256
     (Get-Item build\app\outputs\flutter-apk\app-release.apk).Length
     ```
4. **Cập nhật nội dung thô `update/manifest.json`:** Điền `versionCode`, `versionName`, `minimumSupportedVersionCode`, `downloadUrl`, `sha256`, `fileSize`, `releaseDate` (`YYYY-MM-DD`) và `changelog`.
5. **Ký Ed25519 offline bằng `tool/sign_ota_manifest.dart`:**
   ```powershell
   dart run tool/sign_ota_manifest.dart sign `
     --manifest update/manifest.json `
     --private-key C:\secure-keys\paws-ota-2026-01.ed25519.key `
     --key-id paws-ota-2026-01 `
     --expires-at 2027-03-15T00:00:00Z
   ```
   - Nếu bỏ qua `--expires-at`, công cụ tự đặt `expiresAt = releaseDate + 90 ngày` (mức tối đa cho phép theo `UpdateManifest.maxManifestValidityDays = 90`) và tự chạy bước kiểm chứng `requireExpiresAt: true`.
6. **Xác minh lại manifest đã ký bằng public key:**
   ```powershell
   dart run tool/sign_ota_manifest.dart verify `
     --manifest update/manifest.json `
     --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" `
     --key-id paws-ota-2026-01
   ```
7. **Commit & push `update/manifest.json`** lên nhánh `main` (chỉ commit sau khi `downloadUrl` trên GitHub Releases đã sẵn sàng tải).

---

## C. Quy Trình Chuẩn (SOP): Luân Chuyển Khóa (Key Rotation) 2 Nhịp

Mục tiêu: Chuyển sang cặp khóa Ed25519 mới mà không làm các máy đang cài phiên bản cũ bị mất khả năng tự cập nhật.

1. **Sinh cặp khóa mới ngoài repository:**
   ```powershell
   dart run tool/sign_ota_manifest.dart generate-key `
     --out-dir C:\secure-keys `
     --key-id paws-ota-2026-02
   ```
   Lưu lại `<out-dir>\paws-ota-2026-02.ed25519.key` an toàn và ghi nhận `publicKeyBase64` in ra màn hình.
2. **Bản phát hành chuyển tiếp `vN` (Dual-Key Trust Window):**
   - Trong `lib/core/services/update/ota_manifest_verifier.dart`, thêm khóa mới vào `OtaKeyRing.pinnedProductionKeys` **bên cạnh** khóa cũ (`paws-ota-2026-01` + `paws-ota-2026-02`). Có thể gắn `notBefore` / `notAfter` nếu muốn giới hạn cửa sổ khóa cũ.
   - Phát hành APK `vN`, nhưng ký `update/manifest.json` của bản `vN` **bằng khóa cũ (`paws-ota-2026-01`)** để tất cả người dùng từ `vN-1` trở về trước nâng cấp lên được `vN`.
3. **Bản phát hành kế tiếp `vN+1` (Switch Signing Key):**
   - Sau khi đã có `vN` (tin cậy cả 2 khóa), phát hành `vN+1` với `minimumSupportedVersionCode` (hoặc sau khi đa số người dùng đã lên `vN`), ký `update/manifest.json` bằng **khóa mới (`paws-ota-2026-02`)**.
   - Chỉ gỡ khóa cũ khỏi `pinnedProductionKeys` khi không còn hỗ trợ OTA trực tiếp cho các client trước `vN` (khi đó đặt `minimumSupportedVersionCode` từ `vN` trở lên hoặc thu hồi khóa cũ).

---

## D. Quy Trình Khẩn Cấp: Thu Hồi Khóa Bị Lộ (Emergency Key Revocation)

Nếu phát hiện private key (ví dụ `paws-ota-2026-01`) có nguy cơ bị lộ:

1. **Sinh khóa thay thế ngay lập tức** bằng `tool/sign_ota_manifest.dart generate-key --out-dir ... --key-id <new-key-id>` và xóa/cô lập file `.ed25519.key` bị lộ.
2. **Cập nhật `OtaKeyRing` trong `lib/core/services/update/ota_manifest_verifier.dart`:**
   - Thêm `<new-key-id>` vào `pinnedProductionKeys`.
   - Thêm ID khóa bị lộ (`'paws-ota-2026-01'`) vào:
     ```dart
     static const Set<String> revokedProductionKeyIds = <String>{
       'paws-ota-2026-01',
     };
     ```
   *(Mọi manifest ký bằng khóa nằm trong `revokedProductionKeyIds` hoặc có `OtaSigningPublicKey.isRevoked == true` sẽ bị từ chối fail-closed với mã `key_revoked`.)*
3. **Phát hành khẩn cấp bản vá (`vN+1`)** và ký `update/manifest.json` bằng `<new-key-id>`.
   - *Lưu ý vận hành:* Các client cũ chưa cập nhật lên bản có danh sách thu hồi mới vẫn chỉ tin khóa cũ — nếu khóa bị lộ và `update/manifest.json` chưa thể ký an toàn cho client cũ, phát hành GitHub Release mới để người dùng cài tay APK đã ký bằng release certificate (`1d8fce67...2274`) một lần để đồng bộ keyring mới.

---

## E. Quy Trình Rollback Khi Bản Phát Hành Gặp Lỗi (Bad-Release Rollback SOP)

Android `PackageManager`, `MainActivity.verifyApkInternal` và cơ chế chống hạ cấp `maxSeenVersionCode` (`AppUpdateService`) **không cho phép hạ cấp xuống `versionCode` nhỏ hơn**. Do đó, rollback OTA chuẩn phải thực hiện theo cơ chế **Roll-Forward**:

1. **Ngừng phân phối ngay lập tức (trong < 5 phút):**
   - Nếu bản lỗi `vX` chưa được nhiều người tải: xóa/gỡ release `vX` trên GitHub Releases **hoặc** tạm thời cập nhật `update/manifest.json` trỏ về bản ổn định trước đó chỉ khi cần ngăn cài đặt mới *(lưu ý: các máy đã thấy manifest `vX` trong `maxSeenVersionCode` sẽ từ chối `versionCode < X`, và các máy đã cài `vX` không thể cài đè `versionCode` thấp hơn)*.
2. **Khắc phục nhanh bằng Roll-Forward `vX+1` (khuyến nghị chuẩn):**
   - Dùng `git revert <bad-commit>` trên nhánh `main` (hoặc hotfix trực tiếp), giữ mã ổn định của bản `vX-1`.
   - Tăng `versionCode` lên **`X + 1`** (và `versionName` ví dụ `1.8.5`) trong `pubspec.yaml`.
   - Chạy CI `Android Release`, ký `update/manifest.json` mới cho `versionCode = X + 1` (với `--expires-at` $\le$ 90 ngày) và push lên `main`.
   - Cả người dùng đang ở bản cũ `vX-1` lẫn người dùng lỡ nâng lên bản lỗi `vX` đều nâng cấp an toàn lên `vX+1` giữ nguyên dữ liệu Drift SQLite.

---

## F. Gia Hạn Manifest Định Kỳ (90 Ngày)

- `UpdateManifest.fromJson` và `Ed25519ManifestVerifier` từ chối mọi manifest có `expiresAt > releaseDate + 90 ngày` (`expires_at_exceeds_policy`) hoặc `now.toUtc().isAfter(expiresAt)` (`manifest_expired`).
- Ngay cả khi chưa có tính năng mới, maintainer phải ký làm mới `update/manifest.json` trước mốc hết hạn `expiresAt` (khuyến nghị gia hạn trước 14 ngày).

---

## G. Khắc Phục Sự Cố Thường Gặp

1. **`manifest_expired` / `expires_at_exceeds_policy`:** Kiểm tra đồng hồ thiết bị có đúng UTC không, và đảm bảo `expiresAt` trong `update/manifest.json` không vượt quá `90` ngày kể từ `releaseDate`.
2. **`missing_expires_at`:** Verifier bật `requireExpiresAt: true` nhưng `update/manifest.json` thiếu `expiresAt`. Ký lại manifest bằng `tool/sign_ota_manifest.dart sign`.
3. **Lỗi `Rollback rejected` (`versionCode < maxSeenVersionCode`):** Client đã từng thấy manifest `versionCode` cao hơn trước đó; chỉ được phát hành `versionCode` bằng hoặc lớn hơn `maxSeenVersionCode` (xem mục **E**).
4. **`checksumMismatch`:** Mã `sha256` hoặc `fileSize` trong `update/manifest.json` không khớp đúng binary trên GitHub Releases (tránh nhầm giữa bản build local và bản build bởi CI).
5. **`incompatibleApk`:** APK mới bị đổi `applicationId` khỏi `com.example.paws_music` hoặc không ký bằng production cert SHA-256 `1d8fce67...2274`.
6. **`unknown_key_id` / `key_revoked`:** `signingKeyId` trong `manifest.json` không tồn tại trong `OtaKeyRing.pinnedProductionKeys` của client hoặc đã bị đưa vào `revokedProductionKeyIds`.
