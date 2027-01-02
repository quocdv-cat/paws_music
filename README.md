<div align="center">
  <img src="assets/images/app_logo.png" alt="Pawse Logo" width="112" height="112" />
  <h1>Pawse</h1>
  <p>
    <strong>Offline &amp; YouTube Music Player for Android</strong><br />
    Liquid Glass OLED · Material You · Spotify Playlist Import · Synced Lyrics &amp; Video PiP · Ed25519 OTA Updates
  </p>

  <p>
    <a href="https://github.com/quocdv-cat/pawse/actions/workflows/android-ci.yml"><img src="https://github.com/quocdv-cat/pawse/actions/workflows/android-ci.yml/badge.svg?branch=main" alt="Android CI" /></a>
    <a href="https://github.com/quocdv-cat/pawse/releases/tag/v2.2.0"><img src="https://img.shields.io/badge/release-v2.2.0%2B4033-1DB954?style=flat-square" alt="Release v2.2.0+4033" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPLv3-blue.svg" alt="License: GPL v3" /></a>
    <img src="https://img.shields.io/badge/Flutter-3.44.8%20%7C%20Dart%20%5E3.12.2-0175C2?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.44.8 and Dart ^3.12.2" />
    <img src="https://img.shields.io/badge/Android-minSdk%2026%20%7C%20compileSdk%2037-3DDC84?style=flat-square&logo=android&logoColor=black" alt="Android minSdk 26, compileSdk 37" />
    <img src="https://img.shields.io/badge/Data-SQLite%20v4%20%2B%20Backup%20v3-0A0A0D?style=flat-square" alt="SQLite v4 and Backup v3" />
    <img src="https://img.shields.io/badge/OTA-Ed25519%20Signed%20(%E2%89%A490d)-6366F1?style=flat-square" alt="Ed25519 Signed OTA" />
    <img src="https://img.shields.io/badge/i18n-EN%20%7C%20VI-4ADE80?style=flat-square" alt="English and Vietnamese" />
  </p>
</div>

---

**Pawse** is a hybrid offline and YouTube Music player for Android built with **Flutter**, **Riverpod 3**, **Drift v3 (`sqlite3` Native Assets)**, **`just_audio`**, **`video_player`**, and **`audio_service`**. Designed around a dark-OLED **DeviceTier-aware Liquid Glass** aesthetic with opt-in **Material You Dynamic Color**, bundled **Google Sans** typography, and full **English / Vietnamese** localization, Pawse unifies local MediaStore audio, authenticated YouTube Music streaming, no-login public Spotify playlist import, live hybrid Radio, word-synced multi-provider lyrics with shareable Lyric Cards, in-place Music Video + PiP, offline Listening Recap Stories, a 5-band hardware equalizer with auto-headroom protection, Android Auto, Discord RPC, and Ed25519-signed in-app OTA updates.

> **Application Identity & Distribution (`v2.2.0+4033`, `quocdv-cat/pawse`):** Per [`ADR-001`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md), Pawse (formerly *Paws Music*) permanently retains Android `applicationId` `com.example.paws_music`, Dart package name `paws_music`, SQLite database `paws_music.sqlite`, and its pinned RSA-2048 signing certificate so existing installs upgrade in place with zero data loss following the repository migration from `quocdv-cat/paws_music` to [`quocdv-cat/pawse`](https://github.com/quocdv-cat/pawse). Signed [GitHub Releases](https://github.com/quocdv-cat/pawse/releases) ([`Pawse v2.2.0`](https://github.com/quocdv-cat/pawse/releases/tag/v2.2.0), tag `v2.2.0` @ `95f71c7`, `Android Release` [`#53276359750`](https://github.com/quocdv-cat/pawse/actions/runs/53276359750)) ship the universal `app-release.apk` (`87,060,971` bytes / `~83.0 MiB`, `sha256: fba046525a8896b8a2ea8525d809cdacdf57fc3092f194a35879398d12faabaf`), split-ABI APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) with unified `versionCode=4033`, `app-release.aab`, and live Ed25519-signed OTA metadata ([`update/manifest.json`](update/manifest.json), `expiresAt: 2027-04-02T00:00:00Z`) with R8 shrinking, ART Startup Baseline Profiles, and mandatory `expiresAt <= 90` days.

---

## ✨ Key Features

### 💎 Adaptive Liquid Glass OLED, Material You & In-Place Music Video
- **DeviceTier Adaptive Glass & OLED Themes**: [`DeviceTierService`](lib/core/services/device/device_tier_service.dart) classifies devices into `flagship`, `midRange`, or `lowEnd` to scale `BackdropFilter` cost automatically inside [`GlassContainer`](lib/widgets/glass_container.dart), alongside Light, Dark, Pure Black OLED (`#000000`), and System themes, opt-in **Material You Dynamic Color** (Android 12+), a **Faster Glass** toggle, bundled **Google Sans** fonts ([`assets/fonts/`](assets/fonts/)), EN/VI localization ([`app_strings.dart`](lib/core/l10n/app_strings.dart)), friendly errors ([`UserFriendlyError`](lib/core/utils/user_friendly_error.dart)), and an ART startup **Baseline Profile** ([`baseline-prof.txt`](android/app/src/main/baseline-prof.txt)).
- **Responsive Shell & 2-Column Landscape Player + PiP**: [`AppShell`](lib/core/routes/app_router.dart) adapts between a frosted 5-tab pill bar (`<600dp`, scroll-to-collapse dock on Home/New/Radio) and a Material 3 `NavigationRail` (`>=600dp`, extended `>=840dp`) with Android Predictive Back. [`PlayerScreen`](lib/screens/player/player_screen.dart) switches to a 2-column layout on landscape/tablet screens, while [`MusicVideoOverlay`](lib/screens/player/widgets/music_video_overlay.dart) plays synced in-place MP4 video via `SurfaceView` with `360p` decoder fallback and **Picture-in-Picture** (`API 26+`).

### 🎵 YouTube Music Discovery, Two-Way Sync & Public Spotify Playlist Import
- **Unified Home, New & Hybrid Radio Feeds**: Home (`/`), New (`/explore`), and Hybrid Radio (`/radio`, combining YouTube Music moods/genres with Live Internet Radio) share one InnerTube shelf engine ([`ytm_feed_widgets.dart`](lib/widgets/ytm_feed_widgets.dart)) with signed-in & anonymous browsing, `hl`/`gl` locale fallback, and isolated `ytmSearchResultsProvider` search state.
- **Public Spotify Playlist Link Import (No Login)**: Paste any public Spotify playlist URL (no OAuth, no `sp_dc` cookie) via [`lib/core/services/spotify/`](lib/core/services/spotify/) and [`SpotifyTransferScreen`](lib/screens/spotify_transfer/spotify_transfer_screen.dart) to resolve playlists beyond the 100-track cap using Pathfinder GraphQL (`limit=343`) with Embed fallback, match against YouTube Music in 2 passes with variant guards & 2-tier deduplication, and import in the background (Pause/Resume/Cancel) into Pawse local playlists or private YouTube Music playlists with one-tap `Keep synced`.
- **Hardened Google Auth, Native JS Solver & Loopback Stream Proxy**: [`YouTubeLoginActivity`](android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt) purges transient WebView cookies/storage/cache immediately after login and persists credentials with `AndroidKeyStore` AES-256-GCM ([`SecureSessionStore`](android/app/src/main/kotlin/com/example/paws_music/SecureSessionStore.kt)). Two-way likes/playlists/history sync, studio `ATV` counterparts, `Non-DRC` audio prioritization, sandboxed V8 challenge solving ([`YouTubeChallengeSolver`](android/app/src/main/kotlin/com/example/paws_music/YouTubeChallengeSolver.kt)), and a token-authenticated backpressured `127.0.0.1` [`YouTubeStreamProxy`](lib/core/services/youtube/youtube_stream_proxy.dart) keep streaming resilient, while [`CrashReporter`](lib/core/services/diagnostics/crash_reporter.dart) scrubs session cookies and `X-Goog-*` headers.

### 📂 Offline Library, SQLite v4 & Backup v3
- **100% Native Android MediaStore Bridge ([`ADR-002`](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md))**: [`MusicLibraryService`](lib/core/services/music/music_library_service.dart) scans local `MP3`, `AAC`, `M4A`, `OGG`, `OPUS`, `FLAC`, and `WAV` audio exclusively through hardened `com.example.paws_music/media_scanner` in [`MainActivity.kt`](android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt) (`API 26–37`), paired with Smart Auto-Downloads, Pin/Reorder Playlists, Songs Multi-Select, and Search Top Result.
- **Drift v3 + `sqlite3` Native Assets (`schemaVersion: 4`) & Backup v3**: [`AppDatabase`](lib/core/services/database/app_database.dart) runs on a background isolate bundling `libsqlite3.so` across `arm64-v8a`, `armeabi-v7a`, and `x86_64`, with normalized B-tree indexed metadata tags, SQL pagination/aggregations, compact v2 queue persistence, and full JSON Backup/Restore `v3` ([`BackupService`](lib/core/services/backup/backup_service.dart)).
- **Chunked Offline Downloads & `1200×1200` HD Artwork**: App-scoped `DownloadProgressNotifier` downloads streams in bounded `1 MB` `Range` chunks that survive screen navigation, fetches square `1200×1200` covers via `WEB_REMIX`, and backfills missing offline durations via `MediaMetadataRetriever`.

### 📝 Synced Lyrics, Lyric Cards, Recap Stories & Audiophile Playback
- **Multi-Provider Word-Synced Lyrics & Credits**: [`LyricsAggregatorService`](lib/core/services/lyrics/lyrics_aggregator_service.dart) cascades **LyricsPlus** → **BetterLyrics** (TTML) → **SimpMusic** → **LRCLib** with [`InstrumentalFilter`](lib/core/services/lyrics/instrumental_filter.dart), offline romanization, batched translation, duet/background styling, 3x PNG **Lyric Cards** ([`LyricCardSheet`](lib/widgets/lyric_card_sheet.dart)), live notification/Android Auto lyrics, 5-card offline **Listening Recap Stories** ([`ListeningRecapScreen`](lib/screens/statistics/listening_recap_screen.dart)), localized [`StatisticsScreen`](lib/screens/statistics/statistics_screen.dart), and 4-field [`SongCreditsService`](lib/core/services/metadata/song_credits_service.dart).
- **Audiophile Engine, Car & Social**: [`AudioPlayerService`](lib/core/services/audio/audio_player_service.dart) and [`PawsAudioHandler`](lib/core/services/audio/paws_audio_handler.dart) deliver sliding gapless playback, bidirectional Local ↔ Stream crossfade, ~250ms cosine-eased AudioFocus ducking, Skip Silence, A-B Loop, SponsorBlock auto-skip, ReplayGain + 5-band EQ headroom clipping protection, Speed/Pitch/Reverb, [`SleepTimerService`](lib/core/services/audio/sleep_timer_service.dart), Android Auto, Last.fm/ListenBrainz scrobbling, Discord RPC, and real-time **Jam** rooms (`jam_relay/`).

### 🔐 Ed25519-Signed In-App OTA Updates (`Stage 2 Active`)
- **Fail-Closed Cryptographic Verification & Dual-Repo Compatibility**: [`AppUpdateService`](lib/core/services/update/app_update_service.dart) and [`Ed25519ManifestVerifier`](lib/core/services/update/ota_manifest_verifier.dart) fetch [`update/manifest.json`](update/manifest.json) directly from `quocdv-cat/pawse` while retaining dual-allowlisted HTTPS GitHub URLs (`quocdv-cat/pawse` + `quocdv-cat/paws_music`, documented in [`IN_APP_UPDATE_GUIDE.md`](docs/IN_APP_UPDATE_GUIDE.md)) for seamless bridge upgrades, with mandatory `expiresAt <= 90` days UTC, monotonic `maxSeenVersionCode` anti-downgrade, `Isolate` SHA-256 checksums, and native APK signature parity ([`ApkSignatureVerifier.kt`](android/app/src/main/kotlin/com/example/paws_music/ApkSignatureVerifier.kt)) before invoking `FileProvider` install.
- **Offline Signing CLI**: [`tool/sign_ota_manifest.dart`](tool/sign_ota_manifest.dart) generates Ed25519 keys, signs manifests, and verifies signatures strictly outside Git.

---

## 🏗️ Architecture & Project Layout

```mermaid
flowchart TB
    subgraph UI["Presentation Layer (Material 3 + Liquid Glass OLED + Material You)"]
        Router["GoRouter & AppShell (Bottom Pill / NavigationRail + MiniPlayer)"]
        Screens["Screens: Home, New, Radio, Library, Search, Spotify Transfer, Player (2-Col + Video/PiP), Recap, Stats, Settings"]
        Widgets["Widgets: GlassContainer, ytm_feed_widgets, LyricCardSheet, ArtworkImage, ListeningActivityChart"]
    end

    subgraph State["State Layer (Flutter Riverpod 3)"]
        Providers["Providers: player, online_music, spotify_transfer, device_tier, download_progress, library, discovery, lyrics, jam, update"]
    end

    subgraph Domain["Repositories & Core Services"]
        Repos["Repositories: Song, Album, Artist, Playlist, SmartPlaylist, History, Lyrics, Settings"]
        AudioSvc["AudioPlayerService + PawsAudioHandler (Android Auto + Live Lyrics) + EQ + ReplayGain + SleepTimer"]
        YtmSvc["YouTubeBackend + InnerTube + ChallengeSolver + Counterparts + SponsorBlock + StreamProxy + SpotifyTransfer"]
        OtherSvc["DeviceTier, MusicLibrary (Native), Backup v3, LyricsAggregator, Scrobble, DiscordRPC, Jam, AppUpdateService"]
    end

    subgraph DataNative["Persistence, Network & Android Native"]
        DB["Drift SQLite v4 (sqlite3 Native Assets) + SharedPreferences + AndroidKeyStore"]
        Net["YouTube Music / Spotify Public / Lyrics Providers / SponsorBlock / GitHub OTA"]
        Native["MainActivity + PawsEngineServicesPlugin + PawsMediaSessionBridge + ApkSignatureVerifier + NetworkHandoffMonitor + YouTubeLoginActivity + YouTubeChallengeSolver + AudioEffectsManager + MediaArtworkHelper + SecureSessionStore"]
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
pawse/                                        # GitHub repo: quocdv-cat/pawse (formerly quocdv-cat/paws_music)
├── .github/workflows/
│   ├── android-ci.yml                        # Analyze, Flutter tests, coverage gate, Debug APK, Gradle tests & signing guard
│   ├── android-integration-test.yml          # Android Emulator (API 34) integration smoke tests
│   ├── android-release.yml                   # Signed R8 universal + split-ABI APKs & AAB release, cert SHA-256 pinning
│   └── docs-policy.yml                       # Production documentation allowlist & Markdown link check
├── .githooks/
│   ├── pre-commit                            # Blocks staging non-production docs or broken links
│   └── pre-push                              # Blocks pushing commits containing unauthorized documentation
├── android/app/
│   ├── build.gradle.kts                      # minSdk 26, compileSdk 37, R8 shrink, unified versionCode, fail-closed signing
│   ├── proguard-rules.pro                    # Keep rules for Drift/SQLite, javascriptengine, audio/video plugins
│   └── src/
│       ├── main/
│       │   ├── AndroidManifest.xml           # Launcher label "Pawse", Predictive Back, PiP, Android Auto, FileProvider
│       │   ├── assets/ejs/                   # Bundled YouTube JS challenge solver scripts
│       │   ├── baseline-prof.txt             # ART startup baseline profile
│       │   └── kotlin/com/example/paws_music/
│       │       ├── ApkSignatureVerifier.kt   # Native APK package & signing-cert SHA-256 parity verifier
│       │       ├── AudioEffectsManager.kt    # BassBoost, Virtualizer, PresetReverb
│       │       ├── MainActivity.kt           # Activity host, MediaStore scanner, PiP, app_updater & ytm_auth channels
│       │       ├── MediaArtworkHelper.kt     # content:// artwork loader
│       │       ├── NetworkHandoffMonitor.kt  # Wi-Fi / cellular network handoff event channel
│       │       ├── PawsEngineServicesPlugin.kt # Background-safe FlutterEngine native service plugin registration
│       │       ├── PawsMediaSessionBridge.kt # Android MediaSession / notification bridge
│       │       ├── SecureSessionStore.kt     # AndroidKeyStore AES-256-GCM session storage
│       │       ├── YouTubeChallengeSolver.kt # Sandboxed V8/JS challenge evaluation
│       │       └── YouTubeLoginActivity.kt   # WebView Google login with cookie/storage purge
│       └── test/kotlin/com/example/paws_music/ # 13 Kotlin JUnit test suites (130 unit tests)
├── assets/
│   ├── fonts/                                # Bundled GoogleSans-{Regular,Italic,Medium,SemiBold,Bold}.ttf
│   └── images/app_logo.png                   # Pawse icon
├── docs/
│   ├── IN_APP_UPDATE_GUIDE.md                # Ed25519 OTA architecture, signing CLI, key rotation & rollback SOP
│   └── decisions/                            # Architecture Decision Records (ADR-001, ADR-002)
├── integration_test/
│   ├── app_smoke_test.dart                   # End-to-end Android emulator smoke flows
│   └── helpers/integration_test_harness.dart # Integration test bootstrap & fakes
├── jam_relay/                                # Cloudflare Workers / Durable Objects relay for Jam sessions
├── lib/
│   ├── main.dart                             # CrashReporter, ImageCache bounds, PawsMediaSessionService.init
│   ├── app.dart                              # Material You dynamic theming, handoff guard, MaterialApp.router
│   ├── core/
│   │   ├── constants/app_constants.dart      # AppConstants (2.2.0+4033) & AppRoutes
│   │   ├── l10n/app_strings.dart             # Bilingual EN / VI strings
│   │   ├── routes/app_router.dart            # GoRouter, adaptive AppShell (Pill / NavigationRail)
│   │   ├── services/                         # audio, backup, database, device, diagnostics, discord, jam, lyrics, media, metadata, music, scrobble, spotify, update, youtube
│   │   ├── theme/app_theme.dart              # Material 3 Light, Dark, OLED & dynamic seed themes
│   │   └── utils/                            # UserFriendlyError & shared helpers
│   ├── models/                               # Domain models
│   ├── providers/                            # Riverpod 3 providers (feeds, search, spotify_transfer_provider.dart, device_tier, download_progress, etc.)
│   ├── repositories/                         # Drift & settings repositories
│   ├── screens/                              # Home, Explore, Radio, Library, Search, spotify_transfer/, Player (+ Video), Recap, Stats, Settings
│   └── widgets/                              # GlassContainer, ytm_feed_widgets, LyricCardSheet, DownloadProgressPill, MiniPlayer, etc.
├── scripts/ci/
│   ├── check_coverage.py                     # LCOV line coverage threshold gate (>= 60%)
│   ├── check_docs_policy.py                  # Strict Production Documentation allowlist & link checker
│   ├── check_ota_manifest_parity.py          # Release APK <-> update/manifest.json SHA-256/size/versionCode guard
│   ├── install_git_hooks.py                  # Local pre-commit & pre-push hook installer
│   ├── run_android_integration_tests.sh      # Emulator integration test runner
│   └── test_check_{coverage,docs_policy,ota_manifest_parity}.py # 22 Python CI script unit tests
├── test/                                     # 87 *_test.dart suites + 2 helpers in test/helpers/ (89 files; 1,010 tests, 73.82% coverage)
├── tool/sign_ota_manifest.dart               # Offline Ed25519 OTA manifest signing & verification CLI
├── update/manifest.json                      # Live Ed25519-signed OTA manifest (expiresAt <= 90d)
└── pubspec.yaml                              # Dependencies, version (2.2.0+4033), assets & GoogleSans font config
```

---

## 🛠️ Build, Test & Verify

Verified CI baseline for `v2.2.0+4033` (`95f71c7`, `Android CI` [`#53275449750`](https://github.com/quocdv-cat/pawse/actions/runs/53275449750), `Android Integration Tests (API 34)` [`#53275449747`](https://github.com/quocdv-cat/pawse/actions/runs/53275449747), `Production Docs Policy` [`#53275449738`](https://github.com/quocdv-cat/pawse/actions/runs/53275449738), `Android Release` [`#53276359750`](https://github.com/quocdv-cat/pawse/actions/runs/53276359750)): **0** analyzer issues, **1,010** Flutter tests passing across **87** `*_test.dart` suites (**73.82%** line coverage in CI / **73.81%** in Release vs `60%` gate), **130** native Kotlin JUnit tests across **13** suites (`:app:testDebugUnitTest`), **22** Python CI script unit tests under `scripts/ci/`, and **9/9** Android Emulator (API 34) integration flows.

```powershell
# Clone repository (download pre-built APKs from https://github.com/quocdv-cat/pawse/releases)
git clone https://github.com/quocdv-cat/pawse.git
cd pawse

# Static analysis & Production Documentation policy
flutter analyze --no-pub
python scripts/ci/check_docs_policy.py --mode repo --check-links
python -m unittest discover -s scripts/ci -p "test_*.py" -v

# Flutter unit/widget tests & coverage gate (>= 60%)
flutter test --no-pub --coverage -j 2
python scripts/ci/check_coverage.py --lcov coverage/lcov.info --threshold 60

# Native Android Kotlin JUnit tests (13 suites / 130 tests)
cd android; .\gradlew.bat :app:testDebugUnitTest; cd ..

# Android emulator integration smoke test
flutter test integration_test/app_smoke_test.dart -d <emulator-id>

# Signed release builds (universal APK, split-ABI APKs, AAB)
flutter build apk --release
flutter build apk --release --split-per-abi
flutter build appbundle --release

# Verify live Ed25519 OTA manifest signature & 90-day expiry
dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01
```

---

## 📚 Production Documentation

This repository enforces a strict **6-file Production Documentation Allowlist** via CI and Git hooks (see [`CONTRIBUTING.md`](CONTRIBUTING.md#5-production-documentation-policy-strict-allowlist)):

- **[CHANGELOG.md](CHANGELOG.md)** — Release history (`v1.1.0` – `v2.2.0+4033`) and `[Unreleased]` tracking
- **[CONTRIBUTING.md](CONTRIBUTING.md)** — Development setup, PR workflow, testing, security restrictions, and documentation policy
- **[In-App Update & Key Governance Guide](docs/IN_APP_UPDATE_GUIDE.md)** — Ed25519 OTA architecture, signing CLI, key rotation/revocation, and rollback SOP
- **[ADR-001: Application Identity](docs/decisions/ADR-001-APPLICATION-IDENTITY.md)** — Immutable `com.example.paws_music` package ID decision and GitHub APK vs Google Play Store boundaries
- **[ADR-002: Dependency & Toolchain Strategy](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md)** — Native MediaStore & `sqlite3` Native Assets migration, `youtube_explode_dart`, and AGP/`compileSdk` alignment

---

## License

**Pawse** is licensed under the **GNU General Public License v3.0 (`GPL-3.0-only`)**.

Copyright (C) 2027 Đồng Văn Quốc (quocdv-cat)

This program is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License as published by the Free Software Foundation, version 3 of the License. See the [LICENSE](LICENSE) file for the full license text.
