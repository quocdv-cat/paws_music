# Changelog

All notable changes to **Paws Music (Pawse)** are documented in this file.

This changelog follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) conventions and records only verified commits and published tags on `main`. Unreleased items in `[Unreleased]` are not yet published.

---

## [Unreleased]

---

## [2.0.2+23] — 2026-12-25

### Fixed & Improved
- **HD Square Offline Artwork (`1200×1200` via `WEB_REMIX`):**
  - Added lightweight `fetchWebRemixArtworkUrl` targeting `music.youtube.com/youtubei/v1/player` (`WEB_REMIX`) to fetch true 1:1 `yt3.googleusercontent.com` square covers upgraded to `=w1200-h1200-l90-rj` for both fresh downloads (`_saveOfflineArtwork`) and automatic on-open upgrades of previously downloaded tracks (`upgradeExistingOfflineArtwork`), replacing blurry or pillarboxed `i.ytimg.com` (`sddefault`/`hqdefault`/`maxresdefault`) covers.
  - Only skips re-fetching when the cached file on disk is already a nearly square high-res image (`min(width, height) >= 900`).
  - Added structured `AppLogger` diagnostics (`tag: 'YTM-Art'`) and fixed the `FLUTTER_TEST` client-ownership guard typo.
- **Live Image Cache Eviction & Aspect-Ratio Preserving Decode:**
  - Evicted `FileImage(File(artPath))`, `PaintingBinding.instance.imageCache.clearLiveImages()`, `NotificationArtworkResolver`, and `DynamicArtworkPaletteService` after upgrading artwork in `PlayerScreen` so hero and backdrop layers refresh immediately without restarting the app.
  - Updated `ArtworkImage` to pass only one of `cacheWidth` or `cacheHeight` (never both simultaneously) so non-square covers are never horizontally squished, and raised the hero cache clamp to `1280` (`maxCacheDimension: 1200` on `PlayerScreen`).
- **Offline Duration Backfill & Persistence (`0:00` Fix):**
  - Unified `_extractDurationMsFromPlayerJson` (`approxDurationMs` → `videoDetails.lengthSeconds * 1000`) across all 3 player resolvers (`WEB_REMIX` Premium, `TVHTML5`, and primary).
  - Added `probeLocalAudioDurationMs` and bounded-concurrency `probeLocalDurationsBatch` (Android `MediaMetadataRetriever` via `com.example.paws_music/media_scanner`) across all 3 download paths (`googlevideo.com` chunked, single-GET, and `youtube_explode_dart` fallback).
  - Added `SongRepository.updateSongDuration` and automatic one-time SQLite backfill inside `downloadedSongsProvider`, plus playback-resolved duration persistence from `PlayerScreen` for local / `local_ytm_` tracks.

---

## [2.0.1+22] — 2026-12-25

### Fixed & Improved
- **PlayerScreen Centered Liquid Glass Dialogs & Controls:**
  - Replaced `Icons.smart_display_outlined` with `Icons.more_horiz_rounded` for the Player `More` button.
  - Converted the Track Info `+` button into **Add to Playlist** (shows green `#1DB954` checkmarks for playlists containing the song across both **YouTube Music Playlists** and **Local Playlists**, with live add/remove toggling and `Done` button; supports `ytm_` and `local_ytm_` IDs seamlessly).
  - Moved **Favorites / Liked Music** and added **Download to Library / Downloaded** status inside the **More** menu.
  - Converted both **More** and **Add to Playlist** popups into centered **Liquid Glass** dialogs (`GlassContainer`, `blurOverride: 24`, rounded `28dp`, soft ambient shadow, fade/scale animation with Reduce Motion support).
- **App-Level Fast Chunked Downloads:**
  - Moved single-track and playlist download execution to `DownloadProgressNotifier` (`enqueueTrackDownload` / `enqueuePlaylistDownload` on app-scoped `Ref`) so downloads survive leaving `PlayerScreen`, `YtmPlaylistDetailScreen`, or `ExploreScreen` and always persist to SQLite.
  - Added `1 MB` bounded `Range: bytes=start-end` chunked downloading for `googlevideo.com` streams `> 1 MB` (eliminating YouTube CDN single-GET throttling, speeding downloads from ~90s/track to ~1–1.5s/track).
  - Added `DownloadProgressPill` inside `PlayerScreen` and `YtmPlaylistDetailScreen`, removed redundant `"Downloading..."` SnackBar overlap on `PlayerScreen`, matched `local_ytm_<videoId>` to skip already-downloaded songs, and enabled tapping the spinning Download All button (with stop icon) to cancel an active playlist batch.
  - Fixed offline track duration (`0:00` → `approxDurationMs` / `lengthSeconds`) and upgraded `lh3.googleusercontent.com` / `yt3.ggpht.com` offline artwork downloads to `544×544` with fallback.
- **Offline YTM Parity & Polish:**
  - Extended `YtmLikedStateNotifier.videoIdForSong` to recognize `local_ytm_<videoId>` so downloaded tracks retain **YouTube Music Playlists**, **Start Radio**, **Related**, and **Downloaded** status in Player dialogs.
  - Fixed `"1 songs"` → `"1 song"` / `"1 bài hát"` pluralization on the Library `Downloaded songs` card.

---

## [2.0.0+21] — 2026-12-25

### Added
- **Home / New / Radio Feed Synchronization (`v1.9.0`):**
  - Isolated `ytmSearchResultsProvider` from `New` and `Radio` feeds (fixing P0 cross-tab state contamination).
  - Rebuilt `New` (`FEmusic_new_releases` + `FEmusic_charts`) and Hybrid `Radio` (`FEmusic_moods_and_genres` + Live Internet Radio with `Live Radio` / `Đài trực tiếp` jump chip surfaced after top 2 YTM shelves) using shared `lib/widgets/ytm_feed_widgets.dart`, supporting signed-in and anonymous browsing, `hl`/`gl` + `US` fallback, pull-to-refresh, `syncIfStale`, and `_CompactFloatingDock` on scroll.
- **Square-Inspired Performance & Lyrics Craft (`v1.9.5`):**
  - Added `DeviceTierService` + adaptive `GlassContainer` (`freezeDuringMotion`, `lowEnd` blur bypass, `midRange` sigma cap, `Faster Glass` toggle) and ART startup `android/app/src/main/baseline-prof.txt`.
  - Added `InstrumentalFilter` placeholder rejection, shareable **Lyric Cards** (`RepaintBoundary` 3x PNG via `share_plus`), opt-in **Live Lyrics in Media Notification**, per-output lyrics delay + optional Bluetooth auto-compensation, and duet (`v2:`) / background vocal styling.
  - Added Library playlist pinning & reordering, Songs multi-select batch action bar, Playlist remove Undo SnackBar, Search `Top Result` card + reload retention, and balanced 8-tile Settings Bento + full-width App Update banner.
- **Adaptive Platform, Material You & ADR-002 Closure (`v2.0.0`):**
  - Added responsive Material 3 `NavigationRail` (`>=600dp`, extended `>=840dp`) and 2-column landscape `PlayerScreen`.
  - Added zero-dependency native **Material You Dynamic Color** (`getMaterialYouSeedColor` on Android 12+ with `#1DB954` fallback on Android < 12).
  - Added `DownloadProgressPill` glass indicator above `MiniPlayer` and smooth ~250ms cosine-eased AudioFocus ducking (preventing permanent 30% volume lock on pause-during-duck).
- **Offline Listening Recap Stories & In-Place Music Video + PiP (`v2.1` capabilities shipped in `v2.0.0+21`):**
  - Added 5-card offline **Listening Recap Stories** (`AppRoutes.recap`) backed by SQLite `HistoryRepository` with PNG story export.
  - Hardened bidirectional Local ↔ Stream crossfade (preserving `shuffleMode` and resetting envelope on pause/error).
  - Added in-place muted **YouTube Music Video** toggle (`video_player: ^2.14.1` synced to `AudioPlayerService`) routed through `YouTubeStreamProxy` with Android Picture-in-Picture (`API 26+`), `VideoViewType.platformView` (SurfaceView), and automatic 360p H.264/VP9 decoder fallback for MediaTek Android 10.
- **Split-ABI Release Packaging:**
  - Updated `.github/workflows/android-release.yml` to build, verify, checksum, and attach `arm64-v8a`, `armeabi-v7a`, `x86_64`, and universal APKs alongside `app-release.aab`.

### Changed & Removed
- **Retired Legacy Dependencies (`ADR-002`):** Removed `on_audio_query_pluse` (100% native `MainActivity.kt` MediaStore bridge hardened for API 26–37) and `sqlite3_flutter_libs: ^0.6.0+eol` (`drift` + `sqlite3` 3.x Native Assets now bundle `libsqlite3.so` across all 3 Android ABIs).
- **Unified Navigation & Fast Startup:** Enabled Predictive Back (`android:enableOnBackInvokedCallback="true"`), registered `AppRoutes.ytmPlaylist`, replaced raw `MaterialPageRoute` pushes, and removed the blocking `1400ms` splash timer (Pixel 6a cold start measured at `418ms`).
- **Design Tokens, i18n & Accessibility:** Added `UserFriendlyError` (EN/VI), migrated hardcoded hex surfaces to `AppSemanticColors`, localized Settings/Library/PlaylistDetail/Player/Statistics/ListeningActivityChart strings into EN/VI, enforced `>=48dp` interactive targets, and added `FittedBox` scaling on the bottom pill nav bar.

### Fixed (Hardware Verified on Vsmart Active 3 Android 10 & Pixel 6a Android 17)
- Fixed `DeviceTierService.classifyTier` RAM floor (`6000` → `5200 MB`) so 6GB flagship SoC phones (e.g., Pixel 6a Tensor `5589 MB`) classify as `DeviceTier.flagship` with `Faster Glass` auto OFF.
- Fixed `ListeningActivityChart` rightmost X-axis date overlap (`12/242/25`) using `minLabelSpacing`.
- Fixed Vietnamese bottom dock truncation at `font_scale 1.0` and `1.3`.
- Fixed reactive Vietnamese AppBar title (`Ứng dụng`) in Settings sub-pages and localized remaining `StatisticsScreen` / `ListeningActivityChart` / Player transport labels.
- Fixed scrolled sticky header ghosting (`PinnedBrandHeaderDelegate`), Player bright-artwork top scrim contrast, and Music Video paused-zero-duration seek guard.
- Fixed Music Video HTTP 403 (`YouTubeStreamProxy` loopback) and MediaTek Android 10 `OMX.MTK.VIDEO.DECODER.AVC` (`VideoViewType.platformView` + 360p fallback).

---

## [1.8.8+20] — 2026-12-23

### Added
- **Wave 1 Audio, Lyrics & Playback Upgrades (clean-room inspired by Mochy-Music & MorpheApp):**
  - **Non-DRC Audio Prioritization:** Added `YouTubeMusicService.isDrcAudioFormat(...)` (`isDrc` flag + `xtags` markers) and `YouTubeBackend.setPreferNonDrcAudio(...)` so original non-DRC audio streams are preferred while gracefully falling back to DRC when needed.
  - **Multi-Provider Word-Synced Lyrics Aggregator:** Added dependency-free `TtmlParser` and `LyricsAggregatorService` (LyricsPlus with mirror → BetterLyrics TTML → SimpMusic Lyrics by `videoId` → LRCLib fallback), keeping `LyricsRepository` backward compatible when `LrcLibService` is injected.
  - **Native Skip Silence & A-B Section Loop:** Added `ABLoopState` / `toggleABLoopStep` / `clearABLoop` with seekbar overlay markers and pill chip in `PlayerProgressBar`, plus native `just_audio` `setSkipSilenceEnabled` controls in `PlayerEffectsTab` and Settings.
  - **Privacy-Preserving SponsorBlock Auto-Skip:** Added `SponsorBlockService` using 4-hex-char SHA-256 video ID hash prefixes (`/api/skipSegments/<prefix>`), seekbar segment overlay bars, and one-shot per-UUID auto-skip in `AudioPlayerService`.
  - Grouped new playback toggles cleanly under **Audio & YouTube Enhancements** in `SettingsScreen` (`_openPlaybackPage`).
- **Wave 2 Discovery, Visuals, Car & Social Upgrades:**
  - **Lyrics Romanization & Translation:** Added offline `LyricsRomanizer` (Hangul, Hiragana/Katakana, Cyrillic) and batched/cached `LyricsTranslationService`, wired into `LyricsMotionEngine`, `PlayerLyricsTab`, and `LyricsScreen` with an Off / Romaji / Translate cycle button.
  - **Smart Auto-Downloads:** Added `SmartDownloadScorer` / `SmartDownloadService` (engagement + recency scoring, safe quota eviction scoped strictly to managed smart downloads without touching manual downloads) and UI under **Downloads & Storage**.
  - **Animated Artwork Canvas:** Added opt-in `AnimatedArtworkCanvas` and `AnimatedArtworkMotionWrapper` (`animatedArtwork = false` default, auto-stops when paused or `reduceMotion` is active) with toggle under **Glass & Appearance**.
  - **Android Auto Media Browse Tree & Voice Search:** Added `android/app/src/main/res/xml/automotive_app_desc.xml`, `com.google.android.gms.car.application` manifest metadata, and `getChildren`/`playFromMediaId`/`search`/`playFromSearch` in `PawsAudioHandler` wired via `_RepositoryMediaBrowseDelegate`.
  - **Discord Rich Presence (Opt-In):** Added `DiscordRpcService` speaking Discord Gateway v10 WebSocket with user token persisted strictly in `SecureSessionStore` (never `SharedPreferences` or logs), configured under **Scrobbling**.
- **Regression Coverage:**
  - Added `test/mochy_morphe_upgrades_test.dart` (15 tests) and `test/wave2_mochy_morphe_test.dart` (12 tests), bringing the Flutter suite to 531 tests.

---

## [1.8.7+19] — 2026-12-20

### Added
- **Home Feed & Shell Navigation:**
  - Redesigned YouTube Music Home Feed with mood chips, straplines, 4-row quick picks, horizontal carousels, continuation pagination with `visitorData`, and a compact floating dock on scroll (`home_screen.dart`, `app_router.dart`, `online_music_provider.dart`).
- **YouTube Music P1 Two-Way Sync & Cross-Device Handoff:**
  - Added `YouTubeWatchtimeReporter` (`playbackTracking` flush schedule), liked-status synchronization (`YtmLikedStateNotifier`), `YtmLibraryActions`, YouTube Music history view (`history_screen.dart`), YTM playlists section (`playlists_screen.dart`), and playlist detail sync/reordering (`playlist_detail_screen.dart`).
  - Added cross-device `ServerQueue` handoff (`ServerQueueHandoffGuard`, paused preload via `loadQueuePaused`, 60s cooldown and anti-self-pull guard) with toggle in Settings.
- **YouTube Music P2 Native JS Challenge Solver & High-Bitrate Streaming:**
  - Bundled `yt.solver.core.min.js` and `yt.solver.lib.min.js` under `android/app/src/main/assets/ejs/` with native `YouTubeChallengeSolver.kt` (`androidx.javascriptengine:javascriptengine:1.1.1`) and Dart bridge `youtube_challenge_solver.dart` for `n` and `signatureCipher` solving.
  - Extended InnerTube client cascade with TVHTML5 and Premium 256kbps stream support.
- **YouTube Music P3 Studio Counterparts, Scrobbling & Real-Time Jam:**
  - Added `YouTubeSongCounterpartsService` to swap Music Video items in personal playlists for studio audio (`ATV`) equivalents with persistent TTL cache and reverse ID mapping.
  - Added `ScrobbleService` for Last.fm and ListenBrainz (credentials stored strictly in `SecureSessionStore`, enable flags in `SharedPreferences`) with Settings UI.
  - Added real-time Jam listening sessions (`JamClient`, `jam_provider.dart`, `jam_session_sheet.dart`) and Cloudflare Workers/Durable Objects relay server source under `jam_relay/`.
- **Regression Coverage:**
  - Added `ytm_p0_resilience_test.dart`, `ytm_p1_sync_test.dart`, `ytm_p2_solver_and_premium_test.dart`, `ytm_p3_counterparts_test.dart`, `ytm_p3_scrobble_test.dart`, `ytm_p3_jam_test.dart`, and `YouTubeChallengeSolverTest.kt`.

### Changed
- **Android `minSdk` & R8 Rules (`v1.8.7+19`):**
  - Raised `minSdk` to `26` (`maxOf(flutter.minSdkVersion, 26)`) to support `androidx.javascriptengine:javascriptengine:1.1.1` and documented the decision in [`ADR-002`](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md).
  - Added `-keep class androidx.javascriptengine.** { *; }` to `android/app/proguard-rules.pro`.
- Removed all non-production, audit, remediation, and readiness report artifacts (`docs/audits/`, `docs/production-readiness/`) and reconciled all six Production Documentation files (`README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, `docs/IN_APP_UPDATE_GUIDE.md`, `ADR-001`, `ADR-002`) against published release `v1.8.6+18`.
- Enforced a strict Production Documentation allowlist across `.gitignore`, `.githooks/` (`pre-commit`, `pre-push`), `scripts/ci/check_docs_policy.py`, `.github/workflows/android-ci.yml`, and `.github/workflows/docs-policy.yml`.

### Fixed & Hardened
- **YouTube Music P0 Auth, Stream & Proxy Resilience:**
  - Hardened `YouTubeLoginActivity.kt` with cookie merging (`mergeCookieHeaders`), `normalizeAuthUser`, regional Google auth host support, console/HTTP error handling, and lifecycle hooks with updated JUnit tests.
  - Decoupled `VISIONOS` requests from user auth headers by default to prevent auth leakage into `ResolvedAudioStream.headers`, and hardened `youtube_auth_service.dart`, `youtube_backend.dart`, `youtube_innertube_service.dart`, `youtube_music_service.dart`, and `youtube_stream_proxy.dart`.

---

## [1.8.6+18] — 2026-12-13

**Git Tag:** [`v1.8.6`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.6) (`bb7cfc4`, `Android Release` [`#49107392844`](https://github.com/quocdv-cat/paws_music/actions/runs/49107392844)) | **Main HEAD & Signed Manifest:** `30f771f` (`b3ffdbd`, `paws-ota-2026-01`, `fileSize: 79461832`, `expiresAt: 2027-03-13T00:00:00Z`) | **CI:** `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) & [`#49118069253`](https://github.com/quocdv-cat/paws_music/actions/runs/49118069253) (`401/401` Flutter tests, `67.78%` coverage)

### Added
- **CI Coverage Enforcement & Dependency Migration Planning (PRs #3, #12):**
  - Enforced CI line coverage threshold (`>= 60.0%` raw `coverage/lcov.info` via `scripts/ci/check_coverage.py`, `8` Python `unittest` cases in `scripts/ci/test_check_coverage.py`, `if: ${{ !cancelled() }}` + `if-no-files-found: warn` in `.github/workflows/android-ci.yml`).
  - Scheduled `sqlite3_flutter_libs: ^0.6.0+eol` removal and `on_audio_query_pluse: ^3.0.7` retirement tracks alongside `schemaVersion 3 -> 4` database enhancements under [`ADR-002`](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md).
- **Regression Coverage (PRs #9, #11, #12):**
  - Added EN/VI permission-aware library UI widget tests (`test/screens_widget_test.dart`), `test/gate1_queue_cleanup_test.dart` (cold-launch v2 queue recovery, MediaSession sync, `wasPlaying` guard, and safe missing-file cleanup), and `test/phase_c_p2_debt_test.dart` (backup hardening, SQL album/artist search, bounded SQL history aggregation).
- **Signed Release & OTA Publication (PRs #13, #14):**
  - Published signed R8 `app-release.apk` (`79,461,832` bytes) and `app-release.aab` (`77,684,339` bytes) under [`v1.8.6`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.6) with Ed25519-signed `update/manifest.json` (`expiresAt: 2027-03-13T00:00:00Z`).

### Fixed & Hardened
- **Background Foreground Service & Wakelock Retention (PR #8 `46cf6a0`, CI `#48981181616`):**
  - Kept foreground service and wakelock alive across track transitions (verified under Screen OFF + battery unplugged + Deep Doze with `isForeground=true` and seamless auto-advance).
- **Permission UI, Queue Recovery & Safe Cleanup (PR #9 `233e601`, PR #11 `510dd61` incl. `d8967a6`):**
  - Added permission-aware non-destructive local files UI (`saved · access off` / `MediaStore access is off` + `Grant access and rescan` without exposing cached device rows when permission is revoked) and stabilized metadata/fade timing tests.
  - Fixed cold-launch compact v2 queue restoration, scan-completion & permission-gated deleted-file cleanup protecting playlist/history metadata, `wasPlaying` persistence before `await _player.play()` with interrupt guards (eliminating unexpected cold-launch auto-play from `PAUSED`), and deferred `AndroidEqualizer` initialization until audio session readiness (eliminating the `2 s` startup `TimeoutException`).
- **Backup Validation & SQLite Query Optimization (PR #12 `e05af1a`):**
  - Enforced `1 <= version <= currentBackupVersion` in `BackupService.restoreFromJsonString`, sanitized restored `equalizer` JSON via `EqualizerState.fromJson()`, validated/clamped restored `SharedPreferences` settings, switched `.lrc` restores to atomic temp-file rename, and added `songMetadata` tag export/restore.
  - Rewrote `AlbumRepository.searchAlbums` and `ArtistRepository.searchArtists` using SQLite `WHERE ... ESCAPE '\' GROUP BY ... ORDER BY LOWER(...) ASC LIMIT ?`.
  - Bounded `HistoryRepository.getHistoryEntriesByPeriod` (`defaultHistoryPageLimit = 500`, `limit`/`offset`, SQL inner join) and pushed `getListeningInsights` daily buckets, peak hour, and distinct active days into SQLite `strftime` + `GROUP BY` aggregations.

---

## [1.8.5+17] — 2026-12-12

**Git Tag:** [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) (`2ff5999`, `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743)) | **Main HEAD & Signed Manifest:** `2333db5` (`paws-ota-2026-01`, `expiresAt: 2027-03-12T00:00:00Z`) | **CI:** `Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) (Wave 3), [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747) (Wave 4 — `372/372` Flutter, `6/6` Kotlin JUnit, `66.7%` coverage), [`#48950691715`](https://github.com/quocdv-cat/paws_music/actions/runs/48950691715), & [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) (`15138/22673 = 66.8%` CI coverage)

### Added
- **Architecture & Operational Documentation (`55169f8`, PR #1):**
  - Added [`ADR-001-APPLICATION-IDENTITY.md`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md), [`IN_APP_UPDATE_GUIDE.md`](docs/IN_APP_UPDATE_GUIDE.md), `CHANGELOG.md`, and `CONTRIBUTING.md`.
- **YouTube Music Session Lifecycle, Cache, Streaming & Offline Downloads (`e19298a`):**
  - Dynamic `expire=`-clamped stream URL cache (LRU max 64) with proactive `sweepExpiredCaches()` purge.
  - `YouTubeCancelToken` rapid-skip HTTP abort & Opus-preferring (`1.25x`) format scoring.
  - Dynamic `X-Goog-AuthUser` header support, startup session revalidation, Settings cookie sign-in dialog, and `stopAndStripYouTubeTracksOnSignOut()` preserving local tracks in v2/v1 saved queues.
  - Per-`videoId` download coalescing, HTTP `206` `Range` resume, startup orphan `.part` sweeper, `fileSize + 50 MB` free-space pre-check + `2 GB` default offline quota, persistent local cover artwork under `<appDocs>/downloads/art/`, 5-client fallback, and `StreamQuality` honoring.
  - InnerTube `continuation` token pagination with loop guard, EN/VI localized badge filtering, `AppLogger.w` anomaly telemetry, WebView `allowFileAccess`/`allowContentAccess = false`, synchronous `SecureSessionStore.commit()`, and zero `.withOpacity(...)` usages.
  - `test/wave3_ytm_lifecycle_downloads_test.dart` (`Android CI` [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991) PASS).
- **Accessibility, Hygiene, Native JUnit, CI & Dependency Strategy (`eb5ac8b`):**
  - [`ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md`](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md).
  - Native JUnit suites `AudioEffectsManagerTest.kt` and `YouTubeLoginActivityHelperTest.kt`.
  - `test/wave4_accessibility_hygiene_test.dart` covering WCAG 2.1 AA token contrast, `2.0x` text scaling + `>= 48dp` targets + semantics, and a 5,000-track file-backed SQLite benchmark.
- **Signed OTA Manifest Publication (`2333db5`):**
  - Published Ed25519-signed `update/manifest.json` for `v1.8.5+17` (`fileSize: 79281532`, `expiresAt: 2027-03-12T00:00:00Z`, verified by `Android CI` [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880)).

### Changed
- **Accessibility, Signing & CI Improvements (`eb5ac8b`):**
  - Raised `AppSemanticColors.light.textMuted` (`#606578`) and `AppTheme.textMutedDark` (`#A6CBD0DE`) to meet WCAG 2.1 AA (`>= 4.5:1`) contrast across Light, Dark, and OLED.
  - Upgraded floating pill nav bar height (`ConstrainedBox(minHeight: 64)`), `>= 48x48 dp` interactive hit targets, `11.5sp` nav labels, and TalkBack semantic labels in `app_router.dart` & `queue_screen.dart`.
  - Enabled `enableV2Signing = true` and `enableV3Signing = true` in `android/app/build.gradle.kts`.
  - Upgraded `.github/workflows/android-ci.yml` & `android-release.yml` to `actions/checkout@v7`, `actions/setup-java@v6`, `actions/upload-artifact@v7`, added CI `--coverage` + `lcov.info` upload, and normalized `SHA256SUMS.txt` output to clean asset basenames.

### Fixed & Removed
- **Code & Kotlin Deprecation Cleanup (`eb5ac8b`):**
  - Removed all 10 `deprecated_member_use` ignores and `search_screen.dart:1` `@protected` ignore (migrated `allowMultiple`, `SizeTransition.alignment`, `RadioGroup<T>`, and `SearchQueryNotifier.setQuery`/`clear`), deleted unused `lib/repositories/music_repository.dart` & `lib/widgets/placeholder_screen.dart`, and removed unused `cupertino_icons`.
  - Eliminated app-owned Kotlin compiler warnings across `MainActivity.kt`, `AudioEffectsManager.kt`, and `YouTubeLoginActivity.kt` (added API 33+ `OnBackInvokedCallback`).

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
- Distributed exclusively via GitHub Releases (`com.example.paws_music`); ineligible for Google Play Store under [`ADR-001`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md).

---

## [1.8.3+15] — 2026-12-06

**Git Tag:** `v1.8.3` (`8b918a6`, manifest `69288e3`)

### Added
- Auto-fetched synced & karaoke lyrics via `LrcLibService` (`lrclib.net`) when local lyrics are absent.
- Rebuilt 4-field Credits tab (`Artist`, `Songwriter`, `Producer`, `Music Data Provider`) via `SongCreditsService`.

### Removed
- Removed Driving Mode.

### Notes
- Baseline snapshot `69288e3` (`v1.8.3+15`).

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
