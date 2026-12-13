# Changelog

All notable changes to **Paws Music (Pawse)** are documented in this file.

This changelog follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) conventions and records only verified commits and published tags on `main`. Unreleased items in `[Unreleased]` are not yet published.

---

## [Unreleased]

- Pending Gate 2/3 Phase B physical playback & hardware soak validation (`PHB-01`–`PHB-11`), Wave 1/2B/3/4 hardware checks (`YTM-01`, `YTM-03`, `YTM-07`, `YTM-11`, `YTM-14`, `YTM-16`, `P1-1`–`P1-6`, `P1-8`, `P1-9`, `P2-1`, `P2-2`, `P2-4`–`P2-6`, `P2-13`, `PROD-11`, `PROD-12`), `PROD-07` dependency migrations, `PROD-08` refactoring, remaining Wave 2B DB/cache items (`P2-8`, `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4`), and maintainer-authorized `v1.8.6` production signing + Ed25519 `update/manifest.json` signing (Stop Condition B).

---

## [1.8.6+18] — 2026-12-13 *(Release Candidate Prepared; Gate 1 PASS; Tag/Release/OTA Signing Gated)*

**Base `main` Commit:** `e05af1a` (merging PRs #8–#12; `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) **PASS**, `401/401` Flutter tests, `67.78%` coverage) | **Target Version:** `1.8.6+18` (`pubspec.yaml`; `update/manifest.json` preserved at signed `v1.8.5+17` until maintainer `v1.8.6` tag/signing)

### Added
- **Governance, Coverage Enforcement & Audit Reports (PRs #2–#7, #10):**
  - Reconciled Stage 0 baseline and Workstream 1–6 reports (`docs/production-readiness/BASELINE_REPORT.md`, `WORKSTREAM_1_DOCUMENTATION_REPORT.md`, `WORKSTREAM_2_COVERAGE_REPORT.md`, `WAVE3_PHYSICAL_VALIDATION_PLAN.md`/`REPORT.md`, `PHASE_B_REVALIDATION_PLAN.md`/`REPORT.md`, `RELEASE_CANDIDATE_REPORT.md`, `APK_SIGNING_VERIFICATION.md`, `AAB_SIGNING_VERIFICATION.md`, `OTA_VALIDATION_REPORT.md`, `FINAL_PRODUCTION_READINESS_AUDIT.md`, `GATE1_FINAL_CLOSURE_REPORT.md`, `GATE1_RECOVERY_FINAL_REPORT.md`, and `docs/production-readiness/evidence/gate1/*.json`).
  - Enforced CI line coverage threshold (`>= 60.0%` raw `coverage/lcov.info` via `scripts/ci/check_coverage.py`, `8` Python `unittest` cases in `scripts/ci/test_check_coverage.py`, `if: ${{ !cancelled() }}` + `if-no-files-found: warn` in `.github/workflows/android-ci.yml`).
  - Published version-pinned `docs/production-readiness/PROD07_DEPENDENCY_MIGRATION_PLAN.md` (`sqlite3_flutter_libs: ^0.6.0+eol` empty-stub removal track & `on_audio_query_pluse: ^3.0.7` post-`REG-STG-02` retirement track) and documented `P2-8` deferral to `schemaVersion 3 -> 4` paired with `P2-14` (`PR #12`).
- **Regression Coverage (PRs #9, #11, #12):**
  - Added EN/VI permission-aware library UI widget tests (`test/screens_widget_test.dart`), `test/gate1_queue_cleanup_test.dart` (cold-launch v2 queue recovery, MediaSession sync, `wasPlaying` guard, and safe missing-file cleanup), and `test/phase_c_p2_debt_test.dart` (`P2-7`, `P2-9`, `P2-10`).

### Fixed & Hardened
- **Background Foreground Service & Wakelock Retention (PR #8 `46cf6a0`, CI `#48981181616`):**
  - Kept foreground service and wakelock alive across track transitions (validated on physical Active 3 under Screen OFF + battery unplugged + Deep Doze with `isForeground=true` and seamless auto-advance).
- **Gate 1 Permission UI, Queue Recovery & Safe Cleanup (PR #9 `233e601`, PR #11 `510dd61` incl. `d8967a6`):**
  - Added permission-aware non-destructive local files UI (`saved · access off` / `MediaStore access is off` + `Grant access and rescan` without exposing cached device rows when permission is revoked) and stabilized metadata/fade timing tests (`PROD-03`).
  - Fixed cold-launch compact v2 queue restoration (`G1-QUEUE`), scan-completion & permission-gated deleted-file cleanup protecting playlist/history metadata (`G1-CLEANUP`), `wasPlaying` persistence before `await _player.play()` with interrupt guards (eliminating unexpected cold-launch auto-play from `PAUSED`), and deferred `AndroidEqualizer` initialization until audio session readiness (eliminating the `2 s` startup `TimeoutException`).
- **Phase C P2 Debt Hardening (PR #12 `e05af1a`):**
  - `P2-7`: Enforced `1 <= version <= currentBackupVersion` in `BackupService.restoreFromJsonString`, sanitized restored `equalizer` JSON via `EqualizerState.fromJson()`, validated/clamped restored `SharedPreferences` settings, switched `.lrc` restores to atomic temp-file rename, and added `songMetadata` tag export/restore.
  - `P2-9`: Rewrote `AlbumRepository.searchAlbums` and `ArtistRepository.searchArtists` using SQLite `WHERE ... ESCAPE '\' GROUP BY ... ORDER BY LOWER(...) ASC LIMIT ?`.
  - `P2-10`: Bounded `HistoryRepository.getHistoryEntriesByPeriod` (`defaultHistoryPageLimit = 500`, `limit`/`offset`, SQL inner join) and pushed `getListeningInsights` daily buckets, peak hour, and distinct active days into SQLite `strftime` + `GROUP BY` aggregations.

### Gate 1 Physical Verification & Release Posture
- **Gate 1 — Internal Testing (`PASS`):** Verified on physical `vsmart Active 3` (`BAB00016546`, Android 10 / API 29: `G1-PERM` PASS, `G1-CLEANUP` 33/33 retention PASS, PR #8 Screen-OFF + Deep Doze auto-advance PASS) and physical `Pixel 6a` (`GR0812523261JE`, Android 17 / API 37 on `origin/main` `e05af1a`: Case A pre-stop `PAUSED` cold launch stayed `PAUSED(2)` across `T+2s..T+12s` and resumed cleanly; Case B pre-stop `PLAYING` cold launch auto-resumed cleanly; Case C cleanup PASS; `0` `AndroidEqualizer` timeouts/warnings and `0` `FATAL EXCEPTION`).
- **Gate 2 & Gate 3 (`FAIL / BLOCKED`):** Live YTM/Phase B hardware validation and maintainer `v1.8.6` release/OTA signing remain pending under Stop Conditions A & B.

---

## [1.8.5+17] — 2026-12-12

**Git Tag:** [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) (`2ff5999`, `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743)) | **Main HEAD & Signed Manifest:** `2333db5` (`paws-ota-2026-01`, `expiresAt: 2027-03-12T00:00:00Z`) | **CI:** `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (Wave 3), [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747) (Wave 4 — `372/372` Flutter, `6/6` Kotlin JUnit, `66.7%` coverage), [`#48950691715`](https://github.com/quocdv-cat/paws_music/actions/runs/48950691715), & [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`15138/22673 = 66.8%` CI coverage)

### Added
- **Governance Restoration (`55169f8`, PR #1):**
  - Restored `docs/audits/README.md`, `docs/audits/archive/README.md`, `docs/decisions/ADR-001-APPLICATION-IDENTITY.md`, `docs/IN_APP_UPDATE_GUIDE.md`, immutable Phase A/C/D/E snapshots, `PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`, reconciled `docs/audits/remediation/*` ledgers, `CHANGELOG.md`, and `CONTRIBUTING.md`.
- **Wave 3 (`e19298a` — YTM Session Lifecycle, Cache, Streaming & Offline Downloads):**
  - Dynamic `expire=`-clamped stream URL cache (LRU max 64) with proactive `sweepExpiredCaches()` purge (`YTM-09`, `YTM-17`).
  - `YouTubeCancelToken` rapid-skip HTTP abort & Opus-preferring (`1.25x`) format scoring (`YTM-10`).
  - Dynamic `X-Goog-AuthUser` header support, startup session revalidation, Settings cookie sign-in dialog, and `stopAndStripYouTubeTracksOnSignOut()` preserving local tracks in v2/v1 saved queues (`YTM-02`, `YTM-05`).
  - Per-`videoId` download coalescing, HTTP `206` `Range` resume, startup orphan `.part` sweeper, `fileSize + 50 MB` free-space pre-check + `2 GB` default offline quota, persistent local cover artwork under `<appDocs>/downloads/art/`, 5-client fallback, and `StreamQuality` honoring (`YTM-14`, `YTM-15`, `YTM-16`).
  - InnerTube `continuation` token pagination with loop guard, EN/VI localized badge filtering, `AppLogger.w` anomaly telemetry, WebView `allowFileAccess`/`allowContentAccess = false`, synchronous `SecureSessionStore.commit()`, and zero `.withOpacity(...)` usages (`YTM-03`, `YTM-06`, `YTM-18`, `PROD-15`).
  - `test/wave3_ytm_lifecycle_downloads_test.dart` (`Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) PASS).
- **Wave 4 (`eb5ac8b` — Accessibility, Hygiene, Native JUnit, CI & Strategy ADR):**
  - `docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md` (`PROD-07`).
  - Native JUnit suites `AudioEffectsManagerTest.kt` and `YouTubeLoginActivityHelperTest.kt` (`PROD-13`).
  - `test/wave4_accessibility_hygiene_test.dart` covering WCAG 2.1 AA token contrast, `2.0x` text scaling + `>= 48dp` targets + semantics, and a true 5,000-track file-backed SQLite benchmark (`PROD-06`, `PROD-11`, `P3-2` [C]).
- **Signed OTA Manifest Publication (`2333db5`):**
  - Published Ed25519-signed `update/manifest.json` for `v1.8.5+17` (`fileSize: 79281532`, `expiresAt: 2027-03-12T00:00:00Z`, verified by `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880)).

### Changed
- **Wave 4 (`eb5ac8b`):**
  - Raised `AppSemanticColors.light.textMuted` (`#606578`) and `AppTheme.textMutedDark` (`#A6CBD0DE`) to meet WCAG 2.1 AA (`>= 4.5:1`) contrast across Light, Dark, and OLED (`PROD-06`).
  - Upgraded floating pill nav bar height (`ConstrainedBox(minHeight: 64)`), `>= 48x48 dp` interactive hit targets, `11.5sp` nav labels, and TalkBack semantic labels in `app_router.dart` & `queue_screen.dart` (`PROD-11`).
  - Enabled `enableV2Signing = true` and `enableV3Signing = true` in `android/app/build.gradle.kts` (`P3-2` [A]).
  - Upgraded `.github/workflows/android-ci.yml` & `android-release.yml` to `actions/checkout@v7`, `actions/setup-java@v6`, `actions/upload-artifact@v7`, added CI `--coverage` + `lcov.info` upload, and normalized `SHA256SUMS.txt` output to clean asset basenames (`P3-1`, `P3-4`, `PROD-13`, `PROD-16`).

### Fixed & Removed
- **Wave 4 (`eb5ac8b`):**
  - Removed all 10 `deprecated_member_use` ignores and `search_screen.dart:1` `@protected` ignore (migrated `allowMultiple`, `SizeTransition.alignment`, `RadioGroup<T>`, and `SearchQueryNotifier.setQuery`/`clear`), deleted unused `lib/repositories/music_repository.dart` & `lib/widgets/placeholder_screen.dart`, and removed unused `cupertino_icons` (`PROD-09`).
  - Eliminated app-owned Kotlin compiler warnings across `MainActivity.kt`, `AudioEffectsManager.kt`, and `YouTubeLoginActivity.kt` (added API 33+ `OnBackInvokedCallback`) (`PROD-10`).

---

## [1.8.4+16] — 2026-12-12

**Git Tag:** [`v1.8.4`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.4) (`f30d94f`) | **Signed Manifest:** `6481e80` (`expiresAt: 2027-03-12T00:00:00Z`)  
**Scope:** Wave 0, Wave 1, Wave 2A, Wave 2B, and OTA Stage 2 (`5bb9917` through `20013a1`)

### Added
- **Wave 0 (`5bb9917`):**
  - R8 code shrinking and resource shrinking (`isMinifyEnabled = true`, `isShrinkResources = true`, `android/app/proguard-rules.pro`) with keep rules for Drift/SQLite JNI, `audio_service`, `just_audio`, and native MethodChannels.
  - `ADR-001-APPLICATION-IDENTITY.md` retaining `com.example.paws_music` for GitHub APK + Ed25519 OTA distribution.
  - `expiresAt` (`<= 90` days UTC) policy support in `UpdateManifest`, `Ed25519ManifestVerifier`, and `tool/sign_ota_manifest.dart`.
- **Wave 2A (`51e26f0`):**
  - `EqualizerState.computeAutoHeadroomDb()` (`[-12.0, 0.0]` dB attenuation) to prevent digital clipping when positive EQ bands and BassBoost stack.
  - Adjacent-track ReplayGain pre-fetching and synchronous cache application (`_applyCachedReplayGainSync`) on gapless track transitions.
  - `test/wave2a_audio_dsp_test.dart` covering crossfade races, gapless window sync, DSP headroom, smooth LoudnessEnhancer ramps, and format alignment.
- **Wave 2B (`4267baf`):**
  - Compact `v2` queue persistence (`{version: 2, songIds, inlineSongs}`) with `350ms` debounced writes and `queueSongHydrator` hydration in `lib/app.dart` (preserving v1 List backward compatibility).
  - SQL-backed `SongRepository` queries (`getSongsByIds` with 400-ID chunking, `searchSongsPage`, `getDownloadedSongs`, `getDownloadedSongCount`, `getLocalDeviceSongCount`, `getDownloadedSongIds`, `getSmartQueueCandidates`) and `invalidateLibrarySongLists(ref)`.
  - Native Android `extractAudioMetadata` (`MediaMetadataRetriever`), `readContentHeader` (`ContentResolver`), and `MediaArtworkHelper.extractContentArtwork` for Android 10+ `content://` tracks and `file_picker` imports.
  - `test/wave2b_library_db_test.dart`.
- **Documentation (`20013a1`):**
  - Updated `README.md` to reflect `v1.8.4+16` architecture, Drift v3 background isolate, and OTA Stage 2.

### Changed
- **Wave 1 (`4f49ba8`):**
  - Forwarded active `YouTubeAccountSession` auth headers (`Cookie`, `SAPISIDHASH`, `origin`) and `resolveLocale()` (`hl`/`gl`) into `YouTubeMusicService._resolveViaVisionOs` with 401/403 anonymous fallback.
  - Added fail-fast `YouTubeStreamException` `playabilityStatus` handling, HTTP `429`/`5xx` `Retry-After` exponential backoff, and `10s` per-client timeout on `youtube_explode_dart`.
  - Switched `YouTubeStreamProxy` to `sub.pause()` + `response.flush()` backpressure with bounded chunk retries (`maxChunkRetries = 2`) and cooldown-guarded `AudioPlayerService` recovery.
- **Wave 2A (`51e26f0`):**
  - Aligned `MusicLibraryService.supportedFormats` strictly with ExoPlayer-backed formats (`mp3`, `aac`, `m4a`, `ogg`, `opus`, `flac`, `wav`), removing unbacked `aiff` and `alac`.
  - Updated gapless `ConcatenatingAudioSource` window synchronization on queue/shuffle/reorder mutations and enabled `LoopMode.all` when the full queue fits inside the gapless window.
- **Wave 2B (`4267baf`):**
  - Switched `AppDatabase._openConnection()` from main-isolate `NativeDatabase` to `NativeDatabase.createInBackground(file)`.
  - Mapped MediaStore `albumId` to `content://media/external/audio/albumart/<albumId>` and added `android:requestLegacyExternalStorage="true"` plus read-probe `contentUri` fallback for Android 10 Scoped Storage.
- **OTA Stage 2 (`f30d94f`, `6481e80`):**
  - Enabled mandatory `requireExpiresAt: true` in `appUpdateServiceProvider` (`lib/providers/update_provider.dart`) and published signed `v1.8.4` manifest (`expiresAt: 2027-03-12T00:00:00Z`).

### Fixed
- **Wave 0 & Test Stabilization (`5bb9917`, `fd4c15c`):**
  - Eliminated Windows file-handle lock flake in `media_notification_handler_test.dart` (`ArtworkDiskCache.waitForPendingIo`), `p2_smart_stats_test.dart` debounce race, and `wave2a_audio_dsp_test.dart` `fadeOutAndPause` sampling race (`359/359` passing in `Android CI` [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431)).
- **Wave 2A (`51e26f0`):**
  - Guarded `ProcessingState.completed` during active crossfades (`_completeCrossfadeRampEarly()`) to prevent double-skipping.
  - Held `fadeInForTrackSwitch` until playback reaches `playing && ready`.
  - Added `_queueCallSeq` cancellation checks in `removeFromQueueAt(currentIdx)`.
  - Replaced `AndroidLoudnessEnhancer` binary `0.05` step cutoff with continuous envelope scaling across crossfade, sleep fade, and audio ducking.
- **Wave 2B (`4267baf`):**
  - Wrapped `PlaylistRepository.reorderPlaylistSong` in a database transaction normalizing contiguous `0..N-1` positions.

### Security
- **Wave 0 & Wave 1 (`5bb9917`, `4f49ba8`):**
  - Pinned production release certificate SHA-256 (`1d8fce67...2274`), enforced APK/AAB signer parity, added `android/key.properties` absence check, and enabled `environment: production-release` approval gate in `.github/workflows/android-release.yml`.
  - Enforced `YouTubeLoginActivity.clearWebViewArtifacts()` immediately after login extraction and on `onDestroy()`.
  - Added ephemeral 128-bit `?token=` authentication (`403` on mismatch) on `YouTubeStreamProxy` and expanded `CrashReporter.scrubSensitiveData` for secondary Google cookies and `X-Goog-*` headers.
  - Removed stale `1.8.2+14` fallback in `MethodChannelAndroidUpdateBridge` (`AppVersionUnavailableException`), gated `--dart-define` OTA keys behind `!_isReleaseMode`, persisted `maxSeenVersionCode`, and scoped `api.github.com` allowlist paths.

### Known Limitations (`v1.8.4+16`)
- Physical-device Phase B playback validation (`PHB-01`–`PHB-11`), live signed-in YTM Premium/handoff checks (`YTM-07`, `YTM-11`), debug `run-as` WebView cookie inspection (`YTM-01`), and interactive Android 10 MediaStore scan remain **`UNVERIFIED` / `FIXED_PENDING_TEST`** on `v1.8.4+16`.
- Wave 3 YouTube Music offline downloads, dynamic `expire=` cache TTL, `signOut()` queue teardown, and InnerTube continuation pagination (`YTM-02`–`03`, `05`–`06`, `09`–`10`, `14`–`18`) remain **`OPEN`** on committed `main`.
- Wave 4 accessibility contrast/target fixes (`PROD-06`, `PROD-11`), dependency/code/Kotlin hygiene (`PROD-07`–`PROD-10`, `PROD-15`, `PROD-16`), CI `lcov.info`/`integration_test` (`PROD-13`), and secondary Wave 2B DB/backup items (`P2-7`–`P2-15`, `P3-1`–`P3-4`) remain **`OPEN`**.
- Distributed exclusively via GitHub Releases (`com.example.paws_music`); ineligible for Google Play Store under [`ADR-001`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md).

---

## [1.8.3+15] — 2026-12-06

**Git Tag:** `v1.8.3` (`8b918a6`, manifest `69288e3`)

### Added
- Auto-fetched synced & karaoke lyrics via `LrcLibService` (`lrclib.net`) when local lyrics are absent.
- Rebuilt 4-field Credits tab (`Artist`, `Songwriter`, `Producer`, `Music Data Provider`) via `SongCreditsService`.

### Removed
- Removed Driving Mode.

### Security / Notes
- Baseline commit `69288e3` for the Phase A–E production audits (75 findings registered).

---

## [1.8.2+14] — 2026-12-06

**Git Tag:** `v1.8.2` (`f35dc89`, manifest `bb135c7`)

### Added
- Native Android MediaSession controls via `audio_service` (`PawsAudioHandler`).
- Ed25519 manifest signature verification (`Ed25519ManifestVerifier`, `OtaKeyRing`) and `tool/sign_ota_manifest.dart`.

### Security
- Fail-closed Gradle release signing configuration (refuses debug keystore fallback).

---

## [1.8.1+13] — 2026-12-05

**Git Commit:** `b046512`

### Added
- Smart Queue resolver, diagnostic logs UI, `AppLogger` migration, metadata editor enhancements, and `SongDetails` skeleton.

---

## [1.8.0+12] — 2026-12-05

**Git Tag:** `v1.8.0` (`278fdb0`)

### Added
- ReplayGain parser, end-of-track crossfade, smart playlist rules, listening insights & statistics, dynamic artwork palette cache, and player gestures.

---

## [1.7.0+11] — 2026-12-03

**Git Tag:** `v1.7.0` (`0856165`)

### Added
- Duplicate song merge sheet, SQL library pagination, storage permission CTA, backup v2 lyrics support, full local gapless window, dynamic N-band EQ, `CrashReporter`, bounded `ArtworkDiskCache`, `AudioEffectsManager` native DSP, Drift v3 CASCADE migration, and `SecureSessionStore`.

---

## [1.1.0] – [1.4.2] — 2026-12-01

**Git Tags:** `v1.1.0` (`f55da9b`), `v1.2.0` (`823e678`), `v1.3.0` (`8076fa9`), `v1.4.0` (`198ef5e`), `v1.4.1` (`9dbd28e`), `v1.4.2` (`53c24de`)

- Initial library playback, direct YouTube Music WebView login, `YouTubeBackend` & Liquid Glass UI overhaul, and early release builds.
