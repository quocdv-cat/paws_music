# Wave 0 Execution Report — Application Identity & Critical Release Blockers

**Project:** Paws Music (`Pawse` / `com.example.paws_music`, `1.8.3+15`)  
**Wave:** **Wave 0** (`Application Identity & Critical Release Blockers`)  
**Execution Date:** `2026-12-06` – `2026-12-07`  
**Wave Status:** **`PARTIALLY COMPLETED`** *(local code fixes, 3x full test suite determinism, R8 APK/AAB builds, local cert parity, and device boot all verified; live GitHub Actions release CI execution, interactive playback/OTA UI smoke on the new R8 binary, and maintainer signing of a new manifest with `--expires-at` remain pending external/release steps)*

---

## 1. Baseline & Current `HEAD`

- **Branch:** `main`
- **Audited Baseline Commit:** `69288e3df2bf9120e24c92607bf46e37301e0404`
- **Current `HEAD`:** `69288e3df2bf9120e24c92607bf46e37301e0404` *(zero commits or pushes made during Wave 0, per execution rules; all edits remain uncommitted in working tree)*

---

## 2. Preflight Results

- Confirmed `main` at `69288e3`, clean working tree of tracked files prior to Wave 0 edits (`PHASE_{A,C,D,E}_*.md` and `docs/audits/` untouched).
- Confirmed `android/app/proguard-rules.pro` did not exist (`False`).
- Confirmed physical device `BAB00016546` connected via `adb devices`.
- Extracted & confirmed full production RSA certificate SHA-256 directly via `apksigner` on `v1.8.3`: `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` (`CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN`).
- Confirmed all 8 targeted Wave 0 findings (`PROD-01`, `P3-3`, `PROD-02`, `P1-1`, `P2-6`, `PROD-03`, `PROD-05`, `P1-2`) were `OPEN` in code matching baseline evidence.

---

## 3. Summary of Findings Handled

| Finding ID | Before | Action | Tests | Evidence | Final Status |
| :--- | :---: | :--- | :--- | :--- | :---: |
| **`PROD-01`** (E) & **`P3-3`** (A) | `OPEN` | Created architectural decision record adopting **Option A** (retain `com.example.paws_music` for GitHub APK + Ed25519 OTA channel; Play Store blocked) per maintainer confirmation | Consistency unit test in `ota_manifest_security_test.dart` (`PASS`) | [`docs/decisions/ADR-001-APPLICATION-IDENTITY.md`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) | **`ACCEPTED_RISK`** |
| **`PROD-03`** (E) | `OPEN` (`323/325` under `-j 2`) | Added `ArtworkDiskCache.waitForPendingIo()` awaited cleanly in `media_notification_handler_test.dart` teardowns; added injectable deterministic timer factories + `flushPendingWork()` in `PlaybackTracker` and `_FakeTimer` in `p2_smart_stats_test.dart` (0 assertions reduced) | `46/46` targeted (`5s`); **3 consecutive full `flutter test --no-pub -j 2` runs (`329/329` each, 0 flakes)** | Local test runs (`flutter analyze` 0 issues; 3/3 full runs PASS) | **`VERIFIED`** |
| **`PROD-02`** (E) | `OPEN` (no R8, no `proguard-rules.pro`) | Created `android/app/proguard-rules.pro` (Drift/SQLite/JNI, `audio_service`, `just_audio`, Play Core `-dontwarn`, 6 MethodChannels); enabled `isMinifyEnabled = true` and `isShrinkResources = true` in `android/app/build.gradle.kts` | `:app:testDebugUnitTest` (`PASS`), `flutter build apk --release` (`78,278,794` B), `flutter build appbundle --release` (`76,750,680` B), `mapping.txt` (`17,217,741` B), installed & launched on `BAB00016546` | Device `BAB00016546` in-place upgrade `Success`, `PID 15583` (`versionCode=15`) running cleanly; interactive playback/OTA UI smoke & live CI tag run still pending | **`FIXED_PENDING_TEST`** |
| **`P1-1`** (A) & **`P2-6`** (A) | `OPEN` (CI only blocked `Android Debug`; no `key.properties` check in release CI) | Added workspace `key.properties` absence check, pinned full `EXPECTED_CERT_SHA256` (`1d8fce67...2274`), verified APK SHA-256 (`apksigner`), and verified AAB parity (`jarsigner` + `keytool`) in `.github/workflows/android-release.yml` | Local `apksigner verify` & `keytool -printcert` match `1d8fce67...2274` identically | `.github/workflows/android-release.yml`; live GitHub Actions run pending next commit/tag push | **`FIXED_PENDING_TEST`** |
| **`PROD-05`** (E) & **`P1-2`** (A) | `OPEN` (no 90-day cap, no `requireExpiresAt` option, CLI optional expiry) | Added `maxManifestValidityDays = 90` in `UpdateManifest.fromJson`, added `requireExpiresAt` + 90-day policy enforcement in `Ed25519ManifestVerifier`, defaulted/validated `<= 90d` `--expires-at` in `tool/sign_ota_manifest.dart`, and documented 2-stage migration strategy (did **not** re-sign live `update/manifest.json`) | 4 new comprehensive tests in `ota_manifest_security_test.dart` (`PASS` in all 3 full runs); CLI `verify` on `update/manifest.json` (`PASS`) | `test/ota_manifest_security_test.dart` §5; default `requireExpiresAt: true` rollout & signed `expiresAt` on `v1.8.4` manifest remain pending maintainer release signing | **`FIXED_PENDING_TEST`** |

---

## 4. Findings Not Processed Yet (Scope Boundary)
- Waves 1–4 (`67` remaining findings, including `YTM-07` [`P0`], Phase C `P1-1`–`P1-9`, Phase D `P1` offline/proxy items, `PROD-04`, `PROD-06`, `PROD-07`) were intentionally left `OPEN` per strict Wave 0 scope boundaries.

---

## 5. Files Created & Modified

### Created
- [`docs/decisions/ADR-001-APPLICATION-IDENTITY.md`](../../decisions/ADR-001-APPLICATION-IDENTITY.md)
- [`android/app/proguard-rules.pro`](../../../android/app/proguard-rules.pro)
- `docs/remediation/reports/WAVE_0_EXECUTION_REPORT.md` *(this report)*

### Modified (Code, Config, Tests & Workflows)
- [`lib/core/services/media/artwork_disk_cache.dart`](../../../lib/core/services/media/artwork_disk_cache.dart) — added `@visibleForTesting waitForPendingIo()`
- [`lib/core/services/audio/playback_tracker.dart`](../../../lib/core/services/audio/playback_tracker.dart) — added injectable timer factories (`Timer.new` / `Timer.periodic` default) and `@visibleForTesting flushPendingWork()`
- [`test/media_notification_handler_test.dart`](../../../test/media_notification_handler_test.dart) — awaited `diskCache.waitForPendingIo()` in test teardowns before deleting `tempDir`
- [`test/p2_smart_stats_test.dart`](../../../test/p2_smart_stats_test.dart) — injected deterministic `_FakeTimer` + `flushPendingWork()` in rapid-seek test
- [`android/app/build.gradle.kts`](../../../android/app/build.gradle.kts) — enabled `isMinifyEnabled = true`, `isShrinkResources = true`, and `proguardFiles(...)` under `buildTypes.release`
- [`.github/workflows/android-release.yml`](../../../.github/workflows/android-release.yml) — added `key.properties` absence check, pinned `EXPECTED_CERT_SHA256`, and verified APK/AAB signer parity
- [`lib/core/services/update/update_models.dart`](../../../lib/core/services/update/update_models.dart) — enforced `maxManifestValidityDays = 90` (`maxManifestValidity`)
- [`lib/core/services/update/ota_manifest_verifier.dart`](../../../lib/core/services/update/ota_manifest_verifier.dart) — added `requireExpiresAt` flag (`missing_expires_at`) and 90-day policy rejection (`expires_at_exceeds_policy`)
- [`tool/sign_ota_manifest.dart`](../../../tool/sign_ota_manifest.dart) — defaulted `--expires-at` to `releaseDate + 90 days` when omitted and self-verified with `requireExpiresAt: true`
- [`test/ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) — added Wave 0 tests for missing `expiresAt`, `> 90` days, non-UTC formats/timezone clocks, signature tamper, and ADR-001 identity consistency

### Updated (Audit Governance)
- [`docs/audits/remediation/FINDINGS_REGISTER.md`](../../audits/remediation/FINDINGS_REGISTER.md)
- [`docs/audits/remediation/REGRESSION_TEST_MATRIX.md`](../../audits/remediation/REGRESSION_TEST_MATRIX.md)
- [`docs/audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md`](../../audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md)
- [`docs/audits/README.md`](../../audits/README.md)

*(Zero original `PHASE_{A,C,D,E}_*.md` reports, signing keys, or `update/manifest.json` were modified.)*

---

## 6. Architectural Decisions & Safe Migration Strategy

1. **`ADR-001` (Application Identity):** Retained `com.example.paws_music` permanently for the GitHub APK + Ed25519 OTA channel to preserve zero-uninstall upgrades for `v1.8.2`/`v1.8.3` installs. Google Play Store compatibility is explicitly recorded as `ACCEPTED_RISK`.
2. **Safe 2-Stage Rollout for `PROD-05` / `P1-2` (`expiresAt` $\le$ 90 days):**
   - **Stage 1 (Implemented in Wave 0):** `UpdateManifest.fromJson` enforces `expiresAt <= releaseDate + 90 days` whenever present; `Ed25519ManifestVerifier` validates the 90-day cap and supports `requireExpiresAt: true` (`missing_expires_at`), while keeping `requireExpiresAt: false` default in `appUpdateServiceProvider` so existing `v1.8.3` clients reading current live `update/manifest.json` (which omits `expiresAt`) do not fail. `tool/sign_ota_manifest.dart sign` now populates `releaseDate + 90 days` automatically.
   - **Stage 2 (Next Release `v1.8.4`):** Once the maintainer publishes `v1.8.4` and signs `update/manifest.json` with `--expires-at` using `tool/sign_ota_manifest.dart`, flip `requireExpiresAt: true` in `lib/providers/update_provider.dart` and keep every subsequent manifest renewed within 90-day cycles.

---

## 7. Test Commands & Observed Results

| Command | Outcome | Details |
| :--- | :---: | :--- |
| `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01` | **PASS** | `Verification PASSED (keyId=paws-ota-2026-01, versionCode=15, versionName=1.8.3)` |
| `flutter analyze --no-pub` | **PASS** | `No issues found! (ran in 59.3s)` |
| `flutter test --no-pub test/media_notification_handler_test.dart test/p2_smart_stats_test.dart test/ota_manifest_security_test.dart` | **PASS** | `46/46` passed (`5s`) |
| `flutter test --no-pub -j 2` *(Run 1/3)* | **PASS** | `329/329` passed (`~69s`) |
| `flutter test --no-pub -j 2` *(Run 2/3)* | **PASS** | `329/329` passed |
| `flutter test --no-pub -j 2` *(Run 3/3)* | **PASS** | `329/329` passed (`ALL 3 CONSECUTIVE FULL SUITE RUNS PASSED!`) |
| `.\gradlew.bat :app:testDebugUnitTest` | **PASS** | Ran cleanly cleanly ahead of release builds (covers `MediaArtworkHelperTest.kt`) |
| `flutter build apk --release` | **PASS** | Built `build/app/outputs/flutter-apk/app-release.apk` (`78,278,794` bytes) with R8 (`mapping.txt`: `17,217,741` bytes) |
| `flutter build appbundle --release` | **PASS** | Built `build/app/outputs/bundle/release/app-release.aab` (`76,750,680` bytes) |

---

## 8. R8, Signing & Physical-Device Evidence

- **R8 Shrinking (`android/app/proguard-rules.pro`):** Initial R8 run flagged Flutter's optional `com.google.android.play.core.splitcompat.*` / `splitinstall.*` / `tasks.*` deferred-component classes in `missing_rules.txt`. Adding R8's generated `-dontwarn` rules + keep rules for Drift/JNI, `audio_service`/`just_audio`, `FileProvider`, `AudioEffect`, and all 6 MethodChannels allowed R8 release APK & AAB builds to succeed, generating `build/app/outputs/mapping/release/mapping.txt` (`17,217,741` bytes). *Note:* Universal APK size measured `78,278,794` bytes vs `77,359,573` bytes in un-shrunk `v1.8.3` because bundled multi-ABI native `.so` binaries (`armeabi-v7a`, `arm64-v8a`, `x86_64`) + new code offset Java DEX savings; per-ABI splits (`--split-per-abi`) were out of Wave 0 scope.
- **Certificate Parity Verification:**
  - `apksigner verify --verbose --print-certs build\app\outputs\flutter-apk\app-release.apk` $\rightarrow$ `Verifies`, V2 scheme, SHA-256 `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`
  - `jarsigner -verify build\app\outputs\bundle\release\app-release.aab` $\rightarrow$ `jar verified.`
  - `keytool -printcert -jarfile build\app\outputs\bundle\release\app-release.aab` $\rightarrow$ `1D:8F:CE:67:AB:08:CA:AA:A8:77:95:FA:FA:38:77:1A:CD:CB:CC:7C:A4:C6:D4:42:8E:CD:35:A3:85:68:22:74` (**100% parity**)
- **Physical Device (`BAB00016546`):**
  - `adb -s BAB00016546 install -r build\app\outputs\flutter-apk\app-release.apk` $\rightarrow$ `Performing Streamed Install` / `Success` (clean in-place upgrade preserving package data).
  - `am start -W -n com.example.paws_music/.MainActivity` $\rightarrow$ `Status: ok`, `Complete`, alive `PID=15583` (`versionCode=15`, `versionName=1.8.3`).
  - `logcat *:E` check showed **0** `FATAL EXCEPTION`, **0** `ClassNotFoundException`, **0** `MissingPluginException`, **0** `UnsatisfiedLinkError`.
  - *Not Tested on Device Yet:* Interactive UI taps for local audio playback and OTA check dialog inside the newly built R8 binary (`PROD-02` interactive verification pending).

---

## 9. Remaining Gaps & Open Risks

1. `.github/workflows/android-release.yml` changes (`EXPECTED_CERT_SHA256`, AAB parity, `key.properties` guard) have not yet executed on a live GitHub Actions runner (`git push` / `v*` tag out of Wave 0 scope).
2. `update/manifest.json` (`v1.8.3`) still lacks `expiresAt` and `appUpdateServiceProvider` keeps `requireExpiresAt: false` until maintainer signs `v1.8.4` (`Stage 2`).
3. Interactive local playback and OTA check smoke on the R8 APK installed on `BAB00016546` was not driven end-to-end via UI taps.

---

## 10. Exit Criteria Assessment

| Exit Criterion | Status | Notes |
| :--- | :---: | :--- |
| Application identity ADR approved (`PROD-01`, `P3-3`) | **PASS** | `ADR-001` Option A approved (`ACCEPTED_RISK`). |
| `PROD-03` achieves 3/3 consecutive full-suite passes | **PASS** | `3/3` runs (`329/329` each) under `flutter test --no-pub -j 2`. |
| R8 release build compiles & runs cleanly | **PASS (Boot) / PARTIAL (Interactive)** | APK + AAB + `mapping.txt` built; installed & booted cleanly on `BAB00016546`; interactive playback/OTA UI check pending. |
| Certificate pinning & APK/AAB parity verified | **PARTIAL** | Verified locally via `apksigner` + `keytool`; awaiting live GitHub Actions `Android Release` run. |
| OTA `expiresAt` $\le$ 90d works + compatible migration strategy | **PARTIAL** | Policy, `requireExpiresAt`, CLI default, and unit tests complete; `v1.8.4` manifest signing & flipping default `requireExpiresAt: true` remain Stage 2. |

**Overall Wave 0 Conclusion:** **`PARTIALLY COMPLETED`** — All code, test, build, and documentation tasks authorized within Wave 0 boundaries are complete and verified cleanly without touching Waves 1–4.

---

## 11. Recommended Next Steps

1. Run a 2-minute interactive smoke on the already-installed R8 APK on `BAB00016546` (play 1 local track + tap **Settings $\rightarrow$ Check for updates**) to close `PROD-02`'s device smoke item.
2. When ready to commit & push Wave 0 changes + trigger the next release tag (`v1.8.4`), verify GitHub Actions `Android Release` passes the new pinned SHA-256 & AAB parity checks (`P1-1`, `P2-6`), sign `update/manifest.json` with `tool/sign_ota_manifest.dart sign` (which now auto-adds `+90d` `expiresAt`), and flip `requireExpiresAt: true` in `update_provider.dart` (`Stage 2` for `PROD-05`/`P1-2`).
3. Proceed to **Wave 1** (`YTM-07` authenticated stream resolution, `YTM-08` 429/timeout handling, `YTM-01` WebView cookie cleanup, `YTM-11`/`YTM-12` proxy resilience, `P1-3` OTA key rotation SOP) once Wave 0 commits are reviewed.
