# Paws Music — Regression Test & Verification Matrix

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Historical Audit Baseline:** `1.8.3+15` | Commit `69288e3df2bf9120e24c92607bf46e37301e0404` (`2026-12-06`)  
**Current Implementation State:** `2333db588afea931f3d6588bde873e3b0d0ea5ca` (`1.8.5+17`, tag `v1.8.5` at `2ff5999` + signed OTA manifest in `2333db5`)  
**Current Verification State:** `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) PASS (`372/372` Flutter tests, `6/6` Kotlin JUnit, `15138/22673 = 66.8%` CI coverage); `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) PASS; `BAB00016546` currently on `v1.8.4+16` pending hardware revalidation on `v1.8.5+17`.

---

## 1. Test Inventory Classification Summary (`2026-12-12`)

This matrix explicitly separates test implementation, observed execution, and real-hardware verification. **The existence of a test file never implies execution or hardware sign-off.**

| Category | Status on `2333db5` (`1.8.5+17`) | Observed Scope & Notes |
| :--- | :---: | :--- |
| **1. Implemented Automated Tests** | **39 Dart test files + 3 Kotlin JUnit files + 1 Python CI suite + 1 Integration file** | `test/*_test.dart` (`372` Flutter tests across 39 files — see Section 4 inventory), `MediaArtworkHelperTest.kt` + `AudioEffectsManagerTest.kt` + `YouTubeLoginActivityHelperTest.kt` (`6` JUnit methods), `scripts/ci/test_check_coverage.py` (`8` `unittest` cases), `integration_test/app_smoke_test.dart` (`1` smoke script) |
| **2. Executed Successfully** | **`372/372` Flutter + `6/6` Kotlin JUnit + `8/8` Python + `>= 60%` CI Coverage + `Pixel_6a` Smoke + CLI `verify`** | Verified in Linux `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`2333db5`: `372/372`, `6/6` JUnit, `15138/22673 = 66.8%` `lcov.info`), local WS2 `scripts/ci/test_check_coverage.py` (`8/8`) & `check_coverage.py --threshold 60` (`15133/22673 = 66.74%` raw / `70.45%` excl. `*.g.dart`), Android `Pixel_6a` (API 37 emulator) `integration_test/app_smoke_test.dart` (`1/1` PASS on `eb5ac8b`, `FATAL_COUNT=0`), + local `tool/sign_ota_manifest.dart verify` (`versionCode=17`, `2026-12-12`) |
| **3. Executed but Failed or Flaky** | **`0` currently failing** *(historically `2` flaky tests in `69288e3`)* | `media_notification_handler_test.dart:254` and `p2_smart_stats_test.dart:473` fixed in `5bb9917` & `fd4c15c` (`PROD-03` **`VERIFIED`**); `wave2a_audio_dsp_test.dart` `P1-5` sampling race fixed in `fd4c15c` |
| **4. Not Yet Implemented / Not Executed** | **Wave 2B secondary DB/backup gaps + headless CI emulator `integration_test`** | Secondary Wave 2B (`P2-7`–`P2-15`, `P3-1`, `P3-3`, `P3-4`) lack automated fixes/tests; `app_smoke_test.dart` runs locally on `Pixel_6a` emulator rather than inside headless `android-ci.yml` |
| **5. Requiring Real Android Hardware** | **Phase B (`PHB-01`–`PHB-11`) + Wave 1/2B/3/4 hardware checks** | `v1.8.3` partial smoke and `v1.8.4+16` upgrade/cold launch (`2654 ms`, currently still installed on `BAB00016546`) ran on hardware; full playback, DSP, BT AVRCP, YTM login/handoff/offline, Android 10 scan, 5k device UI/battery, and TalkBack remain **`UNVERIFIED`** on `v1.8.5+17` |

> [!CAUTION]
> **Database & Queue Benchmark Boundary (`P1-8` / `P3-2`):** The 5,000-track queue persistence test in [`test/wave2b_library_db_test.dart`](../../../test/wave2b_library_db_test.dart) validates compact `v2` JSON serialization (`< 200 KB`) using `SharedPreferences.setMockInitialValues` and an in-memory `Map<String, Song>` hydrator. It is **NOT** a file-backed SQLite performance benchmark or real-device cold-start/jank measurement.

---

## 2. Observed Automated & CI Execution Log (`2026-12-10` – `2026-12-12`)

| Command / Workflow | Result | Date / Commit | Scope & Limitations |
| :--- | :---: | :---: | :--- |
| `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (signed `v1.8.5` manifest on `main`) | **PASS (`372/372` + `6/6` JUnit + `66.8%` lcov)** | `2026-12-12` (`2333db5`) | Full `flutter analyze`, `372` Flutter tests, `flutter-coverage-lcov` (`15138/22673`), debug APK, `6/6` `:app:testDebugUnitTest`, and fail-closed signing guard |
| `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01` | **PASS** | `2026-12-12` (`2333db5`) | Cryptographically verifies live `v1.8.5` manifest (`versionCode=17`, `versionName=1.8.5`, `expiresAt=2027-03-12T00:00:00Z`) |
| `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) (tag `v1.8.5`) & `Pixel_6a` R8 APK install/boot | **PASS** | `2026-12-12` (`2ff5999` / `v1.8.5`) | Signed R8 APK (`79,281,532` B, `v2+v3`) & AAB (`77,566,709` B), pinned cert `1d8fce67...2274`, clean `SHA256SUMS.txt`, `0` Node 20 warnings, & `Pixel_6a` emulator R8 install/boot (`versionCode=17`, `PID=8379`, `FATAL_COUNT=0`) |
| `flutter test integration_test/app_smoke_test.dart -d emulator-5554` (`Pixel_6a`, API 37 emulator) | **PASS (`1/1`)** | `2026-12-12` (`eb5ac8b` / `1.8.5+17`) | Built `app-debug.apk` & ran live navigation smoke on Android `Pixel_6a` (`FATAL_COUNT=0`); physical device `BAB00016546` was `offline` via ADB |
| `Android CI` [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747) (Wave 4 `eb5ac8b`) | **PASS (`372/372` + `6/6` JUnit + `66.7%` lcov)** | `2026-12-12` (`eb5ac8b`) | Verified WCAG contrast, `TextScaler(2.0)` / 48dp widget tests, file-backed 5,000-track SQLite benchmark, 0 lint ignores, 0 app Kotlin warnings, & uploaded `flutter-coverage-lcov` (`15134/22673`) |
| `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (Wave 3 `e19298a`) | **PASS (`368/368`)** | `2026-12-12` (`e19298a`) | Linux `ubuntu-latest`; verified all Wave 3 `YTM-*` & `PROD-15` automated tests + `:app:testDebugUnitTest` |
| `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`flutter analyze --no-pub`, `flutter test --no-pub`, debug APK, `:app:testDebugUnitTest`, fail-closed signing guard) | **PASS (`359/359`)** | `2026-12-12` (`20013a1`) | Linux `ubuntu-latest`; `just_audio`, HTTP, `AndroidKeyStore`, and WebView mocked in Flutter tests |
| `Android Release` [`#48935327237`](https://github.com/quocdv-cat/paws_music/actions/runs/48935327237) (tag `v1.8.4`) | **PASS (`359/359`)** | `2026-12-12` (`f30d94f`) | Built signed R8 APK (`79,146,966` B) & AAB (`77,405,945` B) with pinned cert `1d8fce67...2274`; published GitHub Release `v1.8.4` |
| `Android CI` [`#48934818917`](https://github.com/quocdv-cat/paws_music/actions/runs/48934818917) & [`#48936037113`](https://github.com/quocdv-cat/paws_music/actions/runs/48936037113) | **PASS** | `2026-12-12` (`f30d94f`, `6481e80`) | Verified Wave 2A/2B test fixes and `v1.8.4` signed `update/manifest.json` |
| `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01` | **PASS** | `2026-12-12` (`6481e80` / `20013a1`) | Cryptographically verifies live `v1.8.4` manifest (`versionCode=16`, `expiresAt=2027-03-12T00:00:00Z`) |
| `Android CI` [`#48515904098`](https://github.com/quocdv-cat/paws_music/actions/runs/48515904098) & `Android Release` [`#48517009612`](https://github.com/quocdv-cat/paws_music/actions/runs/48517009612) | **PASS (`342/342`)** | `2026-12-10` (`4f49ba8`) | Verified Wave 1 YTM/OTA tests & `production-release` environment approval gate (`30254875862`) |
| `Android CI` [`#48502561720`](https://github.com/quocdv-cat/paws_music/actions/runs/48502561720) & `Android Release` [`#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128) | **PASS (`329/329`)** | `2026-12-10` (`5bb9917`) | Verified Wave 0 R8, cert pinning, and flaky test fixes (`3/3` Windows runs also passed) |
| Physical Device `BAB00016546` (`Active_3`, API 29) — `v1.8.4+16` upgrade & boot | **PARTIAL PASS** | `2026-12-12` (`6481e80`) | In-place `adb install -r` `v15 -> v16` `Success` + cold launch `2654 ms` (`0` crashes); ADB disconnected (`offline`) before interactive playback/scan tests |
| CI `flutter-coverage-lcov` & `check_coverage.py` (`Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) + WS2) | **FRESH (`66.74%` >= `60%`)** | `2026-12-12` (`2333db5` + WS2) | `15133/22673` raw (`70.45%` excl. `*.g.dart`) locally; CI `#48951744880` `15138/22673` (`66.8%`). WS2 enforces `>= 60%` threshold + `8/8` `unittest` checks |
| `integration_test/app_smoke_test.dart` (`emulator-5554` / `Pixel_6a`, API 37) | **PASS (`1/1` on Emulator)** | `2026-12-12` (`1.8.5+17` prep) | Executed locally against booted `Pixel_6a` emulator (`FATAL_COUNT=0`); still excluded from headless `android-ci.yml` |

---

## 3. Regression Matrix by Subsystem (15 Subsystems)

### 3.1 Release and OTA Security
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-SEC-01` | `P1-1` (A), `P2-6` (A), `P3-1` (A), `P3-2` (A), `P3-4` (A), `PROD-02`, `PROD-16` | Release APK/AAB cert SHA-256 pinning, v2+v3 signing, clean `SHA256SUMS.txt`, Node 24 actions & `key.properties` guard | `.github/workflows/android-release.yml`, `apksigner verify` | CI | Fails if `key.properties` exists or APK (`v2+v3`) / AAB digest differs from `1d8fce67...2274`; clean basenames; `0` Node 20 warnings | **PASS** | `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) + local `apksigner` | `2ff5999` (`v1.8.5`) | Verified `v2=true`, `v3=true`, clean `SHA256SUMS.txt`, and `0` workflow deprecation warnings |
| `REG-SEC-02` | `PROD-02`, CI Guard | Fail-closed release signing guard when credentials missing | `.github/workflows/android-ci.yml` (`flutter build apk --release` without creds) | CI | Exits non-zero emitting `"Refusing to fall back to debug signing"` | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) | `20013a1` | None |
| `REG-SEC-03` | `P1-2` (A), `PROD-05`, `P2-1`–`P2-4` (A) | Ed25519 signature, `requireExpiresAt`, `<= 90d` policy, `!isReleaseMode` key gate, `maxSeenVersionCode`, scoped `api.github.com`, `AppVersionUnavailableException` | `test/ota_manifest_security_test.dart`, `test/app_update_test.dart`, `dart run tool/sign_ota_manifest.dart verify ...` | unit / CI | Rejects missing/expired/`>90d` `expiresAt`, tampered sigs, release `--dart-define` keys, lower replayed `versionCode`, non-repo `api.github.com`, and channel failure | **PASS** | `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`372/372`) + local CLI `verify` (`2026-12-12`, `versionCode=17`) | `2333db5` | Uses mock `http.Client`, mock `SharedPreferences`, and fake MethodChannel; live dual-key rotation dry-run not yet run on device |

### 3.2 Android Installation and Update
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-UPD-01` | `P3-3` (A), `P3-2` (A), `PROD-01`, `PROD-02` | Signed R8 APK install/boot (`v1.8.4+16` on `BAB00016546`; `v1.8.5+17` `v2+v3` on `Pixel_6a` emulator) | `adb -s emulator-5554 install -r app-release.apk` + `am start -W` | emulator / device | Installs & cold starts cleanly with `0` R8/JNI crashes | **PASS** | `Pixel_6a` (`versionCode=17`, `PID=8379`, `FATAL_COUNT=0`, `2026-12-12`) | `2ff5999` (`v1.8.5`) | `v1.8.5+17` tested on `Pixel_6a` emulator (API 37); physical `BAB00016546` was `offline` via ADB |
| `REG-UPD-02` | `P1-2`, `P1-3`, `P2-3` | End-to-end in-app OTA download, `Isolate` SHA-256 verify, `MainActivity.verifyApkInternal`, & `FileProvider` install | Manual device OTA flow (`vN-1` -> `vN`) | physical device | App downloads APK from GitHub Release, verifies Ed25519 + SHA-256 + native cert parity, installs in place preserving Drift DB | **NOT EXECUTED** *(on `v1.8.5+17`)* | — | — | Requires two signed sequential builds and interactive user prompt on device |

### 3.3 Audio Playback
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-PLY-01` | `P1-3` (C) | `supportedFormats` alignment & core `AudioPlayerService` queue/state tests | `test/wave2a_audio_dsp_test.dart`, `test/p1_audio_eq_test.dart`, `test/p2_audio_smart_test.dart`, `test/unit_test.dart` | unit | Exposes `{mp3, aac, m4a, ogg, opus, flac, wav}` (rejects `aiff`, `alac`); state transitions match spec | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | Backed by `JustAudioTestMock`, not real Android ExoPlayer extractors |
| `REG-PLY-02` | `P1-3` (C), Phase B | Real ExoPlayer decoding across MP3/AAC/M4A/OGG/OPUS/FLAC/WAV + graceful `.aiff`/`.alac` failure + audio focus & background playback | [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-04`, `PHB-06`, `PHB-09`) | physical device | All 7 supported formats decode cleanly; unsupported files fail gracefully; call/nav audio focus ducks/pauses/resumes cleanly | **NOT EXECUTED** *(on `v1.8.5+17`)* | — | — | Only older `v1.8.3` owner smoke + Radio stream smoke exist; requires real hardware |

### 3.4 Audio DSP
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-DSP-01` | `P1-4` (C), `P1-5` (C) | `EqualizerState.computeAutoHeadroomDb()` & smooth `AndroidLoudnessEnhancer` fade ramp | `test/wave2a_audio_dsp_test.dart`, `test/p1_audio_eq_test.dart` | unit | Computes negative headroom `[-12.0, 0.0]` dB on positive EQ/BassBoost; `lastLoudnessEnhancerDbForTest` ramps smoothly without step jump at `0.05` | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | Mocked `MethodChannel('com.example.paws_music/audio_effects')` & `JustAudioTestMock`; does not measure real DAC/audio clipping |
| `REG-DSP-02` | `P1-4` (C), `P1-5` (C), Phase B | Acoustic listening check (`+10 dB` EQ + `BassBoost` + positive ReplayGain + fade) | [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-09`) | physical device | Zero audible digital clipping, distortion, or volume step-jumps on hot tracks | **NOT EXECUTED** | — | — | Requires human listening on physical Android hardware |

### 3.5 Crossfade and Gapless
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-XFD-01` | `P1-1` (C), `P1-2` (C), `P2-1` (C), `P2-2` (C), `P2-3` (C), `P2-6` (C) | Crossfade early-completion guard, delayed fade-in, ExoPlayer gapless window mutation sync, `LoopMode.all` wrap, `_queueCallSeq`, & synchronous cached ReplayGain | `test/wave2a_audio_dsp_test.dart` | unit | Advances strictly +1 on mid-crossfade completion; holds fade-in until playing; updates window on `addNext`/`reorderQueue`/`removeFromQueueAt`/`toggleShuffle`; applies cached ReplayGain synchronously | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | Uses `JustAudioTestMock`; does not exercise real ExoPlayer `ConcatenatingAudioSource` audio buffers |
| `REG-XFD-02` | `P1-1` (C), `P1-2` (C), `P2-1` (C), `P2-2` (C), `P2-6` (C), Phase B | Real-device gapless album transition (with queue edit & `RepeatMode.all`) & VBR/3.0x crossfade | [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-07`, `PHB-08`) | physical device | Seamless gapless transitions without click or stale track; single advance on early completion | **NOT EXECUTED** | — | — | Requires physical Android device audio playback |

### 3.6 Playlist and Queue
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-PLQ-01` | `P1-7` (C) | Transactional `reorderPlaylistSong` contiguous `0..N-1` normalization & gapped/duplicate recovery | `test/wave2b_library_db_test.dart` | unit | Reorders forward/backward inside single transaction producing strictly contiguous `0..N-1` positions | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | Runs on `NativeDatabase.memory()` (Drift SQLite) |
| `REG-PLQ-02` | `P1-8` (C) | Compact `v2` `{version:2, songIds, inlineSongs}` 5,000-track queue serialization, `queueSongHydrator`, v1 legacy restore, & `rememberQueue=false` debounce cancel | `test/wave2b_library_db_test.dart` | unit | Serializes 5,000 tracks in `< 200 KB`; restores exact order via hydrator; cancels pending save when `rememberQueue=false` | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | Uses mock `SharedPreferences` & in-memory map — **NOT** a file-backed SQLite benchmark or device kill-restart test (`PHB-05`) |

### 3.7 Database and Library Scanning
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-DBS-01` | `P1-9` (C), `P2-14` (C), `P3-2` (C) | `getSongsByIds` chunking (`620` IDs), `searchSongsPage`, SQL counts, `getSmartQueueCandidates`, Drift v1–v3 migrations, & **5,000-track file-backed SQLite benchmark** | `test/wave2b_library_db_test.dart`, `test/wave4_accessibility_hygiene_test.dart`, `test/comprehensive_audit_test.dart`, `test/p1_library_backup_test.dart`, `test/edge_cases_test.dart` | unit | Chunked SQL queries preserve order; migrations succeed cleanly; 5,000-track file-backed `NativeDatabase` inserts & queries within budget | **PASS** *(Windows Wave 4)* | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) + Windows `372/372` (`wave4_accessibility_hygiene_test.dart`) | `e19298a` + *Wave 4* | `wave4_accessibility_hygiene_test.dart` exercises host file-backed SQLite (`NativeDatabase`), while Android device `createInBackground` + `gfxinfo` remain unverified on hardware (`PHB-11`) |
| `REG-DBS-02` | `P1-6` (C), `P2-7`–`P2-15` (C), `P3-1`–`P3-4` (C) | `invalidateLibrarySongLists` widget rebuild, `BackupService` negative/tag round-trip, SQL `EXPLAIN QUERY PLAN` (no `TRIM()`), `GROUP BY` search, `ArtworkDiskCache` O(1) eviction, `scanDevice()` lock, history retention | Proposed unit/widget tests | unit / widget | UI refreshes paginated Songs after edits; rejects corrupt backups; SQL uses indexes; `scanDevice()` coalesces | **NOT IMPLEMENTED** *(except happy-path backup/cache)* | — | — | `P1-6` code is merged (`4267baf`), widget verification missing; `P2-7`–`P2-15` & `P3-1`–`P3-4` remain `OPEN` |

### 3.8 Android Storage Compatibility
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-STG-01` | `P2-5` (C), `P2-13` (C) | MediaStore `albumId` -> `albumart` URI mapping, `content://` FLAC/MP4 ReplayGain & Credits parsing, `ArtworkImage` channel decode, & `MediaArtworkHelperTest.kt` | `test/wave2b_library_db_test.dart`, `android/.../MediaArtworkHelperTest.kt` (`./gradlew :app:testDebugUnitTest`) | unit / widget / native Android | Maps `contentUri` & `albumart/<albumId>`; parses mocked `content://` headers; `ArtworkImage` decodes channel bytes; Kotlin helper tests pass | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359` + Gradle `BUILD SUCCESSFUL`) | `20013a1` | Mocked `contentHeaderReaderForTest`, mocked `nativeScanner`, and mocked `media_artwork` MethodChannel; `_extractImportMetadata` (`P2-4`) lacks unit test |
| `REG-STG-02` | `P2-4` (C), `P2-5` (C), `P2-13` (C), Android 10 `EACCES` | Real Android 10+ MediaStore scan, local `.flac`/`.mp3` playback, `file_picker` import metadata, & `content://` artwork rendering | Interactive test on Android 10+ (`API 29+`) device | physical device | Zero `EACCES` failures; imported files show non-zero duration/tags; album artwork renders from MediaStore | **NOT EXECUTED** *(on `v1.8.5+17`)* | — | — | `BAB00016546` hit `EACCES` on `v1.8.3` before Wave 2B (`4267baf`); Wave 2B fix untested interactively |

### 3.9 YouTube Music Authentication
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-YTA-01` | `YTM-04`, `YTM-01`, `PROD-14` | `CrashReporter` secondary cookie/`X-Goog-*` redaction & `YouTubeLoginActivity.kt` compile | `test/p1_crash_cache_test.dart`, `:app:testDebugUnitTest` | unit / native Android | Scrubs `*PSIDCC`, `*PSIDTS`, `LOGIN_INFO`, `YSC`, `X-Goog-*`; `YouTubeLoginActivity` compiles cleanly | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) | `20013a1` | Does not execute real WebView/Chromium cookie purge or `SecureSessionStore` AndroidKeyStore |
| `REG-YTA-02` | `YTM-01` (D) | Post-login & post-cancel Chromium SQLite cookie purge check on debug build | `adb shell "run-as com.example.paws_music strings app_webview/Default/Cookies"` | physical device | Zero plaintext Google auth cookies remain in WebView SQLite after login or cancel | **NOT EXECUTED** | — | — | Blocked on non-rooted release APK (`BAB00016546`); requires debug APK + interactive Google login |
| `REG-YTA-03` | `YTM-02`, `YTM-03`, `YTM-05`, `YTM-06`, `PROD-15` | `signOut()` active `ytm://` stop + selective queue strip, hardened `WebSettings`, dynamic `authUser`, & `.commit()` in `SecureSessionStore.kt` | `test/wave3_ytm_lifecycle_downloads_test.dart`, `YouTubeLoginActivityHelperTest.kt`, `:app:testDebugUnitTest` | unit / native Android | Stops `ytm://` on sign-out while preserving local saved queue; disables `file`/`content` WebView access; validates allowlisted hosts; uses `.commit()` | **PASS** | `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (`368/368`) + Windows Wave 4 `6/6` JUnit | `e19298a` + *Wave 4* | Live Google OAuth WebView interaction remains pending on device (`YTM-03`) |

### 3.10 YouTube Music Streaming
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-YTS-01` | `YTM-07`, `YTM-08`, `YTM-11`, `YTM-12`, `YTM-13`, `PROD-14` | Authenticated & locale-aware stream resolution, 401 anon fallback, `429` backoff, `playabilityStatus` fail-fast, `10s` timeout, `YouTubeStreamProxy` `?token=` + backpressure + retry/refresh, `YouTubeBackend` offline & dedup | `test/wave1_ytm_reliability_test.dart` | unit | Auth & `hl`/`gl` sent cleanly without leaking to stream headers; `429`/`UNPLAYABLE`/timeout handled; proxy enforces `?token=` (`403`) & backpressure | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | HTTP upstream & network conditions mocked via `http.MockClient` and loopback harness |
| `REG-YTS-02` | `YTM-07` (`P0`), `YTM-11` (D) | Real signed-in Premium/age-restricted/locale YTM playback & Wi-Fi $\leftrightarrow$ LTE/5G handoff | Live Android device with active SIM & YTM account | physical device | Plays signed-in Premium/restricted tracks cleanly with 0 secret logs; recovers mid-stream across Wi-Fi/cellular switches | **NOT EXECUTED** | — | — | `BAB00016546` lacked SIM (`gsm.sim.state=ABSENT,ABSENT`) and disconnected via ADB |
| `REG-YTS-03` | `YTM-09`, `YTM-10`, `YTM-17`, `YTM-18` | Dynamic `expire=` TTL + LRU 64 cache, active sweep, skip cancel token + Opus scoring, InnerTube `continuation` pagination | `test/wave3_ytm_lifecycle_downloads_test.dart` | unit | Short `expire=` evicts before expiry; cache capped at 64; rapid skip cancels HTTP; playlists > 100 paginate | **PASS** | `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (`368/368`) | `e19298a` | Uses `MockClient` InnerTube fixtures & synthetic URLs |

### 3.11 YouTube Music Offline Functionality
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-YTO-01` | `YTM-14`, `YTM-15`, `YTM-16` | Offline download `CancelToken`, per-`videoId` lock, `Range` `.part` resume, orphan `.part` cleanup, free-disk quota, `ytClients` fallback, quality honoring, & local `<appDocs>/downloads/art/` + airplane-mode playback | `test/wave3_ytm_lifecycle_downloads_test.dart` | unit / physical device | Cancel aborts stream; `.part` resumes; quota prevents disk exhaustion; airplane-mode playback shows persistent local cover art | **PASS** *(unit)* / **NOT EXECUTED** *(device)* | `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (`368/368`) | `e19298a` | Unit tests mock filesystem space & HTTP; real airplane-mode offline playback & cancel/resume smoke remain pending on hardware (`YTM-14`, `YTM-16`) |

### 3.12 MediaSession and Android Notification
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-MDS-01` | `PROD-03`, Phase B | `PawsAudioHandler` bidirectional MediaSession sync, notification artwork resolver, & deterministic cache teardown | `test/media_notification_handler_test.dart`, `test/p1_crash_cache_test.dart` | unit | Passes 100% under concurrency without `PathAccessException` | **PASS** | `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`) | `20013a1` | Uses fake MethodChannels & mock player; does not exercise Android SystemUI notification shade |
| `REG-MDS-02` | Phase B | Live Android notification controls, artwork, seek bar, swipe-dismiss & process recovery | [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-01`, `PHB-04`, `PHB-05`) | physical device | Controls respond immediately; notification persists in background; queue restores after kill | **NOT EXECUTED** *(on `v1.8.5+17`)* | — | — | Requires real Android OS SystemUI & `dumpsys media_session` |

### 3.13 Bluetooth and Lock-Screen Controls
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-BTC-01` | Phase B, `P3-3` (C) | Physical lock-screen controls & Bluetooth AVRCP play/pause/skip/FF/RW/disconnect (`becomingNoisy`) | [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-02`, `PHB-03`) | physical device | Track metadata syncs over AVRCP; hardware buttons & lock-screen work; BT disconnect pauses audio | **NOT EXECUTED** | — | — | Only passive `AvrcpMediaPlayerList` registration seen on `BAB00016546` launch (`2026-12-12`); active BT test never run |

### 3.14 Performance and Memory
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-PRF-01` | `PROD-03`, `PROD-10`, `PROD-13` | Host performance, smart stats, expanded native JUnit (`AudioEffectsManagerTest`, `YouTubeLoginActivityHelperTest`), CI `--coverage` + `check_coverage.py` (`>= 60%`), & navigation smoke tests | `test/performance_test.dart`, `test/p2_smart_stats_test.dart`, `:app:testDebugUnitTest`, `scripts/ci/check_coverage.py`, `scripts/ci/test_check_coverage.py`, `.github/workflows/android-ci.yml`, `integration_test/app_smoke_test.dart` | unit / widget / native Android / Python / integration | Host tests, `6/6` native JUnit, & `8/8` `test_check_coverage.py` pass; CI enforces `>= 60%` coverage & uploads `coverage/lcov.info`; `app_smoke_test.dart` runs on emulator/device | **PASS** *(CI/WS2 + `Pixel_6a` Emulator)* | `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`372/372`, `6/6` JUnit, `66.8%` lcov) + WS2 local `8/8` Python & `66.74% >= 60%` PASS + `Pixel_6a` `integration_test` PASS | `2333db5` + WS2 | `app_smoke_test.dart` ran on local `Pixel_6a` emulator; headless CI runner still skips emulator instrumentation |
| `REG-PRF-02` | `PROD-12`, `P1-8` (C), `P1-9` (C), Phase B, Phase E §6.1 | 5,000-track file-backed SQLite/device cold start (`<= 1,200 ms`), `gfxinfo` jank (`< 3%`), `meminfo` (`PSS < 250 MB`), 60m soak & `batterystats` (`<= 4%/hr` local, `<= 7%/hr` streaming) | [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-10`, `PHB-11`) | physical device | Meets all Phase E §6.1 latency/memory/jank/battery budgets with 0 OOMs or leaks | **NOT EXECUTED** | — | — | Requires seeded 5,000-track real Android device in `--profile`/`--release` mode |

### 3.15 Accessibility
| Test ID | Related Findings | Test Name | Test File or Command | Test Type | Expected Result | Latest Known Result | Evidence Source | Last Verified Commit | Verification Limitations |
| :--- | :--- | :--- | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `REG-A11-01` | `PROD-06`, `PROD-11` | WCAG 2.1 AA contrast (`>= 4.5:1`) token unit test, `>= 48dp` target check, & `TextScaler.linear(2.0)` widget layout suite | `test/wave4_accessibility_hygiene_test.dart` | unit / widget | Light/Dark/OLED muted text tokens `>= 4.5:1`; 0 overflow at `2.0x` text scale; targets `>= 48x48 dp`; nav & playing semantics present | **PASS** | `Android CI` [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747) (`372/372`) | `eb5ac8b` | Host unit/widget tests; physical TalkBack walkthrough still pending |
| `REG-A11-02` | `PROD-11` | Android TalkBack screen-reader traversal & `2.0x` system font scale walkthrough | Manual device walkthrough | physical device | All nav tabs, MiniPlayer, Player, Queue, and Settings announce clear semantic labels and operate cleanly | **NOT EXECUTED** | — | — | Requires real Android device with TalkBack enabled |

---

## 4. Complete Automated Test File Inventory (`2333db5` + WS2 — 39 Dart + 3 Kotlin + 1 Python + 1 Integration)

Every automated test file in the repository is accounted for below and executes in `Android CI` (`372` Dart tests across `39` files + `6` Kotlin JUnit methods across `3` files + `8` Python `unittest` cases in `scripts/ci/test_check_coverage.py`, excluding `integration_test/app_smoke_test.dart` which runs separately on emulator/device):

| # | Test File | Primary Domain / Subsystem | Matrix Mapping |
| :---: | :--- | :--- | :---: |
| 1 | `test/advanced_features_test.dart` | Equalizer presets & DSP model helpers | `REG-DSP-01` |
| 2 | `test/app_update_test.dart` | OTA manifest parsing, update evaluation & download flow | `REG-SEC-03` |
| 3 | `test/audit_regression_test.dart` | Bounded stream caches, memory leak & general audit regressions | `REG-YTS-03` |
| 4 | `test/auto_lyrics_and_credits_test.dart` | `LrcLibService` auto-fetch, caching & `SongCreditsService` | `REG-DBS-01` |
| 5 | `test/comprehensive_audit_test.dart` | Cross-cutting audio engine, DB migrations & regression checks | `REG-PLY-01`, `REG-DBS-01` |
| 6 | `test/discovery_test.dart` | Discovery models & `SearchResult` state helpers | `REG-YTS-01` |
| 7 | `test/edge_cases_test.dart` | Empty library, 1,000-song batch insertion & boundary widgets | `REG-DBS-01` |
| 8 | `test/flow_integration_test.dart` | End-to-end widget flows (import -> Library screen) | `REG-DBS-01` |
| 9 | `test/glass_nav_motion_test.dart` | `GlassContainer` rendering, themes & navigation motion | `REG-A11-01` |
| 10 | `test/lyrics_engine_test.dart` | `SmoothPlaybackPositionController` & synced lyrics engine | `REG-PLY-01` |
| 11 | `test/lyrics_test.dart` | Standard `[mm:ss.xx]` LRC parser tests | `REG-PLY-01` |
| 12 | `test/media_notification_handler_test.dart` | `PawsAudioHandler` & `NotificationArtworkResolver` | `REG-MDS-01` |
| 13 | `test/motion_foundation_test.dart` | `AppMotion` tokens, curves, springs & reduce-motion helpers | `REG-A11-01` |
| 14 | `test/new_features_test.dart` | `Song` JSON serialization, metadata update, smart playlists & backup | `REG-DBS-01` |
| 15 | `test/ota_manifest_security_test.dart` | Ed25519 signature, `expiresAt <= 90d`, anti-rollback & allowlists | `REG-SEC-03` |
| 16 | `test/p1_audio_eq_test.dart` | Local gapless playback, EQ pipeline & DSP controls | `REG-PLY-01`, `REG-DSP-01` |
| 17 | `test/p1_crash_cache_test.dart` | `CrashReporter` cookie/header scrubbing & `ArtworkDiskCache` | `REG-YTA-01`, `REG-MDS-01` |
| 18 | `test/p1_library_backup_test.dart` | Duplicate detection/merge, Drift migrations & backup round-trip | `REG-DBS-01` |
| 19 | `test/p1_ux_errors_perf_test.dart` | `AppShell` global error SnackBar & auth-expired banner | `REG-YTA-01` |
| 20 | `test/p2_audio_smart_test.dart` | `ReplayGainParser` (`ID3`/`FLAC`/`OGG`/`MP4`) & smart audio behavior | `REG-PLY-01`, `REG-DSP-01` |
| 21 | `test/p2_meta_logger_test.dart` | `AppLogger` secret redaction & metadata tag handling | `REG-YTA-01` |
| 22 | `test/p2_player_ux_gpu_test.dart` | Dynamic artwork palette & `BackdropFilter` GPU layer isolation | `REG-PRF-01` |
| 23 | `test/p2_smart_stats_test.dart` | `SmartPlaylistRepository`, broken track filter & playback stats | `REG-PRF-01` |
| 24 | `test/performance_test.dart` | Batch upsert & DB query performance tests | `REG-PRF-01` |
| 25 | `test/player_lyrics_eq_test.dart` | `PlayerScreen` inline tabs, lyrics & EQ widget tests | `REG-DSP-01` |
| 26 | `test/player_tabs_test.dart` | `LyricsDelayNotifier` (`-3000..3000` ms) & player tab state | `REG-PLY-01` |
| 27 | `test/playlist_detail_ui_test.dart` | `PlaylistDetailScreen` hero UI & playlist interactions | `REG-PLQ-01` |
| 28 | `test/radio_search_test.dart` | `RadioScreen` & search UI widget tests | `REG-YTS-01` |
| 29 | `test/screens_widget_test.dart` | `HomeScreen` & primary screen smoke renders | `REG-A11-01` |
| 30 | `test/settings_test.dart` | `PlaybackSettings` & `StorageStats` models | `REG-DBS-01` |
| 31 | `test/square_upgrades_test.dart` | Enhanced `<mm:ss.xx>` karaoke LRC & Square UI upgrades | `REG-PLY-01` |
| 32 | `test/ui_polish_test.dart` | `AnimatedFavoriteButton` & UI polish widget tests | `REG-A11-01` |
| 33 | `test/unit_test.dart` | `Song` model & core utility unit tests | `REG-PLY-01` |
| 34 | `test/wave1_ytm_reliability_test.dart` | Wave 1 YTM auth headers, locale, 429 backoff & stream proxy | `REG-YTS-01` |
| 35 | `test/wave2a_audio_dsp_test.dart` | Wave 2A crossfade, gapless window sync, headroom & ReplayGain | `REG-PLY-01`, `REG-DSP-01`, `REG-XFD-01` |
| 36 | `test/wave2b_library_db_test.dart` | Wave 2B playlist reorder, SQL paging, v2 queue & `content://` parsing | `REG-PLQ-01`, `REG-PLQ-02`, `REG-DBS-01`, `REG-STG-01` |
| 37 | `test/wave3_ytm_lifecycle_downloads_test.dart` | Wave 3 `expire=` LRU cache, sign-out teardown, downloads & pagination | `REG-YTA-03`, `REG-YTS-03`, `REG-YTO-01` |
| 38 | `test/wave4_accessibility_hygiene_test.dart` | Wave 4 WCAG AA contrast, `2.0x` text scale, `48dp` & 5,000-track SQLite | `REG-DBS-01`, `REG-A11-01` |
| 39 | `test/widget_test.dart` | Root `App` widget smoke load | `REG-A11-01` |
| K1 | `android/app/src/test/kotlin/com/example/paws_music/AudioEffectsManagerTest.kt` | Native Android DSP headroom/effects unit tests (`2` JUnit methods) | `REG-PRF-01` |
| K2 | `android/app/src/test/kotlin/com/example/paws_music/MediaArtworkHelperTest.kt` | Native Android `content://` artwork helper tests (`2` JUnit methods) | `REG-STG-01` |
| K3 | `android/app/src/test/kotlin/com/example/paws_music/YouTubeLoginActivityHelperTest.kt` | Native Android WebView host allowlist & auth helper tests (`2` JUnit methods) | `REG-YTA-03` |
| P1 | `scripts/ci/test_check_coverage.py` | CI LCOV parser, malformed/zero-line rejection & threshold enforcement (`8` Python `unittest` cases) | `REG-PRF-01` |
| I1 | `integration_test/app_smoke_test.dart` | Live Android emulator/device navigation smoke test (manual, not in CI) | `REG-PRF-01` |
