<div align="center">
  <img src="assets/images/app_logo.png" alt="Pawse Logo" width="112" height="112" />
  <h1>Pawse</h1>
  <p>
    <strong>Offline &amp; YouTube Music Player for Android</strong><br />
    Adaptive Liquid Glass UI · Material You · Synced Lyrics &amp; Video PiP · Listening Recap · Ed25519 OTA Updates
  </p>

  <p>
    <img src="https://img.shields.io/badge/version-2.0.8%2B4029-1DB954?style=flat-square" alt="Version 2.0.8+4029" />
    <img src="https://img.shields.io/badge/Dart-%5E3.12.2-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart ^3.12.2" />
    <img src="https://img.shields.io/badge/Android-minSdk%2026%20%7C%20compileSdk%2037-3DDC84?style=flat-square&logo=android&logoColor=black" alt="Android minSdk 26, compileSdk 37" />
    <img src="https://img.shields.io/badge/State-Riverpod%203%20%2B%20Drift%20v3-0A0A0D?style=flat-square" alt="Riverpod 3 and Drift v3" />
    <img src="https://img.shields.io/badge/OTA-Ed25519%20Signed%20(%E2%89%A490d)-6366F1?style=flat-square" alt="Ed25519 Signed OTA" />
    <img src="https://img.shields.io/badge/i18n-EN%20%7C%20VI-4ADE80?style=flat-square" alt="English and Vietnamese" />
  </p>
</div>

---

**Paws Music** (Android launcher label: **Pawse**, `com.example.paws_music` per [`ADR-001`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md)) is a hybrid offline and YouTube Music player for Android built with **Flutter**, **Riverpod 3**, **Drift v3 (`sqlite3` Native Assets)**, **`just_audio`**, **`video_player`**, and **`audio_service`**. Designed around a dark-OLED **DeviceTier-aware Liquid Glass** aesthetic with opt-in **Material You Dynamic Color**, bundled **Google Sans** typography, and full **English / Tiếng Việt** localization, it unifies local audio playback, authenticated YouTube Music streaming, live hybrid Radio, word-synced multi-provider lyrics with shareable Lyric Cards, in-place Music Video + PiP, offline Listening Recap Stories, a 5-band hardware equalizer with auto-headroom protection, Android Auto, Discord RPC, and Ed25519-signed in-app OTA updates.

> **Distribution Model (`v2.0.8+4029` Published Release):** Distributed via signed GitHub Releases (universal `app-release.apk` `85,667,627` bytes / `~81.7 MiB`, split-ABI `arm64-v8a` / `armeabi-v7a` / `x86_64` APKs with unified `versionCode=4029`, and `app-release.aab`, tag [`v2.0.8`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.8)) using application ID `com.example.paws_music` with live Ed25519-signed in-app OTA updates ([`update/manifest.json`](update/manifest.json)). Release builds enforce **R8 code/resource shrinking**, **ART Startup Baseline Profiles**, pinned signing certificate parity in CI, and mandatory OTA manifest expiry (`expiresAt <= 90` days).

---

## ✨ Key Features

### 🎵 Synced YouTube Music Discovery, Two-Way Sync & Hardened Stream Proxy
- **Unified Home, New & Hybrid Radio Feeds**:
  - **Home** (`/`), **New** (`/explore` via `FEmusic_new_releases` + `FEmusic_charts`), and **Hybrid Radio** (`/radio` via `FEmusic_moods_and_genres` + built-in/custom Live Internet Radio with a quick `Live Radio` / `Đài trực tiếp` jump chip) share a single InnerTube shelf engine ([`ytm_feed_widgets.dart`](lib/widgets/ytm_feed_widgets.dart)) supporting signed-in and anonymous browsing, `hl`/`gl` locale + `US` fallback, pull-to-refresh, `syncIfStale`, and scroll-to-collapse `_CompactFloatingDock`.
  - Isolated `ytmSearchResultsProvider` ensures Search queries never contaminate `New` or `Radio` feeds.
- **Encrypted Google WebView Auth & Channel Switching**: Sign in natively through [`YouTubeLoginActivity`](android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt) (`com.example.paws_music/ytm_auth`), immediately purging transient WebView cookies, `WebStorage`, cache, and history after extraction (`clearWebViewArtifacts()`), while persisting credentials encrypted via [`SecureSessionStore`](android/app/src/main/kotlin/com/example/paws_music/SecureSessionStore.kt) (`AndroidKeyStore` AES-256-GCM). Supports Brand/Personal channel switching and cookie sign-in.
- **Two-Way Sync, Native JS Challenge Solver & Studio Counterparts**: Sync likes, playlist create/edit/delete/reorder, listening history/watchtime (`YouTubeWatchtimeReporter`), cross-device `ServerQueue` handoff, MV → studio audio (`ATV`) counterpart swapping (`YouTubeSongCounterpartsService`), `Non-DRC` audio prioritization, and native `androidx.javascriptengine` challenge solving (`YouTubeChallengeSolver.kt`).
- **Token-Authenticated Backpressured Loopback Proxy**: [`YouTubeStreamProxy`](lib/core/services/youtube/youtube_stream_proxy.dart) serves both audio and in-place MP4 video streams over `127.0.0.1` guarded by an ephemeral 128-bit `?token=`, streaming bounded `Range` chunks with CDN failover, `response.flush()` backpressure, and automatic stream refresh on HTTP `403`/`503`.
- **Public Spotify Playlist Link Import (No Login)**: Paste any public Spotify playlist URL (no OAuth, no `sp_dc` cookie) to resolve tracks beyond the 100-track limit via Pathfinder GraphQL (`limit=343`) with Embed fallback, match against YouTube Music in 2 passes with variant guards & 2-tier deduplication, and import in the background (Pause/Resume/Cancel) into Paws local playlists or private YouTube Music playlists with `Keep synced`.
- **Diagnostic Privacy**: [`CrashReporter`](lib/core/services/diagnostics/crash_reporter.dart) scrubs primary and secondary session cookies and `X-Goog-*` headers before writing local diagnostics.

### 💎 Adaptive Liquid Glass UI, Material You & In-Place Music Video
- **Responsive Shell & Predictive Back**: [`AppShell`](lib/core/routes/app_router.dart) displays a frosted 5-tab pill navigation bar (`<600dp`, expanding `_CompactFloatingDock` on Home/New/Radio scroll) or a Material 3 `NavigationRail` (`>=600dp`, extended `>=840dp`), paired with Android Predictive Back (`enableOnBackInvokedCallback="true"`).
- **2-Column Landscape Player & In-Place Music Video + PiP**: [`PlayerScreen`](lib/screens/player/player_screen.dart) automatically switches to a 2-column landscape/tablet layout (`>=600dp` or compact landscape). For `ytm://` tracks, [`MusicVideoOverlay`](lib/screens/player/widgets/music_video_overlay.dart) plays muted, position-synced video via `YouTubeStreamProxy` + Android `SurfaceView` (`VideoViewType.platformView`) with automatic `360p` decoder fallback (verified on MediaTek Android 10 & Tensor Android 17) and **Picture-in-Picture** (`API 26+`).
- **DeviceTier Adaptive Glass & Material You Dynamic Color**: [`DeviceTierService`](lib/core/services/device/device_tier_service.dart) classifies devices into `flagship` (incl. 6GB+ flagship SoCs such as Pixel 6a Tensor), `midRange`, or `lowEnd` to throttle `BackdropFilter` cost automatically inside [`GlassContainer`](lib/widgets/glass_container.dart), alongside centered Liquid Glass `More` and `Add to Playlist` dialogs on `PlayerScreen` (`#1DB954` checkmarks across YTM & Local playlists), opt-in **Material You Dynamic Color** (Android 12+ wallpaper seed with `#1DB954` fallback), **Faster Glass** toggle, and an ART startup **Baseline Profile** (`baseline-prof.txt`).
- **Themes, Typography & Bilingual EN/VI**: Light, Dark, Pure Black OLED (`#000000`), and System themes using `AppSemanticColors` tokens, bundled **Google Sans** fonts ([`assets/fonts/`](assets/fonts/)), friendly EN/VI errors ([`UserFriendlyError`](lib/core/utils/user_friendly_error.dart)), and `>=48dp` interactive targets across `font_scale` up to `1.3x+`.

### 📝 Multi-Provider Lyrics, Lyric Cards & Offline Recap Stories
- **Multi-Provider Word-Synced Lyrics**: [`LyricsAggregatorService`](lib/core/services/lyrics/lyrics_aggregator_service.dart) queries **LyricsPlus** (with mirror) → **BetterLyrics** (TTML) → **SimpMusic Lyrics** (`videoId`) → **LRCLib** fallback, rejecting placeholder text via [`InstrumentalFilter`](lib/core/services/lyrics/instrumental_filter.dart). Supports offline romanization (`LyricsRomanizer`), batched translation (`LyricsTranslationService`), duet (`v2:`) & background vocal styling, per-output delay memory, and optional Bluetooth auto-compensation.
- **Shareable Lyric Cards & Live Notification Lyrics**: Long-press any lyric line to render and share a 3x PNG **Lyric Card** ([`LyricCardSheet`](lib/widgets/lyric_card_sheet.dart)); optionally stream the active lyric line into the Android Media Notification / Android Auto (`PawsAudioHandler.updateLiveLyricLine`).
- **Offline Listening Recap Stories & Stats**: [`ListeningRecapScreen`](lib/screens/statistics/listening_recap_screen.dart) turns local SQLite listening history into a 5-card swipeable story deck with PNG sharing, paired with a fully localized EN/VI [`StatisticsScreen`](lib/screens/statistics/statistics_screen.dart) and overlap-safe [`ListeningActivityChart`](lib/widgets/listening_activity_chart.dart).
- **Accurate 4-Field Credits Tab**: [`SongCreditsService`](lib/core/services/metadata/song_credits_service.dart) extracts embedded local tags and online metadata to display **Artist**, **Songwriter**, **Producer**, and **Music Data Provider (`311synd.`)**.

### 🎧 Audiophile Playback, DSP Headroom, Car & Social
- **Android MediaSession, Android Auto & Discord RPC**: Powered by `just_audio`, [`PawsAudioHandler`](lib/core/services/audio/paws_audio_handler.dart) (Android Auto browse tree + voice search), and `audio_session`, plus opt-in **Last.fm / ListenBrainz Scrobbling**, **Discord Rich Presence** (`DiscordRpcService`), and real-time **Jam ("Nghe cùng nhau")** rooms (`JamClient`, `jam_relay/`).
- **Unified Mixed-Source Crossfade & Smooth Ducking**: [`AudioPlayerService`](lib/core/services/audio/audio_player_service.dart) maintains a sliding gapless window, hardens bidirectional Local ↔ Stream crossfades (preserving `shuffleMode` and resetting envelope on pause/error), applies ~250ms cosine-eased AudioFocus ducking (preventing permanent 30% volume lock), and supports **Skip Silence**, **A-B Section Loop**, **SponsorBlock** SHA-256 hash-prefix auto-skip, and **ReplayGain** + **5-band EQ** auto-headroom clipping protection.
- **Speed, Pitch & Sleep Timer**: Independent Speed (`0.50x–2.00x`), Pitch, Reverb, presets (`Slowed + Reverb`, `Nightcore`, etc.), and [`SleepTimerService`](lib/core/services/audio/sleep_timer_service.dart).

### 📂 Offline Library, Scoped Storage & Native `sqlite3`
- **100% Native MediaStore Bridge (`ADR-002`)**: Retired `on_audio_query_pluse` and `sqlite3_flutter_libs: ^0.6.0+eol`. [`MusicLibraryService`](lib/core/services/music/music_library_service.dart) scans local audio exclusively through hardened `com.example.paws_music/media_scanner` in [`MainActivity.kt`](android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt) (`API 26–37`), supporting `MP3`, `AAC`, `M4A`, `OGG`, `OPUS`, `FLAC`, and `WAV`, plus **Smart Auto-Downloads**, **Pin/Reorder Playlists**, **Songs Multi-Select**, **Playlist Remove Undo**, and **Search Top Result**.
- **Background Drift v4 Database (`sqlite3` Native Assets)**: [`AppDatabase`](lib/core/services/database/app_database.dart) (`schemaVersion: 4`, `NativeDatabase.createInBackground`) bundles `libsqlite3.so` via Dart Native Assets across `arm64-v8a`, `armeabi-v7a`, and `x86_64`, paired with normalized B-tree indexed metadata tags, Backup `v3`, compact v2 queue persistence, and SQL pagination/aggregations.
- **Fast Chunked Offline Downloads, `1200×1200` HD Artwork & Duration Backfill**: App-scoped `DownloadProgressNotifier` downloads `googlevideo.com` streams using bounded `1 MB` `Range` chunks that survive leaving screens, fetches true 1:1 `1200×1200` `yt3.googleusercontent.com` square covers via `WEB_REMIX` (with automatic live-cache upgrade of existing downloads and aspect-ratio-safe `ArtworkImage` decoding), and backfills missing `0:00` offline durations via Android `MediaMetadataRetriever` and playback sync.

### 🔐 Ed25519 Signed In-App OTA Updates (`Stage 2 Active`)
- **Mandatory Ed25519 Signature & Expiry**: [`AppUpdateService`](lib/core/services/update/app_update_service.dart) and [`Ed25519ManifestVerifier`](lib/core/services/update/ota_manifest_verifier.dart) validate [`update/manifest.json`](update/manifest.json) over allowlisted GitHub HTTPS URLs (`requireExpiresAt: true`, `<= 90` days UTC), enforcing monotonic `maxSeenVersionCode` anti-downgrade, `Isolate` SHA-256 verification, and native APK cert parity before launching `FileProvider` install.
- **Offline Signing CLI**: [`tool/sign_ota_manifest.dart`](tool/sign_ota_manifest.dart) generates keys, signs manifests, and verifies signatures outside Git.

---

## 🏗️ Architecture & Project Layout

```mermaid
flowchart TB
    subgraph UI["Presentation Layer (Adaptive Material 3 + Liquid Glass + Material You)"]
        Router["GoRouter & AppShell (Bottom Pill / NavigationRail + DownloadProgressPill + MiniPlayer)"]
        Screens["Screens: Home, New, Radio (Hybrid), Library, Search, Player (2-Col + Video/PiP), Recap, Stats, Settings"]
        Widgets["Widgets: GlassContainer (DeviceTier), ytm_feed_widgets, LyricCardSheet, ArtworkImage, ListeningActivityChart"]
    end

    subgraph State["State Layer (Flutter Riverpod 3)"]
        Providers["Providers: player, online_music (isolated search/feeds), device_tier, download_progress, library, discovery, lyrics, jam, update"]
    end

    subgraph Domain["Repositories & Core Services"]
        Repos["Repositories: Song, Album, Artist, Playlist, SmartPlaylist, History, Lyrics, Settings"]
        AudioSvc["AudioPlayerService + PawsAudioHandler (Android Auto + Live Lyrics) + EQ + ReplayGain + SleepTimer"]
        YtmSvc["YouTubeBackend + InnerTubeService + MusicService (Audio/Video) + ChallengeSolver + Counterparts + SponsorBlock + StreamProxy"]
        OtherSvc["DeviceTierService, MusicLibraryService (Native), LyricsAggregator + InstrumentalFilter + Romanizer, Scrobble, DiscordRPC, Jam, AppUpdateService"]
    end

    subgraph DataNative["Persistence, Network & Android Native"]
        DB["Drift SQLite v4 (sqlite3 Native Assets) + SharedPreferences + Encrypted Secure Storage"]
        Net["YouTube Music / CDN / LyricsPlus / BetterLyrics / SimpMusic / LrcLib / SponsorBlock / GitHub OTA"]
        Native["MainActivity.kt (media_scanner, device_info, PiP, app_updater, ytm_auth), YouTubeLoginActivity, YouTubeChallengeSolver, AudioEffectsManager, MediaArtworkHelper, SecureSessionStore"]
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
│   ├── android-ci.yml                        # Analyze, Flutter tests, coverage gate, Debug APK, Gradle tests & signing guard
│   ├── android-release.yml                   # Signed R8 universal + split-ABI APKs & AAB release, cert SHA-256 pinning
│   └── docs-policy.yml                       # Production documentation allowlist & Markdown link check
├── .githooks/
│   ├── pre-commit                            # Blocks staging non-production docs or broken links
│   └── pre-push                              # Blocks pushing commits containing unauthorized documentation
├── android/app/
│   ├── build.gradle.kts                      # minSdk 26, compileSdk 37, R8 shrink, fail-closed signing, JS engine
│   ├── proguard-rules.pro                    # Keep rules for Drift/SQLite, javascriptengine, audio/video plugins
│   └── src/main/
│       ├── AndroidManifest.xml               # Predictive Back, PiP, Android Auto, FileProvider, AudioService
│       ├── assets/ejs/                       # Bundled YouTube JS challenge solver scripts
│       ├── baseline-prof.txt                 # ART startup baseline profile
│       └── kotlin/com/example/paws_music/
│           ├── MainActivity.kt               # Channels: media_scanner, device_info (Tier/Audio/MaterialYou/PiP), app_updater, ytm_auth
│           ├── YouTubeLoginActivity.kt       # WebView Google login with cookie/storage purge
│           ├── YouTubeChallengeSolver.kt     # Sandboxed V8/JS challenge evaluation
│           ├── AudioEffectsManager.kt        # BassBoost, Virtualizer, PresetReverb
│           ├── MediaArtworkHelper.kt         # content:// artwork loader
│           └── SecureSessionStore.kt         # AndroidKeyStore AES-256-GCM session storage
├── assets/
│   ├── fonts/                                # Bundled GoogleSans-{Regular,Italic,Medium,SemiBold,Bold}.ttf
│   └── images/app_logo.png                   # Pawse icon
├── docs/
│   ├── IN_APP_UPDATE_GUIDE.md                # Ed25519 OTA architecture, signing CLI, key rotation & rollback SOP
│   └── decisions/                            # Architecture Decision Records (ADR-001, ADR-002)
├── jam_relay/                                # Cloudflare Workers / Durable Objects relay for Jam sessions
├── lib/
│   ├── main.dart                             # CrashReporter, ImageCache bounds, PawsMediaSessionService.init
│   ├── app.dart                              # Material You dynamic theming, handoff guard, MaterialApp.router
│   ├── core/
│   │   ├── constants/app_constants.dart      # AppConstants (2.0.8+4029) & AppRoutes
│   │   ├── l10n/app_strings.dart             # Bilingual EN / VI strings
│   │   ├── routes/app_router.dart            # GoRouter, adaptive AppShell (Pill / NavigationRail)
│   │   ├── services/                         # audio, backup, database, device, diagnostics, discord, jam, lyrics, media, metadata, music, scrobble, update, youtube
│   │   ├── theme/app_theme.dart              # Material 3 Light, Dark, OLED & dynamic seed themes
│   │   └── utils/                            # UserFriendlyError & shared helpers
│   ├── models/                               # Domain models
│   ├── providers/                            # Riverpod 3 providers (feeds, search, device_tier, download_progress, etc.)
│   ├── repositories/                         # Drift & settings repositories
│   ├── screens/                              # Home, Explore (New), Radio, Library, Search, Player (+ Video), Recap, Stats, Settings
│   └── widgets/                              # GlassContainer, ytm_feed_widgets, LyricCardSheet, DownloadProgressPill, MiniPlayer, etc.
├── scripts/ci/
│   ├── check_coverage.py                     # LCOV line coverage threshold gate (>= 60%)
│   ├── check_docs_policy.py                  # Strict Production Documentation allowlist & link checker
│   └── install_git_hooks.py                  # Local pre-commit & pre-push hook installer
├── test/                                     # 81 Dart test files (936 tests passing for v2.0.8+4029)
├── tool/sign_ota_manifest.dart               # Offline Ed25519 OTA manifest signing & verification CLI
├── update/manifest.json                      # Live Ed25519-signed OTA manifest (expiresAt <= 90d)
└── pubspec.yaml                              # Dependencies, version (2.0.8+4029), assets & GoogleSans font config
```

---

## 🛠️ Development & Verification

Verified CI baseline for `v2.0.8+4029` (`Android CI` [`#52943942888`](https://github.com/quocdv-cat/paws_music/actions/runs/52943942888), `Android Integration Tests (API 34)` [`#52943943077`](https://github.com/quocdv-cat/paws_music/actions/runs/52943943077), `Production Docs Policy` [`#52943942843`](https://github.com/quocdv-cat/paws_music/actions/runs/52943942843), `Android Release` [`#52943987818`](https://github.com/quocdv-cat/paws_music/actions/runs/52943987818)): **0** analyzer issues, **936** Flutter tests passing across **81** `*_test.dart` files (**72.47%** line coverage vs `60%` gate), **112** native Kotlin JUnit tests across **11** suites (`:app:testDebugUnitTest` BUILD SUCCESSFUL), **22** Python CI script unit tests under `scripts/ci/`, and **9/9** Android Emulator (API 34) integration test flows.

```powershell
# Static analysis
flutter analyze --no-pub

# Run full Flutter test suite with coverage
flutter test --no-pub --coverage -j 2
python scripts/ci/check_coverage.py coverage/lcov.info

# Run native Android Kotlin/Java unit tests
cd android; .\gradlew.bat :app:testDebugUnitTest; cd ..

# Run Android emulator integration smoke test
flutter test integration_test/app_smoke_test.dart -d <emulator-id>

# Build signed universal + split-ABI release APKs and AAB
flutter build apk --release
flutter build apk --release --split-per-abi
flutter build appbundle --release

# Verify live OTA manifest signature and 90-day expiry locally
dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01
```

---

## 📚 Production Documentation

This repository enforces a strict **Production Documentation Allowlist** via CI and Git hooks (see [`CONTRIBUTING.md`](CONTRIBUTING.md#5-production-documentation-policy-strict-allowlist)). Only the following production documents are permitted:

- **[CHANGELOG.md](CHANGELOG.md)** — Release history (`v1.1.0` – `v2.0.8+4029`) and `[Unreleased]` tracking
- **[CONTRIBUTING.md](CONTRIBUTING.md)** — Development setup, PR workflow, testing, security restrictions, and documentation policy
- **[In-App Update & Key Governance Guide](docs/IN_APP_UPDATE_GUIDE.md)** — Ed25519 OTA architecture, signing CLI, key rotation/revocation, and rollback SOP
- **[ADR-001: Application Identity](docs/decisions/ADR-001-APPLICATION-IDENTITY.md)** — Package ID decision (`com.example.paws_music`) and GitHub APK vs Google Play Store policy boundaries
- **[ADR-002: Dependency & Toolchain Strategy](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md)** — Dependency retirements (`on_audio_query_pluse`, `sqlite3_flutter_libs`), `youtube_explode_dart`, and Android AGP/`compileSdk` alignment
