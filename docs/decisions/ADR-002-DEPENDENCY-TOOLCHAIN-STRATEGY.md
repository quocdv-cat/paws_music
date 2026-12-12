# ADR-002: Dependency & Android Toolchain Strategy

- **Date:** 2026-12-12
- **Status:** Accepted (Strategy & Migration Plan for `PROD-07`)
- **Related Findings:** `PROD-07` (Phase E), `PROD-10` (Phase E), `PROD-13` (Phase E)
- **Baseline:** `v1.8.4+16` (`e19298a` + Wave 4 hygiene)

---

## 1. Context

Phase E (`PROD-07`) flagged four long-term dependency and toolchain risks in Paws Music:

1. **`sqlite3_flutter_libs: ^0.6.0+eol` (`pubspec.yaml:40`):** Marked end-of-life (`+eol`) upstream as Drift / `sqlite3` transitions toward Dart Native Assets (`sqlite3` 3.x build hooks).
2. **`on_audio_query_pluse: ^3.0.7` (`pubspec.yaml:44`):** Unofficial fork of `on_audio_query` used strictly as a secondary fallback in `MusicLibraryService` behind Paws Music's native `MainActivity.kt` MediaStore `MethodChannel` (`com.example.paws_music/media_scanner`), while bringing transitive `on_audio_query_plus_android` Java/MediaStore deprecation warnings during Gradle compilation.
3. **`youtube_explode_dart: ^3.1.0` (`pubspec.yaml:56`):** Relies on reverse-engineered YouTube player endpoints that can break on upstream InnerTube changes.
4. **Android Toolchain (`android/app/build.gradle.kts:94`, `android/gradle.properties`):** Uses `compileSdk = 37` (required by `permission_handler_android`) alongside Flutter-generated `android.newDsl=false` and `android.builtInKotlin=false` flags that emit AGP 10 deprecation warnings.

Per Wave 4 project rules, major dependency upgrades or native build-system overhauls must be evaluated before modifying working production behavior or Drift SQLite native packaging.

---

## 2. Decisions by Dependency / Toolchain Item

### 2.1 `sqlite3_flutter_libs: ^0.6.0+eol`
- **Decision:** Retain temporarily on `v1.8.x` while scheduling an isolated migration to Drift's recommended Dart Native Assets / `sqlite3` packaging (`>= 3.0.0` hook-based native SQLite delivery) once verified across Android ABIs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) and Windows/Linux test hosts.
- **Verification Gate for Migration:** Release R8 APK size delta check, `android-release.yml` AAB/APK build, Drift v1->v3 DB migration tests, and Android 10 physical-device DB smoke test.

### 2.2 `on_audio_query_pluse: ^3.0.7`
- **Decision:** Target removal in the next storage-verified release after confirming that native `MainActivity.kt` MediaStore queries (`scanDeviceAudio`, `albumId` artwork URI mapping, `content://` fallback) cover 100% of supported Android API levels (`API 21+` through Android 14/15) on physical hardware.
- **Rationale:** Removing `on_audio_query_pluse` eliminates third-party Android MediaStore deprecation warnings and reduces APK/plugin surface area without losing functionality, provided hardware validation (`REG-STG-02`) passes on native `MethodChannel` alone.

### 2.3 `youtube_explode_dart: ^3.1.0`
- **Decision:** Retain as bounded secondary fallback behind Paws Music's authenticated InnerTube resolver (`YouTubeMusicService` 5-client cascade + `10s` per-client timeout + `YouTubeStreamException` fail-fast). Isolate upstream schema/URL changes inside `youtube_music_service.dart` with mocked regression tests (`wave1_ytm_reliability_test.dart`, `wave3_ytm_lifecycle_downloads_test.dart`).
- **Contingency:** Monitor upstream YouTube cipher/player breaks and add client updates without altering `AudioPlayerService` or `YouTubeBackend` interfaces.

### 2.4 `compileSdk = 37` & Flutter AGP Flags (`android/gradle.properties`)
- **Decision:** Keep `compileSdk = 37` aligned with `permission_handler_android` (`14.1.0` in lockfile) and Flutter 3.44.8 Gradle tooling (`android.newDsl=false`, `android.builtInKotlin=false`) until an explicit Flutter SDK upgrade updates Flutter's Gradle templates cleanly, rather than overriding Flutter plugin DSL flags prematurely.
- **Action Taken in Wave 4:** Cleaned all app-owned Kotlin deprecations (`Virtualizer` scoped API compatibility wrapper, `OnBackInvokedCallback` for API 33+, JUnit unit tests, APK v3 signing) so zero app-source warnings remain outside third-party pub dependencies and Flutter Gradle plugin internals.

### 2.5 Removed Dead Dependency (`cupertino_icons`)
- **Decision (Executed in Wave 4):** Removed unused `cupertino_icons: ^1.0.8` from `pubspec.yaml` (`0` imports across `lib/` and `test/`).

---

## 3. Consequences

- Zero risky runtime SQLite ABI regressions introduced during Wave 4 stabilization.
- Clear pre-conditions established before removing `on_audio_query_pluse` or migrating off `sqlite3_flutter_libs: +eol`.
- `PROD-07` advances to `IN_PROGRESS` until `sqlite3_flutter_libs` replacement and `on_audio_query_pluse` retirement execute on a hardware-tested branch.
