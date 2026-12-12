# PHASE E – PRODUCTION READINESS AUDIT
**Project:** Paws Music (`Pawse` / `com.example.paws_music`)  
**Audit Date:** 2026-12-06  
**Repository & Branch:** `main` (`69288e3df2bf9120e24c92607bf46e37301e0404`)  
**Audited Version:** `1.8.3+15`  
**Audit Mode:** Audit-Only (zero application source, configuration, database, test, or workflow edits performed)

---

## 1. Executive Summary

### Final Verdict: **NOT READY** *(Overall Readiness Score: **62 / 100**)*

Paws Music (`1.8.3+15`) is **not ready** for an unrestricted stable public production or Google Play Store release, though it can qualify as **`READY WITH CONDITIONS`** for a controlled **direct GitHub APK beta** once the immediate release/test blockers below are resolved.

Across Phases A, C, D, and E, the repository demonstrates strong foundational engineering in several high-risk areas:
- **Fail-closed release signing & cryptographic OTA verification:** Gradle blocks release builds without valid keystore credentials (`android/app/build.gradle.kts:124-160`), and production builds enforce Ed25519 manifest signatures pinned to `paws-ota-2026-01`, full-file isolate SHA-256 verification, and Android `PackageManager` signer-digest equality (`PHASE_A_RELEASE_INTEGRITY_AUDIT.md`).
- **Sound core isolation:** YouTube cookie sessions use AndroidKeyStore AES-256-GCM (`SecureSessionStore.kt`), backup rules and `BackupService` exclude credentials, local audio playback never invokes YouTube network paths, `flutter analyze --no-pub` reports **0 issues**, and `AppDatabase` v3 enforces `ON DELETE CASCADE` with 12 indexes and WAL mode.

However, **five critical production blockers** prevent an unconditional green light:
1. **Placeholder `applicationId = "com.example.paws_music"` (`PROD-01`, P0):** Disqualified from Google Play publication and permanently locks OTA upgrades onto a throwaway namespace if distributed publicly now.
2. **Unauthenticated, US-hardcoded YouTube stream resolution (`YTM-07`, P0):** Signed-in YouTube Music sessions are ignored during stream resolution (`_resolveViaVisionOs` & `youtube_explode_dart`), breaking Premium/high-bitrate, age-restricted, private, and uploaded tracks (`PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md`).
3. **Unminified 77.4 MB release artifacts & incomplete CI fingerprint gate (`PROD-02`, P1):** `buildTypes.release` omits R8 shrinking (`isMinifyEnabled`), and `.github/workflows/android-release.yml` only blocks `CN=Android Debug` instead of pinning the expected production SHA-256 certificate fingerprint and verifying APK/AAB signer parity.
4. **Flaky full test suite & unverified physical-device runtime telemetry (`PROD-03`, P1):** Running `flutter test --no-pub -j 2` failed `2/325` tests (`323 passed, 2 failed`) due to Windows temp-directory contention (`media_notification_handler_test.dart:254`) and wall-clock debounce sensitivity (`p2_smart_stats_test.dart:473`), while real-device audio DSP/gapless timing, 5,000-track stress performance, battery drain, TalkBack accessibility, and live YouTube account/network handoffs remain **UNVERIFIED**.
5. **Severe documentation drift & missing release/rollback governance (`PROD-04`, P1):** `README.md` still advertises `1.6.0+10`, Drift `v2`, `just_audio_background`, and removed **Driving Mode**; `docs/IN_APP_UPDATE_GUIDE.md` omits Ed25519 manifest signing, key rotation, and rollback procedures; `CHANGELOG.md` and `CONTRIBUTING.md` do not exist; and commit `f35dc89` deleted `1,076` lines of historical audit/roadmap documentation without archival preservation.

> [!IMPORTANT]
> **Evidence & Verification Boundary:** Static analysis, lockfile/dependency audits, and host-mocked unit/widget tests ran directly on `main` (`69288e3`) on `2026-12-06`. Results that depend on real Android hardware, ExoPlayer decoding, battery/memory profiling, TalkBack, or live authenticated YouTube servers are explicitly marked **`UNVERIFIED`** and never inferred from code inspection or mocked tests.

---

## 2. Overall Production Readiness Score & Methodology

### Scoring Methodology
Each category is weighted out of 100 total points according to user safety, release integrity, core audio reliability, and operational sustainability. Deductions reflect concrete verified defects (`P0`/`P1`/`P2`) and unverified production-critical execution paths.

| Category | Earned | Max | Weight | Primary Basis for Score / Deductions |
| :--- | :---: | :---: | :---: | :--- |
| **1. Release Signing, OTA & Security** | **14** | 20 | 20% | (+) Fail-closed Gradle signing, AES-256-GCM cookies, Ed25519 OTA, backup exclusions.<br>(-) Placeholder `com.example.paws_music` (-2), un-pinned CI cert SHA-256 & omitted `expiresAt` (-2), residual WebView SQLite cookies & scrub/token gaps (-2). |
| **2. Audio Engine & Library Reliability** | **10** | 15 | 15% | (+) Single `AudioPlayer` ownership, MediaSession sync, Drift v3 CASCADE, 80% wipe guard.<br>(-) Phase C P1s: crossfade/completion race, stale gapless window, false `ALAC`/`AIFF` claims, DSP clipping + LoudnessEnhancer jump, broken single-row playlist reorder, pagination bypasses (-5). |
| **3. YouTube Music Reliability** | **7** | 15 | 15% | (+) Local isolation, ephemeral URLs not persisted, bounded proxy cache (16).<br>(-) P0 unauthenticated stream resolution (-3), no 429 backoff/un-timeouted fallback (-2), brittle single-shot recovery & un-backpressured proxy (-2), incomplete offline downloads (-1). |
| **4. Testing & CI/CD** | **10** | 15 | 15% | (+) `flutter analyze` 0 issues, 323+ mocked unit/widget tests, CI fail-closed guard.<br>(-) `2/325` flaky failures under `-j 2` (-2), stale `lcov.info` (`2026-12-02`, 58.6%) & unexecuted `integration_test` (-2), minimal native JUnit coverage (1 file / 2 tests) & non-reproducible build (-1). |
| **5. Project Health & Maintainability** | **6** | 10 | 10% | (+) Clean Flutter `3.44.8` / Dart `3.12.2` / Riverpod 3 / Drift 2.34 stack.<br>(-) `sqlite3_flutter_libs ^0.6.0+eol`, `on_audio_query_pluse`, unused `cupertino_icons`, unsupported `compileSdk 37.0` AGP warning (-1.5); disabled R8 minification (-1); god classes >2,000 LOC, 10 `deprecated_member_use` ignores, `@protected` suppression, Kotlin deprecation warnings, 3 unused files (-1.5). |
| **6. Performance & Resource Usage** | **6** | 10 | 10% | (+) `ImageCache` bounded (`250`/`80 MB`), `ArtworkImage` `cacheWidth`/`cacheHeight`, 12 SQLite indexes, WAL mode, Binder throttling.<br>(-) Sync queue JSON serialization, `getAllSongs()` pagination bypasses, un-backpressured proxy, `77.4 MB` APK, main-isolate DB, zero device benchmarks (`UNVERIFIED`) (-4). |
| **7. UI/UX & Accessibility** | **6** | 8 | 8% | (+) Light/Dark/OLED themes, `77` Reduce Motion checks, `55` tooltips, localized EN/VI empty/error skeletons.<br>(-) Sub-AA muted contrast (~3.33:1 dark, ~3.61:1 light), `<48dp` targets (`36dp`/`40dp`), fixed `64px` pill nav height with `10sp` labels under 2.0x text scaling, `0` `semanticLabel` usages, unverified TalkBack (-2). |
| **8. Documentation & Operations** | **3** | 7 | 7% | (+) Existing `docs/IN_APP_UPDATE_GUIDE.md` covers manual SHA-256 release steps.<br>(-) Stale `README.md` (`1.6.0+10`, wrong schema/Driving Mode/audio packages), no `CHANGELOG.md`/`CONTRIBUTING.md`/rollback SOP, undocumented OTA key rotation, deleted historical audits in `f35dc89` (-4). |
| **TOTAL** | **62** | **100** | **100%** | **Below 80/100 production threshold (`NOT READY`)** |

---

## 3. Critical Blockers (Release Gate Failures)

| Blocker ID | Severity | Blocking Scope | Summary & Impact | Location |
| :--- | :--- | :--- | :--- | :--- |
| **PROD-01** | **P0** | Play Store & Public Brand Identity | `applicationId` is still Android template placeholder `"com.example.paws_music"` (`TODO: Specify your own unique Application ID`). Google Play rejects `com.example.*`, and changing it *after* public APK distribution breaks in-place upgrades and OTA `packageNameMatches` verification for existing users. | `android/app/build.gradle.kts:103-104`; `docs/IN_APP_UPDATE_GUIDE.md:3` |
| **YTM-07** | **P0** | YouTube Music Core Value | `_resolveViaVisionOs` and `youtube_explode_dart` fallback never attach active session cookies/`SAPISIDHASH` and hardcode `hl: 'en', gl: 'US'`. Signed-in Premium, age-restricted, private, and uploaded tracks fail or downgrade. | `lib/core/services/youtube/youtube_music_service.dart:251-300, 360-386` |
| **PROD-02** | **P1-Blocker** | Binary Hardening & Release CI | `buildTypes.release` does not enable R8 (`isMinifyEnabled = true` / `isShrinkResources = true`), shipping an unminified/un-obfuscated **77.4 MB** APK. `android-release.yml` fails to pin the expected production cert SHA-256 fingerprint or cross-check APK vs AAB cert parity. | `android/app/build.gradle.kts:124-132`; `.github/workflows/android-release.yml:98-115`; `update/manifest.json:8` |
| **PROD-03** | **P1-Blocker** | CI Determinism & Device Sign-Off | Full test suite (`flutter test --no-pub -j 2`) failed `2/325` due to flaky teardown/debounce tests; `integration_test/app_smoke_test.dart` does not run in CI; zero physical-device verification of latency, battery, DSP clipping, gapless timing, TalkBack, or live YTM handoffs on `v1.8.3`. | `test/media_notification_handler_test.dart:254`; `test/p2_smart_stats_test.dart:473`; `.github/workflows/android-ci.yml` |
| **PROD-04** | **P1-Blocker** | Operational & User Trust | `README.md` misstates app version (`1.6.0+10`), schema version (`v2`), audio architecture (`just_audio_background`), and removed features (`Driving Mode`). No `CHANGELOG.md`, OTA key-rotation/revocation SOP, or rollback runbook exists, and historical audit docs were deleted in `f35dc89`. | `README.md:10,51,60,63,155`; `docs/IN_APP_UPDATE_GUIDE.md`; `git show f35dc89` |

---

## 4. Consolidated Findings by Severity (P0 / P1 / P2 / P3)

### 4.1 P0 — Critical Defects
| ID | Domain | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **PROD-01** | Project / Release | Template `applicationId = "com.example.paws_music"` blocks Play Store and creates permanent upgrade lock-in once publicly distributed | `android/app/build.gradle.kts:103-104` |
| **YTM-07** | YouTube Music | Stream resolution ignores user credentials (`Cookie`/`SAPISIDHASH`) and hardcodes `hl: 'en', gl: 'US'` | `lib/core/services/youtube/youtube_music_service.dart:251-300, 360-386` |

### 4.2 P1 — High Severity Findings
| ID | Domain | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **PROD-02** | Build / Security CI | R8 shrinking/obfuscation disabled (`77.4 MB` APK); CI release check misses production cert SHA-256 pinning and APK/AAB parity verification | `android/app/build.gradle.kts:124-132`; `.github/workflows/android-release.yml:98-115` |
| **PROD-03** | Testing / QA | Flaky tests fail parallel full-suite run (`323/325` under `-j 2`, `22/22` standalone); zero instrumented/physical-device verification in CI | `test/media_notification_handler_test.dart:254`; `test/p2_smart_stats_test.dart:473`; `.github/workflows/android-ci.yml` |
| **PROD-04** | Documentation | Severe `README.md` staleness; missing `CHANGELOG.md`, rollback runbook, and OTA key rotation/revocation SOP; `1,076` lines of audit history deleted | `README.md`; `docs/IN_APP_UPDATE_GUIDE.md`; `f35dc89` |
| **PROD-05** | OTA Replay Risk | Live `update/manifest.json` omits `expiresAt`, permitting indefinite manifest replay/freeze on un-updated clients below `v1.8.3` | `update/manifest.json`; `PHASE_A_RELEASE_INTEGRITY_AUDIT.md` (P1-2) |
| **PROD-06** | Accessibility / Contrast | Sub-WCAG-AA text contrast in semantic color tokens: `textMutedDark` (`#73CBD0DE` on `#0A0A0D`/`#16161B` $\approx 3.33:1$–$3.28:1$ effective) and light `textMuted` (`#FF7D8296` on `#FFF6F7FB` $\approx 3.61:1$–$3.87:1$); below `4.5:1` for normal text | `lib/core/theme/app_theme.dart:34-39, 149` |
| **PROD-07** | Dependencies / Toolchain | `sqlite3_flutter_libs: ^0.6.0+eol` (`0` direct imports; transitive EOL dependency via `drift`), `compileSdk = 37` triggers AGP `9.0.1` unsupported compile-SDK warning, and `youtube_explode_dart: ^3.1.0` + `on_audio_query_pluse: ^3.0.7` introduce high upstream fragility | `pubspec.yaml:40, 44, 56`; `pubspec.lock`; `android/app/build.gradle.kts:94`; Gradle log |
| **C-P1** | Audio & Library *(Phase C)* | Crossfade/completion race (`_endOfTrackCrossfadeActive` unchecked); stale gapless `ConcatenatingAudioSource` after queue edits; false `ALAC`/`AIFF` format claims; DSP clipping & `LoudnessEnhancer` step jump; broken single-row playlist reorder; UI pagination bypasses & sync queue JSON write | `PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md` (P1-1 to P1-9) |
| **D-P1** | YouTube Music *(Phase D)* | Residual unencrypted WebView cookies; missing 429 backoff & un-timeouted 5-client fallback; unbounded `YouTubeMusicService._streamCache` + ignored `expire=`; un-backpressured proxy + single-shot recovery; incomplete offline downloads (no cancel/resume/quota/local art) | `PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md` (`YTM-01`, `YTM-08`, `YTM-09`, `YTM-11`, `YTM-12`, `YTM-14`–`YTM-16`) |

### 4.3 P2 — Medium Severity Findings
| ID | Domain | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **PROD-08** | Code Quality / Complexity | Severe monolithic classes hinder regression isolation: `audio_player_service.dart` (`2,868` lines), `settings_screen.dart` (`2,184`), `player_screen.dart` (`2,025`), `playlist_detail_screen.dart` (`1,934`), `library_screen.dart` (`1,488`), `song_credits_service.dart` (`1,247`) | Line-count scan across `lib/` |
| **PROD-09** | Code Hygiene / Lints | `10` files globally suppress `deprecated_member_use` at file top; `search_screen.dart:1` suppresses `invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member` while mutating `searchQueryProvider.notifier.state` directly; `3` files in `lib/` have zero production imports (`music_repository.dart`, `placeholder_screen.dart`, `spring_motion.dart` [test-only]); `cupertino_icons: ^1.0.8` has `0` imports | Static `Select-String` across `lib/` and `test/` |
| **PROD-10** | Android Gradle & Kotlin Deprecations | Kotlin compilation emits 8 compiler warnings: deprecated `android.media.audiofx.Virtualizer` (`AudioEffectsManager.kt:5,20,85,87,142`), redundant Elvis operator (`MainActivity.kt:316`), deprecated `WebSettings.databaseEnabled` (`YouTubeLoginActivity.kt:145`), and un-annotated `onBackPressed()` override (`YouTubeLoginActivity.kt:273`). Gradle also warns of deprecated `android.builtInKotlin=false` / `android.newDsl=false` (removed in AGP 10.0) and Gradle 10 incompatibilities | Local `:app:testDebugUnitTest` build output (`2m 39s`) |
| **PROD-11** | Accessibility / Scaling | Sub-`48dp` interactive targets (`app_router.dart:583` `36x36`, `queue_screen.dart:480` `40x40`); floating pill nav bar hard-fixes `height: 64` with `fontSize: 10.0` (`app_router.dart:621, 711`), risking vertical clipping/truncation at 1.5x–2.0x system font scaling; `0` `semanticLabel` parameters and sparse `Semantics` (`18` total) | `lib/core/routes/app_router.dart:583, 621, 673, 711`; `lib/screens/queue/queue_screen.dart:480` |
| **PROD-12** | Performance / DB | `AppDatabase._openConnection()` runs `NativeDatabase(file)` on main isolate instead of `NativeDatabase.createInBackground` (blocking UI isolate during heavy queries/migrations); dual/unindexed large-library pagination bypasses exist | `lib/core/services/database/app_database.dart:232-238`; `PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md` |
| **PROD-13** | Testing / CI Coverage | Stale `coverage/lcov.info` (`2026-12-02`: `8,549 / 14,581` = `58.6%`) is outdated vs `v1.8.3` and not checked in CI; native Android suite has only 1 unit test class (`MediaArtworkHelperTest.kt`, 2 methods — zero tests for `MainActivity`, `SecureSessionStore`, `AudioEffectsManager`, `YouTubeLoginActivity`); `integration_test/app_smoke_test.dart` (`49` lines) is excluded from CI | `coverage/lcov.info`; `android/app/src/test/...`; `integration_test/app_smoke_test.dart`; `.github/workflows/android-ci.yml` |
| **PROD-14** | Security / Scrubbing | `CrashReporter.scrubSensitiveData` misses `*SIDCC`, `*PSIDTS`, `LOGIN_INFO`, `YSC`, `VISITOR_INFO1_LIVE`, and `X-Goog-*` headers; `YouTubeStreamProxy` loopback server lacks an ephemeral session token; `AndroidManifest.xml` permits `REQUEST_INSTALL_PACKAGES` (required only for GitHub OTA builds, banned by Play Store for non-app-store builds) | `lib/core/services/diagnostics/crash_reporter.dart:29-56`; `lib/core/services/youtube/youtube_stream_proxy.dart`; `android/app/src/main/AndroidManifest.xml:10` |
| **A/C/D-P2** | Cross-Phase Medium | Phase A P2s (stale OTA fallback `1.8.2+14`, broad `api.github.com`, no high-water rollback pin, governance/concurrency overlap); Phase C P2s (premature fade-in, `20`-track gapless cap, zero-tag FilePicker imports, missing embedded local artwork); Phase D P2s (`signOut()` queue/player teardown, unwired cookie UI, missing InnerTube pagination) | Phases A, C, D Audit Reports |

### 4.4 P3 — Low Severity Findings
| ID | Domain | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **PROD-15** | Code Quality / Storage | `SecureSessionStore.kt:86,103,114,118` uses async `apply()` instead of `commit()`; `app_theme.dart` fallback and 3 widgets (`animated_play_pause_button.dart:208`, `empty_state_view.dart:160`, `error_state_view.dart:41`) still call deprecated `.withOpacity()` | `SecureSessionStore.kt`; widget scan |
| **PROD-16** | CI / Hygiene | `SHA256SUMS.txt` embeds relative paths instead of basenames; APK uses v2-only without v3 rotation scheme; GitHub Actions workflows show Node 20 deprecation warnings (`actions/checkout@v4`, `setup-java@v4`, `subosito/flutter-action@v2`) | `.github/workflows/android-release.yml`; `PHASE_A_RELEASE_INTEGRITY_AUDIT.md` |

---

## 5. Testing & CI Evidence

All commands below were executed directly against `main` (`69288e3`) on `2026-12-06`:

| Check / Suite | Command Executed | Result | Observed Notes |
| :--- | :--- | :--- | :--- |
| **Static Analysis** | `flutter analyze --no-pub` | **PASS** (`0` issues, 165.8s) | Clean across Dart workspace, though 11 source files suppress lints via `// ignore_for_file:` (`10` `deprecated_member_use`, `1` `protected_member`). |
| **Full Flutter Suite (Parallel `-j 2`)** | `flutter test --no-pub -j 2` | **FAIL** (`323` passed, `2` failed, exit `1`, ~130s) | Failure 1: `media_notification_handler_test.dart:254` `PathAccessException` (`errno = 32`, Windows temp dir locked at teardown). Failure 2: `p2_smart_stats_test.dart:473` expected `>= 1` DB write after rapid seeks, got `0` (wall-clock timer jitter under CI/parallel load). |
| **Isolated Re-run of Flaky Pair** | `flutter test --no-pub test/media_notification_handler_test.dart test/p2_smart_stats_test.dart` | **PASS** (`22/22` passed, exit `0`, 5s) | Confirms both failures are **environment/timing-sensitive flaky tests** rather than permanent functional breaks—but unsafe for release gates under parallel execution. |
| **Targeted YTM & Regression Suites** | `flutter test --no-pub -j 2 test/square_upgrades_test.dart test/audit_regression_test.dart test/comprehensive_audit_test.dart test/p1_crash_cache_test.dart test/p2_audio_smart_test.dart` | **PASS** (`86/86` passed, exit `0`, 12s) | Verified with mocked `http.Client`, fake `JustAudioTestMock`, in-memory Drift DB, and fake MethodChannel bridges. |
| **Android Native Unit Tests** | `.\gradlew.bat :app:testDebugUnitTest` (local) & CI `#47661775113` | **PASS** locally (`BUILD SUCCESSFUL in 2m 39s`, exit `0`; emitted Kotlin & AGP/Gradle deprecation warnings) & **PASS** on CI `#47661775113` | Covers only `MediaArtworkHelperTest.kt` (`2` test methods). Zero native unit tests cover `MainActivity`, `SecureSessionStore`, `AudioEffectsManager`, or `YouTubeLoginActivity`. |
| **Integration Smoke Test** | Inspection of `integration_test/app_smoke_test.dart` | **UNVERIFIED** (Not executed on device/CI) | Contains 1 basic 49-line navigation smoke test; no audio playback, DB migration, YTM, or OTA instrumentation tests exist. |
| **Code Coverage Snapshot** | `coverage/lcov.info` (`2026-12-02`) | **STALE** (`8,549 / 14,581` lines = `58.6%`) | 4 days stale (predates v1.8.0–v1.8.3 features); not collected or enforced in `.github/workflows/android-ci.yml`. |

### Build Reproducibility Assessment
- **Status: `FAIL` / Non-Deterministic.** `pubspec.lock` pins Dart dependencies cleanly, but `android/app/build.gradle.kts` and `android-release.yml` do not enforce deterministic Gradle build flags (`preserveFileTimestamps = false` / `isReproducibleFileOrder = true`), APK vs AAB signer comparison, or automated `update/manifest.json` verification inside the release workflow.

---

## 6. Performance, Accessibility & Security Review

### 6.1 Performance & Resource Usage (`UNVERIFIED` on Physical Device Benchmark Suite)
- **Verified Architectural Controls:**
  - `lib/main.dart:13-14`: caps Flutter `ImageCache` at `250` images and `80 MB`.
  - `ArtworkImage` (`lib/widgets/artwork_image.dart:133-155`): calculates `cacheWidth` and `cacheHeight` bounded to `[64, 1024]` px and reads from a 100 MB LRU `ArtworkDiskCache`.
  - `AppDatabase` (`lib/core/services/database/app_database.dart:132-137, 217-230`): enables SQLite `WAL`, `busy_timeout = 5000`, `synchronous = NORMAL`, and `12` explicit indexes.
  - `PawsAudioHandler`: throttles MediaSession Binder progress updates (`posDeltaMs < 1200 && elapsedMs < 5000`).
- **Observed Bottlenecks:**
  - `NativeDatabase(file)` executes on the UI/root isolate (`app_database.dart:236`) instead of `NativeDatabase.createInBackground`.
  - Full `_queue` JSON written synchronously to `SharedPreferences` on every track change (`audio_player_service.dart`, Phase C `P1-9`).
  - Unminified release binary size (`77,359,573` bytes = `73.78 MiB` / `77.4 MB`) due to universal ABI packaging + disabled R8 shrinking.
  - `YouTubeStreamProxy` writes chunks without `flush()` backpressure (`PHASE_D` `YTM-12`).

#### Recommended Device Benchmark Methodology & Acceptance Criteria
Execute on a representative mid-tier Android device (e.g., Pixel 6a / Snapdragon 7xx) loaded with a **5,000-track** seeded library running `--profile` / `--release`:

| Metric | Measurement Protocol | Acceptance Criterion (Target) | Current Status |
| :--- | :--- | :--- | :--- |
| **Cold Startup Time** | `adb shell am start -W -S com.example.paws_music/.MainActivity` (median of 5 runs) | `TotalTime <= 1,200 ms` to first interactive Home frame | **UNVERIFIED** |
| **Scroll & Animation Jank** | `adb shell dumpsys gfxinfo com.example.paws_music reset` $\rightarrow$ scroll 5,000-song Library & switch Player tabs for 60s | `Janky frames < 3%`, 95th percentile frame `< 16.6 ms` (60 Hz) | **UNVERIFIED** |
| **Peak / Steady Memory** | `adb shell dumpsys meminfo com.example.paws_music` after 1h playback + scrolling artwork | Total PSS `< 250 MB`, Graphics/GL `< 90 MB`, zero monotonic leak growth | **UNVERIFIED** |
| **Background Battery & CPU** | `adb shell dumpsys batterystats` over 2h screen-off local playback + 1h YTM streaming | Drain `<= 4%/hr` local, `<= 7%/hr` streaming; zero stuck partial wakelocks | **UNVERIFIED** |
| **DB Query Latency (5k tracks)** | Instrumented timing of `getPaginatedSongs`, `searchSongs`, `detailedStatistics` | `p95 <= 50 ms` on background isolate | **UNVERIFIED** |

### 6.2 UI/UX & Accessibility Findings
- **Strengths:** Clean `AppSemanticColors` + Light/Dark/OLED themes (`app_theme.dart`), pervasive Reduce Motion compliance (`77` `shouldReduceMotion`/`disableAnimations` checks across widgets/screens), `55` button tooltips, dedicated `EmptyStateView`/`ErrorStateView`/`LoadingSkeletons`, and dynamic palette extraction (`MiniPlayer`).
- **Defects & Risks:**
  - **Low Muted Text Contrast (`PROD-06`):** `textMutedDark` (`#73CBD0DE`, 45% alpha on `#0A0A0D` $\rightarrow$ `#5C5E67` effective) yields **~3.33:1** contrast against `#0A0A0D`; light `textMuted` (`#FF7D8296`) yields **~3.61:1** against `#F6F7FB` — both fail WCAG 2.1 AA (`4.5:1`) for normal text.
  - **Touch Target Violations (`PROD-11`):** Dismiss button in `app_router.dart:583` uses `BoxConstraints(minWidth: 36, minHeight: 36)` and reorder/remove icon in `queue_screen.dart:480` uses `40x40` (Material/WCAG minimum is `48x48 dp`).
  - **Text Scaling & Screen Readers (`PROD-11`):** Floating pill nav bar sets fixed `height: 64` with `fontSize: 10.0` labels (`app_router.dart:621, 711`), risking cramped overflow at `1.5x–2.0x` system font scale; zero widgets use `Image.semanticLabel`, only `18` `Semantics` wrappers exist app-wide, and physical-device TalkBack navigation is **UNVERIFIED**.

### 6.3 Security & Privacy Summary
- **Manifest & Components (`AndroidManifest.xml`):**
  - `MainActivity`, `AudioService`, and `MediaButtonReceiver` are appropriately exported for launcher & media playback controls; `YouTubeLoginActivity` and `FileProvider` are `exported="false"`.
  - `android:allowBackup="false"` paired with `backup_rules.xml` and `data_extraction_rules.xml` blocks OS backups of `paws_secure_session.xml` and `FlutterSharedPreferences.xml`.
  - `network_security_config.xml` forbids cleartext globally except loopback `127.0.0.1` / `localhost`.
  - **Distribution Warning:** `REQUEST_INSTALL_PACKAGES` (`AndroidManifest.xml:10`) is necessary for self-hosted GitHub OTA updates, **but violates Google Play Store Restricted Permissions policy** unless removed from Play-specific AAB builds via build flavors.
- **Secrets & Privacy:** Production credentials are stored via `AndroidKeyStore` AES-256-GCM; however, residual Chromium WebView cookies (`YouTubeLoginActivity.kt`), secondary cookie scrubbing gaps (`CrashReporter.dart`), and unauthenticated loopback proxy access (`YouTubeStreamProxy.dart`) require remediation.

---

## 7. Documentation Inconsistencies & Audit Record Preservation

### 7.1 Documentation vs Reality Comparison

| Document / Section | Documented Claim | Actual `main` (`69288e3`) Implementation | Discrepancy |
| :--- | :--- | :--- | :--- |
| `README.md:10, 155` | Version badge & tree say **`1.6.0+10`** | `pubspec.yaml:19` is **`1.8.3+15`** | **3 minor / 5 build numbers stale** |
| `README.md:51, 95, 163` | `AppDatabase` **`schemaVersion: 2`** (`AppDatabase v2`) | `app_database.dart:118` is **`schemaVersion => 3`** (`ON DELETE CASCADE` migration) | **Outdated schema claim** |
| `README.md:60` | Playback powered by **`just_audio_background`** | Uses **`audio_service` + `PawsAudioHandler`** (`paws_audio_handler.dart`, `pubspec.yaml`) | **Incorrect dependency claim** |
| `README.md:63` | Advertises distraction-free **Driving Mode** | **Removed completely** in `8b918a6` (`v1.8.3+15`) | **Removed feature still advertised** |
| `README.md:28` | Advertises UI cookie import (`import a cookie session`) | `signInWithCookie` exists in service/provider only; **no UI entry point** in `SettingsScreen` | **Unwired feature advertised** |
| `README.md:61, 65-67` | Describes 5-band EQ & SHA-256-only OTA updater | Now supports dynamic N-band EQ + `AudioEffectsManager.kt` (`BassBoost`, `Virtualizer`, `Reverb`), ReplayGain, Crossfade, Smart Queue, Auto LrcLib + Credits (`311synd.`), `CrashReporter`, and **Ed25519 signed OTA manifests** | **Major v1.7–v1.8 capabilities undocumented** |
| `docs/IN_APP_UPDATE_GUIDE.md` | 9-step release guide referencing SHA-256 + `<= 1.8.1` note | Omits **Ed25519** signing (`tool/sign_ota_manifest.dart`), `expiresAt`, key rotation/revocation SOP, and rollback workflow; claims Play-blocked package `com.example.paws_music` | **Missing mandatory security & OTA runbook steps** |
| Root Repo Files | Standard project docs | **`CHANGELOG.md`**, **`CONTRIBUTING.md`**, **`SECURITY.md`**, and **Build/Troubleshooting runbook** are absent | **Missing operational docs** |

### 7.2 Historical Audit Deletion Record & Safe Archival Recommendation
- **Observed Git Deletion:** Commit `f35dc89` (*"feat(media,security,ota): add Android media controls, fail-closed release signing & Ed25519 OTA verification (v1.8.2+14)"*, `2026-12-06 19:52:57 +0700`) permanently deleted two tracked historical governance documents from the working tree:
  - `PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md` (**498 lines** deleted)
  - `PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md` (**578 lines** deleted)
  - *(Total: **1,076 lines** of baseline audit evidence and remediation traceability removed in a feature commit.)*
- **Preservation Recommendation:** Do **not** delete audit reports (`PHASE_A_*`, `PHASE_C_*`, `PHASE_D_*`, `PHASE_E_*`) during future commits. Restore historical baselines from commit `f35dc89^` and archive all phase reports under a structured directory:
  - `docs/audits/README.md` (status index + resolution links per finding ID)
  - `docs/audits/archive/2026-12-PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md`
  - `docs/audits/archive/2026-12-PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md`
  - `docs/audits/2026-12-06-PHASE_{A,C,D,E}_*.md`

---

## 8. Release Acceptance Criteria Checklist

*Statuses restricted strictly to `PASS`, `FAIL`, `UNVERIFIED`, `NOT APPLICABLE`.*

| # | Acceptance Criterion | Status | Physical Device Required? | Verification Evidence / Blocker |
| :--- | :--- | :---: | :---: | :--- |
| 1 | **Production signing** | **FAIL** *(for public store)* / **PASS** *(cryptographically)* | Optional | RSA-2048 fail-closed signing (`1d8fce67...`) passes cryptographically, **but** `applicationId` is still `com.example.paws_music` (`PROD-01`), R8 shrinking is disabled (`PROD-02`), and CI lacks cert SHA-256 pinning. |
| 2 | **OTA manifest verification** | **FAIL** *(operational hardening)* | Tested prior on device | Ed25519 signature + `Isolate` SHA-256 + `PackageManager` digest check pass, **but** `update/manifest.json` lacks `expiresAt` (`PROD-05`) and no key-rotation SOP exists. |
| 3 | **APK/AAB integrity** | **PASS** | No | CI run `#47660852671` (`v1.8.3`) APK (`77,359,573` bytes) and AAB match GitHub Release metadata, `SHA256SUMS.txt`, and signed `update/manifest.json`. |
| 4 | **Android MediaSession** | **UNVERIFIED** *(device)* | **Yes** | Unit tests cover handler sync cleanly (`media_notification_handler_test.dart` passes standalone, 1 Windows teardown flake under `-j 2`), but real Android lockscreen/BT AVRCP/OEM kill behavior on `v1.8.3` APK was not telemetry-verified. |
| 5 | **Local audio playback** | **FAIL** *(P1 gaps)* | **Yes** | Core playback works in mocks and basic Pixel 6a smoke, **but** Phase C identified `ALAC`/`AIFF` false extension support, DSP clipping/step-jump, stale gapless window, crossfade/completion race, and zero multi-hour hardware validation. |
| 6 | **YouTube Music** | **FAIL** | **Yes** | `YTM-07` (`P0`): unauthenticated & `en`/`US`-hardcoded stream resolution; missing 429 backoff; un-timeouted fallback; incomplete offline download lifecycle; residual WebView cookies. |
| 7 | **Database migration** | **PASS** *(mocked v2→v3)* / **UNVERIFIED** *(device upgrade)* | **Yes** | `AppDatabase` v3 `ON DELETE CASCADE` migration passes in-memory Drift tests (`comprehensive_audit_test.dart`), **though** live user SQLite upgrades on physical hardware remain unmeasured for large datasets. |
| 8 | **Backup/restore** | **PASS** | No | `BackupService` exports/restores v1/v2 JSON transactionally, excludes YTM secrets, and preserves positions cleanly in automated tests (`audit_regression_test.dart`, `p1_library_backup_test.dart`). |
| 9 | **Performance** | **UNVERIFIED** | **Yes** | Bounded caches and indexes exist in code, **but** zero physical-device startup/frame/memory/battery/5,000-track benchmarks exist; main-isolate DB & sync queue JSON remain risks. |
| 10 | **Accessibility** | **FAIL** | **Yes** | `app_theme.dart` muted text tokens fail WCAG 4.5:1 (`PROD-06`), `<48dp` targets (`PROD-11`), fixed `64px` nav scaling risk, `0` `semanticLabel`s, and TalkBack unverified. |
| 11 | **Regression tests** | **FAIL** | Partial | `flutter analyze` passes (`0` issues), **but** `flutter test --no-pub -j 2` fails `2/325` (`PROD-03`); `integration_test` and native Kotlin tests (beyond 2 helper assertions) are missing from CI/gates. |
| 12 | **Documentation** | **FAIL** | No | `README.md` is stale (`1.6.0+10`, Drive Mode, `v2` schema, `just_audio_background`); no `CHANGELOG.md` / `CONTRIBUTING.md`; historical audit files deleted in `f35dc89`. |
| 13 | **Release notes** | **PASS** *(v1.8.3)* / **FAIL** *(CHANGELOG)* | No | `update/manifest.json` (`changelog` array) and GitHub Release `v1.8.3` notes exist, **but** repository has no structured `CHANGELOG.md` across releases. |
| 14 | **Rollback and recovery procedures** | **FAIL** | No | Zero documented rollback SOP for bad APK releases, compromised OTA Ed25519 keys, or corrupted Drift database recovery. |

---

## 9. Recommended Remediation Roadmap

### Phase 1 — Release Blockers (Required Before Public Production / Beta Promotion)
1. **Finalize Production Application ID & Build Hardening (`PROD-01`, `PROD-02`):**
   - Replace `com.example.paws_music` with the permanent reverse-DNS `applicationId` (before distributing publicly or migrating Play Store), and enable R8 (`isMinifyEnabled = true`, `isShrinkResources = true`, ProGuard keep rules) — plus split `playStore` vs `githubOta` product flavors so `REQUEST_INSTALL_PACKAGES` is omitted from Play AABs.
   - Pin the production certificate SHA-256 digest and assert APK-vs-AAB certificate equality in `.github/workflows/android-release.yml`.
2. **Stabilize Test Suite & Eliminating Flakiness (`PROD-03`):**
   - Fix `media_notification_handler_test.dart:254` temp-directory file handle cleanup before deletion and replace wall-clock sleep sensitivity in `p2_smart_stats_test.dart:473` so `flutter test --no-pub -j 2` passes **100% deterministically**.
3. **Fix YTM Authenticated Resolution & Critical Fallbacks (`YTM-07`, `YTM-08`, `YTM-11`, `YTM-12`):**
   - Forward authenticated session headers & locale into stream resolution when signed in; add per-client timeouts (10s), `playabilityStatus` fail-fast, 429 backoff, proxy `flush()` backpressure, and clear WebView cookies in `YouTubeLoginActivity.onDestroy()`.
4. **Update Documentation & Add OTA `expiresAt` / Rotation / Rollback SOP (`PROD-04`, `PROD-05`):**
   - Add `expiresAt` (`<= 90 days`) to future `update/manifest.json` releases; update `README.md` to `1.8.3+15`; create `CHANGELOG.md`; restore/archive deleted audit docs under `docs/audits/archive/`; and document key rotation, revocation, and release rollback procedures in `docs/IN_APP_UPDATE_GUIDE.md`.

### Phase 2 — Audio, Offline, Performance & Accessibility Hardening (Target Next Minor Release)
5. **Resolve Phase C Audio & Library P1 Defects:**
   - Guard `!_endOfTrackCrossfadeActive` in completion listener; refresh ExoPlayer's `ConcatenatingAudioSource` on queue edits; remove unbacked `.aiff`/`.alac` claims (or integrate FFmpeg); add negative preamp / `LoudnessEnhancer` envelope fade smoothing; fix `reorderPlaylistSong` sibling reindexing; migrate `NativeDatabase.createInBackground` and debounced isolate queue persistence.
6. **Complete Offline YTM Download Lifecycle (`YTM-14`–`YTM-16`):**
   - Add cancellation tokens, `Range` resume, per-`videoId` lock, disk-space check/quota, startup `.part` sweep, fallback client list, and persistent local artwork saving.
7. **Fix Accessibility & Contrast Violations (`PROD-06`, `PROD-11`):**
   - Raise `textMutedDark` and light `textMuted` alpha/luminance to meet `>= 4.5:1` contrast, enforce `>= 48x48 dp` constraints on dismiss/reorder buttons, replace fixed `height: 64` nav bar constraint with adaptive `ConstrainedBox(minHeight: 64)` supporting `2.0x` text scaling, and add semantic labels.

### Phase 3 — Maintainability & Verification Maturity
8. **Incremental Refactoring & Test Expansion:**
   - Break down `audio_player_service.dart` (`2,868` lines), `settings_screen.dart` (`2,184`), and `player_screen.dart` (`2,025`) into cohesive sub-controllers/widgets cleanly; replace the `search_screen.dart` `@protected` lint bypass with an explicit `SearchQueryNotifier`; resolve deprecated `.withOpacity()` and Kotlin compiler warnings; add native unit tests for `SecureSessionStore`/`AudioEffectsManager`; wire CI coverage reporting; and run the **Section 6.1 Physical-Device Benchmark & TalkBack Suite**.

---

## 10. Final Recommendation

### Verdict: **`NOT READY`** *(for stable public / Play Store production)*

- **Unrestricted Public Production / Play Store:** **`NOT READY`** — blocked by template `applicationId` (`com.example.paws_music`), `REQUEST_INSTALL_PACKAGES` permission, unauthenticated YTM streaming (`P0`), disabled R8 shrinking, flaky full-suite execution (`323/325`), accessibility contrast/target failures, stale documentation, and zero physical-device benchmark/soak telemetry.
- **Path to `READY WITH CONDITIONS` (Controlled Direct-APK Beta):**
  1. Stabilize the 2 flaky Flutter tests so `flutter test --no-pub -j 2` passes 100%;
  2. Fix `YTM-07` authenticated stream resolution + `YTM-08`/`YTM-11`/`YTM-12` resilience + clear WebView cookies;
  3. Add CI production cert SHA-256 pinning, R8 shrinking, and manifest `expiresAt` + rollback/key-rotation docs;
  4. Decide **now** whether to keep `com.example.paws_music` permanently or cut over to the final `applicationId` *before* onboarding external users; and
  5. Complete physical-device verification of local DSP/gapless playback, 5,000-track scrolling, TalkBack, and live Wi-Fi $\leftrightarrow$ cellular YTM streaming.
