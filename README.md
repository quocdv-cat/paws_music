<div align="center">
  <img src="assets/images/app_logo.png" alt="Pawse Logo" width="112" height="112" />
  <h1>Pawse</h1>
  <p>
    <strong>Offline &amp; YouTube Music Player for Android</strong><br />
    Square Liquid Glass UI · Pure Black OLED · Synced Karaoke Lyrics · Hardened Ed25519 OTA Updates
  </p>

  <p>
    <img src="https://img.shields.io/badge/version-1.8.6%2B18-1DB954?style=flat-square" alt="Version 1.8.6+18" />
    <img src="https://img.shields.io/badge/Dart-%5E3.12.2-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart ^3.12.2" />
    <img src="https://img.shields.io/badge/Android-compileSdk%2037-3DDC84?style=flat-square&logo=android&logoColor=black" alt="Android compileSdk 37" />
    <img src="https://img.shields.io/badge/State-Riverpod%203%20%2B%20Drift%20v3-0A0A0D?style=flat-square" alt="Riverpod 3 and Drift v3" />
    <img src="https://img.shields.io/badge/OTA-Ed25519%20Signed%20(%E2%89%A490d)-6366F1?style=flat-square" alt="Ed25519 Signed OTA" />
    <img src="https://img.shields.io/badge/i18n-EN%20%7C%20VI-4ADE80?style=flat-square" alt="English and Vietnamese" />
  </p>
</div>

---

**Pawse** (`com.example.paws_music`) is a hybrid offline and YouTube Music player for Android built with **Flutter**, **Riverpod 3**, **Drift v3 (SQLite)**, **`just_audio`**, and **`audio_service`**. Designed around a dark-OLED **Square Liquid Glass** aesthetic with bundled **Google Sans** typography and full **English / Tiếng Việt** localization, it unifies local audio playback, authenticated YouTube Music streaming, live Radio, synced LrcLib karaoke lyrics, accurate 4-field track Credits, a 5-band hardware equalizer with auto-headroom protection, and Ed25519-signed in-app OTA updates.

> **Distribution Model (`v1.8.6+18` Published Release):** Distributed via signed GitHub Releases (`app-release.apk` + `app-release.aab`, tag [`v1.8.6`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.6)) using application ID `com.example.paws_music` with live Ed25519-signed in-app OTA updates ([`update/manifest.json`](update/manifest.json)). Release builds enforce **R8 code/resource shrinking**, pinned signing certificate parity in CI, and mandatory OTA manifest expiry (`expiresAt <= 90` days).

---

## ✨ Key Features

### 🎵 YouTube Music Integration & Hardened Stream Proxy
- **Encrypted Google WebView Auth**: Sign in natively through [`YouTubeLoginActivity`](android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt) (`com.example.paws_music/ytm_auth`), immediately purging transient WebView cookies, `WebStorage`, cache, and history after extraction (`clearWebViewArtifacts()`), while persisting credentials encrypted via [`SecureSessionStore`](android/app/src/main/kotlin/com/example/paws_music/SecureSessionStore.kt) (`AndroidKeyStore` AES-256-GCM, excluded from device backups).
- **Authenticated & Locale-Aware Stream Resolution**: [`YouTubeBackend`](lib/core/services/youtube/youtube_backend.dart) and [`YouTubeMusicService`](lib/core/services/youtube/youtube_music_service.dart) forward active session headers (`Cookie`, `SAPISIDHASH`) and device/app `hl`/`gl` locale into InnerTube **`VISIONOS`** and `youtube_explode_dart` multi-client resolution, failing fast on structured `playabilityStatus` errors (`UNPLAYABLE`, `LOGIN_REQUIRED`, `AGE_CHECK_REQUIRED`), enforcing `10s` per-client timeouts, and applying `Retry-After`/exponential backoff on HTTP `429`/`5xx`.
- **Token-Authenticated Backpressured Loopback Proxy**: [`YouTubeStreamProxy`](lib/core/services/youtube/youtube_stream_proxy.dart) serves local `127.0.0.1` HTTP streams guarded by an ephemeral 128-bit `?token=`, streaming `256 KB` HTTP `Range` chunks with `response.flush()` backpressure and bounded `503`/`403` retry & URL refresh recovery.
- **Diagnostic Privacy**: [`CrashReporter`](lib/core/services/diagnostics/crash_reporter.dart) scrubs primary and secondary session cookies (`SID`, `SAPISID`, `*PSIDCC`, `*PSIDTS`, `LOGIN_INFO`, `YSC`) and `X-Goog-*` headers before writing local diagnostics.

### 💎 5-Tab Square Liquid Glass UI, Auto-Lyrics & Credits
- **5-Tab Floating Pill Navigation**: [`AppShell`](lib/core/routes/app_router.dart) pairs an animated [`MiniPlayer`](lib/widgets/mini_player.dart) with a frosted [`GlassContainer`](lib/widgets/glass_container.dart) pill navigation bar:
  - **Home** (`/`) — Personalized recommendations, Continue Listening, Mood chips, and YouTube Music account sheet
  - **New** (`/explore`) — New releases, singles, Music Videos, and `FEmusic_explore` discovery
  - **Radio** (`/radio`) — YouTube Music mixes, live Internet Radio stations, and custom stream URLs
  - **Library** (`/library`) — Quick filters, SQL-backed search, followed artists, local files, downloaded tracks, and custom/smart playlists
  - **Search** (`/search`) — Unified local + YouTube Music search with filter pills and recent searches
- **Accurate 4-Field Credits Tab**: [`SongCreditsService`](lib/core/services/metadata/song_credits_service.dart) extracts embedded local tags (ID3v2, FLAC/OGG Vorbis comments, MP4/M4A `ilst` atoms, including Android `content://` streams) and online track metadata to display exactly 4 verified fields: **Artist**, **Songwriter**, **Producer**, and **Music Data Provider (`311synd.`)**.
- **Auto-Fetched Synced & Karaoke LRC Lyrics**: [`LrcLibService`](lib/core/services/lyrics/lrclib_service.dart) automatically queries `lrclib.net` and caches lyrics when tracks lack local `.lrc`/embedded lyrics, paired with [`LrcParser`](lib/core/services/lyrics/lrc_parser.dart) (standard `[mm:ss.xx]` & word-by-word `<mm:ss.xx>` karaoke timing) and Bluetooth delay offset controls (`-500ms` to `+500ms`).
- **Themes, Typography & Localization**: Light, Dark, Pure Black OLED (`#000000`), and System themes with bundled offline **Google Sans** fonts ([`assets/fonts/`](assets/fonts/)) and instant **English / Tiếng Việt** switching via [`AppStrings`](lib/core/l10n/app_strings.dart).

### 🎧 Audiophile Playback, Gapless Engine & DSP Headroom
- **Android MediaSession (`audio_service`)**: Powered by `just_audio`, [`PawsAudioHandler`](lib/core/services/audio/paws_audio_handler.dart), and `audio_session` (`AudioServiceActivity`) with validated notification artwork via [`NotificationArtworkResolver`](lib/core/services/audio/notification_artwork_resolver.dart) and [`MediaArtworkHelper`](android/app/src/main/kotlin/com/example/paws_music/MediaArtworkHelper.kt).
- **Gapless Window Sync & Crossfade Safety**: [`AudioPlayerService`](lib/core/services/audio/audio_player_service.dart) maintains a sliding ExoPlayer `ConcatenatingAudioSource` window (resynced automatically on queue/shuffle mutations, with `LoopMode.all` gapless wrapping when the queue fits the window), guards `ProcessingState.completed` during crossfades, and holds fade-in until playback is actively `playing && ready`.
- **DSP Clipping Protection & Smooth Fades**: Builds a native `AudioPipeline` (`AndroidEqualizer` + `AndroidLoudnessEnhancer`) alongside [`AudioEffectsManager`](android/app/src/main/kotlin/com/example/paws_music/AudioEffectsManager.kt) (`BassBoost`, `Virtualizer`, `PresetReverb`). [`EqualizerState`](lib/core/services/audio/equalizer_service.dart) computes automatic negative headroom (`[-12.0, 0.0] dB`) against positive EQ/BassBoost + ReplayGain stacking, while [`ReplayGainParser`](lib/core/services/audio/replay_gain_parser.dart) pre-fetches adjacent track ReplayGain metadata (`ID3v2`, `FLAC`, `OGG`, `MP4`) and scales enhancer gains smoothly through crossfade, sleep fade, and audio ducking.
- **Speed, Pitch & Sleep Timer**: Independent Speed (`0.25x–3.00x`) and Pitch (`0.50x–2.00x`) controls with quick presets plus [`SleepTimerService`](lib/core/services/audio/sleep_timer_service.dart).

### 📂 Offline Library, Scoped Storage & Large-Library Scaling
- **Native MediaStore & File Import**: [`MusicLibraryService`](lib/core/services/music/music_library_service.dart) scans local audio via `com.example.paws_music/media_scanner` in [`MainActivity`](android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt) with `on_audio_query_pluse` fallback, reads embedded metadata during `file_picker` imports (`extractAudioMetadata`), and handles Android 10+ Scoped Storage (`requestLegacyExternalStorage`, read-probe `content://` playback fallback, `content://media/external/audio/albumart/<albumId>` artwork loading in [`ArtworkImage`](lib/widgets/artwork_image.dart), and `readContentHeader` tag/ReplayGain parsing).
- **Verified Decoder Alignment**: Supports `MP3`, `AAC`, `M4A`, `OGG`, `OPUS`, `FLAC`, and `WAV`.
- **Background Drift v3 Database & Compact Queue Persistence**: [`AppDatabase`](lib/core/services/database/app_database.dart) (`schemaVersion: 3`, `NativeDatabase.createInBackground`, `CASCADE` deletes) pairs with [`SongRepository`](lib/repositories/song_repository.dart) SQL pagination/search/Smart Queue queries, transactional `0..N-1` normalization in [`PlaylistRepository.reorderPlaylistSong`](lib/repositories/playlist_repository.dart), and `350ms` debounced v2 compact `{version: 2, songIds, inlineSongs}` queue persistence hydrated via `queueSongHydrator`.

### 🔐 Ed25519 Signed In-App OTA Updates (`Stage 2 Active`)
- **Mandatory Ed25519 Signature & Expiry**: [`AppUpdateService`](lib/core/services/update/app_update_service.dart) and [`Ed25519ManifestVerifier`](lib/core/services/update/ota_manifest_verifier.dart) fetch [`update/manifest.json`](update/manifest.json) strictly over pinned GitHub HTTPS URLs, verifying canonical deterministic payloads against compiled [`OtaKeyRing.production()`](lib/core/services/update/ota_manifest_verifier.dart) keys with `requireExpiresAt: true` (`<= 90` days UTC window), monotonic `maxSeenVersionCode` downgrade/replay protection, free storage verification, `Isolate` SHA-256 checksum validation, and native APK signature + package parity checks (`MainActivity.verifyApkInternal`) before launching `FileProvider` install.
- **Offline Signing CLI**: [`tool/sign_ota_manifest.dart`](tool/sign_ota_manifest.dart) supports key generation, manifest signing (`--expires-at`), and cryptographic verification outside Git.

---

## 🏗️ Architecture & Project Layout

```mermaid
flowchart TB
    subgraph UI["Presentation Layer (Material 3 + Square Liquid Glass)"]
        Router["GoRouter & AppShell (5-Tab Pill Nav + MiniPlayer)"]
        Screens["Screens: Home, Explore, Radio, Library, Search, Player, Lyrics, EQ, Queue, Settings"]
        Widgets["Widgets: GlassContainer, ArtworkImage (File/DiskCache/content://), SongListTile, UpdateDialog"]
    end

    subgraph State["State Layer (Flutter Riverpod 3)"]
        Providers["Providers: player, music_library (paginated/SQL counts), library, online_music, discovery, lyrics, settings, update"]
    end

    subgraph Domain["Repositories & Core Services"]
        Repos["Repositories: Song, Album, Artist, Playlist, SmartPlaylist, History, Lyrics, Settings"]
        AudioSvc["AudioPlayerService + PawsAudioHandler + EqualizerService + ReplayGainParser + SleepTimerService + PlaybackTracker"]
        YtmSvc["YouTubeBackend + InnerTubeService (WEB_REMIX) + MusicService (VISIONOS/YTExplode) + AuthService + StreamProxy"]
        OtherSvc["MusicLibraryService, SongCreditsService, LrcLibService, BackupService, AppUpdateService + Ed25519Verifier"]
    end

    subgraph DataNative["Persistence, Network & Android Native"]
        DB["Drift SQLite v3 (Background Isolate) + SharedPreferences + Encrypted Secure Storage"]
        Net["YouTube Music / CDN / LrcLib / GitHub Release & Ed25519 Manifest"]
        Native["MainActivity.kt, YouTubeLoginActivity.kt, AudioEffectsManager.kt, MediaArtworkHelper.kt, SecureSessionStore.kt"]
    end

    Router --> Screens --> Widgets
    Screens --> Providers
    Widgets --> Providers
    Providers --> Repos
    Providers --> AudioSvc
    Providers --> YtmSvc
    Providers --> OtherSvc
    Repos --> DB
    AudioSvc --> YtmSvc
    AudioSvc --> Native
    YtmSvc --> Net
    YtmSvc --> Native
    OtherSvc --> DB
    OtherSvc --> Net
    OtherSvc --> Native
```

### Project Layout

```text
paws_music/
├── .github/workflows/
│   ├── android-ci.yml                        # Analyze, Flutter tests, coverage gate, Debug APK, Gradle tests & fail-closed signing guard
│   ├── android-release.yml                   # Signed R8 APK/AAB release, cert SHA-256 pinning, parity & approval gate
│   └── docs-policy.yml                       # Production documentation allowlist & Markdown link check on pushes/PRs
├── .githooks/
│   ├── pre-commit                            # Blocks staging non-production docs or broken links
│   └── pre-push                              # Blocks pushing commits containing unauthorized documentation
├── android/app/
│   ├── build.gradle.kts                      # R8 minify/shrinkResources, fail-closed signing, compileSdk 37
│   ├── proguard-rules.pro                    # Keep rules for Drift/SQLite JNI, audio_service, just_audio, MethodChannels
│   └── src/main/
│       ├── AndroidManifest.xml               # Permissions, requestLegacyExternalStorage, FileProvider, AudioService, YTM Login
│       └── kotlin/com/example/paws_music/
│           ├── MainActivity.kt               # Channels: app_updater, ytm_auth, media_scanner (scan/metadata/content header)
│           ├── YouTubeLoginActivity.kt       # WebView Google login with immediate post-login cookie/storage purge
│           ├── AudioEffectsManager.kt        # Channel: audio_effects (BassBoost, Virtualizer, PresetReverb)
│           ├── MediaArtworkHelper.kt         # Channel: media_artwork (content:// check & extractContentArtwork)
│           └── SecureSessionStore.kt         # Channel: secure_storage (AndroidKeyStore AES-256-GCM session store)
├── assets/
│   ├── fonts/                                # Bundled GoogleSans-{Regular,Italic,Medium,SemiBold,Bold}.ttf
│   └── images/app_logo.png                   # Pawse icon
├── docs/
│   ├── IN_APP_UPDATE_GUIDE.md                # Ed25519 OTA architecture, signing CLI, key rotation/revocation & rollback SOP
│   └── decisions/                            # Architecture Decision Records (ADR-001, ADR-002)
├── integration_test/                         # Flutter integration smoke tests (app_smoke_test.dart)
├── lib/
│   ├── main.dart                             # CrashReporter, ImageCache bounds (250 imgs / 80 MB), PawsMediaSessionService.init
│   ├── app.dart                              # Provider wiring, queueSongHydrator, SQL Smart Queue & MaterialApp.router
│   ├── core/
│   │   ├── constants/app_constants.dart      # AppRoutes & navigation tabs
│   │   ├── l10n/app_strings.dart             # Bilingual EN / VI strings
│   │   ├── routes/app_router.dart            # GoRouter routes & 5-tab AppShell
│   │   ├── services/
│   │   │   ├── audio/                        # AudioPlayerService, PawsAudioHandler, EqualizerService, ReplayGainParser, etc.
│   │   │   ├── backup/                       # JSON BackupService (playlists, favorites, EQ)
│   │   │   ├── database/                     # Drift AppDatabase (v3, background isolate)
│   │   │   ├── diagnostics/                  # CrashReporter (cookie/header redaction) & AppLogger
│   │   │   ├── lyrics/                       # LrcParser & LrcLibService
│   │   │   ├── media/                        # ArtworkDiskCache
│   │   │   ├── metadata/                     # SongCreditsService (4-field credits + ID3/FLAC/OGG/MP4 parser)
│   │   │   ├── music/                        # MusicLibraryService (MediaStore, file_picker, content:// fallback)
│   │   │   ├── update/                       # AppUpdateService, Ed25519ManifestVerifier, UpdateManifest, AndroidUpdateBridge
│   │   │   └── youtube/                      # YouTubeBackend, InnerTube, MusicService, AuthService, StreamProxy
│   │   ├── theme/app_theme.dart              # Material 3 Light, Dark, and Pure Black OLED themes
│   │   └── utils/                            # Shared helpers
│   ├── models/                               # Domain models (Song, etc.)
│   ├── providers/                            # Riverpod 3 providers & paginated library notifiers
│   ├── repositories/                         # Drift & settings repositories
│   ├── screens/                              # Home, Explore, Radio, Library, Search, Player, Settings, Playlists, Details
│   └── widgets/                              # GlassContainer, MiniPlayer, ArtworkImage, UpdateDialog, etc.
├── scripts/ci/
│   ├── check_coverage.py                     # LCOV line coverage threshold gate (>= 60%)
│   ├── check_docs_policy.py                  # Strict Production Documentation allowlist & link checker
│   └── install_git_hooks.py                  # Local pre-commit & pre-push hook installer
├── test/                                     # 41 Dart test files (unit, widget, security, audio/DSP, DB scaling, A11y & YTM)
├── tool/sign_ota_manifest.dart               # Offline Ed25519 OTA manifest signing & verification CLI
├── update/manifest.json                      # Live Ed25519-signed OTA manifest (expiresAt <= 90d)
└── pubspec.yaml                              # Dependencies, version (1.8.6+18), assets & GoogleSans font config
```

---

## 🛠️ Development & Verification

```powershell
# Static analysis
flutter analyze --no-pub

# Run full Flutter test suite cleanly
flutter test --no-pub -j 2

# Run native Android Kotlin/Java unit tests
cd android; .\gradlew.bat :app:testDebugUnitTest; cd ..

# Verify live OTA manifest signature and 90-day expiry locally
dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01
```

---

## 📚 Production Documentation

This repository enforces a strict **Production Documentation Allowlist** via CI and Git hooks (see [`CONTRIBUTING.md`](CONTRIBUTING.md#5-production-documentation-policy-strict-allowlist)). Only the following production documents are permitted:

- **[CHANGELOG.md](CHANGELOG.md)** — Release history (`v1.1.0` – `v1.8.6+18`) and `[Unreleased]` tracking
- **[CONTRIBUTING.md](CONTRIBUTING.md)** — Development setup, PR workflow, testing, security restrictions, and documentation policy
- **[In-App Update & Key Governance Guide](docs/IN_APP_UPDATE_GUIDE.md)** — Ed25519 OTA architecture, signing CLI, key rotation/revocation, and rollback SOP
- **[ADR-001: Application Identity](docs/decisions/ADR-001-APPLICATION-IDENTITY.md)** — Package ID decision (`com.example.paws_music`) and GitHub APK vs Google Play Store policy boundaries
- **[ADR-002: Dependency & Toolchain Strategy](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md)** — Strategy for `sqlite3_flutter_libs`, `on_audio_query_pluse`, `youtube_explode_dart`, and Android AGP/`compileSdk` alignment
