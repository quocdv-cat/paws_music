# Paws Music — Release Acceptance Checklist

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Audited Baseline:** `69288e3df2bf9120e24c92607bf46e37301e0404` (`v1.8.3+15`)  
**Distribution Model:** GitHub-hosted Release APK with Ed25519-signed in-app OTA updates *(with Google Play Store divergence noted explicitly)*

> [!CAUTION]
> **Hard Gate Rule:** A release gate **MUST NOT PASS** while any of its required `P0` blockers remain `OPEN`, `IN_PROGRESS`, or `FIXED_PENDING_TEST` (without verified evidence). All findings referenced below map to [`FINDINGS_REGISTER.md`](FINDINGS_REGISTER.md).

---

## Baseline Snapshot Updated After Wave 1 Implementation (`2026-12-10`)

| Gate | Target Audience | Current Gate Status | Progress & Remaining Blocking Reasons |
| :--- | :--- | :---: | :--- |
| **Gate 1: Internal Testing** | Developer / QA devices | **FAIL** *(pending Wave 0 OTA Stage 2 & Wave 1 Linux CI + device checks)* | Wave 0 OTA Stage 2 (`PROD-05`, `P1-2`) remains `FIXED_PENDING_TEST`; Wave 1 automated checks (`342/342` local Windows, `:app:testDebugUnitTest` local) still await GitHub Actions Linux CI and physical-device verification; pre-existing Android 10 (API 29) `/storage/emulated/0` `EACCES` local-path quirk remains tracked for Wave 2 |
| **Gate 2: Controlled GitHub APK Beta** | Opt-in beta testers via GitHub Releases + OTA | **FAIL** *(Wave 1 device/CI checks + Wave 0 Stage 2 + Wave 2 open)* | Wave 1 automated/doc items (`YTM-08`, `YTM-12`, `YTM-04`, `YTM-13`, `P1-3`, `P2-1`–`P2-4`) **VERIFIED (Local Windows)** *(pending Linux CI)*; `YTM-07` (`P0`), `YTM-01`, `YTM-11`, `P2-5`, `PROD-14` (`FIXED_PENDING_TEST`) + `P1-2`/`PROD-05` Stage 2 await live CI/device sign-off; Wave 2 Phase C `P1-1`, `P1-2`, `P1-4`, `P1-5`, `P1-7` remain `OPEN` |
| **Gate 3: Stable Production** | General public (GitHub Release; Play Store ineligible per `ADR-001`) | **FAIL** *(Waves 1–4 open)* | All Gate 2 blockers + Wave 3 offline download P1s (`YTM-09`, `YTM-14`–`YTM-16`), remaining Wave 2 scaling P1s (`P1-3`, `P1-6`, `P1-8`, `P1-9`), `PROD-04`, `PROD-06`, `PROD-07`, `PROD-11`, and unverified Phase B / E physical-device suite |

---

## Gate 1 — Internal Testing *(Developer & QA Engineering Builds)*

*Purpose: Validate fast iteration builds before distributing outside maintainer devices.*

### 1.1 Required Findings to Resolve
- **Wave 0 Prerequisites:** `PROD-01` (`P0`) / `P3-3` (`Phase A`) — `ACCEPTED_RISK` in [`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md); `PROD-03` (`P1`) — **VERIFIED** (`3/3` `-j 2` PASS).
- *Open P1–P3 audio/YTM/offline bugs may remain tracked for testing provided testers are explicitly informed and local playback safety is intact.*

### 1.2 Security Requirements
- Debug or CI-signed test builds must never commit `android/key.properties`, `*.jks`, or `*.ed25519.key` to Git.
- Fail-closed Gradle guard (`buildTypes.release` never falling back to debug signing) remains verified in `android-ci.yml`.
- YTM cookies remain stored in `SecureSessionStore` (`AndroidKeyStore` AES-256-GCM) and are excluded from `backup_rules.xml` / `BackupService`.

### 1.3 OTA Requirements
- Internal OTA tests using staging/test manifest URLs (`!kReleaseMode`) pass `Ed25519ManifestVerifier`, `Isolate` SHA-256 verification, and `PackageManager` digest checks without bypassing signature verification on release builds.

### 1.4 Application Identity Requirements
- If migrating from `com.example.paws_music` under `PROD-01`, internal testers perform a documented one-time clean uninstall/reinstall after the ADR cutover.

### 1.5 Test Requirements
- `flutter analyze --no-pub`: **0 issues**.
- `flutter test --no-pub -j 2`: **100% pass** across 3 consecutive runs (`PROD-03` resolved).
- `./gradlew :app:testDebugUnitTest`: **PASS**.

### 1.6 Physical-Device Validation Requirements
- Smoke install + local audio play/pause/next/prev on >= 1 real Android device (`adb install`).
- Confirm no crash on startup, permissions prompt, or MediaStore scan.

### 1.7 Documentation Requirements
- Internal release notes / PR description accurately list tested commits and known open bugs.

### 1.8 Conditions That Prohibit Release (Gate 1)
- Any failure in `flutter analyze`, `flutter test -j 2`, or fail-closed Gradle release guard.
- Any committed credential, private key, or plaintext cookie fallback.
- Proceeding with external/tester OTA builds while `PROD-01` identity direction remains undecided.

---

## Gate 2 — Controlled GitHub APK Beta *(Public Opt-In Preview / Pre-Release)*

*Purpose: Distribute signed GitHub APKs with working Ed25519 OTA updates to opt-in beta users without data loss, silent upgrade lock-in, or severe YTM/audio regressions.*

### 2.1 Required Findings to Resolve
- **All P0s (`2/2`):**
  - `PROD-01` (E) / `P3-3` (A): Final permanent `applicationId` applied cleanly (if migrating) or signed GitHub-only continuity ADR approved.
  - `YTM-07` (D): Authenticated & locale-aware YouTube stream resolution implemented.
- **Wave 0 & Wave 1 P1s:** `PROD-02` (E) + `P1-1` (A) + `P2-6` (A) (R8 minification + CI cert SHA-256 pinning), `PROD-03` (E), `PROD-05` (E) + `P1-2` (A) (OTA `expiresAt`), `P1-3` (A) (OTA rotation/revocation/rollback SOP), `YTM-01` (D), `YTM-08` (D), `YTM-11` (D), `YTM-12` (D).
- **Critical Wave 2 Audio/DB P1s:** `P1-1` (C) (crossfade completion race), `P1-2` (C) (stale gapless window), `P1-4` (C) + `P1-5` (C) (DSP clipping headroom + LoudnessEnhancer fade jump), `P1-7` (C) (playlist reorder corruption).

### 2.2 Security Requirements
- R8 (`isMinifyEnabled = true`, `isShrinkResources = true`) active in `buildTypes.release` with verified ProGuard rules.
- `android-release.yml` pins production SHA-256 cert digest (`1d8fce67...` or rotated prod key) and verifies APK + AAB signer equality.
- `YouTubeLoginActivity.onDestroy()` clears unencrypted Chromium WebView cookies/WebStorage immediately (`YTM-01`).
- Diagnostic scrubbing covers secondary Google cookies/headers (`YTM-04` / `PROD-14` partial) and loopback proxy validates session token (`YTM-13`).

### 2.3 OTA Requirements
- `update/manifest.json` signed with Ed25519 key `paws-ota-2026-01` **and includes bounded `--expires-at` (`<= 90` days)** (`P1-2` / `PROD-05`).
- Verified in-place OTA upgrade test from previous release (`vN-1` -> `vN`) preserving Drift DB, favorites, playlists, lyrics, and settings without uninstalling.
- `docs/IN_APP_UPDATE_GUIDE.md` updated with Ed25519 signing, rotation, revocation, and rollback procedures (`P1-3`).

### 2.4 Application Identity Requirements
- `applicationId` matches OTA `UpdateManifest` validation, `FileProvider` authority (`${applicationId}.app_updater.fileprovider`), and GitHub release asset naming identically. Never changed casually after Beta ships.

### 2.5 Test Requirements
- `flutter analyze --no-pub`: **0 issues**.
- `flutter test --no-pub -j 2`: **100% pass** including new regression tests for `YTM-07`, `YTM-08`, `YTM-11`/`YTM-12`, and Wave 2 audio/DB fixes (`REGRESSION_TEST_MATRIX.md`).
- `./gradlew :app:testDebugUnitTest` + CI `Android Release` workflow: **PASS**.

### 2.6 Physical-Device Validation Requirements
- Signed R8 release APK tested on >= 2 Android devices (different Android versions / OEMs if available) covering:
  - In-place OTA update from prior signed release.
  - Local MP3/FLAC/M4A playback, EQ/BassBoost/ReplayGain/crossfade listening (no clicks/clipping).
  - YouTube Music WebView login, Premium/restricted track playback, search, and Wi-Fi $\leftrightarrow$ mobile data handoff.
  - Background MediaSession / lockscreen / Bluetooth controls.

### 2.7 Documentation Requirements
- GitHub Pre-Release notes accurately match commit changelog + SHA-256 checksums (`P3-1` basename format preferred).
- Known limitations for remaining Wave 3/4 items clearly disclosed in beta notes.

### 2.8 Conditions That Prohibit Release (Gate 2)
- Any open `P0` (`PROD-01` or `YTM-07`).
- Unsigned manifest, missing `expiresAt`, CI without cert SHA-256 pinning, or R8 boot crash.
- Any playlist corruption (`P1-7`), crossfade double-skip (`P1-1`), or unhandled YTM auth cookie persistence (`YTM-01`).

---

## Gate 3 — Stable Production *(General Public GitHub Release &/or Play Store Candidate)*

*Purpose: Certify public production stability, offline/large-library reliability, WCAG accessibility, documentation accuracy, and full device validation.*

### 3.1 Required Findings to Resolve
- **All `P0` (`2/2`):** `PROD-01`, `YTM-07` **VERIFIED**.
- **All `P1` (`26/26`):** All Wave 0–4 `P1`s resolved and **VERIFIED** (including `P1-3` (C) format honesty, `P1-6` (C) pagination invalidation, `P1-8` (C) queue serialization, `P1-9` (C) pagination migration, `YTM-09`, `YTM-14`–`YTM-16` offline download lifecycle, `PROD-04` full docs, `PROD-06` WCAG contrast, `PROD-07` dependency hygiene plan).
- **All Security/A11y/Scaling `P2`s affecting production integrity:** `P2-2`, `P2-3`, `P2-5` (Phase A), `P2-7`, `P2-8`, `P2-9`, `P2-10` (Phase C), `YTM-02`, `YTM-03`, `YTM-04`, `YTM-13` (Phase D), `PROD-11`, `PROD-12`, `PROD-13`, `PROD-14` (Phase E). *(Any deferred `P2`/`P3` must have explicit `ACCEPTED_RISK` rationale signed off in `FINDINGS_REGISTER.md`.)*

### 3.2 Security Requirements
- All Gate 2 security controls **plus**:
  - `!kReleaseMode` guard on `--dart-define` OTA keys (`P2-2` Phase A).
  - Client `maxSeenVersionCode` persistence (`P2-3` Phase A).
  - GitHub Deployment `environment: production-release` approval + protected `main` / `v*` tags (`P2-5` Phase A).
  - If publishing to Google Play Store: flavor split removing `REQUEST_INSTALL_PACKAGES` from Play AAB (`PROD-14`).

### 3.3 OTA Requirements
- All Gate 2 OTA controls **plus** verified key-rotation dry-run test (`paws-ota-2026-01` + test secondary key) and verified rollback / manifest-expiry behavior on device.

### 3.4 Application Identity Requirements
- Reverse-DNS `applicationId` finalized cleanly (`PROD-01`), zero template `com.example.*` if targeting Google Play, and matching across Gradle, Manifest, Kotlin packages/channels, `update_models.dart`, and `README.md`.

### 3.5 Test Requirements
- `flutter analyze --no-pub`: **0 issues** (and `search_screen.dart` `@protected` ignore removed).
- `flutter test --no-pub -j 2`: **100% pass** including 5,000-track file-backed SQLite/queue benchmarks, backup validation/edge-case tests, YTM 429/download/continuation tests, and WCAG contrast/`2.0x` text-scale widget tests.
- Native Android JUnit suite passes with expanded coverage for `SecureSessionStore`, `AudioEffectsManager`, and `MainActivity`.
- CI collects fresh `lcov.info` coverage and runs `integration_test/app_smoke_test.dart` on emulator or hardware lab.

### 3.6 Physical-Device Validation Requirements *(Resolves Phase B & Phase E `UNVERIFIED`)*
- Formal **`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`** signed off after Waves 1–3 fixes:
  - Cold start `<= 1,200 ms`, scroll jank `< 3%`, PSS memory `< 250 MB` with **5,000-track** library (`Phase E` §6.1 criteria).
  - 60-minute continuous playback soak with zero `AudioTrack`/ExoPlayer leak and battery drain within targets (`<= 4%/hr` local, `<= 7%/hr` streaming).
  - Sample-level/aural check of gapless window transitions, ReplayGain + EQ + BassBoost headroom (zero clipping), phone-call/nav audio focus ducking & resume, Bluetooth AVRCP/lockscreen controls.
  - Live YTM WebView login, Premium/age-restricted playback, Wi-Fi $\leftrightarrow$ LTE switching, download cancel/resume/quota, and airplane-mode offline playback with persistent cover art.
  - TalkBack navigation & Android system `2.0x` font scaling walkthrough completed with zero clipped labels or unreachable actions.

### 3.7 Documentation Requirements
- `README.md` completely reconciled with released version, schema (`v3`), audio stack (`audio_service`), and active features (`PROD-04`).
- `CHANGELOG.md`, `CONTRIBUTING.md`, updated `docs/IN_APP_UPDATE_GUIDE.md`, and restored `docs/audits/archive/` historical audits present in repository.
- GitHub Release notes match `update/manifest.json` `changelog` and verified `SHA256SUMS.txt` basenames (`P3-1` Phase A).

### 3.8 Conditions That Prohibit Release (Gate 3)
- **ANY open `P0` or required `P1` finding.**
- Any `UNVERIFIED` status on Phase B audio/MediaSession playback, physical-device 5,000-track benchmarks, or live YTM authenticated streaming.
- Any flaky test in full parallel suite, mismatched APK/AAB cert digests, missing `expiresAt` on `update/manifest.json`, or stale/inaccurate `README.md`.
