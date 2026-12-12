# Changelog

All notable changes to **Paws Music (Pawse)** are documented in this file.

This changelog follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) conventions and records only verified commits and published tags on `main`. Unreleased items in `[Unreleased]` are not yet published.

---

## [Unreleased]

### Added
- Restored the audit and remediation documentation governance system on branch `docs/restore-audit-remediation-system`:
  - `docs/audits/README.md`, `docs/audits/archive/README.md`, `docs/decisions/ADR-001-APPLICATION-IDENTITY.md`, and `docs/IN_APP_UPDATE_GUIDE.md`
  - Immutable historical audit reports (`PHASE_A`, `PHASE_C`, `PHASE_D`, `PHASE_E`) and formal hardware validation template (`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`) under `docs/audits/phase-reports/`
  - Reconciled governance ledgers under `docs/audits/remediation/` (`FINDINGS_REGISTER.md`, `MASTER_REMEDIATION_ROADMAP.md`, `REGRESSION_TEST_MATRIX.md`, `RELEASE_ACCEPTANCE_CHECKLIST.md`)
  - `CHANGELOG.md` and `CONTRIBUTING.md`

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
