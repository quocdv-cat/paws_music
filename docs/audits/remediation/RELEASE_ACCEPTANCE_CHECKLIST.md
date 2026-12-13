# Paws Music — Release Acceptance Checklist

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Historical Audit Baseline:** `1.8.3+15` | Commit `69288e3df2bf9120e24c92607bf46e37301e0404` (`2026-12-06`)  
**Current Implementation State:** `1.8.6+18` *(RC prep on `chore/prepare-release-v1.8.6` over `main` `e05af1a`)* | Latest Published Release: `1.8.5+17` *(tag `v1.8.5` at `2ff5999` + signed OTA manifest in `2333db5`, `update/manifest.json` preserved untouched per Stop Condition B)*  
**Distribution Model:** GitHub-hosted Release APKs with Ed25519-signed in-app OTA updates ([`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md))  
**Final Audit Rollup:** [`FINAL_PRODUCTION_READINESS_AUDIT.md`](../../production-readiness/FINAL_PRODUCTION_READINESS_AUDIT.md) *(historical WS6 baseline updated by [`GATE1_FINAL_CLOSURE_REPORT.md`](../../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11: **Gate 1 = `PASS`**; **Gates 2 & 3 = `FAIL` / `BLOCKED`**)*

> [!CAUTION]
> **Hard Gate Rule:** A release gate **MUST NOT PASS** while any of its mandatory criteria lack verified evidence or while required `P0` blockers remain `OPEN`, `IN_PROGRESS`, or `FIXED_PENDING_TEST`. A passing GitHub Actions CI run alone does **not** certify Beta or Production readiness. All finding IDs map to [`FINDINGS_REGISTER.md`](FINDINGS_REGISTER.md).

---

## Current Gate Status Summary (`v1.8.6+18` RC over `main` `e05af1a`, `2026-12-13`)

| Gate | Target Audience | Current Gate Status | Evidence & Remaining Blockers |
| :--- | :--- | :---: | :--- |
| **Gate 1 — Internal Testing** | Developer / QA devices | **PASS** *(closed `2026-12-13` on `origin/main` `e05af1a` + `v1.8.6+18` RC prep)* | Wave 0 (`ADR-001`, R8, cert pinning, OTA Stage 2), `flutter analyze` (`0` issues), `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) (`401/401` tests, `67.78%` coverage), PRs #8–#12 merged cleanly (`46cf6a0`, `233e601`, `4269fac`, `510dd61` incl. `d8967a6`, `e05af1a`), `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743), WS5 `v1.8.5` APK/AAB/OTA verification ([`RELEASE_CANDIDATE_REPORT.md`](../../production-readiness/RELEASE_CANDIDATE_REPORT.md)), & `Pixel_6a` emulator smoke **PASS**. **Physical Hardware Closure:** Active 3 (`BAB00016546`, Android 10) passed `G1-PERM` (`saved · access off` / `MediaStore access is off` + `Grant access and rescan`), `G1-CLEANUP` (`33/33` retention), and PR #8 background transition under Screen OFF + battery unplugged + Deep Doze (`isForeground=true`, auto-advance `0 -> 1`, `FATAL=0`); Pixel 6a (`GR0812523261JE`, Android 17) on `origin/main` `e05af1a` passed Case A (`PAUSED` cold launch stayed `PAUSED(2)` `T+2s..T+12s` + `KEYCODE_MEDIA_PLAY` resume), Case B (`PLAYING` cold launch auto-resume), and Case C cleanup with `0` `AndroidEqualizer` timeouts/warnings and `0` `FATAL EXCEPTION`. See [`GATE1_FINAL_CLOSURE_REPORT.md`](../../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11. |
| **Gate 2 — Controlled GitHub APK Beta** | Opt-in beta testers via GitHub Releases + OTA | **FAIL / BLOCKED** | **Blocked by:** `YTM-07` (`P0`, `FIXED_PENDING_TEST`), `YTM-01`, `YTM-03`, `YTM-11`, `YTM-14`, `YTM-16` (`FIXED_PENDING_TEST` — WS3 `YTM-01`–`YTM-10` `BLOCKED` per [`WAVE3_PHYSICAL_VALIDATION_REPORT.md`](../../production-readiness/WAVE3_PHYSICAL_VALIDATION_REPORT.md)), Wave 2A/2B `FIXED_PENDING_TEST` audio/DSP/Android 10 items awaiting hardware sign-off (`P1-1`–`P1-6`, `P1-8` 5k timing, `P1-9`), missing multi-device Phase B Beta smoke, and Stop Condition B (`v1.8.6+18` production signing & live OTA `REG-UPD-02`). |
| **Gate 3 — Stable Production** | General public (GitHub Release; Google Play blocked under `ADR-001`) | **FAIL / BLOCKED** | **Blocked by:** All Gate 2 blockers + `PROD-07` (`IN_PROGRESS`, [`PROD07_DEPENDENCY_MIGRATION_PLAN.md`](../../production-readiness/PROD07_DEPENDENCY_MIGRATION_PLAN.md)), `PROD-08` & remaining Wave 2B P2/P3 backlog (`P2-8`, `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4`), TalkBack walkthrough (`PROD-11`), and unsigned [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md). |

---

## Gate 1 — Internal Testing *(Developer & QA Engineering Builds)*

*Purpose: Validate fast iteration builds before distributing outside maintainer devices.*

### 1.1 Mandatory Criteria & Current Evidence (`v1.8.6+18` RC over `main` `e05af1a`)
| Requirement | Status | Observed Evidence |
| :--- | :---: | :--- |
| **Findings:** `PROD-01` / `P3-3` identity ADR decided; `PROD-03` flaky tests resolved | **PASS** | `PROD-01` / `P3-3` `ACCEPTED_RISK` ([`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md)); `PROD-03` `VERIFIED` in CI [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880), plus `3/3` consecutive local closure runs (`377/377`) and `3/3` consecutive PR #9 `-j 2` runs (`381/381`, `67.24%` coverage) |
| **Security Controls:** Zero committed `key.properties` / `*.jks` / `*.ed25519.key`; fail-closed Gradle signing guard; `SecureSessionStore` AES-256-GCM | **PASS** | Verified in `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`Verify no signing secrets exist` + `Verify release build fails closed` PASS) |
| **OTA Validation:** Staging/live `update/manifest.json` passes `Ed25519ManifestVerifier`, `Isolate` SHA-256, & `PackageManager` digest checks without bypassing release sigs | **PASS** | `dart run tool/sign_ota_manifest.dart verify` PASS on `v1.8.5` manifest (`versionCode=17`, `expiresAt: 2027-03-12T00:00:00Z`); `ota_manifest_security_test.dart` PASS |
| **Automated Tests:** `flutter analyze --no-pub` (`0` issues), `flutter test --no-pub -j 2` (`100%` across 3 consecutive runs), `:app:testDebugUnitTest` (`PASS`) | **PASS** | Verified on `2333db5` (`Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880)), Gate 1 closure (`377/377` ×3; [`GATE1_FINAL_CLOSURE_REPORT.md`](../../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md)), and PR #9 `b50ba3b` (`381/381` ×3, `67.24%` coverage, `:app:testDebugUnitTest` PASS) |
| **Android Hardware Smoke (`>= 1` device):** startup, permission grant/denial handling, MediaStore scan, local play/pause/next/prev, queue restore, background transition | **PASS** | **Active 3 (`BAB00016546`, API 29, `d15448f`):** `G1-PERM` (`saved · access off` / `MediaStore access is off` + `Grant access and rescan`), `G1-CLEANUP` (`33/33` retention), & PR #8 Screen-OFF + Deep Doze auto-advance (`isForeground=true`, item `0 -> 1`, `FATAL=0`) PASS. **Pixel 6a (`GR0812523261JE`, API 37, `e05af1a`):** Case A (`PAUSED` cold launch stayed `PAUSED(2)` `T+2s..T+12s` + `KEYCODE_MEDIA_PLAY` resume), Case B (`PLAYING` cold launch auto-resume), & Case C cleanup PASS (`0` `AndroidEqualizer` timeouts/warnings, `FATAL=0`). |
| **Documentation:** Internal release/PR notes list tested commits & known open bugs | **PASS** | Recorded in `README.md`, `CHANGELOG.md` (`[1.8.6+18]`), `docs/audits/`, & `docs/production-readiness/` |
| **Release Artifacts:** Signed `app-release.apk`, `app-release.aab`, `SHA256SUMS.txt` match CI run | **PASS** *(for `v1.8.5+17`; `v1.8.6+18` gated on maintainer tag)* | GitHub Release [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) (`#48950695743`) verified in [`GATE1_ARTIFACT_VERIFICATION.md`](../../production-readiness/GATE1_ARTIFACT_VERIFICATION.md); `v1.8.6+18` production signing & OTA manifest signing await maintainer tag `v1.8.6` per Stop Condition B |

### 1.2 Gate 1 Fail Conditions *(All Cleared)*
- Any failure in `flutter analyze`, `flutter test -j 2`, `:app:testDebugUnitTest`, or fail-closed Gradle guard. *(Cleared)*
- Any committed signing secret, private key, or plaintext cookie fallback. *(Cleared)*
- Permission revocation leaves the installed candidate presenting cached local-file rows as accessible, or cold launch auto-plays from `PAUSED`. *(Cleared on Active 3 + Pixel 6a `e05af1a`)*
- Any app crash during Gate 1 startup, permission, scan, or playback smoke. *(Cleared)*

---

## Gate 2 — Controlled GitHub APK Beta *(Public Opt-In Preview / Pre-Release)*

*Purpose: Distribute signed GitHub APKs with working Ed25519 OTA updates to opt-in beta users without data loss, upgrade lock-in, or severe YTM/audio regressions.*

### 2.1 Mandatory Criteria & Current Evidence (`v1.8.5+17`)
| Requirement | Status | Observed Evidence / Gap |
| :--- | :---: | :--- |
| **Required Findings:** Both `P0`s (`PROD-01`, `YTM-07`), Wave 0 & Wave 1 `P1`s (`PROD-02`, `P1-1`, `P2-6`, `PROD-03`, `PROD-05`, `P1-2`, `P1-3`, `YTM-01`, `YTM-08`, `YTM-11`, `YTM-12`), and critical Wave 2 `P1`s (`P1-1`, `P1-2`, `P1-4`, `P1-5`, `P1-7` [C]) **`VERIFIED`** (or `ACCEPTED_RISK`) | **FAIL** | `PROD-01`, `PROD-02`, `PROD-03`, `PROD-05`, `P1-1`..`P1-3` (A), `P2-6` (A), `YTM-08`, `YTM-12`, `P1-7` (C) are `VERIFIED`/`ACCEPTED_RISK`; **however**, `YTM-07` (`P0`), `YTM-01`, `YTM-11`, and Wave 2A `P1-1`, `P1-2`, `P1-4`, `P1-5` remain **`FIXED_PENDING_TEST`** without hardware validation |
| **Security Controls:** R8 enabled + ProGuard rules; CI cert SHA-256 pinning (`1d8fce67...2274`); APK/AAB signer parity; WebView cookie purge (`YTM-01`); `CrashReporter` scrub (`YTM-04`); proxy `?token=` (`YTM-13`) | **PARTIAL** | R8, CI pinning, APK/AAB parity, `YTM-04`, and `YTM-13` `VERIFIED`; `YTM-01` WebView Chromium SQLite purge awaits debug `run-as` check on device |
| **OTA & Release Artifact Checks:** Signed `update/manifest.json` (`expiresAt <= 90d`, `requireExpiresAt: true`), `IN_APP_UPDATE_GUIDE.md`, GitHub Release assets + `SHA256SUMS.txt` match, live OTA `vN-1 -> vN` upgrade preserving Drift DB | **PARTIAL** | `v1.8.5` manifest, `SHA256SUMS.txt`, APK/AAB parity, & `IN_APP_UPDATE_GUIDE.md` PASS; UI-triggered OTA self-update preserving Drift DB on device awaits execution (`REG-UPD-02`) |
| **Automated Tests:** `flutter analyze` (`0`), `flutter test -j 2` (`100%`), `:app:testDebugUnitTest`, CI `Android Release` | **PASS** | Verified in [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) (`v1.8.5`) & [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`2333db5`) |
| **Android Hardware Tests (`>= 2` devices):** In-place OTA update; local MP3/FLAC/M4A playback + EQ/BassBoost/ReplayGain/crossfade listening; YTM WebView login, Premium/restricted playback & Wi-Fi $\leftrightarrow$ LTE handoff; MediaSession/lockscreen/BT controls | **FAIL** | Only `BAB00016546` `v1.8.4+16` upgrade & cold launch ran historically and `Pixel_6a` emulator `v1.8.5` cold launch ran; audio listening, YTM account/handoff, BT/lockscreen, and second physical device untested |
| **Documentation:** GitHub release notes match changelog & checksums; known Wave 3/4 limitations disclosed | **PARTIAL** | `CHANGELOG.md` updated for `v1.8.5+17`; GitHub `v1.8.5` release notes auto-generated without explicit known-limitations disclosure |

### 2.2 Gate 2 Fail Conditions
- Any open or unverified `P0` (`PROD-01` or `YTM-07`).
- Unsigned manifest, missing `expiresAt`, CI without cert SHA-256 pinning, or R8 boot crash.
- Any playlist corruption (`P1-7`), crossfade double-skip (`P1-1`), or unverified WebView auth cookie purge (`YTM-01`).

---

## Gate 3 — Stable Production *(General Public GitHub Release &/or Play Store Candidate)*

*Purpose: Certify public production stability, offline/large-library reliability, WCAG accessibility, documentation completeness, and full physical-device validation.*

### 3.1 Mandatory Criteria & Current Evidence (`v1.8.5+17`)
| Requirement | Status | Observed Evidence / Gap |
| :--- | :---: | :--- |
| **All `P0` (`2/2`) & All `P1` (`26/26`) Resolved (`VERIFIED` / `ACCEPTED_RISK`)** | **FAIL** | `1/2` `P0` (`PROD-01` `ACCEPTED_RISK`), `13/26` `P1`s `VERIFIED` (`P1-1`–`P1-3` [A], `P1-7` [C], `YTM-08`, `YTM-09`, `YTM-12`, `YTM-15`, `PROD-02`–`PROD-06`); `1` `P0` (`YTM-07`), `12` `P1`s (`FIXED_PENDING_TEST`), and `1` `P1` (`PROD-07` `IN_PROGRESS`) remain unverified/open |
| **Required Security/A11y/Scaling `P2`s (`P2-2`, `P2-3`, `P2-5` [A], `P2-7`–`P2-10` [C], `YTM-02`–`04`, `YTM-13`, `PROD-11`–`PROD-14`)** | **FAIL** | `P2-2`, `P2-3`, `P2-5` (A), `P2-7`, `P2-9`, `P2-10` (C, PR #12), `YTM-02`, `YTM-04`, `YTM-13`, `PROD-14` `VERIFIED`; `YTM-03`, `PROD-11`, `PROD-12`, `PROD-13` `FIXED_PENDING_TEST`; `P2-8` (C, deferred to v4 schema migration) remains `OPEN` |
| **Security Controls:** `!kReleaseMode` OTA key guard (`P2-2`), `maxSeenVersionCode` (`P2-3`), `production-release` deployment gate (`P2-5`), Play flavor split (`PROD-14` if Play Store) | **PASS** *(GitHub OTA)* | `P2-2`, `P2-3`, `P2-5`, `PROD-14` `VERIFIED` for GitHub APK + OTA; Google Play Store remains ineligible under [`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) |
| **Release Artifact & OTA Integrity Checks:** | | |
| — APK signature verification (`apksigner verify` + `v2`/`v3` check) | **PASS** | `v2=true, v3=true` verified in [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) & WS5 [`APK_SIGNING_VERIFICATION.md`](../../production-readiness/APK_SIGNING_VERIFICATION.md) (`P3-2` **`VERIFIED`**; `v1.8.6+18` `BLOCKED` per Stop Condition B) |
| — AAB signature verification (`jarsigner -verify` + `keytool -printcert`) | **PASS** | Verified in [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) & WS5 [`AAB_SIGNING_VERIFICATION.md`](../../production-readiness/AAB_SIGNING_VERIFICATION.md) (`v1.8.6+18` `BLOCKED` per Stop Condition B) |
| — APK/AAB signer parity & pinned production cert (`1d8fce67...2274`) | **PASS** | Verified in [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) & WS5 [`AAB_SIGNING_VERIFICATION.md`](../../production-readiness/AAB_SIGNING_VERIFICATION.md) |
| — `SHA256SUMS.txt` checksum verification | **PASS** | Clean basenames (`7B2DCD...F16E6  app-release.apk`) verified in [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) & WS5 [`APK_SIGNING_VERIFICATION.md`](../../production-readiness/APK_SIGNING_VERIFICATION.md) (`P3-1` **`VERIFIED`**) |
| — Ed25519 manifest signature & mandatory `expiresAt <= 90d` | **PASS** | Verified on `v1.8.5` in WS5 [`OTA_VALIDATION_REPORT.md`](../../production-readiness/OTA_VALIDATION_REPORT.md) (`update/manifest.json` + `requireExpiresAt: true`, `41/41` OTA tests PASS; `v1.8.6+18` signing `BLOCKED` per Stop Condition B) |
| — Key rotation dry-run & emergency revocation verification | **FAIL (Untested)** | Documented in `docs/IN_APP_UPDATE_GUIDE.md`; live dual-key rotation dry-run not yet executed on device |
| — In-place upgrade compatibility & roll-forward rollback/recovery check | **PARTIAL** | `v1.8.5` R8 APK installed & cold-booted cleanly on `Pixel_6a` emulator (`versionCode=17`, `FATAL_COUNT=0`); `BAB00016546` physical hardware UI OTA upgrade untested on `v1.8.5` |
| — GitHub Release assets (`app-release.apk`, `app-release.aab`, `SHA256SUMS.txt`) | **PASS** | Verified on [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) |
| **Automated Tests:** Zero lint bypasses (`PROD-09`), 5,000-track file-backed SQLite benchmark (`P3-2`), backup/YTM/WCAG/`2.0x` text-scale tests, expanded native JUnit, fresh `lcov.info` + `>= 60%` CI gate (`check_coverage.py`) & `integration_test` in CI (`PROD-13`) | **PARTIAL** | `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880), PR #9 [`#49079009693`](https://github.com/quocdv-cat/paws_music/actions/runs/49079009693), & PR #11 [`#49081582085`](https://github.com/quocdv-cat/paws_music/actions/runs/49081582085) PASS (`390/390`, `6/6` JUnit, `8/8` `unittest`, `>= 60%` `check_coverage.py` gate, `lcov.info` uploaded), plus PR #12 `P2-7`/`P2-9`/`P2-10` tests (`test/phase_c_p2_debt_test.dart`); CI `integration_test` gap remains |
| **Physical-Device Validation ([`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md)):** `PHB-01`–`PHB-11` signed off (5,000-track cold start `<= 1,200 ms`, jank `< 3%`, PSS `< 250 MB`, 60m soak, battery `<= 4%/hr` local / `<= 7%/hr` streaming, gapless/DSP/focus/BT AVRCP/lockscreen, live YTM login/handoff/offline airplane mode, TalkBack + `2.0x` font scale) | **FAIL (`BLOCKED` / `UNVERIFIED`)** | Zero formal Phase B sign-off; all 11 hardware categories (`PHB-01`–`PHB-11`) remain `BLOCKED` / `UNVERIFIED` on `v1.8.5+17` (`BAB00016546` disconnected via ADB in WS4 — see [`PHASE_B_REVALIDATION_REPORT.md`](../../production-readiness/PHASE_B_REVALIDATION_REPORT.md)) |
| **Documentation:** Reconciled `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `IN_APP_UPDATE_GUIDE.md`, and restored `docs/audits/` merged to `main` | **PASS** | `PROD-04` **`VERIFIED`** (`55169f8` / `#48942072386`); `ADR-002` added & `CHANGELOG.md` updated in Wave 4 |

### 3.2 Gate 3 Fail Conditions
- **ANY open or unverified `P0` or required `P1` finding.**
- Any `UNVERIFIED` status on Phase B playback/DSP/MediaSession, 5,000-track device benchmarks, TalkBack accessibility, or live YTM authenticated/offline flows.
- Missing key-rotation dry-run test, CI `integration_test` gap (`PROD-13`), or unmerged documentation governance (`PROD-04`).

---

## Gate 1 Recovery Addendum — 2026-12-12

This dated addendum records the Gate 1 recovery and final-closure run on `v1.8.5+17` (`2333db588afea931f3d6588bde873e3b0d0ea5ca`). It supplements the earlier Gate 1 evidence above; it does not alter historical Phase A/C/D/E findings.

| Gate 1 item | Current revalidation evidence |
| :--- | :--- |
| Candidate artifact | GitHub `v1.8.5` APK verified as `1.8.5+17`, package `com.example.paws_music`, SHA-256 `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`, v2/v3 signatures, expected signer certificate. **PASS** |
| Physical device and launch | vsmart Active 3 (`coconut`, API 29) connected initially; candidate was already installed. After Storage permission re-grant, cold launch returned `Status: ok`, `LaunchState: COLD`, `TotalTime: 418 ms`. USB/ADB connection later disconnected repeatedly. **PARTIAL** |
| UPG-185 | Owner authorized uninstall, removing old private data. Clean signed `1.8.4+16` install and in-place `pm install -r` to `1.8.5+17` returned `Success`; cold launch passed. **Install path PASS; populated data preservation NOT VERIFIED** |
| Permission and MediaStore | Revoke `READ_EXTERNAL_STORAGE` via ADB; cold launch succeeded with permission false, but released UI still showed "Local files · 33 songs." Grant + scan recovered the list (33). Permission-aware non-destructive UI fix and EN/VI widget regressions are in PR #9 (`b50ba3b`, CI `#49079009693` PASS); safe scan-completion & permission-gated deleted-file cleanup protecting playlist/history metadata (`G1-CLEANUP`) is implemented in PR #11 (`d15448f`, CI `#49081582085` PASS); both await hardware validation. **FAIL / FIX PENDING DEVICE VALIDATION** |
| Local playback and queue | Owner heard audio. MediaSession confirmed play, pause, resume, seek, next, previous; five rapid next events advanced playback and no crash was observed. After `am force-stop` and manual cold launch, MediaSession had no current item; `G1-QUEUE` cold-start compact v2 queue recovery & MediaSession sync fix is implemented and unit-tested in PR #11 (`d15448f`, CI `#49081582085` PASS) and awaits hardware validation. System reclaim/reboot were not tested. **PARTIAL / FIX PENDING DEVICE VALIDATION** |
| Local automated regression | Pre-fix baseline: `4/6` full `-j 2` runs passed; run 3 failed a notification artwork event wait and run 6 failed the fade ramp timing assertion. Observable-completion fixes in PR #9 (`b50ba3b`) passed `3/3` consecutive `-j 2` runs (`381/381` each) and `67.24%` coverage. |
| Android / YTM automation | `:app:testDebugUnitTest` completed `BUILD SUCCESSFUL`; current full suite includes mocked YTM reliability tests. Live signed-in YTM playback remains a Gate 2 item and was not attempted. |

Detailed records: [`GATE1_FINAL_CLOSURE_REPORT.md`](../../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md), [`GATE1_RECOVERY_FINAL_REPORT.md`](../../production-readiness/GATE1_RECOVERY_FINAL_REPORT.md), [`GATE1_ARTIFACT_VERIFICATION.md`](../../production-readiness/GATE1_ARTIFACT_VERIFICATION.md), [`UPG-185_VALIDATION_REPORT.md`](../../production-readiness/UPG-185_VALIDATION_REPORT.md), [`GATE1_MEDIASTORE_VALIDATION_REPORT.md`](../../production-readiness/GATE1_MEDIASTORE_VALIDATION_REPORT.md), and [`GATE1_LOCAL_PLAYBACK_REPORT.md`](../../production-readiness/GATE1_LOCAL_PLAYBACK_REPORT.md).

**Gate 1 Closure Addendum — 2026-12-13 (`origin/main` `e05af1a` / `v1.8.6+18` RC):**
- **Active 3 (`BAB00016546`, Android 10 / API 29, `d15448f`):** Install/Cold Launch (`9319 ms`), `G1-PERM` (`Local files / 33 saved · access off`, `MediaStore access is off` + `Grant access and rescan`), `G1-CLEANUP` (`33/33` retention), and PR #8 background Screen-OFF + Deep Doze transition (`isForeground=true`, seamless auto-advance `0 -> 1`, `FATAL=0`) **PASS**. `G1-QUEUE` initially exposed unexpected auto-play from `PAUSED` and a `2 s` `AndroidEqualizer` `TimeoutException`, resolved in `d8967a6` (`PR #11` `510dd61` / `main` `e05af1a`).
- **Pixel 6a (`GR0812523261JE`, Android 17 / API 37, `origin/main` `e05af1a`):** SHA-256 `5D290D9AB1E43583D0425C3DA50418C2D9E866A52A46F5EC08CDF13A2A7DAF0D` (`adb install -r`). Case A (`PAUSED` cold launch stayed `PAUSED(2)` across `T+2s..T+12s` + `KEYCODE_MEDIA_PLAY` resume), Case B (`PLAYING` cold launch auto-resume), and Case C cleanup **PASS** (`0` `AndroidEqualizer` timeouts/warnings, `FATAL=0`).

**Current Gate 1 recommendation: GATE 1 PASS (INTERNAL TESTING CLOSED) — GATE 2 & GATE 3 REMAIN FAIL / BLOCKED.**
