# Báo Cáo Hoàn Thiện Tiến Độ Wave 0 — Paws Music

- **Ngày báo cáo:** `2026-12-10`
- **Repository / Nhánh:** `quocdv-cat/paws_music` (`main`)
- **Commit mới nhất đã đẩy lên `origin/main`:** `5bb99175af5e1e25575774a7a2b6e9fcb7c71ba8` *(sau commit tài liệu `fe246c1`)*
- **Trạng thái Wave 0:** **`PARTIALLY COMPLETED` (6/8 findings đã đóng hoàn toàn; chỉ còn duy nhất 1 blocker vận hành tại thời điểm cắt bản `v1.8.4`)**

---

## 1. Tổng Quan Những Gì Đã Hoàn Thiện

Sau các bước kiểm chứng độc lập, đẩy code lên GitHub và chạy thực tế trên CI + thiết bị thật, **Wave 0** đã hoàn tất **6/8 findings** (`2 ACCEPTED_RISK` + `4 VERIFIED`), giải quyết dứt điểm 2 trong 3 blocker bắt buộc:

- **Định danh ứng dụng (`PROD-01`, `P3-3`):** Đóng ở trạng thái **`ACCEPTED_RISK`** theo [`ADR-001-APPLICATION-IDENTITY.md`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) (giữ `com.example.paws_music` cho kênh GitHub APK + OTA; chặn phát hành Google Play nếu chưa chuyển đổi theo Option B).
- **Ổn định kiểm thử tự động (`PROD-03`):** **`VERIFIED`** trên cả Windows (`3/3` lần chạy liên tiếp `329/329` PASS) và Linux `Android CI` ([`#48502561720`](https://github.com/quocdv-cat/paws_music/actions/runs/48502561720)).
- **Bật R8, ký số production & kiểm tra chéo APK/AAB (`PROD-02`, `P1-1`, `P2-6`):** **`VERIFIED`** toàn phần qua GitHub Actions `Android Release` dry-run ([`#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128)) và kiểm thử tương tác trực tiếp trên máy thật `BAB00016546`.
- **Chính sách thời hạn OTA `expiresAt` $\le$ 90 ngày (`PROD-05`, `P1-2`):** **`FIXED_PENDING_TEST`** — toàn bộ code Stage 1, CLI ký manifest (`+90d`), cờ `requireExpiresAt`, và 4 bài test bảo mật đã hoàn thiện; giữ nguyên `requireExpiresAt: false` trên bản `1.8.3` hiện tại để tương thích ngược, chờ Stage 2 khi phát hành `v1.8.4`.

---

## 2. Bảng Trạng Thái & Bằng Chứng Thực Tế Wave 0

| Finding ID | Mức độ | Trạng thái mới | Bằng chứng xác minh thực tế |
| :--- | :---: | :---: | :--- |
| **`PROD-01`** | `P0` | **`ACCEPTED_RISK`** | [`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) được maintainer phê duyệt (`Option A`); `com.example.paws_music` đồng nhất từ Gradle đến OTA test (`5bb9917`). |
| **`P3-3`** | `P3` | **`ACCEPTED_RISK`** | Đồng bộ với `ADR-001` Option A để giữ khả năng nâng cấp in-place `v1.8.2`/`v1.8.3` $\rightarrow$ `v1.8.4+`. |
| **`PROD-03`** | `P1` | **`VERIFIED`** | Sửa gốc rễ bằng `ArtworkDiskCache.waitForPendingIo()` và `_FakeTimer` + `flushPendingWork()`. Windows PASS `3/3` (`329/329`); Linux `Android CI` [`#48502561720`](https://github.com/quocdv-cat/paws_music/actions/runs/48502561720) PASS (`8m30s`). |
| **`P1-1`** | `P1` | **`VERIFIED`** | `Android Release` dry-run [`#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128) (`6m47s`) xác nhận `PASS: APK and AAB verified with identical pinned production certificate (1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274).` |
| **`P2-6`** | `P2` | **`VERIFIED`** | Bước `Verify no local key.properties overrides CI signing secrets` chạy và **PASS** thực tế trong [`#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128). |
| **`PROD-02`** | `P0` | **`VERIFIED`** | R8 APK (`78.3MB`, `sha256: 4ff737a5...ac220664`) & AAB (`76.7MB`, `sha256: 7e44b717...39f2f58`) build sạch trên CI [`#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128); thiết bị `BAB00016546` xác nhận boot, Drift, Equalizer, App Update và phát Radio (`state=3`) không lỗi R8/JNI. |
| **`PROD-05`** | `P1` | **`FIXED_PENDING_TEST`** | Stage 1 (giới hạn 90 ngày, kiểm tra UTC, từ chối thiếu `expiresAt` khi bật strict) đã PASS unit test; chờ Stage 2 ở bản `v1.8.4`. |
| **`P1-2`** | `P1` | **`FIXED_PENDING_TEST`** | Cùng chuỗi triển khai Stage 2 với `PROD-05` (ký [`update/manifest.json`](../../../update/manifest.json) mới + bật `requireExpiresAt: true` trong [`update_provider.dart`](../../../lib/providers/update_provider.dart)). |

---

## 3. Chi Tiết Kiểm Chứng CI & Thiết Bị Thật

### 3.1 GitHub Actions (`Android CI` & `Android Release` Dry-Run)
1. **`Android CI` (`#48502561720`):**
   - URL: https://github.com/quocdv-cat/paws_music/actions/runs/48502561720
   - Kết quả: **PASS** (`8m30s` trên Linux `ubuntu-latest`) — `flutter analyze`, `flutter test --no-pub`, `flutter build apk --debug`, `./gradlew :app:testDebugUnitTest`, và guard fail-closed khi thiếu key ký.
2. **`Android Release` dry-run (`#48504309128`, `publish_release=false`):**
   - URL: https://github.com/quocdv-cat/paws_music/actions/runs/48504309128
   - Kết quả: **PASS** (`6m47s`), bước `Attach assets to GitHub Release` được **bỏ qua (skipped)** đúng yêu cầu nên không tạo bản release nháp/công khai nào.
   - Checksum từ CI (`SHA256SUMS.txt`):
     - `app-release.apk`: `4ff737a5cddbd9731a138897f50670d53c9a9e0d362b8ac03b138368ac220664`
     - `app-release.aab`: `7e44b71798923dac4f1ffe8432daa25e1bc748907889f1e0ad9d4efb339f2f58`

### 3.2 Kiểm Thử Tương Tác R8 Trên Thiết Bị Vật Lý (`BAB00016546` — Vsmart Active 3, Android 10 / API 29)
- **Khởi động nguội (`am start -W`):** `Status: ok`, `LaunchState: COLD`, `TotalTime: 538 ms`.
- **Thư viện & Drift SQLite:** Tab **Library** hiển thị `Local files: 31 songs` và danh sách nghệ sĩ bình thường, không lỗi JNI/ProGuard.
- **Equalizer (`audio_effects` MethodChannel):** Mở màn hình Equalizer (`Normal · 5-band active`, Bass Boost `0%`) bình thường.
- **App Update (`app_updater` + `Ed25519ManifestVerifier`):** Chạm thẻ **App Update** cho kết quả *"You are using the latest version (1.8.3 (Build 15))"*.
- **Phát nhạc qua `just_audio` / `audio_service` / `MediaSession`:** Phát stream **SomaFM: Groove Salad** xác nhận `PlaybackState {state=3 (PLAYING), position=932, buffered position=18233}` và `AudioTrack player piid:255 state:started`. Logcat trong phiên kiểm tra không ghi nhận `FATAL EXCEPTION`, `ClassNotFoundException`, `NoSuchMethodError`, `MissingPluginException` hay `UnsatisfiedLinkError`.
- **Phát hiện thực tế bổ sung trên Android 10 (không do R8):** Khi chạm phát file nhạc local `/storage/emulated/0/Music/HVL - MCK (Flac)/08. Đao Của Anh Vừa.flac` trên `BAB00016546` (Android 10, `targetSdk=36`), ExoPlayer báo `(0) Source error` do `FileNotFoundException: open failed: EACCES (Permission denied)` vì [`AndroidManifest.xml`](../../../android/app/src/main/AndroidManifest.xml) chưa bật `android:requestLegacyExternalStorage="true"` (hoặc chưa đọc qua `content://` URI trên Android 10). Vấn đề này độc lập với R8 và nên được khắc phục ở Wave 2 / sửa lỗi thư viện local. *(Lưu ý: cáp USB ngắt kết nối ngay sau bước kiểm tra MediaSession stream nên chưa chạy lại lệnh pause/logcat cuối phiên).*

---

## 4. Hạng Mục Còn Lại & Nợ Kỹ Thuật Không Chặn

### 4.1 Blocker Bắt Buộc Duy Nhất Còn Lại (1/3)
- **OTA `expiresAt` Stage 2 (`PROD-05`, `P1-2`):** Chờ thời điểm cắt bản phát hành `v1.8.4` để ký lại [`update/manifest.json`](../../../update/manifest.json) có trường `expiresAt` ($\le$ 90 ngày) bằng `tool/sign_ota_manifest.dart sign`, **trước hoặc đồng thời** với việc bật `requireExpiresAt: true` trong [`lib/providers/update_provider.dart`](../../../lib/providers/update_provider.dart).

### 4.2 Nợ Kỹ Thuật Không Chặn (Post-Wave-0 Hardening)
- Thu gọn các wildcard keep rule trong [`android/app/proguard-rules.pro`](../../../android/app/proguard-rules.pro) (`com.example.paws_music.**`, `io.flutter.**`, `androidx.media3.**`, bỏ `com.google.android.exoplayer2.**` nếu không dùng và bỏ `android.media.audiofx.**` dư thừa).
- Chuyển `grep -E '^\s*SHA256:'` trong `.github/workflows/android-release.yml:133` sang POSIX `[[:space:]]*` và cập nhật GitHub Actions majors (`checkout`, `setup-java`, `upload-artifact`) để xử lý cảnh báo Node 20 (`P3-4`).

---

## 5. Đề Xuất Bước Tiếp Theo

1. **Commit các file báo cáo & bảng theo dõi vừa cập nhật** trong `docs/` để đồng bộ ranh giới Wave 0 trên Git.
2. **Bắt đầu Wave 1** (`YTM-07` xác thực & locale YouTube stream, `YTM-01` dọn cookie WebView, `YTM-08` xử lý 429/timeout, `YTM-11`/`YTM-12` proxy backpressure & retry, `P1-3` tài liệu key rotation/rollback OTA) — có thể kèm thêm fix Android 10 `requestLegacyExternalStorage="true"` / `content://` nếu muốn xử lý sớm trước Wave 2.
3. **Đóng nốt `PROD-05` / `P1-2` (Stage 2)** khi chuẩn bị phát hành `v1.8.4`.
