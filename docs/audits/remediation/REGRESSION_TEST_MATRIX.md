# Paws Music — Regression Test & Verification Matrix

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Audited Baseline:** `69288e3df2bf9120e24c92607bf46e37301e0404` (`v1.8.3+15`)  
**Matrix Date:** `2026-12-06`

---

## 1. Baseline & Wave 0 Executed Test Evidence (`2026-12-06` / `2026-12-07`)

| Command / Artifact | Observed Result | Scope & Limitations |
| :--- | :--- | :--- |
| `flutter analyze --no-pub` | **PASS** (`No issues found!`, `59.3s` post-Wave 0) | Clean statically; 11 pre-existing files retain `// ignore_for_file:` (`PROD-09`). |
| `flutter test --no-pub -j 2` *(3 consecutive runs post-Wave 0)* | **PASS (`3/3`: `329/329` each)** | Replaced baseline `323/325` flaky failure (`PROD-03`). Deterministic I/O & fake timer sync verified. |
| `flutter test --no-pub test/media_notification_handler_test.dart test/p2_smart_stats_test.dart test/ota_manifest_security_test.dart` | **PASS** (`46/46` passed, `5s`) | Includes 4 new Wave 0 OTA `expiresAt` (`<= 90d`, `requireExpiresAt`, UTC, signature tamper) tests. |
| `flutter test --no-pub -j 2 test/square_upgrades_test.dart test/audit_regression_test.dart test/comprehensive_audit_test.dart test/p1_crash_cache_test.dart test/p2_audio_smart_test.dart` | **PASS** (`86/86` passed, `12s` baseline) | All YTM/Audio/OTA/Update assertions run against `http.MockClient`, `JustAudioTestMock`, `:memory:` Drift, and fake MethodChannels. |
| `.\gradlew.bat :app:testDebugUnitTest` + `flutter build apk --release` + `flutter build appbundle --release` | **PASS** (`apksigner` & `keytool` match `1d8fce67...2274`) | R8 enabled (`mapping.txt` `17,217,741` B); `app-release.apk` (`78,278,794` B) installed & launched cleanly on `BAB00016546` (`PID 15583`). Exercises only `MediaArtworkHelperTest.kt` (`2` methods). |
| `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json ...` | **PASS** | Cryptographically verified live `v1.8.3` signed manifest (`versionCode=15`). |
| `coverage/lcov.info` (`2026-12-02`) | **STALE** (`8,549 / 14,581` lines = `58.6%`) | Predates `v1.8.0`–`v1.8.3`; not regenerated or enforced in CI. |
| `integration_test/app_smoke_test.dart` | **NOT EXECUTED** | 49-line navigation smoke test; excluded from CI and not run on device. |

---

## 2. Verification Categories Legend
- **Automated-Passed:** Real host/CI execution observed passing on deterministic code/crypto/DB without hardware dependency.
- **Mock-Based:** Passed automated test, but core platform/network behavior (`just_audio`, HTTP, `AndroidKeyStore`, WebView) was stubbed/mocked.
- **Not Executed:** Test either does not exist yet (proposed) or exists (`app_smoke_test.dart`) without observed execution.
- **Real-Device Required:** Requires real Android OS/ExoPlayer/MediaStore/AudioTrack/WebView/cellular hardware to validate authentically.
- **Manual Listening / Operational:** Requires human acoustic/a11y inspection (clipping, gapless, TalkBack) or CI/GitHub operational verification.

---

## 3. Consolidated Regression Matrix (Existing & Proposed Tests)

### 3.1 Release Signing, OTA Security & Build Hardening
| Test ID | Test Name (Existing / Proposed) | Related Finding IDs | Test Level | Expected Result | Required Environment | Physical Hardware? | Verification Category | Current Status |
| :--- | :--- | :--- | :---: | :--- | :--- | :---: | :--- | :--- |
| `REG-A01` | *Proposed:* Release APK/AAB Cert SHA-256 Pinning & Parity Gate (`android-release.yml`) | `P1-1` (A), `P2-6` (A), `PROD-02` | CI | Workflow fails if APK `apksigner` or AAB `keytool` SHA-256 differs from pinned prod cert or if `key.properties` exists | GitHub Actions (`Android Release`) | No | **Automated-Passed** *(local `apksigner`/`keytool`)* / **Not Executed** *(CI workflow)* | **FIXED_PENDING_TEST** *(workflow updated, awaiting tagged CI run)* |
| `REG-A02` | *Existing + Extend:* Fail-closed Gradle release guard (`android-ci.yml` step 11) | `Build guard` | CI | `flutter build apk --release` exits non-zero with `"Refusing to fall back to debug signing"` when creds missing | GitHub Actions (`Android CI`) | No | **Automated-Passed** | **PASS** *(CI `#47661775113`)* |
| `REG-A03` | *Existing + Added (`ota_manifest_security_test.dart` §5):* reject missing/expired/`>90d`/non-UTC `expiresAt` & tampered sig | `P1-2` (A), `PROD-05` | Unit / CLI | Expired/`>90d`/missing-with-strict-flag manifests fail closed; UTC clocks normalized | Dart / Flutter test | No | **Mock-Based** | **FIXED_PENDING_TEST** *(unit tests PASS; live `v1.8.4` manifest signing + default `requireExpiresAt: true` rollout pending)* |
| `REG-A04` | *Proposed:* Dual-key OTA rotation & compromised-key revocation drill | `P1-3` (A) | Operational / Unit | App vN trusts old + new key; vN+1 rejects revoked `paws-ota-2026-01` cleanly per `IN_APP_UPDATE_GUIDE.md` SOP | Dart CLI + Android APK | **Yes** *(for OTA E2E)* | **Manual Listening / Operational** | **OPEN** |
| `REG-A05` | *Proposed:* `OtaKeyRing.production()` ignores `--dart-define` extra keys when `kReleaseMode == true` | `P2-2` (A) | Unit | Build-time env key defines do not add trusted keys in release builds | Flutter test | No | **Not Executed** | **OPEN** |
| `REG-A06` | *Proposed:* Client monotonic `maxSeenVersionCode` & `api.github.com` scoped URL tests | `P2-1`, `P2-3`, `P2-4` (A) | Unit | Replayed lower version manifest after higher version seen is rejected; non-repo `api.github.com` paths rejected | Flutter test | No | **Not Executed** | **OPEN** |
| `REG-A07` | *Executed Partial:* R8 minified release APK boot, in-place upgrade, Drift migration, native channel & OTA self-update verification | `PROD-01`, `PROD-02` | Physical Device | R8 APK launches without `ClassNotFoundException` on Drift/audio/MethodChannels and installs signed OTA update in place | Real Android Device (`BAB00016546`) | **Yes** | **Real-Device Required** | **FIXED_PENDING_TEST** *(in-place install & clean boot `PID 15583` verified; interactive playback/OTA UI smoke pending)* |

### 3.2 Audio Engine, DSP, Format Compatibility & MediaSession
| Test ID | Test Name (Existing / Proposed) | Related Finding IDs | Test Level | Expected Result | Required Environment | Physical Hardware? | Verification Category | Current Status |
| :--- | :--- | :--- | :---: | :--- | :--- | :---: | :--- | :--- |
| `REG-C01` | *Proposed:* Crossfade completion race (`ProcessingState.completed` mid-fade) + delayed fade-in | `P1-1` (C), `P2-1` (C) | Unit | Track advances strictly +1 index without double-skip; fade-in waits until active playback starts | Flutter test + `JustAudioTestMock` | No | **Not Executed** | **OPEN** |
| `REG-C02` | *Proposed:* Gapless `ConcatenatingAudioSource` neighbor refresh on `toggleShuffle`/`addNext`/`removeFromQueueAt`/`reorderQueue` + `RepeatMode.all` wrap | `P1-2` (C), `P2-2` (C), `P2-3` (C), `P2-6` (C) | Unit | Stale ExoPlayer window replaced safely; `removeFromQueueAt(currentIdx)` obeys `_queueCallSeq`; ReplayGain pre-resolved | Flutter test + `JustAudioTestMock` | No | **Not Executed** | **OPEN** |
| `REG-C03` | *Proposed:* Equalizer + BassBoost + ReplayGain headroom limiter & smooth `AndroidLoudnessEnhancer` fade ramp | `P1-4` (C), `P1-5` (C) | Unit | Combined gain clamps below clipping ceiling; `_syncLoudnessEnhancer` scales linearly without step snap at `0.05` | Flutter test | No | **Not Executed** | **OPEN** |
| `REG-C04` | *Fixed (`media_notification_handler_test.dart` + `ArtworkDiskCache.waitForPendingIo`):* Bidirectional MediaSession sync & deterministic temp-dir teardown | `PROD-03`, Phase B gap | Unit | Passes `100%` under `-j 2` on Windows & Linux without `PathAccessException` | Flutter test (`-j 2`) | No | **Mock-Based** | **VERIFIED** *(`3/3` consecutive `-j 2` runs PASS)* |
| `REG-C05` | *Proposed (Phase B Hardware Suite):* Real ExoPlayer gapless, DSP acoustic clipping, `ALAC`/`AIFF` validation, BT AVRCP, lockscreen, phone-call audio focus & 60m soak | `P1-1`..`P1-5` (C), Phase B `UNAVAILABLE` | Physical Device / Manual | Zero clipping/clicks on EQ+ReplayGain; seamless gapless; proper call duck/pause/resume; no `AudioTrack` leak over 60m | Physical Android Device + BT headset + real audio files | **Yes** | **Real-Device Required** & **Manual Listening / Operational** | **OPEN** |

### 3.3 Database, Library, Playlists, Backup & Large-Library Scaling
| Test ID | Test Name (Existing / Proposed) | Related Finding IDs | Test Level | Expected Result | Required Environment | Physical Hardware? | Verification Category | Current Status |
| :--- | :--- | :--- | :---: | :--- | :--- | :---: | :--- | :--- |
| `REG-D01` | *Proposed:* `PlaylistRepository.reorderPlaylistSong` contiguous `0..N-1` transactional test | `P1-7` (C) | Unit | Reordering forward/backward leaves strictly unique contiguous `0..N-1` positions inside one DB transaction | Flutter test + Drift | No | **Not Executed** | **OPEN** |
| `REG-D02` | *Proposed:* `invalidateLibrarySongLists` refreshes both `librarySongsProvider` & `paginatedLibrarySongsProvider` | `P1-6` (C), `P2-15` (C) | Widget / Unit | Tag edits, deletes, downloads, and scans update paginated Songs list immediately; concurrent `scanDevice()` coalesces | Flutter test | No | **Not Executed** | **OPEN** |
| `REG-D03` | *Proposed:* 5,000-track file-backed SQLite + queue persistence benchmark & `NativeDatabase.createInBackground` verification | `P1-8` (C), `P1-9` (C), `P2-8`..`P2-10` (C), `P3-2` (C), `PROD-12` | Unit / Perf | File-backed 5,000-track DB uses B-tree indexes (`EXPLAIN QUERY PLAN`), bounded `GROUP BY` search, background isolate DB, and `< 15 ms` queue ID save | Flutter test (file-backed temp SQLite) | No | **Not Executed** *(existing tests cap at 1,000 `:memory:`)* | **OPEN** |
| `REG-D04` | *Existing + Extend (`p1_library_backup_test.dart`, `comprehensive_audit_test.dart`):* Backup schema version validation, EQ clamping & v1->v3 DB migration | `P2-7` (C), `P2-14` (C) | Unit | Rejects `{}`/`version: 99`; sanitizes EQ; round-trips user-edited tags; migrates v1/v2->v3 cleanly | Flutter test | No | **Automated-Passed** *(existing v2->v3 & v2 happy path)* / **Not Executed** *(edge cases)* | **OPEN** |
| `REG-D05` | *Fixed (`p2_smart_stats_test.dart` + `PlaybackTracker` `_FakeTimer` & `flushPendingWork`):* PlaybackTracker rapid-seek determinism | `PROD-03`, `P3-4` (C) | Unit | Deterministic fake timer + flush removes timer flakiness under parallel `-j 2` runs | Flutter test (`-j 2`) | No | **Automated-Passed** | **VERIFIED** *(`3/3` consecutive `-j 2` runs PASS)* |

### 3.4 YouTube Music Auth, Stream Resolution, Proxy & Offline Downloads
| Test ID | Test Name (Existing / Proposed) | Related Finding IDs | Test Level | Expected Result | Required Environment | Physical Hardware? | Verification Category | Current Status |
| :--- | :--- | :--- | :---: | :--- | :--- | :---: | :--- | :--- |
| `REG-Y01` | *Proposed:* Authenticated & locale-aware `YouTubeMusicService` stream resolution | `YTM-07`, `YTM-05` | Unit / Live Device | Mocked unit verifies signed `Cookie` + `SAPISIDHASH` + device locale sent when signed in; live test plays Premium/age-restricted/uploaded tracks | Mock HTTP + Real Android w/ YTM account | **Yes** *(for live proof)* | **Not Executed** *(unauthenticated today)* | **OPEN** |
| `REG-Y02` | *Proposed:* HTTP 429 exponential backoff, `playabilityStatus` fail-fast & 10s per-client fallback timeout | `YTM-08`, `YTM-10` | Unit | Dead/`UNPLAYABLE` track fails fast without cycling 5 fallback clients; stalled client aborts at 10s; track skip cancels active HTTP | Flutter test + `MockClient` | No | **Not Executed** | **OPEN** |
| `REG-Y03` | *Proposed:* `YouTubeStreamProxy` chunk backpressure, transient socket/429 retry, & ephemeral `?t=` auth token | `YTM-11`, `YTM-12`, `YTM-13`, `PROD-14` | Unit / Live Device | Proxy rejects unauthorized requests (`403`), bounds memory with slow reader, recovers mid-stream socket reset; device survives Wi-Fi$\leftrightarrow$LTE handoff | Loopback server + Real Device | **Yes** *(handoff)* | **Not Executed** | **OPEN** |
| `REG-Y04` | *Proposed:* Signed `expire=` stream TTL clamping & bounded LRU (`<= 64`) cache | `YTM-09`, `YTM-17` | Unit | Short `expire=` URLs evict before expiry; `YouTubeMusicService` & `YouTubeBackend` respect 64-entry LRU | Flutter test | No | **Not Executed** | **OPEN** |
| `REG-Y05` | *Proposed:* Offline download cancel, `Range` resume, concurrency lock, disk quota, `ytClients` fallback, local artwork | `YTM-14`, `YTM-15`, `YTM-16` | Unit / Physical Device | Double-tap coalesces; cancel stops stream; `.part` resumes via `Range`; quota enforced; offline playback in airplane mode renders local art | Mock HTTP + Real Device | **Yes** *(airplane mode)* | **Not Executed** | **OPEN** |
| `REG-Y06` | *Existing + Extend (`comprehensive_audit_test.dart`, `YouTubeLoginActivity`):* WebView login/cookie purge on finish/cancel & `signOut()` teardown | `YTM-01`, `YTM-02`, `YTM-03`, `YTM-04`, `YTM-06` | Unit / Native / Physical Device | Automated `401`/`403` expiry & `CrashReporter` scrub tests pass; WebView cookie SQLite verified empty after login/cancel; `signOut()` stops active `ytm://` | Android Device (`adb` / WebView) + Flutter test | **Yes** *(WebView cookie check)* | **Mock-Based** *(existing auth expiry)* / **Real-Device Required** *(WebView purge)* | **OPEN** |
| `REG-Y07` | *Proposed:* InnerTube `continuation` pagination & multi-page playlist/Liked Songs fetch | `YTM-18` | Unit | Liked Songs / Playlists > 100 items paginate cleanly across continuation tokens | Flutter test + `MockClient` | No | **Not Executed** | **OPEN** |

### 3.5 Accessibility, Performance, Native Android & CI Coverage
| Test ID | Test Name (Existing / Proposed) | Related Finding IDs | Test Level | Expected Result | Required Environment | Physical Hardware? | Verification Category | Current Status |
| :--- | :--- | :--- | :---: | :--- | :--- | :---: | :--- | :--- |
| `REG-E01` | *Proposed:* Theme WCAG 2.1 AA contrast ratio check (`>= 4.5:1`) & `TextScaler.linear(2.0)` + `48dp` target widget suite | `PROD-06`, `PROD-11` | Unit / Widget | Light, Dark, and OLED text tokens compute `>= 4.5:1`; key screens & floating nav bar render with zero overflow at 2.0x text scale; buttons `>= 48x48 dp` | Flutter test | No | **Not Executed** | **OPEN** |
| `REG-E02` | *Proposed:* Physical Android TalkBack screen-reader traversal & `2.0x` system font scale inspection | `PROD-11` | Physical Device / Manual | All navigation tabs, mini-player, player tabs, settings, and dialogs announce clear labels and operate cleanly via TalkBack | Real Android Device (TalkBack) | **Yes** | **Real-Device Required** & **Manual Listening / Operational** | **OPEN** |
| `REG-E03` | *Proposed:* 5,000-track device startup (`am start -W`), `gfxinfo` jank, `meminfo` PSS & 2h `batterystats` benchmark | Phase E §6.1, `PROD-12` | Physical Device | Cold start `<= 1,200 ms`, frame jank `< 3%`, PSS `< 250 MB`, battery `<= 4%/hr` local / `<= 7%/hr` streaming | Real Android Device (`--profile`/`--release`) | **Yes** | **Real-Device Required** | **OPEN** |
| `REG-E04` | *Existing + Extend (`android-ci.yml`):* Expand `:app:testDebugUnitTest` (`SecureSessionStore`, `AudioEffectsManager`, `MainActivity`), run `app_smoke_test.dart`, & track live `lcov.info` | `PROD-10`, `PROD-13` | Native JUnit / Integration / CI | Zero app Kotlin warnings; native unit tests cover crypto & DSP; CI regenerates fresh `lcov.info` and executes `integration_test` | Gradle + Android Emulator / CI | Optional (Emulator) | **Automated-Passed** *(`MediaArtworkHelperTest` 2 tests only)* / **Not Executed** *(expansion)* | **OPEN** |
