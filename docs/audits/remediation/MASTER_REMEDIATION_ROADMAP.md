# Paws Music — Master Remediation Roadmap (Waves 0–4)

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Historical Audit Baseline:** `1.8.3+15` | Commit `69288e3df2bf9120e24c92607bf46e37301e0404` (`2026-12-06`)  
**Current Implementation State:** `1.8.6+18` *(RC prep on `chore/prepare-release-v1.8.6` over `main` `e05af1a`; latest published signed release remains `1.8.5+17` at `2333db5` / tag `v1.8.5` at `2ff5999`)*  
**Current Verification State:** `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) PASS (`401/401` Flutter tests, `67.78%` CI line coverage); PRs #8–#12 merged cleanly (`46cf6a0`, `233e601`, `4269fac`, `510dd61` incl. `d8967a6`, `e05af1a`); `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) PASS; WS5 verified `v1.8.5` APK/AAB/OTA artifacts (`v1.8.6+18` signing `BLOCKED` per Stop Condition B — see [`RELEASE_CANDIDATE_REPORT.md`](../../production-readiness/RELEASE_CANDIDATE_REPORT.md)); **Gate 1 physical hardware verification PASSED** across Active 3 (`BAB00016546`) & Pixel 6a (`GR0812523261JE`) on `e05af1a`, while full Wave 3 YTM & Phase B playback/soak hardware validation remains `BLOCKED` / `UNVERIFIED`.  
**Release Readiness State:** **Gate 1 = `PASS`**; **Gates 2 & 3 = `FAIL` / `BLOCKED`** (see [`FINAL_PRODUCTION_READINESS_AUDIT.md`](../../production-readiness/FINAL_PRODUCTION_READINESS_AUDIT.md) & [`GATE1_FINAL_CLOSURE_REPORT.md`](../../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11)  
**Target Distribution:** GitHub-hosted APK releases with Ed25519-signed in-app OTA updates ([`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md))  
**Authoritative Inputs:** Phase A, C, D, and E audits ([`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) = **UNAVAILABLE AS FORMAL HISTORICAL REPORT**)

> [!NOTE]
> These implementation waves preserve the original execution sequence and release-gate alignment without altering any finding's original audit severity (`P0`–`P3`) in [`FINDINGS_REGISTER.md`](FINDINGS_REGISTER.md). Statuses below reflect committed `main` `2333db5` (`Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) PASS, `15138/22673 = 66.8%` CI coverage; tag `v1.8.5` at `2ff5999`).

---

## 1. Wave Execution Status Overview (`2026-12-12`)

| Wave | Scope | Reconciled Status | Key Commits on `main` | CI / Verification Summary |
| :---: | :--- | :---: | :--- | :--- |
| **Wave 0** | App Identity ADR, CI Cert Pinning, R8, Flaky Tests, OTA `expiresAt` | **`COMPLETED`** | `5bb9917`, `fd4c15c`, `f30d94f`, `6481e80` | `ADR-001` approved; R8 + CI cert pinning (`1d8fce67...2274`), `359/359` tests, & OTA Stage 2 (`expiresAt: 2027-03-12T00:00:00Z`) verified in CI [`#48935327237`](https://github.com/quocdv-cat/paws_music/actions/runs/48935327237) & [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) |
| **Wave 1** | OTA Key Governance, YTM Auth/Locale, 429 Backoff, Proxy Backpressure & Security | **`REQUIRES_PHYSICAL_DEVICE_VALIDATION`** | `4f49ba8` | `11/14` Wave 1 findings `VERIFIED` via Windows + Linux CI [`#48515904098`](https://github.com/quocdv-cat/paws_music/actions/runs/48515904098) & [`#48517009612`](https://github.com/quocdv-cat/paws_music/actions/runs/48517009612); `YTM-07` (`P0`), `YTM-01` (`P1`), `YTM-11` (`P1`) remain `FIXED_PENDING_TEST` awaiting live Android/SIM/debug-build verification |
| **Wave 2A** | Crossfade Race, Gapless Window Sync, DSP Headroom, Loudness Smoothing & Formats | **`REQUIRES_PHYSICAL_DEVICE_VALIDATION`** | `51e26f0`, `fd4c15c` | `1/9` (`P2-3`) `VERIFIED`; `8/9` (`P1-1`–`P1-5`, `P2-1`, `P2-2`, `P2-6`) `FIXED_PENDING_TEST` — `wave2a_audio_dsp_test.dart` passes in CI [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`, mocked), awaiting Phase B hardware/aural sign-off |
| **Wave 2B** | Playlist Reorder, DB Scaling, Queue Persistence v2, Android 10 Scoped Storage | **`PARTIALLY_COMPLETED`** | `4267baf`, PR #11 (`510dd61`), PR #12 (`e05af1a`) | `P1-7`, `P2-7`, `P2-9`, `P2-10` `VERIFIED`; 7 core items (`P1-6`, `P1-8`, `P1-9`, `P2-4`, `P2-5`, `P2-13`, `PROD-12`) `FIXED_PENDING_TEST` (unit tests pass in CI [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) `401/401`; Gate 1 cold-launch queue restore & `G1-CLEANUP` retention verified on Active 3 + Pixel 6a `e05af1a`, awaiting widget/5k-device/Android 10 scan checks); remaining secondary P2/P3 backlog (`P2-8`, `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4`) remains `OPEN` |
| **Wave 3** | YTM Offline Downloads, Dynamic `expire=` Cache, Sign-out Cleanup, Continuation | **`REQUIRES_PHYSICAL_DEVICE_VALIDATION`** | `e19298a` | `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) PASS: `9/12` Wave 3 findings (`YTM-02`, `05`, `06`, `09`, `10`, `15`, `17`, `18`, `PROD-15`) **`VERIFIED`**; `3/12` (`YTM-03`, `YTM-14`, `YTM-16`) **`FIXED_PENDING_TEST`** awaiting interactive Android OAuth & airplane-mode checks |
| **Wave 4** | Phase B Hardware Suite, A11y/WCAG, Code/Kotlin/CI Hygiene, Coverage, Governance | **`PARTIALLY_COMPLETED`** | `20013a1`, `55169f8`, `eb5ac8b`, `2ff5999` (`v1.8.5`), `2333db5` | `Android CI` [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747) + [`#48950691715`](https://github.com/quocdv-cat/paws_music/actions/runs/48950691715) + [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) & `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) PASS (`v2+v3` APK/AAB parity, clean `SHA256SUMS.txt`, 0 Node 20 warnings, `v1.8.5` R8 APK booted on `Pixel_6a` emulator `versionCode=17` `FATAL_COUNT=0`, signed `v1.8.5` manifest verified); `PROD-04`, `06`, `09`, `10`, `16`, `P3-1`/`P3-2`/`P3-4` [A], `P3-2` [C] `VERIFIED`; `PROD-07` `IN_PROGRESS`; `PROD-08` `OPEN`; Phase B (`PHB-01`–`PHB-11`) on physical hardware `UNVERIFIED` |

---

## 2. Cross-Phase Dependency Graph

```mermaid
flowchart LR
    W0_ID["PROD-01 P0 / P3-3 Phase A (App Identity ADR) - ACCEPTED_RISK"]
    W0_CI["PROD-02 P1 / P1-1 / P2-6 (R8 + CI Cert Pinning) - VERIFIED"]
    W0_TEST["PROD-03 P1 (Fix 2 Flaky Tests) - VERIFIED"]
    W0_EXP["PROD-05 P1 / P1-2 (OTA expiresAt Stage 2) - VERIFIED"]

    W1_SOP["P1-3 Phase A (OTA Rotation & Rollback SOP) - VERIFIED"]
    W1_YTM_AUTH["YTM-07 P0 (Authenticated Stream Resolution) - FIXED_PENDING_TEST"]
    W1_YTM_REL["YTM-08 VERIFIED + YTM-11 FIXED_PENDING_TEST + YTM-12 VERIFIED"]
    W1_SEC["YTM-01 FIXED_PENDING_TEST + YTM-04, YTM-13, PROD-14 VERIFIED"]

    W2_AUD["Wave 2A: Phase C P1-1..P1-5, P2-1, P2-2, P2-6 - FIXED_PENDING_TEST / P2-3 VERIFIED"]
    W2_LIB["Wave 2B: P1-7 VERIFIED / P1-6, P1-8, P1-9, P2-4, P2-5, P2-13, PROD-12 FIXED_PENDING_TEST"]

    W3_DL["Wave 3: YTM-09, YTM-15 VERIFIED / YTM-14, YTM-16 FIXED_PENDING_TEST"]
    W3_LIFE["Wave 3: YTM-02,05,06,10,17,18,PROD-15 VERIFIED / YTM-03 FIXED_PENDING_TEST"]

    W4_PHB["Wave 4: Phase B Physical Device Playback, DSP & MediaSession - UNVERIFIED"]
    W4_A11Y["Wave 4: PROD-06 P1 VERIFIED + PROD-11 P2 FIXED_PENDING_TEST (Awaiting TalkBack)"]
    W4_PERF["Wave 4: 5,000-Track SQLite PASS / Hardware Battery Benchmarks - UNVERIFIED"]
    W4_DOCS["Wave 4: PROD-04,09,10,16 VERIFIED / PROD-07 IN_PROGRESS / PROD-13 FIXED_PENDING_TEST"]

    W0_ID --> W0_CI
    W0_EXP --> W1_SOP
    W0_CI --> W4_DOCS
    W0_TEST --> W2_AUD
    W0_TEST --> W1_YTM_REL

    W1_YTM_AUTH --> W1_YTM_REL
    W1_YTM_AUTH --> W3_DL
    W1_YTM_REL --> W4_PHB
    W1_SEC --> W3_LIFE

    W2_AUD --> W4_PHB
    W2_LIB --> W4_PERF
    W2_LIB --> W3_LIFE

    W3_DL --> W4_PERF
    W4_PHB --> W4_DOCS
    W4_A11Y --> W4_DOCS
    W4_PERF --> W4_DOCS
```

### Critical Cross-Phase Consistency Rules
1. **Identity before OTA Signing Lock-In (`PROD-01` / `P3-3`):** Settled in [`ADR-001`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) Option A (`com.example.paws_music` retained for GitHub APK + OTA; Play Store blocked).
2. **Audio Changes Invalidate Prior Informal Listening (`Phase C` $\rightarrow$ `Phase B`):** Wave 2A (`51e26f0`) modified ExoPlayer gapless windows, crossfades, EQ headroom, and `AndroidLoudnessEnhancer`, requiring full Phase B physical-device revalidation on `v1.8.5+17`.
3. **Deterministic CI First (`PROD-03`):** Resolved in `5bb9917` and `fd4c15c` (`359/359` passing on Windows and Linux CI).
4. **R8 Shrinking Must Preserve Native Bridges (`PROD-02`):** Verified with `android/app/proguard-rules.pro` in `5bb9917` and confirmed on `BAB00016546`.

---

## 3. Detailed Wave Reconciliation (Waves 0–4)

### Wave 0 — Application Identity & Critical Release Blockers (`COMPLETED`)
- **Original Objectives:** Decide permanent package identity; enable R8 and CI cert SHA-256 pinning; eliminate flaky tests; enforce bounded OTA manifest expiry (`<= 90` days).
- **Related Finding IDs:** `PROD-01` (E), `P3-3` (A), `PROD-02` (E), `P1-1` (A), `P2-6` (A), `PROD-03` (E), `PROD-05` (E), `P1-2` (A).
- **Relevant Source Files:**
  - `android/app/build.gradle.kts`, `android/app/proguard-rules.pro`, `.github/workflows/android-release.yml`
  - `lib/core/services/update/ota_manifest_verifier.dart`, `lib/core/services/update/update_models.dart`, `lib/providers/update_provider.dart`, `tool/sign_ota_manifest.dart`, `update/manifest.json`
  - `lib/core/services/audio/playback_tracker.dart`, `lib/core/services/media/artwork_disk_cache.dart`
  - `test/ota_manifest_security_test.dart`, `test/media_notification_handler_test.dart`, `test/p2_smart_stats_test.dart`
- **Actual Git Changes & Commits:**
  - `5bb9917` (`2026-12-10`): Enabled R8 (`isMinifyEnabled = true`, `isShrinkResources = true`, `proguard-rules.pro`), pinned `EXPECTED_CERT_SHA256` (`1d8fce67...2274`) + APK/AAB parity + `key.properties` absence check in `android-release.yml`, stabilized `media_notification_handler_test.dart` and `p2_smart_stats_test.dart`, added `<= 90d` `expiresAt` policy + `ADR-001`.
  - `fd4c15c`, `f30d94f`, `6481e80` (`2026-12-12`): Fixed Windows temp-dir cleanup lock, bumped `v1.8.4+16` with `requireExpiresAt: true` in `update_provider.dart`, and published signed `update/manifest.json` (`expiresAt: 2027-03-12T00:00:00Z`).
- **Automated Test & CI Evidence:**
  - `flutter analyze --no-pub`: `0` issues; `flutter test --no-pub`: `359/359` PASS in `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) and `Android Release` [`#48935327237`](https://github.com/quocdv-cat/paws_music/actions/runs/48935327237).
  - `dart run tool/sign_ota_manifest.dart verify` on `update/manifest.json`: `Verification PASSED (keyId=paws-ota-2026-01, versionCode=16, versionName=1.8.4)` on `6481e80`, and `Verification PASSED (keyId=paws-ota-2026-01, versionCode=17, versionName=1.8.5)` on `2333db5`.
  - Physical device `BAB00016546` (`Active_3`, API 29): R8 APK booted cleanly (`538 ms` on `1.8.3`; in-place upgrade + `2654 ms` cold boot on `1.8.4`, which remains installed pending `v1.8.5+17` upgrade).
- **Remaining Work:** None for Wave 0 exit criteria (ongoing 90-day manifest renewal duty documented in `docs/IN_APP_UPDATE_GUIDE.md`).
- **Dependencies & Exit Criteria:** Satisfied; all 8 Wave 0 findings are `VERIFIED` (`6`) or `ACCEPTED_RISK` (`2`).

---

### Wave 1 — Release Security, OTA Integrity & YouTube Music Critical Reliability (`REQUIRES_PHYSICAL_DEVICE_VALIDATION`)
- **Original Objectives:** Close `P0` unauthenticated YTM stream resolution; harden HTTP `429`/playability fail-fast and stream proxy backpressure/recovery; purge residual WebView login cookies; harden OTA client checks and key-rotation documentation.
- **Related Finding IDs:** `YTM-07` (`P0`, D), `YTM-01` (D), `YTM-08` (D), `YTM-11` (D), `YTM-12` (D), `YTM-04` (D), `YTM-13` (D), `P1-3` (A), `P2-1`–`P2-5` (A), `PROD-14` (E).
- **Relevant Source Files:**
  - `lib/core/services/youtube/youtube_auth_service.dart`, `youtube_backend.dart`, `youtube_music_service.dart`, `youtube_stream_proxy.dart`
  - `lib/core/services/diagnostics/crash_reporter.dart`, `lib/core/services/audio/audio_player_service.dart`
  - `android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt`
  - `lib/core/services/update/{android_update_bridge,app_update_service,ota_manifest_verifier,update_models}.dart`
  - `.github/workflows/android-release.yml`, `docs/IN_APP_UPDATE_GUIDE.md`, `test/wave1_ytm_reliability_test.dart`, `test/ota_manifest_security_test.dart`, `test/p1_crash_cache_test.dart`
- **Actual Git Changes & Commits:**
  - `4f49ba8` (`2026-12-10`): Propagated auth headers & `hl`/`gl` locale into `_resolveViaVisionOs` with 401/403 anonymous fallback; added `YouTubeStreamException` playability fail-fast, `_postWithBackoff`, `10s` per-client timeout, `YouTubeStreamProxy` `sub.pause()` + `flush()` backpressure, ephemeral `?token=`, bounded retries (`maxChunkRetries=2`), `YouTubeLoginActivity.clearWebViewArtifacts()`, expanded `CrashReporter` cookie/header scrubbing, `OtaKeyRing` `!_isReleaseMode` gate, `maxSeenVersionCode`, `AppVersionUnavailableException`, scoped `api.github.com`, `environment: production-release`, and `IN_APP_UPDATE_GUIDE.md` rewrite.
- **Automated Test & CI Evidence:**
  - `Android CI` [`#48515904098`](https://github.com/quocdv-cat/paws_music/actions/runs/48515904098) (`342/342` + `:app:testDebugUnitTest` PASS) and [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`).
  - `Android Release` [`#48517009612`](https://github.com/quocdv-cat/paws_music/actions/runs/48517009612) proved live approval pause on `production-release` (`30254875862`) and APK/AAB parity.
- **Remaining Work:** Physical-device verification for 3 findings:
  1. `YTM-07` (`P0`): Live signed-in YTM account playback of Premium/age-restricted/locale-sensitive tracks.
  2. `YTM-01` (`P1`): Debug-build `adb shell run-as com.example.paws_music` inspection confirming `app_webview/Default/Cookies` contains zero residual Google auth cookies after login and after cancel.
  3. `YTM-11` (`P1`): Live Wi-Fi $\leftrightarrow$ LTE/5G handoff test on a SIM-equipped Android device.
- **Dependencies & Exit Criteria:** Cannot mark `COMPLETED` until `YTM-07`, `YTM-01`, and `YTM-11` pass physical-device checks.

---

### Wave 2A — Audio Engine Correctness, Gapless Window & DSP Headroom (`REQUIRES_PHYSICAL_DEVICE_VALIDATION`)
- **Original Objectives:** Fix crossfade double-skip and premature fade-in; keep ExoPlayer's `ConcatenatingAudioSource` gapless window synchronized on queue/shuffle mutations and `RepeatMode.all`; eliminate DSP clipping and `AndroidLoudnessEnhancer` step jumps; pre-cache ReplayGain; align `supportedFormats` with ExoPlayer decoders.
- **Related Finding IDs:** `P1-1`, `P1-2`, `P1-3`, `P1-4`, `P1-5`, `P2-1`, `P2-2`, `P2-3`, `P2-6` (all Phase C).
- **Relevant Source Files:**
  - `lib/core/services/audio/audio_player_service.dart`, `lib/core/services/audio/equalizer_service.dart`, `lib/core/services/music/music_library_service.dart`
  - `test/helpers/just_audio_test_mock.dart`, `test/wave2a_audio_dsp_test.dart`
- **Actual Git Changes & Commits:**
  - `51e26f0` (`2026-12-12`) & `fd4c15c` (`2026-12-12`): Guarded `ProcessingState.completed` during crossfade via `_completeCrossfadeRampEarly()`; held fade-in until `playing && ready` (`_maybeStartPendingFadeIn()`); added `_syncGaplessWindowAfterQueueMutation()`, incremental window slide, and `LoopMode.all` when queue fits window; added `_queueCallSeq` checks in `removeFromQueueAt`; added `EqualizerState.computeAutoHeadroomDb()` (`[-12.0, 0.0]` dB); removed `0.05` step snap in `_syncLoudnessEnhancer()`; added `_applyCachedReplayGainSync` + neighbor prefetch; removed `aiff`/`alac` from `supportedFormats`.
- **Automated Test & CI Evidence:**
  - `test/wave2a_audio_dsp_test.dart` passes in `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`, mocked `JustAudioTestMock`). `P2-3` (`_queueCallSeq`) is **`VERIFIED`**; the other 8 items remain **`FIXED_PENDING_TEST`**.
- **Remaining Work:** Real ExoPlayer/Android audio hardware validation in Phase B (`PHB-07`, `PHB-08`, `PHB-09`).
- **Dependencies & Exit Criteria:** Feeds directly into Wave 4 Phase B validation; exits only after acoustic clipping, gapless, and crossfade pass on real hardware.

---

### Wave 2B — Playlist Integrity, DB Scaling, Queue Persistence & Android 10 Storage (`PARTIALLY_COMPLETED`)
- **Original Objectives:** Fix playlist reorder corruption; unify paginated provider invalidation; move `AppDatabase` off UI isolate; replace synchronous full-queue JSON writes with compact ID persistence; migrate screens/Smart Queue off `getAllSongs()`; resolve Android 10 `EACCES`, MediaStore `albumId` artwork, `file_picker` metadata, and `content://` tag/ReplayGain parsing; resolve remaining DB/backup/cache P2–P3 debt.
- **Related Finding IDs:**
  - Core Implemented (`9`): `P1-6`, `P1-7`, `P1-8`, `P1-9`, `P2-4`, `P2-5`, `P2-13` (C), `PROD-12` (E) + Android 10 `EACCES`.
  - Secondary Hardening Verified in PR #12 (`3`): `P2-7` (`BackupService` version/EQ/prefs/`.lrc`/metadata), `P2-9` (SQL `GROUP BY ... LIMIT` album/artist search), `P2-10` (bounded history reads & SQL insights).
  - Remaining Secondary Backlog (`8`, still `OPEN`): `P2-8` *(deferred cleanly to `schemaVersion 3 -> 4` paired with `P2-14`)*, `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4` (C). *(Note: `P3-2` [C] is `VERIFIED` in Wave 4 `eb5ac8b`.)*
- **Relevant Source Files:**
  - `lib/repositories/playlist_repository.dart`, `lib/repositories/song_repository.dart`, `lib/core/services/database/app_database.dart`
  - `lib/core/services/audio/audio_player_service.dart`, `lib/app.dart`, `lib/core/services/audio/replay_gain_parser.dart`, `lib/core/services/metadata/song_credits_service.dart`
  - `lib/core/services/music/music_library_service.dart`, `lib/providers/music_library_provider.dart`, `lib/widgets/artwork_image.dart`, `lib/screens/**`
  - `android/app/src/main/AndroidManifest.xml`, `android/app/src/main/kotlin/com/example/paws_music/{MainActivity,MediaArtworkHelper}.kt`
  - `test/wave2b_library_db_test.dart`
- **Actual Git Changes & Commits:**
  - `4267baf` (`2026-12-12`): Transactional `0..N-1` `reorderPlaylistSong`; `invalidateLibrarySongLists(ref)`; `NativeDatabase.createInBackground`; debounced compact `{version:2, songIds, inlineSongs}` queue persistence + `queueSongHydrator`; SQL `getSongsByIds`, `searchSongsPage`, `getSmartQueueCandidates`, and count queries; `requestLegacyExternalStorage="true"`, read-probe `contentUri` fallback, `albumId` -> `albumart` URI, `extractAudioMetadata`, `readContentHeader`, and `extractContentArtwork`.
- **Automated Test & CI Evidence:**
  - `test/wave2b_library_db_test.dart` passes in `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431) (`359/359`), proving `P1-7` (`VERIFIED`), 620-ID SQL chunking, mock `SharedPreferences` 5,000-track v2 JSON (`< 200 KB`), and mocked `content://` FLAC/MP4/artwork flows.
- **Remaining Work:**
  1. Hardware/widget validation for `P1-6`, `P1-8`, `P1-9`, `P2-4`, `P2-5`, `P2-13`, `PROD-12` (Android 10 MediaStore scan + `content://` playback, `file_picker` import, 5,000-track file-backed SQLite & `dumpsys gfxinfo`, widget test for `invalidateLibrarySongLists`).
  2. Implementation of the 8 remaining Phase C P2/P3 items (`P2-8` + `P2-14` v4 migration, `P2-11`, `P2-12`, `P2-15`, `P3-1`, `P3-3`, `P3-4`).
- **Dependencies & Exit Criteria:** Exits when remaining secondary items (`P2-8`, `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4`) are implemented/tested and Android 10 + 5,000-track benchmarks pass.

---

### Wave 3 — YouTube Music Session Lifecycle, Cache, Streaming & Offline Downloads (`REQUIRES_PHYSICAL_DEVICE_VALIDATION`)
- **Original Objectives:** Bound stream caches using signed `expire=` TTL; add offline download cancellation, concurrency lock, HTTP `Range` resume, orphan `.part` cleanup, free-disk quota, `ytClients` fallback, user quality honoring, and local offline artwork; complete `signOut()` teardown; harden `YouTubeLoginActivity` and `SecureSessionStore`; add InnerTube continuation pagination and rapid-skip cancellation.
- **Related Finding IDs (`12`):** `YTM-09` (D), `YTM-14` (D), `YTM-15` (D), `YTM-16` (D), `YTM-02` (D), `YTM-03` (D), `YTM-05` (D), `YTM-06` (D), `YTM-10` (D), `YTM-17` (D), `YTM-18` (D), `PROD-15` (E).
- **Relevant Source Files:** `youtube_music_service.dart`, `youtube_backend.dart`, `youtube_auth_service.dart`, `youtube_innertube_service.dart`, `audio_player_service.dart`, `YouTubeLoginActivity.kt`, `SecureSessionStore.kt`, `online_music_provider.dart`, `settings_screen.dart`, `playlist_detail_screen.dart`, `explore_screen.dart`, `animated_play_pause_button.dart`, `empty_state_view.dart`, `error_state_view.dart`, `test/wave3_ytm_lifecycle_downloads_test.dart`.
- **Actual Git Changes & CI Evidence (`e19298a` + WS3 `validation/wave3-physical-validation`):** Committed on `main` (`e19298a`, `2026-12-12`) and verified in Linux `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (`368/368` PASS). `9/12` findings (`YTM-02`, `YTM-05`, `YTM-06`, `YTM-09`, `YTM-10`, `YTM-15`, `YTM-17`, `YTM-18`, `PROD-15`) are **`VERIFIED`**; `3/12` (`YTM-03`, `YTM-14`, `YTM-16`) remain **`FIXED_PENDING_TEST`**. WS3 (`2026-12-12`) authored [`WAVE3_PHYSICAL_VALIDATION_PLAN.md`](../../production-readiness/WAVE3_PHYSICAL_VALIDATION_PLAN.md) & [`WAVE3_PHYSICAL_VALIDATION_REPORT.md`](../../production-readiness/WAVE3_PHYSICAL_VALIDATION_REPORT.md), verified signed `v1.8.5` APK SHA-256 (`7B2DCD...F16E6`), and confirmed `BAB00016546` was disconnected (`adb devices -l` empty), marking `1.8.4+16 -> 1.8.5+17` upgrade & `YTM-01`–`YTM-10` **`BLOCKED` / `UNVERIFIED`** under Stop Condition A.
- **Remaining Work:** Reconnect `BAB00016546` (with active SIM & QA YTM account + debug APK for `YTM-01`) and execute `WAVE3_PHYSICAL_VALIDATION_PLAN.md` (`YTM-01`–`YTM-10` + `1.8.4+16 -> 1.8.5+17` upgrade), covering `YTM-03`, `YTM-14`, `YTM-16`, `YTM-07`, `YTM-01`, and `YTM-11`.
- **Dependencies & Exit Criteria:** Unit/CI criteria satisfied; closes fully once the 3 hardware checks pass on Android hardware.

---

### Wave 4 — Device Validation, Accessibility, Code Hygiene & Production Readiness (`PARTIALLY_COMPLETED`)
- **Original Objectives:** Close the Phase B physical-device playback gap; fix WCAG 2.1 AA contrast & touch/text-scaling accessibility; address dependency/code/Gradle hygiene & CI coverage; restore complete documentation governance and pass Release Gate 3.
- **Related Finding IDs:**
  - Phase B Gap (`PHB-01`–`PHB-11` + hardware verification for Wave 1, Wave 2A/2B & Wave 3).
  - Accessibility (`2`): `PROD-06` (E), `PROD-11` (E).
  - Maintenance / CI (`9`): `PROD-07`, `PROD-08`, `PROD-09`, `PROD-10`, `PROD-13`, `PROD-16` (E), `P3-1`, `P3-2`, `P3-4` (A), `P3-2` (C).
  - Documentation (`1`): `PROD-04` (E).
- **Actual Git Changes & Committed Execution:**
  - `20013a1` (`2026-12-12`) & `55169f8` (PR #1, `2026-12-12`): Synced `README.md` with `v1.8.4+16` and restored audit/remediation governance (`PROD-04` **`VERIFIED`** via [`#48942072386`](https://github.com/quocdv-cat/paws_music/actions/runs/48942072386)).
  - `eb5ac8b` (`2026-12-12`): Committed WCAG contrast tokens (`app_theme.dart`), 48dp touch targets & 2.0x text scaling + semantics (`app_router.dart`, `queue_screen.dart`), removal of all 10 `deprecated_member_use` ignores + `search_screen.dart:1` ignore + dead files (`music_repository.dart`, `placeholder_screen.dart`) + unused `cupertino_icons`, Kotlin deprecation cleanup (`MainActivity.kt`, `AudioEffectsManager.kt`, `YouTubeLoginActivity.kt`), `AudioEffectsManagerTest.kt` + `YouTubeLoginActivityHelperTest.kt`, APK v3 signing (`build.gradle.kts`), CI coverage + GitHub Actions v6/v7 + `SHA256SUMS.txt` basenames, `ADR-002`, and `test/wave4_accessibility_hygiene_test.dart` (including 5,000-track file-backed SQLite test); verified in `Android CI` [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747).
  - `2ff5999` (`v1.8.5` tag) & `2333db5` (`2026-12-12`): Released signed `v1.8.5+17` (`Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) PASS) and published signed `update/manifest.json` (`Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) PASS, `15138/22673 = 66.8%` CI coverage).
  - WS2 (`hardening/coverage-enforcement` @ `7cd88a7`, PR #3, `2026-12-12`): Added `scripts/ci/check_coverage.py` (`>= 60.0%` raw coverage gate with `60% -> 70% -> 80%` ladder; `15137/22673 = 66.76%` raw / `70.47%` excl. `*.g.dart` on branch), `scripts/ci/test_check_coverage.py` (`8/8` `unittest` PASS), hardened `.github/workflows/android-ci.yml`, and [`WORKSTREAM_2_COVERAGE_REPORT.md`](../../production-readiness/WORKSTREAM_2_COVERAGE_REPORT.md) — verified in `Android CI` [`#48955184041`](https://github.com/quocdv-cat/paws_music/actions/runs/48955184041) (`completed` / `success`).
  - WS3 (`validation/wave3-physical-validation` @ `6683c3e`, PR #4, `2026-12-12`): Published [`WAVE3_PHYSICAL_VALIDATION_PLAN.md`](../../production-readiness/WAVE3_PHYSICAL_VALIDATION_PLAN.md) & [`WAVE3_PHYSICAL_VALIDATION_REPORT.md`](../../production-readiness/WAVE3_PHYSICAL_VALIDATION_REPORT.md) (`BLOCKED` / `UNVERIFIED` under Stop Condition A) — verified in `Android CI` [`#48968328323`](https://github.com/quocdv-cat/paws_music/actions/runs/48968328323) (`completed` / `success`).
  - WS4 (`validation/phase-b-revalidation`, `2026-12-12`): Published [`PHASE_B_REVALIDATION_PLAN.md`](../../production-readiness/PHASE_B_REVALIDATION_PLAN.md) & [`PHASE_B_REVALIDATION_REPORT.md`](../../production-readiness/PHASE_B_REVALIDATION_REPORT.md), updating [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-01`–`PHB-11` `BLOCKED` / `UNVERIFIED` — `BAB00016546` disconnected via ADB).
- **Remaining Work:**
  1. Evaluate headless CI `integration_test` execution (`PROD-13`) and Stage 2/3 coverage ratchet (`70% -> 80%`).
  2. Execute and sign off [`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) (`PHB-01`–`PHB-11`) + Wave 1/2B/3 hardware checks + TalkBack walkthrough (`REG-A11-02`) on `v1.8.5+17`.
  3. Complete `PROD-07` dependency migrations (`sqlite3_flutter_libs` EOL + `on_audio_query_pluse` retirement) and optional `PROD-08` decomposition on a dedicated branch.
- **Exit Criteria:** All mandatory Gate 3 criteria in [`RELEASE_ACCEPTANCE_CHECKLIST.md`](RELEASE_ACCEPTANCE_CHECKLIST.md) verified with recorded evidence.

---

## 4. Code Fix vs Physical-Device Verification Split

| Track | Tasks Included | Can Run on Host / CI Without Phone? | Requires Physical Android Hardware? |
| :--- | :--- | :---: | :---: |
| **Automated Code & Unit Fixes** | Gradle/CI pinning, R8 ProGuard, OTA `expiresAt`, YTM auth/timeout/proxy/download fixes, Audio/DSP math, Drift queries, WCAG contrast/48dp/textScaler widgets, docs | **Yes** (`flutter analyze --no-pub`, `flutter test --no-pub -j 2`, `:app:testDebugUnitTest`, Gradle build) | No (until final verification) |
| **Physical-Device Verification (Closes Phase B & `FIXED_PENDING_TEST`)** | 1. Cold start `<= 1,200 ms`, frame jank `< 3%`, PSS `< 250 MB`, battery drain with 5,000 tracks<br>2. R8 release APK OTA self-update end-to-end<br>3. Acoustic DSP check (EQ + BassBoost + ReplayGain + LoudnessEnhancer) & gapless timing<br>4. Audio focus interruptions, BT AVRCP, lockscreen MediaSession, 60m soak<br>5. Real YTM WebView login (debug `run-as` cookie purge check), Premium/restricted playback, Wi-Fi↔cellular handoff, offline airplane-mode playback<br>6. Android 10+ MediaStore scan (`content://` art/tags) + TalkBack & `2.0x` system font scale check | **No** | **Mandatory** (`adb`, real Android device, SIM/mobile data, BT headset, audio listening, TalkBack) |

---

## Gate 1 final-closure revalidation — 2026-12-12 / 2026-12-13 (`Gate 1 PASS`)

**Repository state:** Originally recorded on local closure worktree (`validation/gate1-final-closure`, base `2333db588afea931f3d6588bde873e3b0d0ea5ca`); subsequently reconciled after PRs #8–#12 merged to `main` (`e05af1a`, `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) PASS, `401/401`, `67.78%` coverage), with `v1.8.6+18` RC prep on `chore/prepare-release-v1.8.6`.

- **Closed host work:** On PR #9 `b50ba3b`, `flutter analyze --no-pub` reported 0 issues, `3/3` consecutive `flutter test --no-pub -j 2` runs passed `381/381` (`67.24%` coverage), and `:app:testDebugUnitTest` passed. PR #11 (`510dd61` incl. `d8967a6`) added `G1-QUEUE`, `G1-CLEANUP`, `wasPlaying` cold-launch guard, and `AndroidEqualizer` init deferral; PR #12 (`e05af1a`) resolved `P2-7`, `P2-9`, `P2-10` with `test/phase_c_p2_debt_test.dart` (`401/401` total tests, `67.78%` coverage) and published [`PROD07_DEPENDENCY_MIGRATION_PLAN.md`](../../production-readiness/PROD07_DEPENDENCY_MIGRATION_PLAN.md).
- **Application identity/security:** Existing maintainer-approved `ADR-001` retains `com.example.paws_music` for GitHub APK + signed OTA. Source/config review found no tracked signing credentials or plaintext cookie fallback; `update/manifest.json` remains untouched at signed `v1.8.5+17` per Stop Condition B until maintainer `v1.8.6` tag/signing.
- **Physical Gate 1 Closure (`2026-12-13`):**
  - **Active 3 (`BAB00016546`, Android 10 / API 29, `d15448f`):** Install/Cold Launch (`9319 ms`), `G1-PERM` (`Local files / 33 saved · access off`, `MediaStore access is off` + `Grant access and rescan`), `G1-CLEANUP` (`33/33` retention), and PR #8 background Screen-OFF + Deep Doze auto-advance (`isForeground=true`, item `0 -> 1`, `FATAL=0`) **PASS**; `G1-QUEUE` exposed cold-launch auto-play from `PAUSED` + `2 s` `AndroidEqualizer` timeout, fixed in `d8967a6` (`PR #11` `510dd61`).
  - **Pixel 6a (`GR0812523261JE`, Android 17 / API 37, `origin/main` `e05af1a`):** Re-verified Case A (`PAUSED` cold launch stayed `PAUSED(2)` across `T+2s..T+12s` + `KEYCODE_MEDIA_PLAY` resume), Case B (`PLAYING` cold launch auto-resume), and Case C cleanup **PASS** (`0` `AndroidEqualizer` timeouts/warnings, `FATAL=0`). See [`GATE1_FINAL_CLOSURE_REPORT.md`](../../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11.
- **Remaining Gate 2/3 work:** Populated `UPG-185` / `REG-UPD-02` OTA upgrade verification, Wave 3 live YTM/offline hardware checks (`YTM-01`–`YTM-10`), Phase B hardware categories (`PHB-01`–`PHB-11`), TalkBack walkthrough (`PROD-11`), `PROD-07` / `PROD-08` / remaining Wave 2B debt, and maintainer `v1.8.6+18` production/OTA signing.

**Gate 1 is PASS (closed 2026-12-13).** Gates 2 and 3 remain **FAIL / BLOCKED**.
