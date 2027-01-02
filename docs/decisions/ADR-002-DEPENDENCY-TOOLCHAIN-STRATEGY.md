# ADR-002: Dependency & Android Toolchain Strategy

- **Date:** 2026-12-12 *(Reconciled 2027-01-02 for `v2.2.0+4033`)*
- **Status:** Accepted (Active Dependency & Toolchain Strategy)
- **Current Release:** `2.2.0+4033` (`main` @ `95f71c7`, tag `v2.2.0`, GitHub Release **`Pawse v2.2.0`**, `Android Release` `#53276359750`, `quocdv-cat/pawse`)

---

## 1. Context

Five long-term dependency and toolchain items require explicit governance in Paws Music:

1. **`sqlite3_flutter_libs: ^0.6.0+eol` (Removed in Stage 3):** Marked end-of-life (`+eol`) upstream as Drift / `sqlite3` transitioned to Dart Native Assets (`sqlite3` 3.x build hooks).
2. **`on_audio_query_pluse: ^3.0.7` (Retired in Stage 3):** Unofficial fork of `on_audio_query` previously used strictly as a secondary fallback in `MusicLibraryService` behind Paws Music's native `MainActivity.kt` MediaStore `MethodChannel` (`com.example.paws_music/media_scanner`), while bringing transitive `on_audio_query_plus_android` Java/MediaStore deprecation warnings during Gradle compilation.
3. **`youtube_explode_dart: ^3.1.0` (`pubspec.yaml:51`):** Relies on reverse-engineered YouTube player endpoints that can break on upstream InnerTube changes.
4. **Android Toolchain (`android/app/build.gradle.kts:94`, `android/gradle.properties`):** Uses `compileSdk = 37` (required by `permission_handler_android`) alongside Flutter-generated `android.newDsl=false` and `android.builtInKotlin=false` flags that emit AGP 10 deprecation warnings.
5. **`androidx.javascriptengine:javascriptengine:1.1.1` (`android/app/build.gradle.kts:214`):** Provides the isolated V8/WebView-backed JS sandbox used by `YouTubeChallengeSolver.kt` to evaluate `yt.solver.core.min.js` / `yt.solver.lib.min.js` for YouTube `n` and `signatureCipher` challenges, and raises the minimum supported Android API level to `minSdk = 26` (Android 8.0 Oreo).

Major dependency upgrades or native build-system overhauls must be evaluated in isolation before modifying working production behavior or Drift SQLite native packaging.

---

## 2. Decisions by Dependency / Toolchain Item

### 2.1 `sqlite3_flutter_libs: ^0.6.0+eol` (Removed)
- **Decision (Executed in Stage 3):** Removed `sqlite3_flutter_libs: ^0.6.0+eol` from `pubspec.yaml`.
- **Verified Evidence:**
  - Inspected pub cache package `sqlite3_flutter_libs-0.6.0+eol`: it has zero dependencies and an empty stub `lib/sqlite3_flutter_libs.dart` stating that starting from `package:sqlite3` 3.x the package no longer does anything and should be removed.
  - Project resolves `drift 2.36.0` / `drift_dev 2.36.0` (upgraded in PR #33, Toolchain PR A) -> `sqlite3 3.5.2` with Dart Native Assets build hooks (`hooks 2.0.2`, `code_assets 1.2.1`, `native_toolchain_c 0.19.2`) under Flutter `3.44.8`.
  - Zero imports or references exist across `lib/`, `test/`, or `android/`.
  - Verified clean `flutter pub get`, Drift unit tests (`wave2b_library_db_test.dart`, `gate1_queue_cleanup_test.dart`, `stage3_adr002_audio_test.dart`), and `flutter build apk --debug` packaging with `libsqlite3.so` bundled via build hooks.

### 2.2 `on_audio_query_pluse: ^3.0.7` (Retired)
- **Decision (Executed in Stage 3):** Removed `on_audio_query_pluse: ^3.0.7` (and transitive `id3`, `on_audio_query_ios`, `on_audio_query_platform_interface`, `on_audio_query_plus_android`, `on_audio_query_web`) from `pubspec.yaml` and `pubspec.lock`.
- **Implementation:**
  - Removed `import 'package:on_audio_query_pluse/on_audio_query.dart';` and `OnAudioQuery` usage from `MusicLibraryService`.
  - Kept an optional typed `Future<List<Map<String, dynamic>>> Function()? _fallbackScanner` test seam so existing tests (`gate1_queue_cleanup_test.dart`) remain compatible.
  - Hardened `MainActivity.kt` `scanDeviceAudio` MediaStore query across API 26–37 with null-safe cursor helpers, API 29+ `IS_PENDING` filtering, API 30+ `GENRE` / `AudioColumns.BITRATE` guards, `DATE_ADDED`, and `content://media/external/audio/albumart/<albumId>` URI mapping (`MainActivityMediaStoreTest.kt`).
  - Added `SCAN_ERROR` / `MissingPluginException` safety so failed native scans without a fallback report `scanCompleted: false` and never trigger destructive pruning.
- **Test Verification Note:** `test/comprehensive_audit_test.dart` was already migrated to `com.example.paws_music/media_scanner` in commit `601e1b4` (lines 895 and 919). Only `test/stage3_adr002_audio_test.dart` (lines 36, 52, and 163) references the retired `com.lucasjosino.on_audio_query` channel as a negative assertion verifying it is never invoked.

### 2.3 `youtube_explode_dart: ^3.1.0`
- **Decision:** Retain as bounded secondary fallback behind Paws Music's authenticated InnerTube resolver (`YouTubeMusicService` 5-client cascade + `10s` per-client timeout + `YouTubeStreamException` fail-fast). Isolate upstream schema/URL changes inside `youtube_music_service.dart` with mocked regression tests (`wave1_ytm_reliability_test.dart`, `wave3_ytm_lifecycle_downloads_test.dart`).
- **Contingency:** Monitor upstream YouTube cipher/player breaks and add client updates without altering `AudioPlayerService` or `YouTubeBackend` interfaces.

### 2.4 `compileSdk = 37`, Toolchain Upgrades (PR A–C) & Flutter AGP Flags (`android/gradle.properties`)
- **Decision:** Keep `compileSdk = 37` aligned with `permission_handler_android` (`14.2.1` in lockfile, upgraded in PR #33) and Flutter 3.44.8 Gradle tooling (`android.newDsl=false`, `android.builtInKotlin=false`) until an explicit Flutter SDK upgrade updates Flutter's Gradle templates cleanly, rather than overriding Flutter plugin DSL flags prematurely.
- **Completed in `v2.0.8+4029` (Toolchain PR A–C):**
  - **PR #33 (Toolchain PR A):** Upgraded `drift` / `drift_dev` to `2.36.0` alongside 8 minor/patch packages (`flutter_riverpod 3.5.0`, `go_router 18.2.1`, `http 1.7.0`, `permission_handler 13.1.1`, `crypto 3.0.8`, `share_plus 13.3.1`, `shared_preferences 2.5.6`, `uuid 4.7.0`).
  - **PR #35 (Toolchain PR B):** Upgraded federated `file_picker` from `12.2.0` to `13.6.3` (`android_file_picker 2.4.1` for AGP 9 compatibility and Android file-picker deadlock fixes) and unified test mocking in `test/helpers/fake_file_picker.dart`.
  - **PR #36 (Toolchain PR C / `PROD-10`):** Migrated the app-owned unified `versionCode` override in `android/app/build.gradle.kts:150` from Legacy Variant API (`AbstractAppExtension`) to AGP 9/10 `androidComponents.onVariants` + `VariantOutput.versionCode`, achieving `0` `:app` deprecation warnings and preserving unified `versionCode` across all 4 APKs (`versionCode=4029` in `#52943987818`, `versionCode=4030` in `Pawse v2.0.9+4030` `#52962182050`, `versionCode=4031` in `Pawse v2.1.0+4031` `#53076185391`, `versionCode=4032` in `Pawse v2.1.1+4032` `#53125879191`, and `versionCode=4033` in `Pawse v2.2.0+4033` `Android Release` `#53276359750` on `quocdv-cat/pawse` alongside `1,010` Flutter tests / `73.82%` CI (`73.81%` Release) coverage, `130` Kotlin JUnit, `22` Python CI, and `9/9` API 34 integration).
- **Remaining AGP 9/10 Flag Blockers (Audited in `v2.0.8+4029`):**
  - `android.newDsl=false` remains blocked on Flutter `3.44.8` `FlutterPlugin.kt` (`AbstractAppExtension`).
  - `android.builtInKotlin=false` remains blocked upstream: audit of all 12 Android plugins confirmed `0/12` have moved off unconditionally applying `org.jetbrains.kotlin.android` (KGP) on AGP 9.
- **Action Taken:** Cleaned all app-owned Kotlin and `:app` Gradle deprecations (`Virtualizer` scoped API compatibility wrapper, `OnBackInvokedCallback` for API 33+, JUnit unit tests, APK v3 signing, AGP `androidComponents.onVariants`) so zero app-source warnings remain outside third-party pub dependencies and Flutter Gradle plugin internals.

### 2.5 `androidx.javascriptengine:javascriptengine:1.1.1` & `minSdk = 26`
- **Decision:** Adopt `minSdk = maxOf(flutter.minSdkVersion, 26)` (`android/app/build.gradle.kts:107`) in `v1.8.7+19` as required by `androidx.javascriptengine:javascriptengine:1.1.1`. Keep `-keep class androidx.javascriptengine.** { *; }` in `android/app/proguard-rules.pro` so R8 shrinking preserves the JS sandbox bridge in release APKs.
- **Rationale:** Evaluating YouTube `n`/`sig` challenge scripts inside `JavaScriptSandbox` avoids shipping a custom JS engine or falling back to an unrestricted WebView. Android 8.0 (`API 26`) is required for `androidx.javascriptengine:1.1.1` compatibility; devices below API 26 are intentionally dropped starting with `v1.8.7+19`.
- **Verification Gate:** Release APK ZIP check confirms `android/app/src/main/assets/ejs/yt.solver.core.min.js` and `android/app/src/main/assets/ejs/yt.solver.lib.min.js` are bundled (packaged at `assets/ejs/` in the APK), R8 release builds succeed with the keep rule, and `YouTubeChallengeSolverTest.kt` passes under `:app:testDebugUnitTest`.

### 2.6 Material You Seed Color Channel Guard (`getMaterialYouSeedColor`)
- **Decision (Executed in Stage 3):** Added `"getMaterialYouSeedColor"` on `MethodChannel("com.example.paws_music/device_info")` in `MainActivity.kt`.
- **API Guard:** Returns `ContextCompat.getColor(this, android.R.color.system_accent1_500)` (`Int?` ARGB) strictly on Android 12+ (`Build.VERSION.SDK_INT >= Build.VERSION_CODES.S`, API 31+), wrapped in `try/catch` returning `null` if unavailable. On API < 31 (e.g., Android 10), returns `null` so Flutter falls back seamlessly to the default `#1DB954` seed color. Pure guard helper `MediaStoreTrackHelper.shouldUseMaterialYouSeed(sdkInt)` is covered in `MainActivityMediaStoreTest.kt`.

### 2.7 Removed Dead Dependency (`cupertino_icons`)
- **Decision (Executed):** Removed unused `cupertino_icons: ^1.0.8` from `pubspec.yaml` (`0` imports across `lib/` and `test/`).

---

## 3. Consequences

- Eliminated 7 obsolete pub dependencies (`sqlite3_flutter_libs`, `on_audio_query_pluse`, and its transitive packages), reducing plugin/warning surface area with zero SQLite ABI regressions.
- Native MediaStore (`com.example.paws_music/media_scanner`) is now the single device library scanner path across API 26–37, with safe `scanCompleted: false` failure semantics.
- Dynamic Material You theming is safely gated to API 31+ with graceful `null` fallback on Android 8–11.
