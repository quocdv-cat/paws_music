# Paws Music — Workstream 5 Release Candidate Preparation & Verification Report

**Repository:** `quocdv-cat/paws_music`  
**Workstream Branch:** `chore/prepare-release-v1.8.6` *(branched from `origin/main` `e05af1a`; supersedes stacked PRs #8–#12 now merged to `main`)*  
**Verification Date:** `2026-12-13` *(initial WS5 cryptographic verification `2026-12-12`; updated for `v1.8.6+18` version bump & Gate 1 hardware closure on `e05af1a`)*  
**Published Release Verified:** `v1.8.5` (`1.8.5+17`, tag `v1.8.5` at `2ff5999`, signed OTA manifest at `2333db5`)  
**Next Release Candidate Prepared:** `v1.8.6+18` *(`pubspec.yaml` bumped to `1.8.6+18`; Gate 1 **PASS**; Production Signing & OTA Manifest Signing remain **`BLOCKED`** per Stop Condition B)*  
**Distribution Channel:** GitHub Releases (`app-release.apk`) + Ed25519 OTA ([`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md) Option A — `com.example.paws_music`; Google Play ineligible)

---

## 1. Executive Summary & Stop Condition B Compliance

Workstream 5 separates **cryptographic verification of the currently published `v1.8.5+17` release** from **preparation of the next release candidate (`v1.8.6+18`)**:

| Scope | Overall Status | Summary |
| :--- | :---: | :--- |
| **`v1.8.5+17` Published Release Cryptographic Verification** | **`RELEASE_VERIFIED`** *(Artifacts & OTA)* | Downloaded official GitHub Release [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) assets (`app-release.apk`, `app-release.aab`, `SHA256SUMS.txt`) into an external temp folder (`%TEMP%\paws_v185_verify\`). Independently verified SHA-256 parity, APK `v2+v3` signing (`apksigner`), AAB signing (`jarsigner`/`keytool`), APK/AAB pinned production cert parity (`1d8fce67...2274`), Ed25519 `update/manifest.json` (`paws-ota-2026-01`, `expiresAt: 2027-03-12T00:00:00Z`), `41/41` OTA security/update unit tests, `6/6` Kotlin JUnit tests, and local fail-closed release signing. |
| **`v1.8.4+16 -> v1.8.5+17` Physical In-Place Upgrade** | **`BLOCKED` / `UNVERIFIED`** | Physical Android 10 device `BAB00016546` (`vsmart Active 3`, historically running `v1.8.4+16`) disconnected via ADB before WS3/WS4 execution (`adb devices -l` empty; see [`WAVE3_PHYSICAL_VALIDATION_REPORT.md`](WAVE3_PHYSICAL_VALIDATION_REPORT.md) & [`PHASE_B_REVALIDATION_REPORT.md`](PHASE_B_REVALIDATION_REPORT.md)). Only `Pixel_6a` emulator (API 37) R8 APK install/boot (`versionCode=17`, `FATAL_COUNT=0`) is verified. |
| **`v1.8.6+18` Candidate Signing & OTA Publication** | **`BLOCKED` (Stop Condition B)** | Authorized production `.jks` keystore credentials (GitHub Actions `production-release` environment `30254875862`) and offline Ed25519 private seed (`paws-ota-2026-01.ed25519.key`) are intentionally unavailable in the agent environment. Per Stop Condition B, `pubspec.yaml` is bumped to `1.8.6+18` for PR #13 release prep while `update/manifest.json` remains untouched and cryptographically valid for `v1.8.5+17` until maintainer `v1.8.6` tag/signing. |
| **Release Gate 1 (Internal Testing)** | **`PASS`** | Gate 1 code fixes (`G1-PERM` in PR #9, `G1-QUEUE` & `G1-CLEANUP` + `d8967a6` cold-launch guard in PR #11) and Phase C P2 fixes (`P2-7`, `P2-9`, `P2-10` in PR #12) are merged into `origin/main` (`e05af1a`, `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) PASS, `401/401`, `67.78%`) and validated on physical Active 3 (`BAB00016546`) and Pixel 6a (`GR0812523261JE`). See [`GATE1_FINAL_CLOSURE_REPORT.md`](GATE1_FINAL_CLOSURE_REPORT.md) §11. |
| **Release Gates 2 & 3 (Beta & Production)** | **`FAIL` / `BLOCKED`** | Physical-device Phase B playback/soak (`PHB-01`–`PHB-11`), Wave 3 live YTM/offline/upgrade (`YTM-01`–`YTM-10`, `UPG-185`, `REG-UPD-02`), remaining backlog (`PROD-07`, `PROD-08`, `P2-8`, `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4`), and maintainer `v1.8.6+18` production/OTA signing remain incomplete. |

### Companion Verification Reports
- **APK Cryptographic Verification:** [`APK_SIGNING_VERIFICATION.md`](APK_SIGNING_VERIFICATION.md)
- **AAB Cryptographic Verification & Signer Parity:** [`AAB_SIGNING_VERIFICATION.md`](AAB_SIGNING_VERIFICATION.md)
- **OTA Manifest & Negative-Case Security Verification:** [`OTA_VALIDATION_REPORT.md`](OTA_VALIDATION_REPORT.md)
- **`PROD-07` Dependency Migration Plan:** [`PROD07_DEPENDENCY_MIGRATION_PLAN.md`](PROD07_DEPENDENCY_MIGRATION_PLAN.md)

---

## 2. Published `v1.8.5+17` Release Verification Matrix

All downloaded release binaries were kept strictly outside the Git workspace (`%TEMP%\paws_v185_verify\`) and verified locally on `2026-12-12`:

| Check | Tool / Source | Expected | Observed | Result |
| :--- | :--- | :--- | :--- | :---: |
| **GitHub Release Assets** | `gh release download v1.8.5` | `app-release.apk`, `app-release.aab`, `SHA256SUMS.txt` | All 3 downloaded (`79,281,532` B, `77,566,709` B, `164` B) | **PASS** |
| **APK SHA-256 & Size Parity** | `Get-FileHash -Algorithm SHA256` vs `SHA256SUMS.txt` & `update/manifest.json` | `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`, `79281532` B | Exact match across APK, `SHA256SUMS.txt` (clean basename), and `update/manifest.json` | **PASS** |
| **AAB SHA-256 Parity** | `Get-FileHash -Algorithm SHA256` vs `SHA256SUMS.txt` | `B89089099F0BAFF62D0149DB080845F646246C12F87FA0376DC55F232DE1E8F2` | Exact match (`77,566,709` B, clean basename) | **PASS** |
| **APK Signature & Schemes** | `apksigner verify --verbose --print-certs` (build-tools `36.0.0`) | `Verifies`, `v2=true`, `v3=true`, no `CN=Android Debug`, pinned cert `1d8fce67...2274` | `Verifies`, `v1=false`, `v2=true`, `v3=true`, 1 signer (`CN=Dong Quoc, ...`), RSA-2048, cert SHA-256 `1d8fce67...2274` | **PASS** |
| **APK Metadata** | `aapt2 dump badging` & `apkanalyzer` | `com.example.paws_music`, `17`, `1.8.5`, `minSdk=24`, `targetSdk=36` | Exact match; ABIs `arm64-v8a`, `armeabi-v7a`, `x86_64` | **PASS** |
| **AAB Signature & Parity** | `jarsigner -verify` + `keytool -printcert -jarfile` (JDK 17) | `jar verified`, identical cert SHA-256 `1d8fce67...2274` | `jar verified`, SHA-256 `1D:8F:CE:67:...:22:74` (valid `2026-12-06` to `2054-04-23`) | **PASS** |
| **OTA Manifest Ed25519 Verify** | `dart run tool/sign_ota_manifest.dart verify` | `Verification PASSED` (`paws-ota-2026-01`, `1.8.5+17`, `expiresAt <= 90d`) | `Verification PASSED (keyId=paws-ota-2026-01, versionCode=17, versionName=1.8.5)` | **PASS** |
| **OTA Negative-Case Unit Tests** | `flutter test --no-pub test/ota_manifest_security_test.dart test/app_update_test.dart` | `100%` pass | `41/41` PASS (`28` security + `13` update/UI) | **PASS** |
| **Android Kotlin Unit Tests** | `.\gradlew.bat :app:testDebugUnitTest` | `100%` pass | `6/6` PASS (`AudioEffectsManagerTest` 2, `MediaArtworkHelperTest` 2, `YouTubeLoginActivityHelperTest` 2) | **PASS** |
| **Fail-Closed Release Signing** | `flutter build apk --release --no-pub` (no creds) | Exit non-zero with `"Refusing to fall back to debug signing"` | Exit `1`; blocked `:app:compileFlutterBuildRelease`, `:app:packageReleaseResources`, `:app:packageRelease`, `:app:assembleRelease` | **PASS** |
| **Repository Secret Hygiene** | Workspace file scan (`key.properties`, `*.jks`, `*.keystore`, `*.ed25519.key`, `*.p12`, `*.pem`) | `0` committed signing secrets | `0` files found | **PASS** |
| **In-Place Upgrade (`1.8.4+16 -> 1.8.5+17`)** | Physical device `BAB00016546` (`UPG-185`) | Clean `adb install -r` preserving Drift DB | **`BLOCKED` / `UNVERIFIED`** (`BAB00016546` disconnected via ADB) | **BLOCKED** |

---

## 3. Security Controls & Dependency Hygiene Audit (`2333db5`)

### 3.1 Verified Application Security Controls
- **Release Signing Guard (`android/app/build.gradle.kts`):** Fail-closed `GradleException` blocks all `*Release*` tasks when `android/key.properties` or `PAWS_KEYSTORE_*` env vars are missing/incomplete; `enableV2Signing = true` and `enableV3Signing = true`; R8 minification (`isMinifyEnabled = true`) and resource shrinking (`isShrinkResources = true`) with explicit `proguard-rules.pro`.
- **Release CI Governance (`.github/workflows/android-release.yml`):** Protected by GitHub deployment environment `production-release` (`30254875862`), rejects committed `key.properties`, pins `EXPECTED_CERT_SHA256=1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`, verifies both APK (`apksigner`) and AAB (`jarsigner`/`keytool`), and deletes temporary runner keystore in `if: always()`.
- **Credential Storage (`SecureSessionStore.kt`):** Uses `AndroidKeyStore` AES-256-GCM (`AES/GCM/NoPadding`, 128-bit tag, randomized IV) with synchronous `commit()` writes and corruption purge; `AndroidManifest.xml` enforces `android:allowBackup="false"`, `backup_rules.xml`, and `data_extraction_rules.xml` excluding `paws_secure_session.xml` and `FlutterSharedPreferences.xml`.
- **WebView Hardening (`YouTubeLoginActivity.kt`):** Non-exported (`android:exported="false"`), HTTPS-only strict host allowlist (`ALLOWED_HOSTS`, unit-tested in `YouTubeLoginActivityHelperTest.kt`), `allowFileAccess = false`, `allowContentAccess = false`, and `clearWebViewArtifacts()` purging `WebStorage`, cache, history, form data, and `CookieManager` on completion and `onDestroy()`.
- **Network & Local Proxy Hardening:** `network_security_config.xml` sets `<base-config cleartextTrafficPermitted="false" />` with loopback-only (`127.0.0.1`, `localhost`) exception; `YouTubeStreamProxy` binds exclusively to `InternetAddress.loopbackIPv4` (`127.0.0.1`) with a 128-bit CSPRNG `?token=` validated via `_constantTimeEquals`.
- **Log & Crash Redaction (`CrashReporter.kt` / `AppLogger`):** Scrubs `Authorization`, `Cookie`/`Set-Cookie`, `X-Goog-*`, Google session cookies (`SAPISID`, `__Secure-*`, etc.), and signed stream query params (`lsig`, `sig`, `expire`, `token`, `cpn`, `ip`, `n`).
- **APK FileProvider Scoping (`MainActivity.kt` + `update_file_paths.xml`):** `installApk` canonicalizes path and rejects any APK outside `<cacheDir>/updates/` before handing a `FileProvider` URI (`${applicationId}.app_updater.fileprovider`, `exported="false"`).

### 3.2 Dependency Hygiene (`flutter pub outdated`, `2026-12-12`)
Running `flutter pub outdated` on `2333db5` reported:
- **46** locked transitive/direct packages upgradable within current constraints (`crypto` `3.0.7 -> 3.0.8`, `drift` `2.34.4 -> 2.36.0`, `flutter_riverpod` `3.4.3 -> 3.5.0`, `go_router` `18.0.1 -> 18.2.0`, `http` `1.6.0 -> 1.7.0`, `permission_handler` `13.0.2 -> 13.1.1`, `share_plus` `13.3.0 -> 13.3.1`, `shared_preferences` `2.5.5 -> 2.5.6`, `uuid` `4.6.0 -> 4.7.0`, `drift_dev` `2.34.6 -> 2.36.0`).
- **8** packages constrained below latest resolvable major versions (notably `file_picker` `12.2.0 -> 13.6.1`).
- **Tracked Strategic Dependencies ([`ADR-002`](../decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md) & [`PROD07_DEPENDENCY_MIGRATION_PLAN.md`](PROD07_DEPENDENCY_MIGRATION_PLAN.md), `PROD-07` `IN_PROGRESS`):** Pub-cache inspection confirmed `sqlite3_flutter_libs: ^0.6.0+eol` is already an empty no-op stub (with `drift 2.34.4` running on `sqlite3 3.5.2` Dart Native Assets) and `on_audio_query_pluse: ^3.0.7` is isolated to 1 fallback file (`music_library_service.dart`). Both migrations are version-pinned in `PROD07_DEPENDENCY_MIGRATION_PLAN.md` and intentionally deferred from `v1.8.6+18` so `pubspec.yaml`/`pubspec.lock` remain stable ahead of hardware sign-off.

---

## 4. Next Release Candidate (`v1.8.6+18`) Preparation Package

Per **Stop Condition B**, `v1.8.6+18` is prepared on `chore/prepare-release-v1.8.6` (`pubspec.yaml` bumped to `1.8.6+18`, `CHANGELOG.md` updated to `[1.8.6+18]`) while keeping live `update/manifest.json` (`versionCode: 17`) untouched and cryptographically valid until maintainer signing:

### 4.1 Target Release Metadata
- **Target `pubspec.yaml` version:** `1.8.6+18` *(strictly monotonic: `versionCode 18 > 17`)*
- **Application ID:** `com.example.paws_music` *(unchanged per [`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md))*
- **Expected Signing Cert SHA-256:** `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`
- **Target Git Tag:** `v1.8.6`
- **Target OTA Download URL:** `https://github.com/quocdv-cat/paws_music/releases/download/v1.8.6/app-release.apk`
- **Target OTA Key ID:** `paws-ota-2026-01` *(or dual-key bridge if rotating per [`docs/IN_APP_UPDATE_GUIDE.md`](../IN_APP_UPDATE_GUIDE.md) §6.1)*
- **Target OTA Expiry Window:** `<= releaseDate + 90 days` UTC (`YYYY-MM-DDTHH:MM:SSZ`)

### 4.2 Maintainer Execution Checklist (Status for `v1.8.6+18` & Gates 1–3)
1. **Merge Hardening PRs (#8–#12) to `main` — DONE (`e05af1a`):** PRs #8 (`46cf6a0`), #9 (`233e601`), #10 (`4269fac`), #11 (`510dd61` incl. `d8967a6`), and #12 (`e05af1a`) are merged to `main` with `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) **PASS** (`401/401` tests, `67.78%` coverage, `6/6` Kotlin JUnit, `8/8` Python `unittest`, fail-closed signing guard). Zero Drift schema migration (`schemaVersion` remains `3`).
2. **Execute Physical-Device Validation (Gate 1 DONE; Gate 2/3 Remaining):**
   - **Gate 1 Hardware Closure — PASS (`BAB00016546` & `GR0812523261JE`):** Active 3 passed `G1-PERM`, `G1-CLEANUP`, and PR #8 Screen-OFF/Deep-Doze auto-advance; Pixel 6a re-verified `origin/main` `e05af1a` Case A/B/C cold-launch queue restore (`PAUSED` stays `PAUSED`, `PLAYING` auto-resumes, `0` `AndroidEqualizer` timeouts).
   - **Gate 2 / Gate 3 Hardware Validation — BLOCKED:** Connect physical devices, run [`WAVE3_PHYSICAL_VALIDATION_PLAN.md`](WAVE3_PHYSICAL_VALIDATION_PLAN.md) (`UPG-185`, `YTM-01`–`YTM-10`) and [`PHASE_B_REVALIDATION_PLAN.md`](PHASE_B_REVALIDATION_PLAN.md) (`PHB-01`–`PHB-11`) + TalkBack (`REG-A11-02`).
3. **Bump Version & Changelog — DONE (`chore/prepare-release-v1.8.6`):** Updated `pubspec.yaml` to `version: 1.8.6+18` and promoted entries in `CHANGELOG.md` to `## [1.8.6+18]`.
4. **Trigger Authorized Production Signing (Maintainer Only — Stop Condition B):** After merging PR #13, push annotated tag `v1.8.6` and manually approve the `production-release` deployment gate (`30254875862`) in `.github/workflows/android-release.yml`.
5. **Verify Signed Release Assets:** Download `app-release.apk`, `app-release.aab`, and `SHA256SUMS.txt` from GitHub Release `v1.8.6`; confirm `apksigner` (`v2=true, v3=true`, `1d8fce67...2274`), `jarsigner`/`keytool` parity, and exact APK `fileSize` + `sha256`.
6. **Sign & Verify `update/manifest.json` Offline:**
   ```powershell
   dart run tool/sign_ota_manifest.dart sign `
     --manifest update/manifest.json `
     --private-key <OUTSIDE_REPO_PATH>\paws-ota-2026-01.ed25519.key `
     --key-id paws-ota-2026-01
   dart run tool/sign_ota_manifest.dart verify `
     --manifest update/manifest.json `
     --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" `
     --key-id paws-ota-2026-01
   ```
7. **Verify In-Place OTA Upgrade (`1.8.5+17 -> 1.8.6+18`):** Test UI-triggered OTA download, `Isolate` SHA-256 verification, `MainActivity.verifyApkInternal`, and Drift SQLite preservation on physical Android hardware (`REG-UPD-02`).
8. **Schedule Post-RC Maintenance PRs:** Execute `PROD-07` Track A (`sqlite3_flutter_libs` removal) and, post-`REG-STG-02`, Track B (`on_audio_query_pluse` retirement) per [`PROD07_DEPENDENCY_MIGRATION_PLAN.md`](PROD07_DEPENDENCY_MIGRATION_PLAN.md), plus `P2-8`/`P2-14` (`schemaVersion 3 -> 4`).

### 4.3 `v1.8.6+18` Blocked Artifacts Ledger (Stop Condition B)
| Artifact / Step | Status | Blocking Reason |
| :--- | :---: | :--- |
| Signed `v1.8.6+18` `app-release.apk` | **`BLOCKED`** | Production `.jks` keystore is protected in GitHub `production-release` environment (`30254875862`); agent cannot sign or trigger release tags. |
| Signed `v1.8.6+18` `app-release.aab` | **`BLOCKED`** | Same as above. |
| `v1.8.6+18` `SHA256SUMS.txt` | **`BLOCKED`** | Depends on CI-built signed `v1.8.6+18` APK and AAB. |
| Signed `v1.8.6+18` `update/manifest.json` | **`BLOCKED`** | Offline Ed25519 private seed (`paws-ota-2026-01.ed25519.key`) is strictly outside repo/agent access; live `v1.8.5+17` manifest preserved intact. |

---

## 5. Stacked PR & CI Lineage

| Workstream | Branch | PR | Commit | `Android CI` Run |
| :--- | :--- | :---: | :---: | :--- |
| **Baseline / Main** | `main` (`v1.8.5+17`) | — | `2333db5` | [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`success`) + Release [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) (`success`) |
| **WS1** | `hardening/documentation-reconciliation` | [#2](https://github.com/quocdv-cat/paws_music/pull/2) | `33b6722` | [`#48953341756`](https://github.com/quocdv-cat/paws_music/actions/runs/48953341756) (`success`) |
| **WS2** | `hardening/coverage-enforcement` | [#3](https://github.com/quocdv-cat/paws_music/pull/3) | `7cd88a7` | [`#48955184041`](https://github.com/quocdv-cat/paws_music/actions/runs/48955184041) (`success`) |
| **WS3** | `validation/wave3-physical-validation` | [#4](https://github.com/quocdv-cat/paws_music/pull/4) | `6683c3e` | [`#48968328323`](https://github.com/quocdv-cat/paws_music/actions/runs/48968328323) (`success`) |
| **WS4** | `validation/phase-b-revalidation` | [#5](https://github.com/quocdv-cat/paws_music/pull/5) | `df38bdd` | [`#48969104894`](https://github.com/quocdv-cat/paws_music/actions/runs/48969104894) (`success`) |
| **WS5** | `release/candidate-preparation` | [#6](https://github.com/quocdv-cat/paws_music/pull/6) *(merged)* | `e16a80a` (`dd16e21`) | [`#48969988420`](https://github.com/quocdv-cat/paws_music/actions/runs/48969988420) (`success`) |
| **WS6** | `audit/final-production-readiness` | [#7](https://github.com/quocdv-cat/paws_music/pull/7) *(merged)* | `56e35ee` | [`#48970694754`](https://github.com/quocdv-cat/paws_music/actions/runs/48970694754) (`success`) |
| **Foreground/Wakelock** | `bugfix/background-transition-foreground-wakelock` | [#8](https://github.com/quocdv-cat/paws_music/pull/8) *(merged)* | `46cf6a0` | [`#48981181616`](https://github.com/quocdv-cat/paws_music/actions/runs/48981181616) (`success`) |
| **Gate 1 Stage 1 (Code)** | `fix/gate1-permission-ui-and-test-stability` | [#9](https://github.com/quocdv-cat/paws_music/pull/9) *(merged `233e601`)* | `b50ba3b` | [`#49079009693`](https://github.com/quocdv-cat/paws_music/actions/runs/49079009693) (`success`) |
| **Gate 1 Stage 1 (Docs)** | `docs/reconcile-gate1-evidence` | [#10](https://github.com/quocdv-cat/paws_music/pull/10) *(merged `4269fac`)* | `c436e55` | [`#49079404888`](https://github.com/quocdv-cat/paws_music/actions/runs/49079404888) (`success`) |
| **Gate 1 Stage 2 (Queue/Cleanup + Cold Guard)** | `fix/gate1-queue-recovery-and-safe-cleanup` | [#11](https://github.com/quocdv-cat/paws_music/pull/11) *(merged `510dd61`)* | `d15448f` + `d8967a6` | [`#49081582085`](https://github.com/quocdv-cat/paws_music/actions/runs/49081582085) + [`#49098299086`](https://github.com/quocdv-cat/paws_music/actions/runs/49098299086) + [`#49099672455`](https://github.com/quocdv-cat/paws_music/actions/runs/49099672455) (`success`) |
| **Phase C P2 Debt & RC Prep** | `hardening/phase-c-p2-debt` | [#12](https://github.com/quocdv-cat/paws_music/pull/12) *(merged `e05af1a`)* | `2f8e19f` + `67ec0b0` | [`#49085225801`](https://github.com/quocdv-cat/paws_music/actions/runs/49085225801) + [`#49099762959`](https://github.com/quocdv-cat/paws_music/actions/runs/49099762959) + [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) (`success`) |
| **Gate 1 Closure & `v1.8.6+18` Prep** | `chore/prepare-release-v1.8.6` | *PR #13* | *This branch* | *Pending push* |
