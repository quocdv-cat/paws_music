# Paws Music 🐾

A modern, customizable **Offline + Online Music Player** for Android built with Flutter, Riverpod, Drift, and `just_audio`.

## Features (v1.1.0)

### 🎵 Multi-Source Playback
- **Offline Library**: Fast scanning & importing of `MP3`, `AAC`, `M4A`, `OGG`, `OPUS`, `FLAC`, `WAV`, `AIFF`, `ALAC` with local SQLite (`Drift`) storage.
- **YouTube Music Integration**: Search tracks, browse Quick Picks (*Top Hits*, *V-Pop*, *Lo-Fi Chill*, *Acoustic*, *EDM*), stream with selectable quality (`Low` / `Medium` / `High`), start **Radio** from similar tracks, or download directly into your offline library.
- **Internet Radio & Subsonic / Navidrome**: Built-in curated free radio stations, custom stream URL support, and self-hosted Subsonic/Navidrome server streaming (MD5 salt/token auth).

### 💎 Liquid Glass UI & Themes
- **Liquid Glass Surfaces**: Customizable backdrop blur and tint opacity on Mini Player, Navigation Bar, and Player badges.
- **Pure Black (OLED) Mode**: True `#000000` background for AMOLED displays alongside Light, Dark, and System themes.
- **Multilingual**: Instant in-app switching between **English** and **Tiếng Việt**.

### 🎤 Smart Lyrics
- **Auto-Fetch via LrcLib**: Automatically looks up synced or plain lyrics via `lrclib.net` and caches them locally.
- **Enhanced LRC Karaoke**: Supports word-by-word `<mm:ss.xx>` karaoke highlighting.
- **Bluetooth Delay Offset & Tap-to-Sync**: Fine-tune lyrics timing (`±100ms` / `±500ms`) for wireless headphones or tap to stamp timestamps on plain lyrics.

### 🎧 Audiophile Controls & Library Tools
- **Native Equalizer & Effects**: 5-band `AndroidEqualizer`, 9 presets, and `AndroidLoudnessEnhancer` bass boost / volume normalization via `AudioPipeline`.
- **Speed & Pitch Presets**: Independent speed & pitch sliders plus 1-tap presets (*Normal*, *Slowed*, *Deep Slowed*, *Nightcore*, *Fast 1.5x*).
- **Quality Badge & Visualizer**: Live format/sample-rate/bitrate badge, animated audio bars, dynamic artwork accent colors, and **Driving Mode**.
- **Sleep Timer with Fade-Out**: Smooth 10-second volume fade-out before pausing.
- **Queue Manager, Smart Playlists, Tag Editor & Backup/Restore**: Reorderable queue, automatic *Top 25* / *Recently Added* / *Forgotten Gems* mixes, metadata editing, and JSON backup/restore.

## Build Instructions

1. Ensure Flutter is installed (Dart SDK `^3.12.2`).
2. Fetch dependencies:
   ```bash
   flutter pub get
   ```
3. Run static analysis & tests:
   ```bash
   dart analyze
   flutter test
   ```
4. Build the release APK:
   ```bash
   flutter build apk --release
   ```
   Output: `build/app/outputs/flutter-apk/app-release.apk`
