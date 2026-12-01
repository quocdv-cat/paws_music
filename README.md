<div align="center">
  <img src="assets/images/app_logo.png" alt="Pawse Logo" width="112" height="112" />
  <h1>Pawse</h1>
  <p>
    <strong>Offline &amp; YouTube Music Player for Android</strong><br />
    Square Liquid Glass UI · Pure Black OLED · Synced Karaoke Lyrics · Audiophile Audio Engine
  </p>

  <p>
    <img src="https://img.shields.io/badge/version-1.5.0%2B8-1DB954?style=flat-square" alt="Version 1.5.0+8" />
    <img src="https://img.shields.io/badge/Flutter-3.44%2B-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter 3.44+" />
    <img src="https://img.shields.io/badge/Dart-%5E3.12.2-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart ^3.12.2" />
    <img src="https://img.shields.io/badge/Platform-Android%20(SDK%2037)-3DDC84?style=flat-square&logo=android&logoColor=black" alt="Android" />
    <img src="https://img.shields.io/badge/State-Riverpod%203%20%2B%20Drift-0A0A0D?style=flat-square" alt="Riverpod 3 and Drift" />
    <img src="https://img.shields.io/badge/i18n-EN%20%7C%20VI-4ADE80?style=flat-square" alt="English and Vietnamese" />
  </p>
</div>

---

**Pawse** (`com.example.paws_music`) is a hybrid offline and YouTube Music player built with **Flutter**, **Riverpod 3**, **Drift (SQLite)**, and **`just_audio`**. Designed around a dark-OLED **Square Liquid Glass** aesthetic with bundled **Google Sans** typography and full **English / Tiếng Việt** localization, it unifies local lossless device playback, authenticated YouTube Music streaming, live Radio, synced karaoke lyrics, a 5-band hardware equalizer, and SHA-256 verified in-app updates.

---

## ✨ Features

### 🎵 YouTube Music Integration & `VISIONOS` Stream Proxy
- **Direct Google WebView Login & Cookie Auth**: Sign in natively through [`YouTubeLoginActivity`](android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt) (`com.example.paws_music/ytm_auth` `MethodChannel`) or import a cookie session via [`YouTubeAuthService`](lib/core/services/youtube/youtube_auth_service.dart).
- **Authenticated InnerTube (`WEB_REMIX`)**: Fetches your YouTube Music profile, liked/user playlists, personalized Home picks, and `FEmusic_explore` feeds via [`YouTubeInnerTubeService`](lib/core/services/youtube/youtube_innertube_service.dart).
- **Smart Stream Resolution & Caching**: [`YouTubeBackend`](lib/core/services/youtube/youtube_backend.dart) coordinates TTL caching (15 min stream, 5 min feed, 10 min related tracks) and pre-fetching, while [`YouTubeMusicService`](lib/core/services/youtube/youtube_music_service.dart) resolves adaptive audio streams via the **`VISIONOS`** InnerTube player client first with multi-client fallback (`youtube_explode_dart`: `androidSdkless`, `android`, `ios`, `androidVr`, `tv`).
- **Local Loopback Stream Proxy**: [`YouTubeStreamProxy`](lib/core/services/youtube/youtube_stream_proxy.dart) runs a local `127.0.0.1` HTTP server that translates ExoPlayer requests into bounded `256 KB` HTTP `Range` chunks when upstream streams require proxy headers.
- **Selectable Quality & Offline Download**: Choose between `low`, `medium`, and `high` stream quality, launch Track Radio from related videos, or download tracks directly into your offline library.

### 💎 5-Tab Square Liquid Glass UI & Bento Settings
- **5-Tab Floating Pill Navigation**: [`AppShell`](lib/core/routes/app_router.dart) pairs an animated [`MiniPlayer`](lib/widgets/mini_player.dart) with a frosted [`GlassContainer`](lib/widgets/glass_container.dart) pill navigation bar across **5 tabs**:
  - **Home** (`/`) — Personalized listening picks, Continue Listening, Mood chips, and YouTube Music profile quick-sheet
  - **New** (`/explore`) — Albums & singles, horizontal Music Videos, and `FEmusic_explore` discovery
  - **Radio** (`/radio`) — Dedicated Radio hub featuring YouTube Music mood/artist mixes, live Internet Radio stations, and custom stream URLs
  - **Library** (`/library`) — Quick filters, in-place search, followed artists, local files, playlists, and 2-column square cards
  - **Search** (`/search`) — Unified local + YouTube Music search with filter pills and recent search chips
- **Square-Styled Core Screens**: Upgraded dark-OLED Square layouts for **Now Playing** (ambient artwork glow, circular controls, quick action strip), **Synced Lyrics**, **Equalizer**, **Queue**, and **Search**.
- **2-Column Bento Settings**: [`SettingsScreen`](lib/screens/settings/settings_screen.dart) organizes Playback, Equalizer, Liquid Glass, Storage & Backup, App Preferences, About, and In-App Updates in a 2-column Bento grid.
- **Themes, Typography & Localization**:
  - **Light** (`#F6F7FB`), **Dark** (`#0A0A0D`), **Pure Black OLED** (`#000000`), and **System** themes with customizable Liquid Glass backdrop blur and tint opacity
  - **Offline `GoogleSans` Font Family** (`Regular`, `Italic`, `Medium`, `SemiBold`, `Bold` bundled in [`assets/fonts/`](assets/fonts/))
  - **Bilingual EN / VI**: Instant switching between English and Tiếng Việt via [`AppStrings`](lib/core/l10n/app_strings.dart)

### 📂 Offline Library & MediaStore Scanner
- **Fast Native Android Scanner**: [`MusicLibraryService`](lib/core/services/music/music_library_service.dart) invokes the native `com.example.paws_music/media_scanner` channel in [`MainActivity`](android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt) with automatic fallback to `on_audio_query_pluse` and manual `file_picker` import.
- **Wide Format Support**: Scans and imports `MP3`, `AAC`, `M4A`, `OGG`, `OPUS`, `FLAC`, `WAV`, `AIFF`, and `ALAC`.
- **Drift SQLite Persistence**: [`AppDatabase`](lib/core/services/database/app_database.dart) (`schemaVersion: 2`) stores tracks (`MusicSongs`), custom `Playlists`, `PlaylistEntries`, `RecentlyPlayedHistory`, and `PlaybackPositions`.
- **Smart Playlists & Library Tools**: Automatic mixes (*Top 25 Most Played*, *Recently Added*, *Forgotten Gems*, *Favorites Mix*, *Long Tracks*), metadata tag editor, play history, listening statistics, and JSON backup/restore via [`BackupService`](lib/core/services/backup/backup_service.dart).

### 🎤 Synced Karaoke LRC Lyrics
- **Auto-Fetch & Local Cache**: [`LrcLibService`](lib/core/services/lyrics/lrclib_service.dart) queries `lrclib.net` (`/api/get` with `/api/search` fallback) and persists lyrics locally in Drift/repositories.
- **Enhanced LRC Karaoke**: [`LrcParser`](lib/core/services/lyrics/lrc_parser.dart) parses both standard `[mm:ss.xx]` line timestamps and `<mm:ss.xx>` word-by-word karaoke timings with binary-search line tracking.
- **Bluetooth Delay Offset & Tap-to-Sync**: Floating offset pill bar (`-500ms`, `-100ms`, `+100ms`, `+500ms`, tap to reset) for wireless audio latency compensation plus manual tap-to-sync timestamping.

### 🎧 Audiophile Playback Engine & Controls
- **Background & Audio Focus Engine**: Powered by `just_audio`, `just_audio_background`, and `audio_session` (`AudioServiceActivity`), automatically pausing on Bluetooth/headphone disconnection (`becomingNoisyEventStream`) or incoming audio interruptions.
- **5-Band Equalizer & Loudness Enhancer**: [`AudioPlayerService`](lib/core/services/audio/audio_player_service.dart) builds an Android `AudioPipeline` with `AndroidEqualizer` (`60 Hz`, `230 Hz`, `910 Hz`, `3.6 kHz`, `14 kHz` from `-10 dB` to `+10 dB`), 9 presets (`Normal`, `Flat`, `Classical`, `Dance`, `Hip-Hop`, `Jazz`, `Pop`, `Rock`, `Vocal`) + `Custom`, and `AndroidLoudnessEnhancer` bass boost / volume normalization.
- **Speed & Pitch Presets**: Independent Speed (`0.50x–2.00x`) and Pitch (`0.50x–1.50x`) sliders with 1-tap presets: **Normal** (`1.00x / 1.00x`), **Slowed** (`0.85x / 0.88x`), **Deep Slowed** (`0.78x / 0.80x`), **Nightcore** (`1.25x / 1.22x`), and **Fast 1.5x** (`1.50x / 1.00x`).
- **Sleep Timer, Driving Mode & Queue**: [`SleepTimerService`](lib/core/services/audio/sleep_timer_service.dart) with smooth 10-second fade-out or *Stop after current song*, distraction-free **Driving Mode**, and reorderable **Queue** management.

### 🔄 In-App SHA-256 Verified Updater
- **GitHub Manifest & Integrity Checks**: [`AppUpdateService`](lib/core/services/update/app_update_service.dart) reads [`update/manifest.json`](update/manifest.json) over HTTPS (blocking URL shorteners), validates `versionCode` and `minimumSupportedVersionCode` (optional vs mandatory updates), checks free storage (`fileSize + 20 MB`), verifies the downloaded APK's **SHA-256** checksum and Android package/signature via `com.example.paws_music/app_updater`, and launches Android's `FileProvider` installer.
- See [`docs/IN_APP_UPDATE_GUIDE.md`](docs/IN_APP_UPDATE_GUIDE.md) for the full release & troubleshooting guide.

---

## 🏗️ Architecture & Project Layout

### High-Level Architecture

```mermaid
flowchart TB
    subgraph UI["Presentation Layer (Material 3 + Square Liquid Glass)"]
        Router["GoRouter & AppShell (5-Tab Pill Nav + MiniPlayer)"]
        Screens["Screens: Home, New, Radio, Library, Search, Player, Lyrics, EQ, Queue, Settings"]
        Widgets["Shared Widgets: GlassContainer, ArtworkImage, SongListTile, UpdateDialog"]
    end

    subgraph State["State Layer (Flutter Riverpod 3)"]
        Providers["Providers: player, library, online_music, discovery, lyrics, settings, update"]
    end

    subgraph Domain["Repositories & Core Services"]
        Repos["Repositories: Song, Album, Artist, Playlist, SmartPlaylist, History, Lyrics, Settings"]
        AudioSvc["AudioPlayerService + EqualizerService + SleepTimerService + PlaybackTracker"]
        YtmSvc["YouTubeBackend (InnerTube WEB_REMIX + VISIONOS + YouTubeStreamProxy)"]
        OtherSvc["MusicLibraryService, LrcLibService, BackupService, AppUpdateService"]
    end

    subgraph DataNative["Persistence, Network & Android Native"]
        DB["Drift SQLite (AppDatabase v2) & SharedPreferences"]
        Net["YouTube Music / CDN / LrcLib / GitHub Manifest"]
        Native["MainActivity.kt & YouTubeLoginActivity.kt (MethodChannels)"]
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

### Project Layout & Module Reference

```text
paws_music/
├── android/app/src/main/
│   ├── AndroidManifest.xml                   # Permissions, AudioService, FileProvider, YouTubeLoginActivity
│   └── kotlin/com/example/paws_music/
│       ├── MainActivity.kt                   # MethodChannels: media_scanner, ytm_auth, app_updater
│       └── YouTubeLoginActivity.kt           # In-app Google WebView sign-in for YouTube Music
├── assets/
│   ├── fonts/                                # Bundled GoogleSans-{Regular,Italic,Medium,SemiBold,Bold}.ttf
│   └── images/app_logo.png                   # Pawse brand icon
├── docs/
│   └── IN_APP_UPDATE_GUIDE.md                # Release & SHA-256 updater runbook
├── lib/
│   ├── main.dart                             # ImageCache limits (250 imgs / 80 MB) & JustAudioBackground init
│   ├── app.dart                              # MaterialApp.router, Light/Dark/OLED theme wiring
│   ├── core/
│   │   ├── constants/app_constants.dart      # AppRoutes & navigation destinations
│   │   ├── l10n/app_strings.dart             # Bilingual EN / VI strings
│   │   ├── routes/app_router.dart            # GoRouter routes & AppShell floating pill nav
│   │   ├── services/
│   │   │   ├── audio/                        # AudioPlayerService, EqualizerService, SleepTimerService, PlaybackTracker
│   │   │   ├── backup/                       # JSON BackupService (playlists, favorites, EQ)
│   │   │   ├── database/                     # Drift AppDatabase + generated schema
│   │   │   ├── lyrics/                       # LrcParser (line + karaoke word sync) & LrcLibService
│   │   │   ├── music/                        # MusicLibraryService (MediaStore + on_audio_query + file_picker)
│   │   │   ├── update/                       # AppUpdateService, UpdateManifest models, AndroidUpdateBridge
│   │   │   └── youtube/                      # YouTubeBackend, InnerTube, Auth, MusicService, StreamProxy
│   │   ├── theme/app_theme.dart              # Material 3 Light, Dark, and Pure Black OLED themes
│   │   └── utils/app_utils.dart              # Formatting & helper utilities
│   ├── models/song.dart                      # Core Song domain model
│   ├── providers/                            # Riverpod 3 AsyncNotifiers & Providers
│   ├── repositories/                         # Drift & SharedPreferences data repositories
│   ├── screens/                              # Feature screens (home, explore, radio, library, search, player, etc.)
│   └── widgets/                              # Reusable GlassContainer, MiniPlayer, ArtworkImage, dialogs
├── test/                                     # Unit, integration, performance & widget tests
├── update/manifest.json                      # Live OTA update manifest (versionCode, sha256, changelog)
└── pubspec.yaml                              # Dependencies, version (1.5.0+8), assets & GoogleSans font config
```

| Module | Key Files / Symbols | Responsibility |
| :--- | :--- | :--- |
| **App Bootstrap & Routing** | `lib/main.dart`, `lib/app.dart`, `lib/core/routes/app_router.dart` | Initializes `JustAudioBackground`, image cache bounds (`80 MB`), `GoRouter`, and the `AppShell` floating pill navigation + `MiniPlayer`. |
| **Audio Engine** | `AudioPlayerService`, `EqualizerService`, `SleepTimerService`, `PlaybackTracker` | Manages `just_audio` `AudioPipeline` (`AndroidEqualizer`, `AndroidLoudnessEnhancer`), speed/pitch, `AudioSession` interruptions, sleep fade-out, and position tracking. |
| **YouTube Music Domain** | `YouTubeBackend`, `YouTubeInnerTubeService`, `YouTubeMusicService`, `YouTubeAuthService`, `YouTubeStreamProxy` | Handles Google WebView / cookie auth, `WEB_REMIX` InnerTube queries, `VISIONOS` + `youtube_explode_dart` stream resolution, `127.0.0.1` range proxy, and downloads. |
| **Offline Library & Storage** | `AppDatabase`, `MusicLibraryService`, `BackupService`, `lib/repositories/` | Drift SQLite v2 schema (`MusicSongs`, `Playlists`, `PlaylistEntries`, `RecentlyPlayedHistory`, `PlaybackPositions`), MediaStore scanning, smart mixes, and JSON backups. |
| **Lyrics** | `LrcParser`, `LrcLibService`, `LyricsRepository` | Fetches synced/plain lyrics from `lrclib.net`, parses `[mm:ss.xx]` & `<mm:ss.xx>` karaoke tokens, and applies Bluetooth delay offsets. |
| **In-App Updater** | `AppUpdateService`, `UpdateManifest`, `MethodChannelAndroidUpdateBridge` | Polls `update/manifest.json`, enforces HTTPS & storage bounds, verifies SHA-256 & package signatures, and triggers Android APK installation. |
| **Native Android Bridge** | `MainActivity.kt`, `YouTubeLoginActivity.kt` | Implements `media_scanner`, `ytm_auth`, and `app_updater` `MethodChannel`s plus the isolated Google sign-in WebView activity. |

---

## 🛠️ Prerequisites & Local Development

### Prerequisites
- **Flutter SDK**: `3.44+` (channel `stable`)
- **Dart SDK**: `^3.12.2`
- **Android Toolchain**: Android SDK with `compileSdk = 37`, Java `17` (`JavaVersion.VERSION_17`), and an Android device or emulator (`adb`)

### Setup & Run

1. **Clone the repository and install packages**:
   ```bash
   git clone https://github.com/quocdv-cat/paws_music.git
   cd paws_music
   flutter pub get
   ```

2. **Regenerate Drift code (only needed when editing `AppDatabase` tables)**:
   ```bash
   dart run build_runner build --delete-conflicting-outputs
   ```

3. **Run on a connected Android device or emulator**:
   ```bash
   flutter run
   ```

---

## 🧪 Testing & Static Analysis

Always run static analysis and the test suite after installing dependencies (`flutter pub get`):

```bash
# Static analysis
dart analyze

# Full unit & widget test suite
flutter test
```

For faster parallel runs in CI or local worktrees (after `flutter pub get`):

```bash
flutter test --no-pub -j 2
```

> **Note:** Services and screens guard network/platform-channel calls with `Platform.environment.containsKey('FLUTTER_TEST')` so unit and widget tests execute deterministically offline.

---

## 📦 Release APK Build & Signing Overview

1. **Bump `version` in `pubspec.yaml`** (for example, `1.5.0+8` → `versionName = 1.5.0`, `versionCode = 8`).
2. **Build the release APK**:
   ```bash
   flutter build apk --release
   ```
   Output path: `build/app/outputs/flutter-apk/app-release.apk`.
3. **Compute SHA-256 & byte size** (Windows PowerShell):
   ```powershell
   Get-FileHash build\app\outputs\flutter-apk\app-release.apk -Algorithm SHA256
   (Get-Item build\app\outputs\flutter-apk\app-release.apk).Length
   ```
4. **Update `update/manifest.json` & publish GitHub Release**:
   Update `versionCode`, `versionName`, `minimumSupportedVersionCode`, `downloadUrl`, `sha256`, `fileSize`, `releaseDate`, and `changelog` in [`update/manifest.json`](update/manifest.json) and attach `app-release.apk` to the matching GitHub release tag. See [`docs/IN_APP_UPDATE_GUIDE.md`](docs/IN_APP_UPDATE_GUIDE.md) for the complete 9-step release checklist.

> [!IMPORTANT]
> **Signing Configuration Note:** In [`android/app/build.gradle.kts`](android/app/build.gradle.kts), `applicationId` is `com.example.paws_music` and the `release` build type currently uses `signingConfigs.getByName("debug")`. Because the in-app updater and Android PackageInstaller verify matching APK signatures, **never switch signing keys mid-release** without planning a clean reinstall. For dedicated production signing, configure a persistent `upload-keystore.jks` + `android/key.properties` (both gitignored) and keep using that same keystore for all future updates.

---

## 🤝 Contributing & License

### Contributing
1. Fork or branch from `main` (e.g., `feature/<topic>` or `fix/<topic>`).
2. Keep changes focused, preserve existing localization keys in [`app_strings.dart`](lib/core/l10n/app_strings.dart), and add tests in `test/`.
3. Verify `dart analyze` reports zero issues and `flutter test` passes before opening a pull request.

### License
This repository is currently marked `publish_to: 'none'` in [`pubspec.yaml`](pubspec.yaml) and does not include a standalone `LICENSE` file in the root directory. Contact the repository maintainer before redistributing source or release binaries. Third-party dependency notices are accessible in-app under **Settings → About → Open Source Licenses**.
