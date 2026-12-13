# `PROD-07` Dependency & Android Toolchain Migration Plan

**Repository:** `quocdv-cat/paws_music`  
**Audit Finding:** `PROD-07` (Phase E, `P1`, currently `IN_PROGRESS`)  
**Governing ADR:** [`ADR-002: Dependency & Android Toolchain Strategy`](../decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md)  
**Baseline Audited:** `v1.8.5+17` (`pubspec.yaml` / `pubspec.lock`, `2026-12-13`, Flutter SDK `>=3.44.0`, Dart SDK `^3.12.2`)  
**Scope Rule:** This plan is version-pinned and execution-ready for an isolated post-RC dependency PR; `pubspec.yaml` and `pubspec.lock` are intentionally left untouched on the `v1.8.6+18` RC preparation branch to avoid destabilizing native SQLite packaging or MediaStore fallbacks ahead of Gate 1/Gate 2 hardware sign-off.

---

## 1. Current Lockfile & `flutter pub outdated` Snapshot

Read-only `flutter pub outdated --no-color` and pub-cache inspection on `v1.8.5+17` established the following exact dependency state:

| Package | `pubspec.yaml` Constraint | `pubspec.lock` Current | Upgradable / Resolvable | Latest on pub.dev | Classification & Technical Finding |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **`sqlite3_flutter_libs`** | `^0.6.0+eol` *(direct main)* | `0.6.0+eol` | `0.6.0+eol` | `0.6.0+eol` | **Empty no-op EOL stub.** Pub-cache inspection confirms `0.6.0+eol` ships only `lib/sqlite3_flutter_libs.dart` (0 native `.so`/`.dll`/Gradle scripts, 0 imports in `lib/` or `test/`). |
| **`drift`** | `^2.34.4` *(direct main)* | `2.34.4` | `2.36.0` | `2.36.0` | Already depends on `sqlite3: ^3.4.0` (Native Assets hook pipeline). |
| **`drift_dev`** | `^2.34.6` *(direct dev)* | `2.34.6` | `2.36.0` | `2.36.0` | Code generator aligned with `drift`. |
| **`sqlite3`** | *(transitive via `drift`)* | `3.5.2` | `3.5.2` | `3.9.3` | **Already active via Dart Native Assets** (`hooks: 2.0.2`, `code_assets: 1.2.1`, `native_toolchain_c: 0.19.2`). Latest `3.9.3` is held back only by locked `hooks`/`code_assets`/`native_toolchain_c` versions in current Flutter SDK. |
| **`on_audio_query_pluse`** | `^3.0.7` *(direct main)* | `3.0.7` | `3.0.7` | `3.0.7` | **Unofficial fork used strictly as secondary fallback** in 1 production file (`lib/core/services/music/music_library_service.dart`) and 1 test file (`test/comprehensive_audit_test.dart:899-1015`). Pulls 5 packages (`on_audio_query_plus_android: 1.3.0`, `platform_interface: 1.7.0`, `ios: 1.1.0`, `web: 1.6.0`) and emits Android Gradle MediaStore deprecation warnings. |
| **`youtube_explode_dart`** | `^3.1.0` *(direct main)* | `3.1.0` | `3.1.0` | `3.1.0` | Bounded secondary fallback behind `YouTubeMusicService` InnerTube resolver (`10s` per-client timeout, `YouTubeStreamException` fail-fast). Retain per `ADR-002` §2.3. |
| **Other direct minor updates** | See `pubspec.yaml` | Locked | Upgradable | Latest | `crypto` (`3.0.7->3.0.8`), `flutter_riverpod` (`3.4.3->3.5.0`), `go_router` (`18.0.1->18.2.0`), `http` (`1.6.0->1.7.0`), `permission_handler` (`13.0.2->13.1.1`), `share_plus` (`13.3.0->13.3.1`), `shared_preferences` (`2.5.5->2.5.6`), `uuid` (`4.6.0->4.7.0`); major jump `file_picker` (`12.2.0 -> 13.6.1`). |

---

## 2. Migration Track A — Retiring `sqlite3_flutter_libs: ^0.6.0+eol`

### 2.1 Root Cause & Why Risk Is Low
`sqlite3_flutter_libs 0.6.0+eol` exists upstream solely as an empty transition marker (`"Not used anymore, update to version 3.x of package:sqlite3 instead"`). Paws Music is **already** packaging native SQLite through `drift: 2.34.4` -> `sqlite3: 3.5.2` (Dart Native Assets / `code_assets` + `native_toolchain_c`), and zero Dart or Kotlin source files import `package:sqlite3_flutter_libs`.

### 2.2 Step-by-Step Execution Plan (Isolated PR `chore/prod07-remove-sqlite3-flutter-libs`)
1. **Edit `pubspec.yaml`:**
   - Remove `sqlite3_flutter_libs: ^0.6.0+eol`.
   - Keep `drift: ^2.34.4` (optionally bump `drift: ^2.36.0` and `drift_dev: ^2.36.0` in the same PR only after running `dart run build_runner build --delete-conflicting-outputs` and reviewing `app_database.g.dart` diff; otherwise leave `drift` pinned at `^2.34.4` for a pure deletion PR).
   - Do **not** add an unnecessary direct `sqlite3` dependency unless app code imports `package:sqlite3` directly (`AppDatabase` imports only `package:drift/drift.dart` and `package:drift/native.dart`).
2. **Regenerate lockfile:** Run `flutter pub get` and verify in `pubspec.lock`:
   - `sqlite3_flutter_libs` entry is completely gone.
   - `sqlite3` remains resolved at `>=3.5.2 <4.0.0` with `hooks`, `code_assets`, and `native_toolchain_c` intact.
3. **Host verification:**
   - `flutter analyze --no-pub` (`0` issues).
   - `3×` consecutive `flutter test --no-pub -j 2` (`100%` pass, specifically verifying Drift v1->v3 migration tests in `test/comprehensive_audit_test.dart`, `test/wave2b_library_db_test.dart`, `test/wave4_accessibility_hygiene_test.dart` 5,000-track file-backed SQLite benchmark, and `test/phase_c_p2_debt_test.dart`).
   - `flutter test --no-pub --coverage` + `python scripts/ci/check_coverage.py --lcov coverage/lcov.info --threshold 60`.
4. **Android ABI & R8 verification:**
   - Build debug APK (`flutter build apk --debug --no-pub`) and inspect native libraries with `unzip -l` / `apkanalyzer` to confirm `libsqlite3.so` (or Dart Native Assets SQLite `.so`) is present across `arm64-v8a`, `armeabi-v7a`, and `x86_64`.
   - On release candidate CI (`android-release.yml`), compare signed R8 APK byte size delta against `v1.8.5+17` (`79,281,532` B) and confirm `0` Drift/JNI `UnsatisfiedLinkError` crashes on Android 10 (`BAB00016546`) and API 33+ hardware/emulator.
5. **Rollback Plan:** Single-commit revert of `pubspec.yaml` + `pubspec.lock`; zero DB schema or user-data impact.

---

## 3. Migration Track B — Retiring `on_audio_query_pluse: ^3.0.7`

### 3.1 Current Usage Footprint
- **Production code (`1` file):** `lib/core/services/music/music_library_service.dart`
  - Line 6: `import 'package:on_audio_query_pluse/on_audio_query.dart';`
  - Line 46: `final OnAudioQuery _audioQuery = OnAudioQuery();`
  - Lines 149–234: Fallback executed only if native `MainActivity.kt` `com.example.paws_music/media_scanner` `scanDeviceAudio` returns `null`/`[]`, throws `MissingPluginException`, or throws a non-`PERMISSION_DENIED` `PlatformException`.
  - **Gap in current fallback:** Unlike `MainActivity.kt` `scanDeviceAudio` (which handles Android 10 `contentUri` fallback and MediaStore `albumId` artwork URI mapping), the `on_audio_query_pluse` fallback relies solely on raw `track.data` filesystem paths and emits `artworkPath: null`.
- **Tests (`1` file):** `test/comprehensive_audit_test.dart:899-1015` mocks `MethodChannel('com.lucasjosino.on_audio_query')` to assert fallback behavior on empty `[]` or `SCAN_ERROR`.

### 3.2 Pre-Condition Gate (Required Before Execution)
Per [`ADR-002`](../decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md) §2.2, **do not remove `on_audio_query_pluse` until hardware storage validation (`REG-STG-02`) passes** confirming `MainActivity.kt` `scanDeviceAudio` scans 100% of supported formats (`mp3`, `aac`, `m4a`, `ogg`, `opus`, `flac`, `wav`) with artwork and `content://` fallback on:
1. Android 10 / API 29 (`BAB00016546`, `READ_EXTERNAL_STORAGE` + scoped storage).
2. Android 13–15 / API 33–35 (`READ_MEDIA_AUDIO` granular permission).

### 3.3 Recommended Strategy (Option A — Native-Only MediaStore + Clean Removal)
1. **Audit `MainActivity.kt` `scanDeviceAudio`:** Confirm `MediaStore.Audio.Media.EXTERNAL_CONTENT_URI` handles `IS_MUSIC != 0 OR MIME_TYPE LIKE 'audio/%'` (avoiding OEM devices that leave `IS_MUSIC = 0` on voice/downloaded tracks), `DATA` fallback to `contentUri`, and `ALBUM_ID` artwork URI mapping.
2. **Refactor `MusicLibraryService`:**
   - Remove `package:on_audio_query_pluse/on_audio_query.dart` import, `_audioQuery` field, and `SongModel`-based fallback branch.
   - Preserve injectable `_nativeScanner` for unit tests; return `const <Song>[]` when native MediaStore legitimately finds 0 audio rows, and surface non-permission `SCAN_ERROR` as a structured `MusicLibraryException` (preventing destructive cleanup via `scanCompleted: false`).
3. **Remove Dependency:** Delete `on_audio_query_pluse: ^3.0.7` from `pubspec.yaml` and run `flutter pub get` (drops 5 packages: `on_audio_query_pluse`, `on_audio_query_plus_android`, `on_audio_query_platform_interface`, `on_audio_query_ios`, `on_audio_query_web`).
4. **Update Regression Tests:** Update `test/comprehensive_audit_test.dart:899-1015` to verify native `scanDeviceAudio` empty-library handling, `SCAN_ERROR` non-destructive error propagation, and `PERMISSION_DENIED` handling.
5. **Verify Gradle Warning Reduction:** Confirm `:app:compileDebugJavaWithJavac` / `:app:compileReleaseKotlin` no longer emit `on_audio_query_plus_android` MediaStore deprecation warnings.

### 3.4 Contingency Strategy (Option B — OEM Fallback Only If Hardware Fails)
If a tested OEM ROM returns empty results from `MediaStore.Audio.Media.EXTERNAL_CONTENT_URI` while `on_audio_query_plus_android` succeeds, inspect `on_audio_query_plus_android` query projection/selection predicates and port the exact MediaStore/filesystem query directly into `MainActivity.kt` rather than maintaining an external Flutter plugin fork.

---

## 4. Secondary Toolchain & Minor Dependency Hygiene (`ADR-002` §2.3–2.4)

- **`compileSdk = 37` & Flutter AGP Flags (`android/gradle.properties`):** Keep `compileSdk = 37` aligned with `permission_handler_android` (`14.1.0`, upgradable to `14.2.1`) and Flutter's `android.newDsl=false` / `android.builtInKotlin=false` until an explicit Flutter SDK upgrade PR migrates the generated Gradle templates cleanly.
- **`file_picker` (`12.2.0 -> 13.6.1`):** Breaking major version (`file_picker_platform_interface 3.3.0 -> 4.5.0`, `android_file_picker 1.1.0 -> 2.4.0`); schedule in a separate UI/import PR after verifying `MusicLibraryService.importSelectedFiles()` and `BackupService.importBackupFromPicker()` on Android 10 and Android 14+.
- **`P2-8` (`TRIM(col)` Index Defeat — Deferred Schema v4 Companion Note):** Removing `TRIM()` from `SongRepository` / `AlbumRepository` / `ArtistRepository` read predicates (`P2-8`) cannot be safely done without a `schemaVersion 3 -> 4` migration that normalizes existing untrimmed on-device rows (or creates SQLite expression indexes on `TRIM(col)`), and should be paired with `P2-14` (`beforeOpen` FK handling) in a dedicated post-Gate-2 database migration PR.

---

## 5. Verification & Risk Matrix

| Track | Risk Level | Primary Failure Mode | Mandatory Verification Gates | Target Release |
| :--- | :---: | :--- | :--- | :---: |
| **Track A (`sqlite3_flutter_libs` removal)** | **Low** | Missing native SQLite `.so` for an Android ABI if Native Assets hook breaks | `flutter analyze`, `3×` `-j 2` tests, 5k file-backed SQLite test, APK ABI `.so` inspection, R8 release size delta, Android 10 hardware boot & DB read/write smoke | Post-`v1.8.6+18` (next maintenance PR) |
| **Track B (`on_audio_query_pluse` retirement)** | **Medium** | OEM MediaStore query misses tracks previously returned by fallback | `REG-STG-02` hardware pass on API 29 + API 33+, updated `comprehensive_audit_test.dart`, `:app:testDebugUnitTest`, Gradle deprecation warning diff, Gate 1 permission/scan smoke | Post-Gate 2 (`REG-STG-02` verified) |
| **Toolchain (`compileSdk`/AGP flags & `file_picker` v13)** | **Medium** | Gradle DSL mismatch or `FilePicker` API change | Dedicated Flutter SDK upgrade branch + full `Android CI` + R8 release build + `file_picker` import/backup smoke | Next Flutter SDK upgrade cycle |
