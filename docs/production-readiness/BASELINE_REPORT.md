# Paws Music — Stage 0 Production-Readiness Baseline Report

- **Inspection Date:** `2026-12-12`
- **Repository:** `quocdv-cat/paws_music`
- **Inspected Branch / `origin/main` HEAD:** `main` at `2333db588afea931f3d6588bde873e3b0d0ea5ca` *(Workstream 1 branch: `hardening/documentation-reconciliation`)*
- **Application Version (`pubspec.yaml`):** `1.8.5+17` (`versionName: "1.8.5"`, `versionCode: 17`, `applicationId: "com.example.paws_music"`)
- **Latest Git Release Tag:** [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) at `2ff5999ac504fcb54459e4a159f314697e38244e`
- **Live Signed OTA Manifest (`update/manifest.json`):** `versionCode: 17`, `versionName: "1.8.5"`, `signingKeyId: "paws-ota-2026-01"`, `signatureAlgorithm: "ed25519"`, `releaseDate: "2026-12-12"`, `expiresAt: "2027-03-12T00:00:00Z"`, `fileSize: 79281532`
- **Historical Audit Baseline:** `1.8.3+15` (`69288e3df2bf9120e24c92607bf46e37301e0404`, `2026-12-06`)

---

## 1. Engineering State Separation

| State Dimension | Reference | Summary |
| :--- | :--- | :--- |
| **Historical Audit Baseline** | `1.8.3+15` (`69288e3`, `2026-12-06`) | Original Phase A (`13`), C (`28`), D (`18`), and E (`16`) audit reports (`75` findings, Phase E baseline score `62 / 100`, `NOT READY`); `PHASE_B` historical report unavailable. |
| **Current Implementation State** | `1.8.5+17` (`2333db5` on `main`; tag `v1.8.5` at `2ff5999`) | Waves 0, 1, 2A, 3, core Wave 2B, and Wave 4 code/accessibility/hygiene/CI changes plus signed `v1.8.5` OTA manifest are committed on `main`. |
| **Current Verification State** | Host + GitHub Actions CI + `Pixel_6a` emulator vs `BAB00016546` | `flutter analyze` (`0` issues), `372/372` Flutter tests, `6/6` Kotlin JUnit tests, `Android Release #48950695743` (`v2+v3` cert parity), `tool/sign_ota_manifest.dart verify`, and `Pixel_6a` emulator smoke pass; physical device `BAB00016546` currently remains on `v1.8.4+16` and Phase B (`PHB-01`–`PHB-11`) is **`UNVERIFIED`**. |
| **Release Readiness State** | [`RELEASE_ACCEPTANCE_CHECKLIST.md`](../audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md) | **Gate 1 (Internal Testing): `FAIL`** · **Gate 2 (Controlled GitHub APK Beta): `FAIL`** · **Gate 3 (Stable Production): `FAIL`**. |

---

## 2. CI/CD, Release Artifacts & OTA Baseline

### 2.1 Latest Observed GitHub Actions Runs
| Workflow | Run ID | Target Ref / SHA | Conclusion | Observed Scope |
| :--- | :--- | :--- | :---: | :--- |
| `Android CI` | [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) | `main` (`2333db5`) | **`success`** | `flutter analyze` (`0` issues), `372/372` Flutter tests, `15138/22673` (`66.8%`) coverage (`flutter-coverage-lcov`), debug APK, `6/6` `:app:testDebugUnitTest`, fail-closed release guard |
| `Android Release` | [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) | Tag `v1.8.5` (`2ff5999`) | **`success`** | R8 signed APK + AAB, pinned cert SHA-256 `1d8fce67...2274`, `SHA256SUMS.txt` basenames, `production-release` gate |
| `Android CI` | [`#48950691715`](https://github.com/quocdv-cat/paws_music/actions/runs/48950691715) | `main` (`2ff5999`) | **`success`** | `v1.8.5+17` release prep CI verification |
| `Android CI` | [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747) | `main` (`eb5ac8b`) | **`success`** | Wave 4 accessibility, hygiene, `6/6` JUnit, `15134/22673` (`66.7%`) coverage |
| `Android CI` | [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) | `main` (`e19298a`) | **`success`** | Wave 3 YTM lifecycle & offline downloads (`368/368`) |

### 2.2 Cryptographic Release & OTA Verification (`v1.8.5+17`)
Observed by `@release-sec` (`#7`) against downloaded `v1.8.5` GitHub Release assets and verified locally on `2333db5`:
- **`app-release.apk`:** `79,281,532` bytes, SHA-256 `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` (matches `SHA256SUMS.txt` and `update/manifest.json`). `apksigner` (`build-tools 36.0.0`): `Verifies`, `v1=false`, `v2=true`, `v3=true`, RSA-2048 signer (`CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN`), cert SHA-256 `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`, `versionCode=17`, `versionName=1.8.5`, `minSdkVersion=24`, `targetSdkVersion=36`.
- **`app-release.aab`:** `77,566,709` bytes, SHA-256 `B89089099F0BAFF62D0149DB080845F646246C12F87FA0376DC55F232DE1E8F2` (matches `SHA256SUMS.txt`). `jarsigner -verify` + `keytool -printcert`: `jar verified`, identical cert SHA-256 `1D:8F:CE:67:...:22:74`.
- **`update/manifest.json`:** `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01` -> `Verification PASSED (keyId=paws-ota-2026-01, versionCode=17, versionName=1.8.5)`.

---

## 3. Test Inventory & Real Coverage Baseline (`2333db5`)

### 3.1 Automated Test Counts
- **Dart unit & widget tests (`test/*_test.dart`):** **`39`** files (`372` passing tests in `Android CI` `#48951744880` and local Windows `flutter test --no-pub --coverage`).
- **Native Android JUnit tests (`android/app/src/test/`):** **`3`** Kotlin files (`AudioEffectsManagerTest.kt`, `MediaArtworkHelperTest.kt`, `YouTubeLoginActivityHelperTest.kt` — `6` JUnit methods passing via `./gradlew :app:testDebugUnitTest`).
- **Flutter integration smoke (`integration_test/`):** **`1`** file (`app_smoke_test.dart`, executed locally on `Pixel_6a` API 37 emulator on `eb5ac8b`; **not** run in headless `android-ci.yml`).

### 3.2 Real `coverage/lcov.info` Baseline (`@coverage-eng`, `#11`, Windows Host)
Measured directly via `flutter test --no-pub --coverage` on `origin/main` (`2333db5`, `372/372` tests PASS; `99` files instrumented in `coverage/lcov.info`; `lib/main.dart` is not instrumented by host tests):

| Scope / Subsystem | Files | Hit Lines (`LH`) | Found Lines (`LF`) | Coverage | Notes |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **Raw Total (`coverage/lcov.info`)** | `99` | `15,133` | `22,673` | **`66.74%`** | Linux CI `#48951744880` reported `15,138/22,673` (`66.8%`) |
| **Generated `*.g.dart` (`app_database.g.dart`)** | `1` | `456` | `1,841` | `24.77%` | Drift generated code |
| **Non-Generated Total (excl. `*.g.dart`)** | `98` | `14,677` | `20,832` | **`70.45%`** | Clean app-authored Dart baseline |
| `lib/features/` | `0` | — | — | `N/A` | Repo uses `screens/`, `providers/`, `repositories/`, `widgets/`, `models/` |
| `lib/core/` (raw / non-gen) | `36` / `35` | `6,638` / `6,182` | `9,934` / `8,093` | `66.82%` / `76.39%` | Core services, DB, routes, theme, l10n |
| OTA (`lib/core/services/update/` / + `update_provider.dart`) | `4` / `5` | `538` / `623` | `702` / `824` | `76.64%` / `75.61%` | High coverage on manifest/verifier/service |
| DB & Repositories (raw / non-gen) | `13` / `12` | `1,907` / `1,451` | `3,579` / `1,738` | `53.28%` / `83.49%` | `app_database.dart` `54/103`; `lib/repositories/` `1,397/1,635` |
| Audio Engine (`lib/core/services/audio/`) | `8` | `2,425` | `3,098` | `78.28%` | Mocked `JustAudioTestMock` / channel tests |
| YTM (`lib/core/services/youtube/` / + `online_music_provider.dart`) | `5` / `6` | `1,165` / `1,237` | `1,667` / `1,836` | `69.89%` / `67.37%` | Mocked HTTP & channel fixtures |
| Offline Downloads (4 files: `youtube_music_service`, `youtube_backend`, `online_music_provider`, `song_repository`) | `4` | `1,132` | `1,627` | `69.58%` | `youtube_music_service.dart` `409/631`; `song_repository.dart` `504/571` |
| `lib/screens/` | `25` | `4,908` | `8,316` | `59.02%` | Largest UI surface |
| `lib/providers/` | `11` | `764` | `1,060` | `72.08%` | Riverpod 3 state layer |
| `lib/widgets/` | `14` | `1,285` | `1,525` | `84.26%` | Shared UI components |
| `lib/models/` | `1` | `117` | `117` | `100.00%` | `Song` domain model |
| `lib/app.dart` | `1` | `24` | `86` | `27.91%` | App bootstrap & `queueSongHydrator` |

> [!NOTE]
> **CI Coverage Threshold Gap:** `.github/workflows/android-ci.yml` currently fails only if `LF == 0` (`66.8%` is printed but no minimum numeric threshold is enforced). Workstream 2 targets an explicit `>= 60.0%` raw threshold ratchet (`60% -> 70% -> 80%`).

---

## 4. 75-Findings Distribution & Wave 0–4 Evidence Summary

### 4.1 Findings Status Distribution (`FINDINGS_REGISTER.md`)
All **75** historical findings (`2 P0`, `26 P1`, `36 P2`, `11 P3`) are preserved across Phases A (`13`), C (`28`), D (`18`), and E (`16`):

| Status | Phase A | Phase C | Phase D | Phase E | Total |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`VERIFIED`** | 12 | 3 | 12 | 10 | **`37`** |
| **`ACCEPTED_RISK`** | 1 | 0 | 0 | 1 | **`2`** |
| **`FIXED_PENDING_TEST`** | 0 | 14 | 6 | 3 | **`23`** |
| **`IN_PROGRESS`** | 0 | 0 | 0 | 1 | **`1`** |
| **`OPEN`** | 0 | 11 | 0 | 1 | **`12`** |
| **TOTAL** | **13** | **28** | **18** | **16** | **75** |

### 4.2 Wave 0–4 Execution Evidence
- **Wave 0 (`COMPLETED` — `5bb9917`, `fd4c15c`, `f30d94f`, `6481e80`):** [`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md), R8 shrinking, CI cert SHA-256 pinning, flaky test fixes, and OTA Stage 2 `expiresAt <= 90d` (`requireExpiresAt: true`).
- **Wave 1 (`REQUIRES_PHYSICAL_DEVICE_VALIDATION` — `4f49ba8`):** Authenticated/locale-aware YTM stream resolution, `429` backoff, proxy `?token=` + backpressure, `clearWebViewArtifacts()`, `CrashReporter` redaction, OTA hardening (`11/14` `VERIFIED`; `YTM-07` [`P0`], `YTM-01`, `YTM-11` await hardware validation).
- **Wave 2A (`REQUIRES_PHYSICAL_DEVICE_VALIDATION` — `51e26f0`, `fd4c15c`):** Crossfade early-completion guard, delayed fade-in, gapless window sync, `computeAutoHeadroomDb()`, smooth `LoudnessEnhancer`, ReplayGain pre-cache, decoder alignment (`P2-3` `VERIFIED`; `8/9` await Phase B listening/hardware validation).
- **Wave 2B (`PARTIALLY_COMPLETED` — `4267baf`):** Transactional `reorderPlaylistSong` (`P1-7` `VERIFIED`), `NativeDatabase.createInBackground`, compact v2 queue persistence, SQL pagination, `content://` storage/metadata/artwork (`7` core items `FIXED_PENDING_TEST`; `11` secondary Phase C items `OPEN`).
- **Wave 3 (`REQUIRES_PHYSICAL_DEVICE_VALIDATION` — `e19298a`):** Dynamic `expire=` LRU 64 cache, `CancelToken`, HTTP `206` `Range` resume, orphan `.part` cleanup, free-space quota, persistent offline artwork, `signOut()` queue teardown, InnerTube continuation, `SecureSessionStore.commit()` (`9/12` `VERIFIED`; `YTM-03`, `YTM-14`, `YTM-16` await device validation).
- **Wave 4 (`PARTIALLY_COMPLETED` — `20013a1`, `55169f8`, `eb5ac8b`, `2ff5999`, `2333db5`):** Governance restoration, WCAG 2.1 AA contrast (`PROD-06`), `48dp` / `2.0x` text scaling (`PROD-11`), zero lint ignores/dead code (`PROD-09`), zero app Kotlin warnings (`PROD-10`), `v2+v3` APK signing (`P3-2`), clean `SHA256SUMS.txt` (`P3-1`), Node 24 actions (`P3-4`), `ADR-002` (`PROD-07` `IN_PROGRESS`), `5,000`-track file-backed SQLite test (`P3-2` [C]), and `v1.8.5+17` release + signed OTA manifest.

---

## 5. Physical Hardware Baseline & Active Blockers

### 5.1 Physical Device Baseline (`BAB00016546`, Non-Destructive ADB Audit by `@device-qa`, `#10`)
- **Device & OS:** `vsmart Active 3` (`coconut` / `coconut_open`), Android `10` (API `29`), security patch `2021-11-01`, build `QP1A.190711.020.V530A_OPN_U_B11_211108`.
- **Installed App State:** **ADB device `BAB00016546` currently has `com.example.paws_music` `v1.8.4+16` (`versionCode=16`, `versionName=1.8.4`, `lastUpdateTime=2026-12-12 12:25:07`) installed** — it has **not** yet been upgraded to `v1.8.5+17`.
- **Environment Constraints:** Active Wi-Fi (`CONNECTED`, `NOT_METERED`, `VALIDATED`); **`gsm.sim.state=ABSENT,ABSENT`** (no active SIM card); `/data` `42G` free of `53G`; BT `ON` (`STATE_DISCONNECTED`, `A2DP Source Enabled`); MediaStore `31` audio rows (`30` `audio/flac`, `1` `audio/mpeg`).

### 5.2 Active Release Blockers
1. **Unupgraded Physical Device & Unexecuted Phase B Suite (`PHB-01`–`PHB-11`):** `BAB00016546` still runs `v1.8.4+16` and all 11 Phase B hardware validation categories remain **`UNVERIFIED`**.
2. **Hardware-Dependent `FIXED_PENDING_TEST` Findings (`23` total, including `P0` `YTM-07`):** Live signed-in YTM account playback (`YTM-07`), WebView `run-as` cookie check (`YTM-01` requires debug APK), OAuth flow (`YTM-03`), SIM cellular handoff (`YTM-11`, blocked by `ABSENT` SIM on `BAB00016546`), offline download cancel/airplane mode (`YTM-14`, `YTM-16`), Android 10 `content://` scan (`P2-4`, `P2-5`, `P2-13`), Wave 2A/2B audio/DSP/5k device checks, TalkBack (`PROD-11`), and CI coverage ratchet / `integration_test` (`PROD-13`).
3. **Remaining Code/Debt Backlog (`1` `IN_PROGRESS`, `12` `OPEN`):** `PROD-07` (`sqlite3_flutter_libs: +eol` and `on_audio_query_pluse` migrations), `PROD-08` (monolithic class refactoring), and Phase C `P2-7`–`P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4`.
