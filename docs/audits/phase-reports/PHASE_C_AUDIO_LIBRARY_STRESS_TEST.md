# PHASE C – AUDIO & LIBRARY STRESS TEST AUDIT
## Project: Paws Music (`Pawse` / `com.example.paws_music`)

- **Audit Date:** 2026-12-06
- **Audited Codebase:** `quocdv-cat/paws_music` (`v1.8.3+15`, `main` HEAD `69288e3df2bf9120e24c92607bf46e37301e0404`)
- **Mode:** Audit-Only (zero source, database schema, test, or configuration modifications performed)
- **Verification Boundary:** Unit and widget suites run on Windows host against `JustAudioTestMock` and in-memory `Drift` (`NativeDatabase.memory()`). Real Android ExoPlayer decoding, gapless buffer handoff, and hardware DSP audio quality on physical devices are explicitly distinguished as **UNVERIFIED** where no hardware playback telemetry exists.

---

## Executive Summary

**Overall Verdict: CONDITIONAL PASS / HARDENING REQUIRED FOR LARGE LIBRARIES & EDGE RACES (`0 P0`, `9 P1`, `11 P2`, `4 P3`)**

The core architecture demonstrates strong engineering fundamentals: single-player `just_audio` ownership (`AudioPlayerService.instance`), clean singleton MediaSession synchronization (`PawsAudioHandler`), isolate-offloaded binary metadata/ReplayGain parsing (`ReplayGainParser`, `SongCreditsService`), SQLite WAL mode with `ON DELETE CASCADE` (`AppDatabase` v3), batched `upsertSongs` metadata preservation, 80% library-wipe protection in `removeMissingSongs`, bounded `ArtworkDiskCache` (100 MB LRU), and downsampled `ArtworkImage` (`cacheWidth`/`cacheHeight`).

However, deep code inspection and stress-test auditing uncovered **9 High (P1)** defects and scaling limits that materially affect correctness, audio quality, and responsiveness at **1,000–5,000+ tracks**:

1. **Sequential Crossfade / Completion Race (`P1-1`) & Stale Gapless Window (`P1-2`):** Paws Music uses **sequential single-player fade-out → source switch → fade-in** (NOT true overlapping dual-player crossfade). A missing `!_endOfTrackCrossfadeActive` guard in `playerStateStream` risks double-skipping if track completion races crossfade finish, and queue/shuffle mutations clear `_windowQueueIndices` without refreshing ExoPlayer's loaded `ConcatenatingAudioSource`.
2. **Unbacked Format Extension Claims (`P1-3`):** `ALAC` and `AIFF` are whitelisted in `MusicLibraryService.supportedFormats` purely by file extension without bundled FFmpeg decoders in `just_audio`/ExoPlayer.
3. **DSP Clipping & LoudnessEnhancer Step Jump (`P1-4`, `P1-5`):** Stacking up to `+10 dB` EQ + `BassBoost(1000)` + `+6 dB` `AndroidLoudnessEnhancer` lacks negative preamp/limiter compensation, and `_syncLoudnessEnhancer` ignores crossfade/sleep fade envelopes until snapping off at envelope `<= 0.05`.
4. **Pagination Bypass, Stale UI Cache & Queue JSON Bottleneck (`P1-6`, `P1-8`, `P1-9`):** Several screens still watch `librarySongsProvider` (`getAllSongs()`), `EditSongTagsDialog`/`SettingsScreen` forget to invalidate `paginatedLibrarySongsProvider`, and `_saveQueueState()` synchronously serializes the full `_queue` JSON into `SharedPreferences` on every track change (`O(N)` UI-thread work).
5. **Broken Single-Row Playlist Reorder (`P1-7`):** `PlaylistRepository.reorderPlaylistSong` updates only one row's `position` without shifting siblings, causing position collisions.

---

## 1. Audio Engine Audit

### 1.1 Architecture Inspected
- **Core Player & State:** `lib/core/services/audio/audio_player_service.dart` (`AudioPlayerService.instance`, `PlayerStateModel`, `AudioCrossfadeConfig`)
- **MediaSession Bridge:** `lib/core/services/audio/paws_audio_handler.dart` (`PawsMediaSessionService`, `PawsAudioHandler`)
- **Equalizer & DSP:** `lib/core/services/audio/equalizer_service.dart`, `lib/core/services/audio/native_audio_effects_service.dart`, `android/app/src/main/kotlin/com/example/paws_music/AudioEffectsManager.kt`
- **ReplayGain & Sleep Timer:** `lib/core/services/audio/replay_gain_parser.dart`, `lib/core/services/audio/sleep_timer_service.dart`
- **Playback Stats & Resume Tracker:** `lib/core/services/audio/playback_tracker.dart`, `lib/providers/library_provider.dart`
- **Wiring & Providers:** `lib/app.dart`, `lib/providers/player_provider.dart`, `lib/providers/advanced_features_provider.dart`

### 1.2 Sequential Fade-Out / Fade-In vs True Overlapping Crossfade
- **Implementation (`audio_player_service.dart:26-69, 2252-2486`):** Despite the internal doc comment `"True end-of-track crossfade (single-player architecture)"`, `AudioPlayerService` instantiates **one** `AudioPlayer` and performs **sequential volume attenuation**:
  1. When remaining time `<= effectiveFadeOutMs` (capped at `min(clampedFadeOut, 0.45 * duration)`), `_performEndOfTrackCrossfade` ramps `_crossfadeEnvelope` from current value to `0.0` via a cosine curve (`0.5 - 0.5 * cos(pi * t)`).
  2. It calls `await _loadIndex(nextIndex, skipFadeOut: true)` followed by `await play()`, stopping the outgoing track before loading the incoming track.
  3. It ramps `_crossfadeEnvelope` from `0.0` back up to `1.0`.
- **Verdict:** Two audio tracks **never** mix or overlap simultaneously. Audio goes silent briefly during source teardown/re-prepare + fade-in ramp.

### 1.3 Verified Controls & Engine Findings

1. **Queue Index Stability (`PASS` with `P1-2`, `P2-3` caveats):**
   - `addNext`, `addToQueue`, `removeFromQueueAt`, and `reorderQueue` (`audio_player_service.dart:964-980, 1478-1579`) accurately remap both `_shuffledIndices` and `currentIndex`.
   - **Defect (`P1-2`):** `toggleShuffle()` (`line 1424`), `addNext()` (`line 1480`), `removeFromQueueAt()` (`line 1506`), `reorderQueue()` (`line 1549`), and `applyAdvancedSettings(gaplessPlayback: false)` (`line 1185`) clear `_windowQueueIndices = const []` without updating the already-loaded `ConcatenatingAudioSource` inside ExoPlayer (`_activeWindowLength` remains `> 1`). On track completion or swipe inside ExoPlayer, ExoPlayer can momentarily start the stale next/previous source before `currentIndexStream` (`lines 629-633`) calls `next()`/`previous()` to recover.
   - **Defect (`P2-3`):** `removeFromQueueAt(index == currentIdx)` (`lines 1531-1538`) awaits `_loadIndex` + `play()` without incrementing/checking `_queueCallSeq`, risking a race if another queue mutation runs concurrently.

2. **Rapid Play / Pause / Next / Previous Concurrency (`PASS` with `P1-1`, `P2-1`):**
   - `_loadGeneration` (`_loadIndex`) and `_queueCallSeq` (`_playQueueInternal`, `playIndex`, `clearQueue`) cancel superseded async YouTube/source loads reliably. Rapid track switching logs harmless `"Loading interrupted"` on superseded calls without corrupting final `currentIndex`.
   - `_playRequestedWhileLoading` ensures a `play()` pressed mid-load executes once the active load completes (`lines 994-997, 2054-2066`), and `pause()` / `_pauseForInterruption()` clear it (`lines 851, 1029`).
   - **Defect (`P1-1` — Crossfade / Completion Double-Skip Race):** `playerStateStream` listener (`lines 550-554`) triggers `_handlePlaybackComplete()` whenever `ps.processingState == ProcessingState.completed && !_isUpdatingSource && !_isLoadingSource`. Because `_endOfTrackCrossfadeActive` is **not** checked, if a track finishes slightly early (e.g., VBR MP3 duration estimate overshoot or fast playback speed `3.0x`) while `_performEndOfTrackCrossfade` is awaiting its fade-out timer (`stepMs` up to 250 ms), `_handlePlaybackComplete()` invokes `next()` *first*, incrementing `_loadGeneration` and then clearing or colliding with the pending crossfade.
   - **Defect (`P2-1` — Premature Fade-In):** `_loadIndex` (`lines 2037-2039`) launches `unawaited(fadeInForTrackSwitch(generation: gen))` *before* `await _player.play()` is reached in `_playRequestedWhileLoading` (`line 2057`), `playIndex` (`line 988`), or `_performEndOfTrackCrossfade` (`line 2346`), causing part or all of `fadeInDuration` to elapse while paused or still buffering.

3. **Gapless Playback (`UNIT-CHECKED ONLY / P2-2`):**
   - `_setPlayerSourcesForWindow` (`lines 1718-1865`) builds a `ConcatenatingAudioSource` (`setAudioSources`) across contiguous local tracks when `_gaplessPlayback && !_crossfadeConfig.enabled`.
   - **Limitation (`P2-2`):** Window size is capped at `_maxGaplessWindowLength = 20` (`line 299`), forcing a full reload pause whenever crossing the window boundary (every ~10 tracks depending on cursor position). Additionally, `_resolveLoopMode(RepeatMode.all)` (`line 1454`) returns `LoopMode.off` when `_queue.length > 1`, so wrapping from last track to index 0 always hits `ProcessingState.completed` → full reload rather than gapless wrap.
   - **Hardware Status:** True sample-accurate gapless transition between ExoPlayer tracks is **UNVERIFIED** (no physical-device audio timing measurement performed).

4. **Playback Recovery & Subscription Lifecycle (`PASS`):**
   - `_handlePlaybackStreamError` (`lines 857-914`) catches stream errors for `ytm://` tracks, forces one fresh `resolveStream(..., forceRefresh: true)` guarded by `_lastStreamRecoveryGen != _loadGeneration`, seeks to previous position, and resumes playback **reusing the same `_player` and `_subscriptions`** — zero duplicate `AudioPlayer` instances or listeners.
   - `PawsMediaSessionService.init` (`paws_audio_handler.dart:35-58`) uses `_handler` + `_initFuture` single-flight locking, preventing duplicate `AudioService` / `MediaSessionCompat` instances.

5. **Audio Focus & Interruption Handling (`CODE-VERIFIED / HARDWARE UNVERIFIED`):**
   - `AudioSessionConfiguration.music()`, `becomingNoisyEventStream` (`pause()`), and `interruptionEventStream` (`duck` at `0.25`, transient `pause`/`resume`) are wired in `audio_player_service.dart:673-709, 812-855`.
   - **Gap:** Unit tests (`edge_cases_test.dart:269`) do not exercise `_handleAudioInterruption` directly; OEM Android audio focus transitions (phone calls, navigation voice, BT HFP/A2DP swap) are **UNVERIFIED** on device.

6. **MediaSession Synchronization (`PASS`):**
   - `PawsAudioHandler` (`paws_audio_handler.dart:151-483`) mirrors `stateStream` + `enableNotificationStream` with Binder throttling (`posDeltaMs < 1200 && bufferedDeltaMs < 2000 && elapsedMs < 5000`), bounded `maxQueueWindow = 50`, two-phase artwork publishing (sync cached art then async `NotificationArtworkResolver.resolve` with `_artworkRequestGen` stale guard), and bidirectional `MediaControl` / Bluetooth `click()` / `seek` / `skipToQueueItem` / `stop -> play` recovery.

7. **Long-Duration Resource Leaks (`CODE-VERIFIED / HARDWARE UNVERIFIED`):**
   - Bounded LRU caches observed across the engine: `_replayGainCache` (128), `_ytmLoudnessCache` (128), `_recentSmartQueueKeys` (200), `NotificationArtworkResolver._contentUriReadableCache` (256), `ArtworkDiskCache` (100 MB), `LyricsRepository._notFoundCache` (128), `SongCreditsService._cache` (128).
   - **Minor Risk (`P2-12` / Sleep Timer):** `SleepTimerService` (`sleep_timer_service.dart:10`) is an app-lifetime singleton; `dispose()` is never wired on app shutdown (benign while alive, minor hygiene in tests). Additionally, `AudioPlayerService._syncLoudnessEnhancer` & `positionStream` keep timers cancelled cleanly in `dispose()`, though long multi-hour playback soak tests on real Android hardware have **not** been executed (**UNVERIFIED**).

---

## 2. Supported Format Matrix

Audited from `MusicLibraryService.supportedFormats` (`music_library_service.dart:33-43`), `MainActivity.scanDeviceAudio` (`MainActivity.kt:370-474`), `SongCreditsService` (`song_credits_service.dart:583-1175`), `ReplayGainParser` (`replay_gain_parser.dart:213-784`), and `just_audio` (`0.10.6`, Android Media3/ExoPlayer default extractors without bundled FFmpeg extension).

| Format | Scan Allowlist (`supportedFormats`) | Local Scan Metadata (`MediaStore` / FilePicker) | Song Credits Tags (`SongCreditsService`) | ReplayGain Tags (`ReplayGainParser`) | Embedded Artwork Extraction (Local Scan) | Duration / Seek / Gapless Support | Verification Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **MP3** | `.mp3` (`audio/mpeg`) | `MediaStore` provides title/artist/album/duration/year/track; FilePicker leaves tags default + `duration: 0` | ID3v2.2/2.3/2.4 (`TPE1`, `TCOM`, `TEXT`, `TIPL`, `TMCL`) in isolate | ID3v2 `TXXX` / `TXX` (`REPLAYGAIN_*`, `R128_*`) | **None** (`artworkPath: null`; `albumId` unused) | ExoPlayer `Mp3Extractor` (CBR/Xing/VBRI); VBR seek/duration varies if headerless | Unit-tested tags & ReplayGain; basic playback on Pixel 6a (`prod. GAZ`); gapless/seek **UNVERIFIED** |
| **M4A / AAC-LC** | `.m4a`, `.aac` (`audio/mp4`, `audio/aac`) | `MediaStore` or defaults (FilePicker `duration: 0`) | MP4 `moov/udta/meta/ilst` (`©ART`, `©wrt`, `----` composer/producer) | MP4 `----` freeform (`REPLAYGAIN_*` for M4A); **raw `.aac` ADTS unsupported** | **None** (`artworkPath: null`) | ExoPlayer `Mp4Extractor` (`.m4a`) / `AdtsExtractor` (`.aac`; raw ADTS may lack accurate seek table) | Unit-tested `.m4a` ReplayGain/credits; **UNVERIFIED** on device |
| **OGG / Vorbis** | `.ogg` (`audio/ogg`) | `MediaStore` or defaults | `0x03vorbis` comment packet in isolate | `0x03vorbis` `REPLAYGAIN_*` | **None** (`artworkPath: null`) | ExoPlayer `OggExtractor` | Unit-tested Vorbis comment ReplayGain; **UNVERIFIED** on device |
| **Opus** | `.opus` (`audio/opus`) | `MediaStore` or defaults (`mimeType` mapped) | `OpusTags` comment packet in isolate | `OpusTags` (`REPLAYGAIN_*` & Q7.8 `R128_*` `-23 LUFS -> -18 LUFS` `+5 dB` shift) | **None** (`artworkPath: null`) | ExoPlayer `OggExtractor` / Matroska | Unit-tested `OpusTags` ReplayGain; **UNVERIFIED** on device |
| **FLAC** | `.flac` (`audio/flac`) | `MediaStore` or defaults | `VORBIS_COMMENT` block (`type == 4`) | `VORBIS_COMMENT` (`REPLAYGAIN_*`) | **None** (`artworkPath: null`) | ExoPlayer `FlacExtractor` | Unit-tested FLAC ReplayGain & credits; **UNVERIFIED** on device |
| **WAV** | `.wav` (`audio/wav`) | `MediaStore` or defaults | **None** (`RIFF INFO`/`ID3` chunk in WAV skipped) | **None** (returns `empty`) | **None** | ExoPlayer `WavExtractor` | Extension check only; **UNVERIFIED** on device |
| **ALAC** | `.alac` / `.m4a` | Extension mapped (`mimeType` checks `alac`) | Only if inside MP4 `ftyp` container | Only if MP4 `ftyp` + `ilst` | **None** | **CRITICAL CAVEAT (`P1-3`):** Vanilla ExoPlayer without FFmpeg/Media3 extension **does not include an ALAC software decoder** on most Android devices | Extension allowlist only — **HIGH FAILURE RISK / UNVERIFIED** |
| **AIFF** | `.aiff` | Extension only (FilePicker/data path) | **None** | **None** (returns `empty`) | **None** | **CRITICAL CAVEAT (`P1-3`):** Android `MediaExtractor`/ExoPlayer **lacks native AIFF extractor** in standard `just_audio` | Extension allowlist only — **HIGH FAILURE RISK / UNVERIFIED** |
| **YouTube Music (`ytm://`)** | Stream resolved (`WEBM`/`M4A`) | InnerTube JSON + `YouTubeBackend` (`format`/`bitrate` updated on load) | Description block + MusicBrainz (1 req/s + retry) | `audioConfig.loudnessDb` relative to `-14 LUFS` | Remote HTTPS thumbnail + `ArtworkDiskCache` | Local `YouTubeStreamProxy` (`127.0.0.1`) with bounded range requests & recovery | Playback + auto-lyrics + Credits verified on Pixel 6a (`v1.8.3`); proxy seek/long soak **UNVERIFIED** |

### Key Format Gaps
- **`P1-3` (Unbacked Format Extensions):** `MusicLibraryService.supportedFormats` (`music_library_service.dart:33-43`) advertises `aiff` and `alac` in UI error messages and FilePicker filters, even though `just_audio` (`0.10.6`) relies on platform ExoPlayer extractors/codecs without a software FFmpeg extension.
- **`P2-4` (Zero-Metadata `importSelectedFiles`):** `importSelectedFiles()` (`lines 331-396`) never extracts duration, title, artist, album, or artwork (unlike `scanDevice()` which uses MediaStore). Manually imported local files show `duration: 0` (disabling progress scrubber proportions and proactive Smart Queue/crossfade math until ExoPlayer prepares the track).
- **`P2-5` (`content://` URIs Bypass Local ReplayGain & Tag Parsing):** `ReplayGainParser.parseFile` (`replay_gain_parser.dart:217`) and `SongCreditsService._parseLocalAudioFileRaw` (`song_credits_service.dart:595`) immediately return empty for `content://` URIs fallback paths on scoped-storage Android setups.
- **No Local Embedded Cover Art Extraction (`P2-13`):** Neither `MainActivity.scanDeviceAudio` (which even selects `MediaStore.Audio.Media.ALBUM_ID` at line 395 & emits `"albumId"` at line 461!) nor `MusicLibraryService` constructs `content://media/external/audio/albumart/<albumId>` or extracts ID3 `APIC`/FLAC `PICTURE`, leaving all scanned local tracks with `artworkPath: null`.

---

## 3. DSP and Audio Quality Findings

Inspected `equalizer_service.dart`, `audio_player_service.dart` (`lines 439-459, 648-660, 1085-1173, 2106-2225, 2367-2587`), `replay_gain_parser.dart`, `advanced_features_provider.dart`, and `AudioEffectsManager.kt`.

1. **Equalizer Configuration & Dynamic Band Scaling (`PASS`):**
   - `EqualizerState` defines 9 presets (`Normal`, `Flat`, `Classical`, `Dance`, `Hip-Hop`, `Jazz`, `Pop`, `Rock`, `Vocal`; max preset boost `+5.0 dB` at 910 Hz / 230 Hz / 14 kHz) across default 5 bands (`60 Hz`–`14 kHz`), clamped to `[-10.0, +10.0] dB` in UI (`[-24.0, +24.0] dB` on deserialization).
   - When `androidAudioSessionIdStream` emits an active session ID, `_probeEqualizerDeviceParams` reads actual `minDecibels`, `maxDecibels`, and `centerFrequencies`, and `EqualizerNotifier` resizes via piecewise-linear interpolation (`interpolatePresetBands`).
   - `AudioEffectsManager.kt` releases previous `BassBoost`, `Virtualizer`, and `PresetReverb` handles before re-attaching a new `audioSessionId` (catching `Throwable` safely if a device lacks hardware effects).

2. **Risk of Digital Clipping — No Preamp or Limiter Compensation (`P1-4`):**
   - There is **no** preamp attenuation slider and no automatic negative preamp matching peak EQ boost.
   - Worse, when ReplayGain boosts a track (`dbToLinearMultiplier`, up to `+6.0 dB`), `peak` prevents clipping **only** if a peak tag exists (`maxNoClip = 1.0 / peak`). YouTube `loudnessDb` has **no** peak tag (`loudnessDb = -6.0` applies full `+6.0 dB` boost via `AndroidLoudnessEnhancer`).
   - Combined with `+10.0 dB` EQ bands + `BassBoost` strength `1000` (`AudioEffectsManager.kt:127`) + `PresetReverb`, peak sample headroom easily exceeds `0 dBFS`, causing digital clipping unless the Android OEM hardware HAL engages an internal limiter.

3. **Audible Volume Step Jump from `AndroidLoudnessEnhancer` During Fades (`P1-5`):**
   - `_syncLoudnessEnhancer()` (`audio_player_service.dart:2134-2154`) calculates:
     - `rawCombined = _baseVolume * _currentReplayGainMultiplier` (ignoring `_crossfadeEnvelope` and `_sleepFadeEnvelope`)
     - `shouldBoost = mode != ReplayGainMode.off && !_isDucking && _crossfadeEnvelope > 0.05 && _sleepFadeEnvelope > 0.05 && rawCombined > 1.005`
   - **Impact:** On any track receiving positive ReplayGain boost (e.g. `+5 dB` via `AndroidLoudnessEnhancer`), while `_player.setVolume(...)` smoothly fades down from `1.0` toward `0.05` during crossfade or sleep timer fade-out, `AndroidLoudnessEnhancer` stays locked at `+5 dB` and then **snaps abruptly to `0 dB` at `envelope == 0.05`** (and snaps back ON instantaneously at `envelope > 0.05` on fade-in), producing an audible step discontinuity.

4. **Delayed ReplayGain Update Across Gapless Transitions (`P2-6`):**
   - In `currentIndexStream` listener (`audio_player_service.dart:621`), when ExoPlayer advances gaplessly to the next track inside a `ConcatenatingAudioSource`, `_resolveAndApplyReplayGainForSong(nextSong, songId: nextSong.id)` runs `unawaited` **after** audio frames of the new track have already begun playing with the *previous* track's linear multiplier and `AndroidLoudnessEnhancer` target gain.

5. **Non-Overlapping Fade Envelope Timing Granularity (`PASS` / Minor Limitation):**
   - `_runCrossfadeEnvelopeRamp` uses a `Timer.periodic` cosine curve (`clamp(1, 30)` steps, `clamp(1, 250) ms` per step). For a `6s` fade-out (`18` steps clamped from `seconds * 3`), step interval is ~`333 ms` clamped to `250 ms` (`18 * 250 = 4.5s` actual duration when user sets `12s` = `6s` out + `6s` in, slightly shorter than configured!). Wait: verified math from `audio_player_service.dart:67, 2396`:
     - `12s` config sets `fadeOutDuration = 6000 ms`, `steps = 24`, `stepMs = (6000 / 24).round() = 250 ms`, actual duration `= 24 * 250 = 6000 ms` (exact). At `8s` config: `fadeOut = 4000 ms`, `steps = 24`, `stepMs = 167 ms` (smooth). `Timer.periodic` still pauses/jitters if UI isolate stalls.

6. **Hardware DSP Quality Verification Status:**
   - **UNVERIFIED** on physical devices (`Equalizer`, `BassBoost`, `Virtualizer`, `PresetReverb`, `AndroidLoudnessEnhancer` acoustic output and absence of clicks/distortion on track change cannot be verified via `JustAudioTestMock`).

---

## 4. Music Library and Database Integrity

Inspected `app_database.dart`, `song_repository.dart`, `playlist_repository.dart`, `album_repository.dart`, `artist_repository.dart`, `favorites_repository.dart`, `history_repository.dart`, `search_repository.dart`, `music_library_service.dart`, `backup_service.dart`, `artwork_disk_cache.dart`, `library_provider.dart`, `music_library_provider.dart`, and `artwork_image.dart`.

### 4.1 Schema, Migrations & Relational Integrity (`PASS` with minor note)
- **`AppDatabase` (`schemaVersion = 3`):**
  - `beforeOpen` sets `PRAGMA foreign_keys = ON;`, `PRAGMA busy_timeout = 5000;`, `PRAGMA journal_mode = WAL;`, `PRAGMA synchronous = NORMAL;`.
  - Tables: `music_songs`, `playlists`, `playlist_entries` (composite PK `(playlist_id, song_id)`, `ON DELETE CASCADE`), `recently_played_history` (`ON DELETE CASCADE`), `playback_positions` (`ON DELETE CASCADE`), plus 12 B-tree indexes.
  - v2→v3 migration (`_migrateToV3WithCascadeForeignKeys`, `app_database.dart:140-215`) purges orphaned foreign-key rows first, then rebuilds `playlist_entries`, `recently_played_history`, and `playback_positions` with `ON DELETE CASCADE`, verified in `comprehensive_audit_test.dart:1833-1915`.
  - **Minor Note:** `_migrateToV3WithCascadeForeignKeys` issues `PRAGMA foreign_keys = OFF` inside `onUpgrade`, which runs inside a SQLite transaction (SQLite silently treats `PRAGMA foreign_keys` changes inside a transaction as a no-op). Because orphaned rows are deleted **before** `DROP`/`ALTER TABLE` rebuilds and old v1/v2 tables lacked FKs, migration succeeds, but relying on transactional `PRAGMA foreign_keys = OFF` is fragile for future migrations (`P2-14`).

### 4.2 Rescan, Metadata Preservation & Duplicate Handling
- **Rescan Non-Duplication & Tag Preservation (`PASS` for `upsertSongs`):**
  - `_songIdFromPath` generates deterministic 64-bit FNV-1a IDs (`song_<16 hex>`), preventing duplicate rows on rescan.
  - `SongRepository.upsertSongs` (`song_repository.dart:149-247`) deduplicates incoming batches, queries existing rows in 400-ID chunks inside `database.transaction(...)`, preserves `dateAdded`, `lastPlayed`, `playCount`, `isFavorite`, non-empty `artworkPath`, non-zero `year`/`trackNumber`/`discNumber`, and non-default user-edited `title`/`artist`/`album`/`albumArtist`/`genre` (`_pickTag`).
- **Provider Cache Desynchronization (`P1-6`):**
  - While `LibraryScreen` watches `paginatedLibrarySongsProvider` in its Songs tab (`library_screen.dart:1114`), `EditSongTagsDialog` (`edit_song_tags_dialog.dart:208`), `SettingsScreen` (`settings_screen.dart:1328, 1431, 1481`), `SongDetailsScreen` (`song_details_screen.dart:226, 274`), and `PlaylistDetailScreen` (`playlist_detail_screen.dart:397`) invalidate only `librarySongsProvider` and **omit `ref.invalidate(paginatedLibrarySongsProvider)`**. Edits or deletions leave the paginated Songs list stale until manual refresh.
- **Unprotected Concurrent Scan (`P2-15`):**
  - `MusicLibraryService.scanDevice()` has no re-entrancy / in-flight lock or cancellation token; rapid double-taps run overlapping MediaStore scans + concurrent `upsertSongs` transactions.
- **Missing File Pruning (`PASS`):**
  - `removeMissingSongs` (`song_repository.dart:392-453`) verifies storage/audio permission, skips `ytm://`/`content://`/`http(s)://`, stats local files off the UI thread (`Isolate.run`), guards against mass wipe (`missing > 80%` when `localEntries > 5` requires `force: true`), deletes in 400-ID chunks transactionally (cascading playlists/history/positions via FK), and cleans `.lrc` files best-effort.
- **Duplicate Detection & Transactional Merge (`PASS`):**
  - `findDuplicateGroups` + `deduplicateSongs` (`lines 527-762`) identifies exact normalized paths, `content://` vs filesystem path pairs, and metadata fingerprints (`title + artist + duration ~/ 2000`), prioritizing local > `content://` > playCount > favorite, merging `playCount` sum, `isFavorite` OR, `lastPlayed`, `dateAdded`, `artworkPath`, playlist entries (collision-safe), history, and latest playback positions inside one transaction.

### 4.3 Playlists & Broken Reordering (`P1-7`)
- `addSongToPlaylist`, `deletePlaylist`, and `getPlaylistWithSongs` (chunked at 400 IDs) are sound.
- **Confirmed Bug (`P1-7`):** `PlaylistRepository.reorderPlaylistSong(playlistId, songId, newPosition)` (`playlist_repository.dart:116-126`) executes a single-row `UPDATE playlist_entries SET position = newPosition WHERE playlist_id = ? AND song_id = ?`. Because other entries keep their existing `position` values, reordering creates duplicate `position` integers across multiple tracks, breaking deterministic ordering.

### 4.4 Backup & Restore Integrity (`PASS` transactional DB / `P2-7` gaps)
- **What Works:** `BackupService.restoreFromJsonString` (`backup_service.dart:289-543`) rejects non-object JSON, runs all SQLite writes (favorites, `songStats` merge using `max(playCount)` & OR `isFavorite`, playlists + collision-safe `nextPos`, `playbackPositions`, deduplicated history timestamps) inside `_database.transaction(...)`, enforces `100 KB` and `500` entry caps on restored `.lrc` files keyed only to existing `music_songs.id`s (eliminating path traversal), and cleanly ignores malformed sub-items.
- **Confirmed Gaps (`P2-7`):**
  1. **No `version` check:** `{}` or an incompatible future `{"version": 999}` silently returns `BackupRestoreResult(0, 0, 0)` instead of validating backup schema version / format.
  2. **Non-atomic post-DB phase:** `SharedPreferences` (`equalizer`, `settings`) and `.lrc` disk writes happen **outside** the transaction; errors or partial failure leave DB restored while settings/lyrics fail (or vice versa).
  3. **Unvalidated EQ JSON write:** `data['equalizer']` is written verbatim into `SharedPreferences` (`line 483`) without passing through `EqualizerState.fromJson` normalization/bounds checks first.
  4. **User-edited song tags not included:** Custom edits to `title`, `artist`, `album`, `genre`, `year`, and `artworkPath` (from `EditSongTagsDialog`) are not exported in `buildBackupPayload()` (backups only match by `filePath` and restore stats/playlists/positions/history/settings/lyrics).

---

## 5. Stress Test Results & Test Suite Evaluation

### 5.1 Actual Test Runs Executed (Host: Windows 11, Flutter Test Environment)
1. **Targeted Audio, Library, Caching & Performance Suites (executed during Phase C audit):**
   - Command: `flutter test --no-pub -j 2 test/performance_test.dart test/p1_audio_eq_test.dart test/p1_library_backup_test.dart test/p2_audio_smart_test.dart test/p1_crash_cache_test.dart test/audit_regression_test.dart test/media_notification_handler_test.dart test/edge_cases_test.dart`
   - Result: **PASS** — **`+87` test cases passed in `33s`**, `0` failures, `0` skipped.
2. **Full Repository Automated Suite (verified in current workspace `v1.8.3+15` prior to commit `8b918a6`):**
   - Command: `flutter test --no-pub -j 2`
   - Result: **PASS** — **`+325` test cases passed in `01:10`**, `0` failures.

### 5.2 Audit of Existing Stress Assertions (Important Reality Check)
- **Misleading test scale (`edge_cases_test.dart:160`):** Test `"10,000 songs: batch insertion, fast retrieval and index stability"` actually inserts only **1,000** synthetic tracks (`List.generate(1000, ...)`), not 10,000, uses `NativeDatabase.memory()`, and never tests `findDuplicateGroups`, `paginatedLibrarySongsProvider`, `_saveQueueState` with 1,000+ songs, or large playlist load times.
- **`performance_test.dart:73`:** Tests `upsertSongs` with only **100** songs.
- **Mocked audio engine:** All `AudioPlayerService` tests use `JustAudioTestMock`, which stubs `AudioPlayer` platform channels; real decoding, native `AudioTrack` buffers, gapless transitions, hardware EQ/BassBoost/Virtualizer/LoudnessEnhancer, and real audio focus callbacks are **untested by automated suites**.
- **Superficial interruption test (`edge_cases_test.dart:269`):** `"Audio interruptions / Headphone disconnect: pause triggers safely"` only invokes `playerService.pause()` directly and never injects an `AudioInterruptionEvent` or `becomingNoisy` signal.

---

## 6. Performance Bottlenecks & Reproducible Benchmark Procedures

### 6.1 Identified Bottlenecks (1,000–5,000+ Tracks)

| ID | Component & Location | Asymptotic / I/O Cost | Impact at 5,000 Tracks |
| :--- | :--- | :--- | :--- |
| **P1-8** | `AudioPlayerService._saveQueueState` (`audio_player_service.dart:2712-2732`) | `O(N)` `toJson()` + `jsonEncode()` on **UI isolate** → `SharedPreferences` XML write on every `_loadIndex`, `addToQueue`, `addNext`, `removeFromQueueAt`, `reorderQueue`, `_fetchAndAppendSmartQueue` | Encoding 5,000 `Song` objects produces ~`1.5–2.5 MB` JSON strings repeatedly during skip/queue edits, causing UI jank and bloated `FlutterSharedPreferences.xml` startup parses. |
| **P1-9** | Unpaginated `librarySongsProvider` / `getAllSongs()` (`library_screen.dart:398, 1375`; `add_song_to_playlist_sheet.dart:32`; `playlist_detail_screen.dart:439`; `app.dart:138`) | Loads **all N rows** from SQLite into Dart `List<Song>` & widget state instead of using SQL `LIMIT`/`OFFSET` (`paginatedLibrarySongsProvider` uses `pageSize = 200`) | Opening `LibraryScreen` Artists/Albums/Genres tabs, `AddSongToPlaylistSheet`, `PlaylistDetailScreen` song picker, or Smart Queue offline fallback loads 5,000 `Song` objects into RAM; `LibraryScreen` even invalidates both providers simultaneously. |
| **P2-8** | `TRIM(col)` predicates in SQLite `WHERE` (`song_repository.dart:270-316`, `album_repository.dart:135-138`, `artist_repository.dart:123-126`) | Forces **full table scan** even though `idx_songs_artist`, `idx_songs_album`, `idx_songs_genre` exist | `getSongsByArtist`, `getSongsByAlbum`, `getSongsByGenre`, `getMostPlayedSongsByArtist` scan all rows linearly. |
| **P2-9** | Leading-wildcard `LIKE '%q%'` & unbounded search fetch (`song_repository.dart:318-335`, `album_repository.dart:106-130`, `artist_repository.dart:97-118`) | `searchAlbums` and `searchArtists` load *all* matching `MusicSong` rows (no SQL `GROUP BY` + `LIMIT`), group in Dart, then `.take(limit)` | Searching a common character (`"a"`) pulls up to 5,000 `MusicSong` rows into Dart RAM just to return 20 artists/albums. |
| **P2-10** | Unbounded `recently_played_history` reads (`history_repository.dart:146-187, 244-286`) | `getHistoryEntriesByPeriod(allTime)` and `getListeningInsights()` load entire unbounded `recently_played_history` table (`backup` caps at 500, DB table has no pruning) | Long-term heavy listeners accumulate tens of thousands of rows decoded into Dart objects on every Statistics/History open. |
| **P2-11** | `ArtworkDiskCache._evictIfNeeded` (`artwork_disk_cache.dart:194-237`) | Calls `cacheDir.list()` + `entity.stat()` on **every** `.img` file after *every* network artwork save (`_getOrFetchInternal:141`) | Under large YTM browse/artwork cache (~1,000+ `.img` files near 100 MB), each new image triggers 1,000+ asynchronous filesystem `stat()` calls. |
| **P3-1** | `BackupService.buildBackupPayload` (`backup_service.dart:198-214`) | Loops sequentially over all `N` songs executing `await lrcFile.exists()` + `length()` on main isolate | 5,000 sequential async filesystem stats delay backup export start. |
| **PASS** | `ArtworkImage` UI decoding (`lib/widgets/artwork_image.dart:133-198`) | Uses `cacheWidth`/`cacheHeight` clamped `[64, 1024]`, singleflight `ArtworkDiskCache` | Prevents full-res multi-megabyte bitmap decode OOMs in scrolling lists. |

### 6.2 Reproducible Benchmark Procedures

Since a 5,000-track hardware soak was not executed in this audit, use these reproducible protocols:

1. **Host SQLite + Queue Serialization Benchmark (5,000 tracks):**
   - Seed a file-backed temporary `AppDatabase` (not `:memory:`) with 5,000 `Song` rows spanning 500 albums, 250 artists, 20 genres, 10,000 history rows, and 2 playlists of 1,000 tracks each.
   - Measure wall time (`Stopwatch`) and RSS (`ProcessInfo.currentRss`) for:
     - `upsertSongs(5000)` first scan vs second rescan (preserve path + playCount).
     - `getSongsPage(limit: 200, offset: 0)` vs `getAllSongs()` vs `albumRepo.getAlbums()` vs `artistRepo.searchArtists('a')`.
     - `songRepo.findDuplicateGroups()` and `backupService.buildBackupPayload()`.
     - `jsonEncode(songs.map((s) => s.toJson()).toList())` representing `_saveQueueState` cost on 5,000 tracks.
2. **Physical Android Device Stress & Soak Protocol (Pixel 6a / low-RAM target):**
   - Push 1,500–5,000 mixed audio files (`mp3`, `m4a`, `flac`, `ogg`, `opus`, `wav`, plus intentionally corrupt 0-byte & truncated MP3s) to `/sdcard/Music/PawsStress/`.
   - Trigger `Scan Device`; monitor `adb logcat` + `adb shell dumpsys meminfo com.example.paws_music` before, during, and after scan + rapid scrolling (`adb shell dumpsys gfxinfo com.example.paws_music framestats`).
   - Run 60-minute continuous audio playback (`Repeat All` across mixed formats + EQ + ReplayGain Track mode + crossfade enabled, then disabled for Gapless check), capturing `dumpsys meminfo` every 10 minutes to detect native `AudioTrack` / ExoPlayer / bitmap leaks and inspecting transitions aurally / via Android audio loopback for clicks or loudness jumps.

---

## 7. Missing Test Coverage

| Stress Scenario | Current Coverage | Specific Gap |
| :--- | :--- | :--- |
| **1,000–5,000+ local tracks** | `edge_cases_test.dart:160` tests 1,000 in-memory rows (`getAllSongs` + `getSongsByArtist` only) | No 5,000-track file-backed SQLite benchmark; no test for 5,000-song `setQueue` / `_saveQueueState` SharedPreferences size/jank or `findDuplicateGroups` / `searchArtists('a')`. |
| **Large playlists & reordering** | `unit_test.dart` tests small create/add/delete; no `reorderPlaylistSong` stress test | `PlaylistRepository.reorderPlaylistSong` collision bug (`P1-7`) has zero unit tests; no 1,000-song playlist load/play test. |
| **Rapid queue changes** | `p2_audio_smart_test.dart` tests concurrent Smart Queue fetch; `unit_test.dart` tests basic add/remove | No test mutating queue/shuffle mid-gapless window (`P1-2`) or concurrent `removeFromQueueAt(currentIdx)` + `playIndex` (`P2-3`). |
| **Repeated track switching & crossfade** | `p2_audio_smart_test.dart` tests single end-of-track crossfade trigger | No race test for `ProcessingState.completed` firing during active crossfade (`P1-1`), premature fade-in (`P2-1`), or 50+ rapid consecutive switches. |
| **Long-duration playback** | None | Zero multi-hour soak tests for `AudioPlayerService`, `YouTubeStreamProxy`, `PlaybackTracker`, or native `AudioEffectsManager`. |
| **Missing or corrupted audio files** | Nonexistent path test (`edge_cases_test.dart:182`) & 80% guard in `removeMissingSongs` | No test with truncated/corrupt binary headers in `ReplayGainParser.parseFile`, zero-byte files in `scanDevice()`, or ExoPlayer failure on `ALAC`/`AIFF`. |
| **Interrupted / concurrent scans** | Single mocked happy-path scan tests | No test for concurrent `scanDevice()` calls, mid-scan storage unmount, or `file_picker` import metadata persistence. |
| **Database migration from older versions** | `comprehensive_audit_test.dart:1833` tests synthetic v2→v3 | No v1→v3 migration test, no populated 5,000-row migration benchmark, no malformed/corrupt SQLite recovery test. |
| **Backup restore partial/invalid data** | `p1_library_backup_test.dart` tests v2 happy path & `.lrc` caps | No test for empty `{}`, future `version: 99`, oversized JSON (>10 MB), malformed `equalizer` band array clamp, or partial rollback behavior. |
| **Artwork cache pressure** | `p1_crash_cache_test.dart` tests 1 LRU eviction (`maxBytes` small synthetic) | No stress test with 500–2,000 cached `.img` files measuring `ArtworkDiskCache._evictIfNeeded` I/O latency or concurrent `ArtworkImage` scrolling. |

---

## 8. P0 / P1 / P2 / P3 Risk Classification

| Severity | Count | Findings |
| :--- | :---: | :--- |
| **P0 (Critical)** | **0** | None identified (fail-safe cascade/transactions, empty-queue guards, and 80%-wipe guard prevent catastrophic data loss). |
| **P1 (High)** | **9** | **P1-1** Crossfade completion double-skip race (`audio_player_service.dart:550-554`)<br>**P1-2** Stale ExoPlayer gapless window after queue/shuffle edits (`1424, 1480, 1506, 1549`)<br>**P1-3** `ALAC`/`AIFF` in `supportedFormats` without decoders (`music_library_service.dart:41-42`)<br>**P1-4** Digital clipping risk: no EQ preamp / limiter (`equalizer_service.dart`, `audio_player_service.dart:2134`)<br>**P1-5** `AndroidLoudnessEnhancer` step volume jump during fades (`2134-2154`)<br>**P1-6** `paginatedLibrarySongsProvider` stale after tag/delete/scan invalidations (`edit_song_tags_dialog.dart:208`, etc.)<br>**P1-7** `reorderPlaylistSong` single-row update causes position collisions (`playlist_repository.dart:116-126`)<br>**P1-8** `_saveQueueState` synchronous `O(N)` full-queue JSON to `SharedPreferences` (`audio_player_service.dart:2712-2732`)<br>**P1-9** Screens bypassing pagination via `librarySongsProvider` / `getAllSongs()` (`library_screen.dart:398,1375`, `add_song_to_playlist_sheet.dart:32`, `app.dart:138`) |
| **P2 (Medium)** | **11** | **P2-1** Premature `fadeInForTrackSwitch` before `play()`<br>**P2-2** Gapless 20-track window reload & non-gapless `RepeatMode.all` wrap<br>**P2-3** Missing `_queueCallSeq` guard in `removeFromQueueAt(currentIdx)`<br>**P2-4** `importSelectedFiles()` stores zero tags and `duration: 0`<br>**P2-5** `content://` URIs skipped by `ReplayGainParser` & `SongCreditsService`<br>**P2-6** Delayed async ReplayGain swap after gapless track change (`line 621`)<br>**P2-7** `BackupService` lacks `version` check, raw `equalizer` write, non-atomic prefs/`.lrc`, omits edited song metadata<br>**P2-8** `TRIM(...)` defeats SQLite B-tree indexes in `getSongsBy*`<br>**P2-9** `searchAlbums`/`searchArtists` load unbounded rows into Dart before `limit`<br>**P2-10** Unbounded `recently_played_history` reads in `allTime`/`getListeningInsights`<br>**P2-11** `ArtworkDiskCache._evictIfNeeded` scans & stats entire dir on every download<br>*(Also noted: P2-12 `SleepTimerService` singleton hygiene, P2-13 unused MediaStore `albumId`, P2-14 transactional `PRAGMA foreign_keys = OFF`, P2-15 `scanDevice` re-entrancy lock)* |
| **P3 (Low)** | **4** | **P3-1** `BackupService` sequential `.lrc` file `exists()` loop on main isolate<br>**P3-2** `crossfade` step granularity / `test/edge_cases_test.dart` mislabeled `"10,000 songs"` test (runs 1,000)<br>**P3-3** `MediaButton` fastForward/rewind hardcoded 10s without user setting<br>**P3-4** `PlaybackTracker._recordSongPlayed` + `MusicSongs` `playCount` has no history retention cap/roll-up |

---

## 9. PASS / FAIL / UNVERIFIED Status Matrix

| Audit Area | Check Item | Status | Evidence / Rationale |
| :--- | :--- | :---: | :--- |
| **1. Audio Engine** | Sequential fade vs true overlap clearly distinguished | **PASS** | Verified single `AudioPlayer` sequential fade-out/switch/fade-in (`audio_player_service.dart:2252-2486`) |
| | Queue indexes correct on shuffle/repeat/mutations | **FAIL (`P1-2`)** | Dart indexes accurate, but ExoPlayer `ConcatenatingAudioSource` stays stale (`1424,1480,1506,1549`) |
| | Track completion vs crossfade concurrency | **FAIL (`P1-1`)** | `playerStateStream` missing `!_endOfTrackCrossfadeActive` guard (`line 550`) |
| | Rapid play/pause/next/prev & recovery without duplicate players/subs | **PASS** | `_loadGeneration` / `_queueCallSeq` & single `_player` recovery (`lines 857-914`) |
| | MediaSession bidirectional sync & throttling | **PASS** | `PawsAudioHandler` throttles Binder updates (`media_notification_handler_test.dart` PASS) |
| | Gapless playback on real hardware | **UNVERIFIED** | Windowed `ConcatenatingAudioSource` mocked in unit tests; untested on physical hardware (`P2-2`) |
| | Audio focus interruptions & long-duration playback on device | **UNVERIFIED** | Code implemented (`673-709, 812-855`), not exercised on hardware or event-injected tests |
| **2. Format Compatibility** | MP3, AAC/M4A, OGG, Opus, FLAC tag/ReplayGain parsing | **PASS** | Binary parsers in isolate verified by unit tests (`p2_audio_smart_test.dart`, `auto_lyrics_and_credits_test.dart`) |
| | ALAC & AIFF playback support | **FAIL (`P1-3`)** | Extension-only allowlist without bundled ExoPlayer FFmpeg decoders |
| | Local embedded artwork & manual import metadata | **FAIL (`P2-4`, `P2-13`)** | `artworkPath: null` on local scans; `importSelectedFiles()` stores zero tags/`duration: 0` |
| | Real ExoPlayer decoding, seek accuracy & corrupt file resilience | **UNVERIFIED** | All `AudioPlayerService` tests use `JustAudioTestMock` |
| **3. DSP & Quality** | Dynamic Equalizer bands & persistent debounce | **PASS** | Probed hardware params + `interpolatePresetBands` + 300ms save (`p1_audio_eq_test.dart` PASS) |
| | Clipping prevention & preamp compensation | **FAIL (`P1-4`)** | No preamp compensation/limiter across `+10 dB` EQ + `BassBoost` + `+6 dB` LoudnessEnhancer |
| | Envelope & cross-track gain consistency | **FAIL (`P1-5`, `P2-6`)** | `AndroidLoudnessEnhancer` snaps at `0.05` fade envelope; gapless gain applied post-transition |
| | Hardware DSP audio quality | **UNVERIFIED** | Acoustic output untested on physical Android devices |
| **4. Library & DB** | Schema migrations & FK cascade integrity | **PASS** | `AppDatabase` v3 WAL + cascade FKs + v2→v3 test (`comprehensive_audit_test.dart` PASS) |
| | Rescan non-duplication & metadata preservation | **PASS** | Deterministic FNV-1a ID + `_pickTag` & stats preservation in transactional `upsertSongs` |
| | Missing file pruning safety & duplicate merge | **PASS** | Isolate check, 80%-wipe guard, transactional playlist/history/position merge |
| | Playlist reordering integrity | **FAIL (`P1-7`)** | `reorderPlaylistSong` creates duplicate `position` values (`playlist_repository.dart:116`) |
| | UI paginated provider consistency | **FAIL (`P1-6`)** | Tag edit/delete/scan flows omit `paginatedLibrarySongsProvider` invalidation |
| | Backup transactional DB restore & schema guard | **FAIL (`P2-7`)** | DB part transactional; lacks version validation, raw EQ JSON write, un-transacted prefs/`.lrc` |
| | 1,000–5,000+ track memory & UI scaling | **FAIL (`P1-8`, `P1-9`)** | Sync full-queue JSON `SharedPreferences` save + `librarySongsProvider` full-table loads |
| **5. Stress Testing** | Host unit/widget audio & library suites | **PASS (`+87`)** | All 8 targeted audio/lib/perf suites (`+87`) and full `+325` suite pass under mocks |
| | True 5,000-track / hardware soak stress coverage | **UNVERIFIED** | Host tests top out at 1,000 `:memory:` rows; real device stress & 60-min soak missing |

---

## 10. Recommended Remediation Order

Execute fixes strictly in these 4 waves to eliminate data corruption and audible glitches first, then scale for 5,000+ tracks:

### Wave 1 — Correctness, Audio Quality & Data Integrity (`P1` Fixes)
1. **Fix `PlaylistRepository.reorderPlaylistSong` (`P1-7`):** Wrap reorder in `_database.transaction`, load ordered `(songId, position)` entries, re-index contiguous positions `0..N-1` (matching `AudioPlayerService.reorderQueue`), and batch-update.
2. **Fix Crossfade Completion Race & Premature Fade-In (`P1-1`, `P2-1`):** Guard `_handlePlaybackComplete()` with `!_endOfTrackCrossfadeActive`; start `fadeInForTrackSwitch` only after `play()` begins (or audio starts outputting); guard `removeFromQueueAt(currentIdx)` with `_queueCallSeq` (`P2-3`).
3. **Eliminate Stale ExoPlayer Gapless Window on Queue Mutations (`P1-2`):** Whenever `toggleShuffle`, `addNext`, `removeFromQueueAt`, `reorderQueue`, or `applyAdvancedSettings(gaplessPlayback: false)` runs during playback, rebuild/sync the ExoPlayer `ConcatenatingAudioSource` neighbor items (without resetting the active playing item if supported by `just_audio` source mutation, or mark window stale & reload cleanly at track end).
4. **Fix `paginatedLibrarySongsProvider` Invalidation (`P1-6`):** Create a single helper (e.g., `invalidateLibrarySongLists(ref)`) invalidating both `librarySongsProvider` and `paginatedLibrarySongsProvider`, and call it everywhere tags/deletes/scans/restores mutate `music_songs`.
5. **Fix `AndroidLoudnessEnhancer` Envelope Jump & Add Headroom Protection (`P1-4`, `P1-5`):**
   - Multiply `excessDb` smoothly by `_crossfadeEnvelope * _sleepFadeEnvelope * (_isDucking ? 0.25 : 1.0)` inside `_syncLoudnessEnhancer()`, instead of holding full `+6 dB` boost down to `0.05`.
   - Apply automatic ReplayGain/EQ headroom reduction (`baseVolume` scaling or negative preamp) whenever peakless tracks or active positive EQ bands risk `> 0 dBFS`.

### Wave 2 — Scaling to 5,000+ Tracks (`P1` Performance Fixes)
6. **Replace `_saveQueueState` Full-Queue JSON (`P1-8`):** Persist only `{songIds, currentIndex, positionMs}` (or a dedicated SQLite `active_queue` table updated incrementally) with debounced writes, hydrating `Song` rows cleanly by ID from `AppDatabase` on startup instead of `jsonEncode(5000 full Songs)` on the UI isolate.
7. **Eliminate Remaining `librarySongsProvider` Full-Table Loads (`P1-9`):** Migrate `LibraryScreen` Albums/Artists/Genres tabs, `AddSongToPlaylistSheet` (SQL search + paged selector), `PlaylistDetailScreen` picker, and `_resolveSmartQueueTracks` (`app.dart:138`, using indexed/limited SQL queries) away from `getAllSongs()`.
8. **Restore SQLite Index Usage & Bounded Search (`P2-8`, `P2-9`, `P2-10`):** Normalize whitespace on `upsertSongs`/`updateSongMetadata` so `WHERE artist = ?` uses `idx_songs_artist` without `TRIM(...)`; rewrite `searchAlbums`/`searchArtists` as `GROUP BY ... LIMIT ?` SQL queries; bound `recently_played_history` reads with date/row limits.

### Wave 3 — Format Honesty, Metadata & Backup Hardening (`P1-3` & `P2`)
9. **Align `supportedFormats` with Actual Decoders (`P1-3`):** Either verify and drop unsupported `.aiff`/raw `.alac` from `supportedFormats` (mapping `.m4a` cleanly) or bundle an ExoPlayer FFmpeg extension and test it on physical Android hardware.
10. **Enrich Local File Metadata & Artwork (`P2-4`, `P2-5`, `P2-13`):** Construct/cache MediaStore album art from `albumId`, extract duration/tags on `importSelectedFiles()`, and support ParcelFileDescriptor/FD-based header reads for `content://` URIs.
11. **Harden `BackupService` & `ArtworkDiskCache` (`P2-7`, `P2-11`):** Enforce `version >= 1 && version <= currentBackupVersion`, validate imported `equalizer` via `EqualizerState.fromJson`, guard staging/atomicity of prefs + `.lrc`, include user-edited song tags safely, and maintain an incremental cached-byte counter in `ArtworkDiskCache`.

### Wave 4 — Automated Stress Suite & Hardware Validation
12. Add a 5,000-track file-backed SQLite + queue benchmark, playlist reorder collision regression test, crossfade completion race test, `AudioInterruptionEvent` unit test, and execute the Section 6.2 physical-device soak/listening checklist on Android hardware.
