# Paws Music — Master Remediation Roadmap (Waves 0–4)

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Audited Version:** `1.8.3+15` | **Baseline Commit:** `69288e3df2bf9120e24c92607bf46e37301e0404`  
**Target Distribution:** GitHub-hosted APK releases with Ed25519-signed in-app OTA updates  
**Authoritative Inputs:** Phase A, C, D, and E audits (`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md` = **UNAVAILABLE**)

> [!NOTE]
> These implementation waves define execution sequence and release-gate alignment without altering any finding's original audit severity (`P0`–`P3`) in [`FINDINGS_REGISTER.md`](FINDINGS_REGISTER.md).

---

## 1. Cross-Phase Dependency Graph

```mermaid
flowchart LR
    W0_ID["PROD-01 P0 / P3-3 Phase A (App Identity ADR)"]
    W0_CI["PROD-02 P1 / P1-1 Phase A / P2-6 Phase A (R8 + CI Cert Pinning)"]
    W0_TEST["PROD-03 P1 (Fix 2 Flaky Tests)"]
    W0_EXP["PROD-05 P1 / P1-2 Phase A (OTA expiresAt)"]

    W1_SOP["P1-3 Phase A / PROD-04 OTA Docs (Rotation & Rollback SOP)"]
    W1_YTM_AUTH["YTM-07 P0 (Authenticated Stream Resolution)"]
    W1_YTM_REL["YTM-08 P1 + YTM-11 P1 + YTM-12 P1 (Backoff, Timeout, Proxy)"]
    W1_SEC["YTM-01 P1 + YTM-04 P2 + YTM-13 P2 + PROD-14 P2"]

    W2_AUD["Phase C P1-1, P1-2, P1-3, P1-4, P1-5 (Audio & DSP)"]
    W2_LIB["Phase C P1-6, P1-7, P1-8, P1-9 + PROD-12 (DB & Queue Scaling)"]

    W3_DL["YTM-09 P1 + YTM-14..YTM-16 P1 (Cache & Offline Downloads)"]
    W3_LIFE["YTM-02, YTM-03, YTM-05, YTM-10, YTM-17, YTM-18 (YTM Hardening)"]

    W4_PHB["Phase B Gap: Physical Device Playback, DSP & MediaSession Sign-Off"]
    W4_A11Y["PROD-06 P1 + PROD-11 P2 (WCAG Contrast, 48dp, TalkBack)"]
    W4_PERF["5,000-Track & Battery Device Benchmarks"]
    W4_DOCS["PROD-04 Full Docs, Archive Restore & Final Release Gate"]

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
1. **Identity before OTA Signing Lock-In (`PROD-01` / `P3-3` Phase A):** `MainActivity.verifyApkInternal` enforces `packageName == installedPackageName` and signing certificate digest equality. Deciding whether to keep `com.example.paws_music` (GitHub-only) or migrate to a permanent reverse-DNS ID **must happen in Wave 0** before widening public OTA adoption.
2. **Audio Changes Invalidate Prior Informal Listening (`Phase C` $\rightarrow$ `Phase B`):** Wave 2 DSP/crossfade/gapless fixes (`P1-1`..`P1-5`) alter ExoPlayer and `AudioEffectsManager` behavior, so formal physical-device playback validation (**Wave 4**) MUST run **after** Wave 2 merges.
3. **CI Flakiness Must Be Resolved First (`PROD-03`):** Deterministic `flutter test --no-pub -j 2` execution in Wave 0 prevents false negatives/positives when validating Waves 1–3.
4. **R8 Shrinking Must Re-Verify Native Bridges (`PROD-02`):** Enabling R8/ProGuard in Wave 0 requires keep-rule verification for Drift/SQLite JNI, `audio_service`, `just_audio`, and custom Kotlin MethodChannels (`app_updater`, `ytm_auth`, `secure_storage`, `media_scanner`, `audio_effects`, `media_artwork`).

---

## 2. Implementation Waves (All 75 Findings Mapped)

### Wave 0 — Application Identity & Critical Release Blockers
**Objective:** Establish permanent package identity, deterministic CI gates, release binary hardening, and bounded OTA manifest validity before shipping new public builds.

| Priority | Finding ID(s) | Work Item | Type | Sequential / Parallel |
| :---: | :--- | :--- | :---: | :--- |
| **P0** | `PROD-01` (E), `P3-3` (A) | Execute formal ADR on `applicationId` (`com.example.paws_music` vs permanent reverse-DNS ID) and impact on existing GitHub OTA users + Play Store path; update native channels/`FileProvider`/OTA URLs if migrated | Governance + Config | **Sequential Gate First** |
| **P1** | `PROD-02` (E), `P1-1` (A), `P2-6` (A) | Enable R8 (`isMinifyEnabled`, `isShrinkResources`, `proguard-rules.pro`), pin production cert SHA-256 (`1d8fce67...`) + APK/AAB parity + absent `key.properties` assertion in `android-release.yml` | Code / CI | Sequential after `PROD-01` |
| **P1** | `PROD-03` (E) | Eliminate Windows file-handle lock flake in `media_notification_handler_test.dart:254` and timer/debounce race in `p2_smart_stats_test.dart:473` | Test Fix | **Parallel** with `PROD-01` |
| **P1** | `PROD-05` (E), `P1-2` (A) | Sign `update/manifest.json` with bounded `--expires-at` window (`<= 90` days) and plan enforcement in `Ed25519ManifestVerifier` | OTA / Code | **Parallel** with `PROD-03` |

- **Wave 0 Exit Criteria:** Written identity ADR approved; `flutter test --no-pub -j 2` passes 3/3 consecutive runs cleanly; release APK/AAB compiles with R8 enabled, boots cleanly on a physical Android device, passes OTA update check with `expiresAt`, and CI rejects any APK/AAB cert mismatch.

---

### Wave 1 — Release Security, OTA Integrity & YouTube Music Critical Reliability
**Objective:** Close the P0 unauthenticated YTM streaming defect, protect active streams/cookies, and lock down OTA key governance.

| Priority | Finding ID(s) | Work Item | Type | Sequential / Parallel |
| :---: | :--- | :--- | :---: | :--- |
| **P0** | `YTM-07` (D) | Forward active `YouTubeAccountSession` headers (`Cookie`, `SAPISIDHASH`) & device locale into stream resolution (`_resolveViaVisionOs` / authenticated player client) with graceful anonymous fallback | Code Fix | Starts Wave 1 |
| **P1** | `YTM-08` (D) | Parse `playabilityStatus.status`/`reason` for fail-fast errors (`LOGIN_REQUIRED`/`UNPLAYABLE`/`AGE_CHECK_REQUIRED`), add `10s` per-client timeout on `youtube_explode_dart`, and add HTTP `429` exponential backoff | Code Fix | Sequential after/with `YTM-07` |
| **P1** | `YTM-11` (D), `YTM-12` (D) | Add chunk `await response.flush()` backpressure in `YouTubeStreamProxy`, add 2–3 bounded retries for transient socket/TLS/`429`/`5xx` chunk errors, and lift single-shot track recovery cap with cooldown in `AudioPlayerService` | Code Fix | **Parallel** with `YTM-08` |
| **P1** | `YTM-01` (D) | Clear WebView `CookieManager`, `WebStorage`, cache, and history in `YouTubeLoginActivity.onDestroy()` right after credential extraction or cancel | Native Code | **Parallel** |
| **P1** | `P1-3` (A), `PROD-04` *(OTA portion)* (E) | Update `docs/IN_APP_UPDATE_GUIDE.md` with Ed25519 `schemaVersion: 1` signing commands, `--expires-at`, 2-release dual-key rotation SOP, emergency `revokedProductionKeyIds` procedure, and bad-release rollback runbook | Documentation | **Parallel** |
| **P2** | `P2-1`..`P2-5` (A) | Remove stale `1.8.2+14` fallback in `android_update_bridge.dart`, lock `--dart-define` keys under `!kReleaseMode`, add `maxSeenVersionCode` high-water check, scope `api.github.com` host allowlist, add GitHub `production-release` environment gate | Code / CI | **Parallel** |
| **P2** | `YTM-04` (D), `YTM-13` (D), `PROD-14` (E) | Expand `CrashReporter.scrubSensitiveData` (`*SIDCC`, `*PSIDTS`, `LOGIN_INFO`, `YSC`, `VISITOR_INFO1_LIVE`, `X-Goog-*`), add ephemeral loopback token on `YouTubeStreamProxy`, coalesce concurrent search/browse requests, and split `playStore`/`githubOta` flavors if needed | Code / Manifest | **Parallel** |

- **Wave 1 Exit Criteria:** Signed-in mocked tests prove authenticated header/locale resolution and 429/timeout fail-fast; proxy slow-consumer + socket-drop fault tests pass; WebView cookie jar verified empty post-login on device; OTA rotation/rollback runbook reviewed and verified via `tool/sign_ota_manifest.dart`.

---

### Wave 2 — Audio Engine Correctness, DSP, Playlist Integrity & Library Performance
**Objective:** Fix every Phase C P1 audio/DSP/data-integrity/scaling defect and optimize Drift database responsiveness ahead of hardware stress validation.

| Priority | Finding ID(s) | Work Item | Type | Sequential / Parallel |
| :---: | :--- | :--- | :---: | :--- |
| **P1** | `P1-7` (C) | Fix `PlaylistRepository.reorderPlaylistSong` transactionally to re-index contiguous `0..N-1` positions | Code Fix | **Parallel** |
| **P1** | `P1-1` (C), `P2-1` (C), `P2-3` (C) | Guard `_handlePlaybackComplete()` with `!_endOfTrackCrossfadeActive`, delay `fadeInForTrackSwitch` until actual playback starts, and guard `removeFromQueueAt(currentIdx)` with `_queueCallSeq` | Code Fix | **Parallel** |
| **P1** | `P1-2` (C), `P2-2` (C), `P2-6` (C) | Refresh ExoPlayer's `ConcatenatingAudioSource` neighbor items on queue/shuffle/gapless edits, enable `LoopMode.all` when queue fits window, and pre-cache ReplayGain for gapless next track | Code Fix | Sequential with `P1-1` (C) |
| **P1** | `P1-4` (C), `P1-5` (C) | Smooth `AndroidLoudnessEnhancer` gain across crossfade/sleep/ducking envelopes in `_syncLoudnessEnhancer()` and add automatic negative preamp/headroom attenuation against EQ + BassBoost clipping | Code Fix | **Parallel** with `P1-2` (C) |
| **P1** | `P1-3` (C) | Align `MusicLibraryService.supportedFormats` & docs with verified ExoPlayer decoders (drop unbacked `.aiff`/raw `.alac` unless FFmpeg bundled & tested) | Code + Docs | **Parallel** |
| **P1** | `P1-6` (C), `P1-9` (C), `PROD-12` (E) | Introduce unified `invalidateLibrarySongLists(ref)` helper, migrate `LibraryScreen` tabs / playlist pickers / `_resolveSmartQueueTracks` off `getAllSongs()`, and switch `AppDatabase._openConnection()` to `NativeDatabase.createInBackground` | Code Fix | **Parallel** |
| **P1** | `P1-8` (C) | Replace synchronous `O(N)` full-queue JSON encoding in `_saveQueueState` with debounced ID-list (`{songIds, currentIndex, positionMs}`) persistence + Drift hydration | Code Fix | Sequential before `YTM-02` cleanup |
| **P2 / P3** | `P2-4`, `P2-5`, `P2-7`..`P2-15`, `P3-1`..`P3-4` (C) | Fix `importSelectedFiles()` tag extraction, `content://` FD parsing, MediaStore `albumId` cover URIs, `BackupService` schema version & tag round-trip, SQL `TRIM()` removal, `GROUP BY` search, history retention/SQL insights, `ArtworkDiskCache` O(1) size counter, `scanDevice` lock, `SleepTimerService` hygiene, 10s skip config, and true 5k test | Code Fix | Independent after Wave 2 P1s |

- **Wave 2 Exit Criteria:** All Phase C automated regression tests (crossfade race, stale gapless queue mutation, playlist reorder, LoudnessEnhancer ramp, 5,000-track SQLite + queue benchmark) pass in host suite; ready for physical-device Wave 4 listening/stress tests.

---

### Wave 3 — YouTube Music Session Lifecycle, Cache, Streaming & Offline Downloads
**Objective:** Make YouTube Music offline downloads reliable, bounded, cancellable, and resilient across long-lived sessions.

| Priority | Finding ID(s) | Work Item | Type | Sequential / Parallel |
| :---: | :--- | :--- | :---: | :--- |
| **P1** | `YTM-09` (D), `YTM-17` (D) | Parse `expire=` / `expiresInSeconds` for dynamic stream TTL, unify/bound `YouTubeMusicService._streamCache` at LRU 64, and proactively sweep expired metadata cache entries | Code Fix | **Parallel** |
| **P1** | `YTM-14` (D), `YTM-15` (D), `YTM-16` (D) | Add offline download `CancelToken`, per-`videoId` lock, HTTP `Range` resume, startup orphan `.part` cleanup, free-disk-space pre-check + quota, `ytClients` fallback list, user `StreamQuality` honoring, and persistent local artwork saving under `<appDocs>/downloads/art/` | Code Fix | Sequential within download manager |
| **P2** | `YTM-02` (D), `YTM-05` (D), `YTM-10` (D), `YTM-18` (D) | Stop active `ytm://` track & strip only `ytm://` items from saved queue on `signOut()`, support dynamic `X-Goog-AuthUser` + startup validation + wire/remove `signInWithCookie` UI, cancel superseded HTTP resolution on track skip + Opus preference scoring, and implement InnerTube `continuation` pagination | Code Fix | **Parallel** |
| **P2 / P3** | `YTM-03` (D), `YTM-06` (D), `PROD-15` (E) | Harden `YouTubeLoginActivity` (`allowFileAccess = false`, `allowContentAccess = false`, drop `databaseEnabled`), use `.commit()` in `SecureSessionStore.kt`, and migrate 3 remaining `.withOpacity()` calls | Native + Dart Code | **Parallel** |

- **Wave 3 Exit Criteria:** Mocked tests pass for download cancellation/resume/quota/local-art, `expire=` TTL clamping, InnerTube continuation pagination, sign-out active-stream stop, and loopback token enforcement.

---

### Wave 4 — Regression Testing, Device Validation, Accessibility, Documentation & Production Readiness
**Objective:** Execute missing physical-device validation (resolving the Phase B gap), fix UI accessibility/code-health debt, reconcile documentation, and pass final Release Gate 3.

| Priority | Finding ID(s) | Work Item | Type | Sequential / Parallel |
| :---: | :--- | :--- | :---: | :--- |
| **P1–P2** | Phase B Gap (`Phase C` Hardware Items, `YTM-07`, `YTM-11`, `YTM-14`..`YTM-16`) | Execute **Physical-Device Playback & Stress Validation Suite** on Android hardware (gapless timing, DSP acoustic check without clipping, BT AVRCP/lockscreen MediaSession, audio focus phone-call interruption, 60-min soak, Wi-Fi↔cellular YTM handoff, Premium/age-restricted playback, airplane-mode downloaded playback, 5,000-track startup/jank/meminfo/batterystats) and publish `PHASE_B_ANDROID_PLAYBACK_VALIDATION.md` | **Physical Device Verification** | Runs **after** Waves 1–3 code merges |
| **P1 / P2** | `PROD-06` (E), `PROD-11` (E) | Raise muted theme text contrast tokens to `>= 4.5:1`, enforce `>= 48x48 dp` interactive touch targets, replace fixed `64px` nav height with `2.0x` text-scale-safe layout, add `semanticLabel`s, and run TalkBack walkthrough | Code Fix + **Device A11y Validation** | **Parallel** with Code Hygiene |
| **P1 / P2** | `PROD-07`..`PROD-10` (E), `PROD-13` (E), `PROD-16` (E), `P3-1`, `P3-2`, `P3-4` (A) | Plan `sqlite3_flutter_libs +eol` migration, remove unused `cupertino_icons` / dead files / `search_screen.dart` lint bypass, begin modularizing god classes, fix Kotlin & AGP deprecation warnings, add native JUnit tests + CI coverage reporting + `SHA256SUMS.txt` basename fix + Node 24 actions | Code / CI Maintenance | **Parallel** |
| **P1** | `PROD-04` (E) | Update `README.md` to match current release/architecture (remove Driving Mode & `just_audio_background`, fix Drift v3 & version), create `CHANGELOG.md` & `CONTRIBUTING.md`, restore `f35dc89^` deleted audit docs into `docs/audits/archive/`, and mark final Gate checklist | Documentation | **Final Gate Step** |

---

## 3. Code Fix vs Physical-Device Verification Split

| Track | Tasks Included | Can Run on Host / CI Without Phone? | Requires Physical Android Hardware? |
| :--- | :--- | :---: | :---: |
| **Automated Code & Unit Fixes** | Gradle/CI pinning, R8 ProGuard config, flaky test stabilization, OTA `expiresAt`, YTM auth/timeout/proxy/download fixes, Audio/DSP math, Drift queries, WCAG contrast/48dp/textScaler widgets, docs | **Yes** (`flutter analyze`, `flutter test --no-pub -j 2`, `:app:testDebugUnitTest`, Gradle build) | No (until final verification) |
| **Physical-Device Verification (Closes Phase B & Phase E `UNVERIFIED`)** | 1. Cold start `<= 1,200 ms`, frame jank `< 3%`, PSS `< 250 MB`, battery drain with 5,000 tracks<br>2. R8 release APK boot + OTA self-update verification<br>3. Acoustic DSP check (EQ + BassBoost + ReplayGain + LoudnessEnhancer) & gapless transition timing<br>4. Audio focus interruptions, BT AVRCP, lockscreen MediaSession, 60m soak<br>5. Real YTM WebView login (cookie purge verification), Premium/restricted playback, Wi-Fi↔cellular switch, offline airplane-mode playback<br>6. Android TalkBack screen-reader audit & 2.0x system font scale check | **No** | **Mandatory** (`adb`, real Android device, audio listening, mobile/Wi-Fi toggle, TalkBack) |
