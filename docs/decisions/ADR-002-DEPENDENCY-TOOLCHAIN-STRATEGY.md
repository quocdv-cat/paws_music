# ADR-002: Dependency & Android Toolchain Strategy

- **Date:** 2026-12-12 *(Reconciled 2026-12-20 for `v1.8.7+19`)*
- **Status:** Accepted (Active Dependency & Toolchain Strategy)
- **Current Release:** `1.8.7+19` (`main`)

---

## 1. Context

Five long-term dependency and toolchain items require explicit governance in Paws Music:

1. **`sqlite3_flutter_libs: ^0.6.0+eol` (`pubspec.yaml:37`):** Marked end-of-life (`+eol`) upstream as Drift / `sqlite3` transitions toward Dart Native Assets (`sqlite3` 3.x build hooks).
2. **`on_audio_query_pluse: ^3.0.7` (`pubspec.yaml:41`):** Unofficial fork of `on_audio_query` used strictly as a secondary fallback in `MusicLibraryService` behind Paws Music's native `MainActivity.kt` MediaStore `MethodChannel` (`com.example.paws_music/media_scanner`), while bringing transitive `on_audio_query_plus_android` Java/MediaStore deprecation warnings during Gradle compilation.
3. **`youtube_explode_dart: ^3.1.0` (`pubspec.yaml:53`):** Relies on reverse-engineered YouTube player endpoints that can break on upstream InnerTube changes.
4. **Android Toolchain (`android/app/build.gradle.kts:94`, `android/gradle.properties`):** Uses `compileSdk = 37` (required by `permission_handler_android`) alongside Flutter-generated `android.newDsl=false` and `android.builtInKotlin=false` flags that emit AGP 10 deprecation warnings.
5. **`androidx.javascriptengine:javascriptengine:1.1.1` (`android/app/build.gradle.kts:181`):** Provides the isolated V8/WebView-backed JS sandbox used by `YouTubeChallengeSolver.kt` to evaluate `yt.solver.core.min.js` / `yt.solver.lib.min.js` for YouTube `n` and `signatureCipher` challenges, and raises the minimum supported Android API level to `minSdk = 26` (Android 8.0 Oreo).

Major dependency upgrades or native build-system overhauls must be evaluated in isolation before modifying working production behavior or Drift SQLite native packaging.

---

## 2. Decisions by Dependency / Toolchain Item

### 2.1 `sqlite3_flutter_libs: ^0.6.0+eol`
- **Decision:** Retain temporarily on `v1.8.x` while scheduling an isolated migration to Drift's recommended Dart Native Assets / `sqlite3` packaging (`>= 3.0.0` hook-based native SQLite delivery) once verified across Android ABIs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) and Windows/Linux test hosts.
- **Verification Gate for Migration:** Release R8 APK size delta check, `android-release.yml` AAB/APK build, Drift v1->v3 DB migration tests, and Android 10 physical-device DB smoke test.

### 2.2 `on_audio_query_pluse: ^3.0.7`
- **Decision:** Target removal in an isolated release after confirming that native `MainActivity.kt` MediaStore queries (`scanDeviceAudio`, `albumId` artwork URI mapping, `content://` fallback) cover 100% of supported Android API levels (`API 26+` through Android 14/15/17) on physical hardware.
- **Rationale:** Removing `on_audio_query_pluse` eliminates third-party Android MediaStore deprecation warnings and reduces APK/plugin surface area without losing functionality, provided hardware storage validation passes on native `MethodChannel` alone.

### 2.3 `youtube_explode_dart: ^3.1.0`
- **Decision:** Retain as bounded secondary fallback behind Paws Music's authenticated InnerTube resolver (`YouTubeMusicService` 5-client cascade + `10s` per-client timeout + `YouTubeStreamException` fail-fast). Isolate upstream schema/URL changes inside `youtube_music_service.dart` with mocked regression tests (`wave1_ytm_reliability_test.dart`, `wave3_ytm_lifecycle_downloads_test.dart`).
- **Contingency:** Monitor upstream YouTube cipher/player breaks and add client updates without altering `AudioPlayerService` or `YouTubeBackend` interfaces.

### 2.4 `compileSdk = 37` & Flutter AGP Flags (`android/gradle.properties`)
- **Decision:** Keep `compileSdk = 37` aligned with `permission_handler_android` (`14.1.0` in lockfile) and Flutter 3.44.8 Gradle tooling (`android.newDsl=false`, `android.builtInKotlin=false`) until an explicit Flutter SDK upgrade updates Flutter's Gradle templates cleanly, rather than overriding Flutter plugin DSL flags prematurely.
- **Action Taken:** Cleaned all app-owned Kotlin deprecations (`Virtualizer` scoped API compatibility wrapper, `OnBackInvokedCallback` for API 33+, JUnit unit tests, APK v3 signing) so zero app-source warnings remain outside third-party pub dependencies and Flutter Gradle plugin internals.

### 2.5 `androidx.javascriptengine:javascriptengine:1.1.1` & `minSdk = 26`
- **Decision:** Adopt `minSdk = maxOf(flutter.minSdkVersion, 26)` (`android/app/build.gradle.kts:107`) in `v1.8.7+19` as required by `androidx.javascriptengine:javascriptengine:1.1.1`. Keep `-keep class androidx.javascriptengine.** { *; }` in `android/app/proguard-rules.pro` so R8 shrinking preserves the JS sandbox bridge in release APKs.
- **Rationale:** Evaluating YouTube `n`/`sig` challenge scripts inside `JavaScriptSandbox` avoids shipping a custom JS engine or falling back to an unrestricted WebView. Android 8.0 (`API 26`) is required for `androidx.javascriptengine:1.1.1` compatibility; devices below API 26 are intentionally dropped starting with `v1.8.7+19`.
- **Verification Gate:** Release APK ZIP check confirms `assets/ejs/yt.solver.core.min.js` and `assets/ejs/yt.solver.lib.min.js` are bundled, R8 release builds succeed with the keep rule, and `YouTubeChallengeSolverTest.kt` passes under `:app:testDebugUnitTest`.

### 2.6 Removed Dead Dependency (`cupertino_icons`)
- **Decision (Executed):** Removed unused `cupertino_icons: ^1.0.8` from `pubspec.yaml` (`0` imports across `lib/` and `test/`).

---

## 3. Consequences

- Zero risky runtime SQLite ABI regressions introduced during release stabilization.
- Clear pre-conditions established before removing `on_audio_query_pluse` or migrating off `sqlite3_flutter_libs: +eol`.
- `sqlite3_flutter_libs` replacement and `on_audio_query_pluse` retirement will execute in dedicated, hardware-tested PRs.
