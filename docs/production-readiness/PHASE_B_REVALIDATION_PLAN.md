# Phase B — Android Physical-Device Playback Revalidation Plan (`v1.8.5+17`)

- **Date:** `2026-12-12`
- **Branch:** `validation/phase-b-revalidation` *(stacked on `origin/validation/wave3-physical-validation` `6683c3e5ae8035795447fc1fd583f6ca5ac16249`; `origin/main` `2333db588afea931f3d6588bde873e3b0d0ea5ca`)*
- **Target Build:** `1.8.5+17` (`com.example.paws_music`, `versionCode=17`, `versionName="1.8.5"`, signed release APK SHA-256 `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`)
- **Primary Physical Hardware:** `BAB00016546` (`vsmart Active 3` / `coconut`, Android 10 / API 29) *(Gate 2/3 additionally require a second Android device with active SIM & BT AVRCP sink)*
- **Host Shell:** Windows PowerShell 5.1 *(use `;`, never `&&`)*

> [!IMPORTANT]
> **Strict Hardware Evidence Rules:** Never fabricate or simulate playback, DSP, BT AVRCP, memory, or battery telemetry. Never shorten the **60-minute** `PHB-10` soak test and report `PASS`. Never commit personal filenames, notifications, account emails, cookies, or tokens.

---

## 1. Source-Verified Architecture Comparison (`v1.8.3+15` vs `v1.8.5+17`)

Informal owner-reported `v1.8.3` smoke checks on Pixel 6a are superseded because Waves 1, 2A, 2B, 3, and 4 materially altered the audio, DSP, storage, and MediaSession paths below:

| Subsystem | Historical `v1.8.3+15` (`69288e3`) | Current `v1.8.5+17` (`2333db5`) Source Behavior | Why Hardware Revalidation Is Mandatory |
| :--- | :--- | :--- | :--- |
| **MediaSession & Notification** | `PawsAudioHandler` | `PawsMediaSessionService` (`paws_audio_handler.dart:16-102`) binds `com.paws_music.channel.audio`, `artDownscaleWidth/Height: 512`, `fastForward/rewindInterval: 10s`, `maxQueueWindow: 50`, `androidStopForegroundOnPause: true` | Must verify real Android SystemUI notification controls, lock-screen metadata, and foreground service lifecycle (`PHB-01`, `PHB-02`, `PHB-04`) |
| **Crossfade & Gapless** | Double-skip race; stale ExoPlayer window; premature fade-in | `audio_player_service.dart`: `_completeCrossfadeRampEarly()` (`:2661`), `_maybeStartPendingFadeIn()` (`:2671`), `_syncGaplessWindowAfterQueueMutation()` (`:1928`), `LoopMode.all` full-window wrap, `_applyCachedReplayGainSync()` (`:2441`) | Unit tests use `JustAudioTestMock`; real ExoPlayer `ConcatenatingAudioSource` transitions & VBR `3.0x` early completion require hardware listening (`PHB-07`, `PHB-08`) |
| **DSP & Headroom** | No EQ preamp compensation; `0.05` `LoudnessEnhancer` step jump | `EqualizerState.computeAutoHeadroomDb()` (`[-12.0, 0.0]` dB), smooth `_syncLoudnessEnhancer()` (`:2414`), `AudioEffectsManager.kt` (`com.example.paws_music/audio_effects`: `BassBoost`, `Virtualizer`, `PresetReverb`) | Acoustic digital clipping and smooth fade ramps can only be confirmed on physical Android DAC/audio HAL (`PHB-06`, `PHB-09`) |
| **Supported Formats & Android 10 Storage** | Advertised unbacked `aiff`/`alac`; hit `EACCES` on Android 10 `/storage/emulated/0` | `MusicLibraryService.supportedFormats = {mp3, aac, m4a, ogg, opus, flac, wav}` (`music_library_service.dart:32-40`); `requestLegacyExternalStorage="true"`, `contentUri` fallback, `MediaArtworkHelper`, `readContentHeader`, `extractAudioMetadata` | Real ExoPlayer extractors and Android 10 `content://` MediaStore scan/artwork must be verified on API 29+ hardware (`PHB-09`, `REG-STG-02`) |
| **Queue Persistence & DB** | Synchronous full-queue JSON; main-isolate `NativeDatabase` | `_saveQueueState` (`:3103`) debounced compact `v2` `{version:2, songIds, inlineSongs}` + `queueSongHydrator` (`app.dart:67-70`); `NativeDatabase.createInBackground` (`app_database.dart:236`) | Real cold-start time, `gfxinfo` jank, `meminfo` PSS, and force-stop recovery require physical hardware (`PHB-05`, `PHB-11`) |
| **Audio Focus & BT AVRCP** | `audio_session` + `becomingNoisy` | `session.becomingNoisyEventStream.listen` (`audio_player_service.dart:735`); `PawsAudioHandler` AVRCP bridge; `_syncLoudnessEnhancer` duck scaling (`0.25x`) | Physical BT headset disconnect, hardware AVRCP buttons, and call/nav interruptions require real OS focus stack (`PHB-03`, `PHB-06`) |

---

## 2. Executable ADB Diagnostics & Sanitized `logcat` Commands (PowerShell 5.1)

```powershell
# 0. Pre-flight check (device online + v1.8.5+17 installed)
adb devices -l
adb -s BAB00016546 shell dumpsys package com.example.paws_music | findstr /I "versionCode versionName"

# 1. MediaSession & Notification state (PHB-01, PHB-02, PHB-03)
adb -s BAB00016546 shell dumpsys media_session | findstr /I "com.example.paws_music active= state= actions= position="
adb -s BAB00016546 shell dumpsys notification --noredact | findstr /I "com.example.paws_music com.paws_music.channel.audio"

# 2. Audio focus stack & active AudioTrack streams (PHB-06, PHB-09)
adb -s BAB00016546 shell dumpsys audio | findstr /I "Focus AudioTrack com.example.paws_music STREAM_MUSIC"

# 3. Foreground AudioService health (PHB-04)
adb -s BAB00016546 shell dumpsys activity services com.example.paws_music

# 4. Bluetooth AVRCP state (PHB-03)
adb -s BAB00016546 shell dumpsys bluetooth_manager | findstr /I "state: ConnectionState A2DP AvrcpMediaPlayerList"

# 5. Cold-start latency, frame jank, memory PSS, & battery drain (PHB-10, PHB-11)
adb -s BAB00016546 shell am force-stop com.example.paws_music
adb -s BAB00016546 shell am start -W -n com.example.paws_music/.MainActivity
adb -s BAB00016546 shell dumpsys gfxinfo com.example.paws_music
adb -s BAB00016546 shell dumpsys meminfo com.example.paws_music
adb -s BAB00016546 shell dumpsys batterystats --reset
# ... run full 60-minute soak (PHB-10) ...
adb -s BAB00016546 shell dumpsys batterystats com.example.paws_music | findstr /I "Uid u0a estimated power"

# 6. Sanitized logcat capture (zero cookies/tokens/personal paths)
adb -s BAB00016546 logcat -d -v time |
  Select-String -Pattern "FATAL EXCEPTION|AndroidRuntime|OutOfMemoryError|AudioTrack|AudioEffects|PawsMediaSession|YTM-Proxy|E/flutter" |
  ForEach-Object {
    $line = $_.Line
    $line = $line -replace '(?i)(Cookie|Set-Cookie|Authorization)\s*[:=]\s*[^\r\n;]+', '$1=[REDACTED]'
    $line = $line -replace '(?i)((?:\?|&)(?:lsig|sig|expire|token|cpn|ip|n)=)[^&\s]+', '$1[REDACTED]'
    $line = $line -replace '(?i)(X-Goog-(?:Visitor-Id|PageId)\s*[:=]\s*)[^\s,;]+', '$1[REDACTED]'
    $line
  }
```

---

## 3. Formal Revalidation Procedures & Pass Criteria (`PHB-01`–`PHB-11`)

| Case ID | Category | Related Findings | Execution Procedure on `v1.8.5+17` | Mandatory Pass Criteria |
| :---: | :--- | :--- | :--- | :--- |
| **`PHB-01`** | **Notification playback controls** | `PROD-02`, Phase B | Play local `.flac`/`.mp3` and `ytm://` tracks; exercise Play/Pause, Next, Previous, Seek scrub, and swipe-dismiss (paused vs playing) from notification shade; capture `dumpsys media_session`. | Accurate title/artist/art (`512x512` downscaled), live position, immediate response on all buttons, `0` Binder/JNI errors. |
| **`PHB-02`** | **Lock-screen controls** | Phase B | Lock screen during active local and `ytm://` playback; trigger Play/Pause, Next, Prev, and scrubber; verify metadata updates across automatic track advance. | Lock-screen widget updates within `1s` on track advance; controls remain responsive with screen off. |
| **`PHB-03`** | **Bluetooth AVRCP** | Phase B, `P3-3` (C) | Pair BT headset/speaker; test AVRCP Play/Pause/Next/Prev/FF/RW (`10s`) and sink metadata display; power off/disconnect BT mid-playback. | Metadata syncs over AVRCP; hardware buttons control `PawsAudioHandler`; BT disconnect pauses playback immediately (`becomingNoisy`) with no speaker blast. |
| **`PHB-04`** | **Background playback** | Phase B | Start multi-track queue, press Home, switch to heavy foreground apps for `15 min` with screen off; inspect `dumpsys activity services com.example.paws_music`. | `AudioService` foreground service stays alive with `0` OS background kills or audio underruns. |
| **`PHB-05`** | **Process-kill recovery** | `P1-8` (C), Phase B | Play track `N` of mixed queue to `00:45`, wait `> 500 ms` (past `350 ms` debounce), run `am force-stop com.example.paws_music`, relaunch via `am start -W`. | Exact queue order and saved position restore via compact `v2` JSON + `queueSongHydrator`; resumes cleanly with `0` crashes. |
| **`PHB-06`** | **Audio focus & interruptions** | `P1-5` (C), Phase B | Play positive-ReplayGain track (`+4` to `+6 dB`); trigger (a) notification/nav duck, (b) incoming/outgoing call (transient loss), (c) competing media app (permanent loss). | Transient duck smoothly scales volume + `LoudnessEnhancer` (`0.25x`) and restores smoothly; call pauses & resumes; competing app pauses permanently. |
| **`PHB-07`** | **Gapless playback** | `P1-2` (C), `P2-2` (C), `P2-6` (C) | Gapless ON, Crossfade OFF: play continuous FLAC/MP3 album; test natural advance, mid-queue Next/Reorder/Shuffle edits, `RepeatMode.all` wrap, and differing ReplayGain neighbors. | Zero audible click/gap; mutated queue plays correct next track (no stale ExoPlayer window); seamless `RepeatMode.all` wrap; synchronous ReplayGain update. |
| **`PHB-08`** | **Crossfade** | `P1-1` (C), `P2-1` (C), `P1-5` (C) | Crossfade `5s`: test normal transition, VBR MP3 at `3.0x` speed ending mid-fadeout, and paused/buffering `ytm://` switch. | Strictly `+1` track advance on early completion; fade-in holds silent until `playing && ready`; zero volume step jump. |
| **`PHB-09`** | **DSP clipping & formats** | `P1-4` (C), `P1-5` (C), `P1-3` (C), `P2-4`/`P2-5`/`P2-13` (C) | Play hot mastered track + positive ReplayGain with `+10 dB` 5-band EQ + `BassBoost 100%` + `Virtualizer` + `Reverb`; test all 7 supported formats + unsupported `.aiff`/`.alac`; verify Android 10 MediaStore scan & `content://` artwork/tags. | Zero audible digital clipping (`computeAutoHeadroomDb()` active); all 7 formats decode cleanly; unsupported files fail gracefully; zero `EACCES` on Android 10. |
| **`PHB-10`** | **60-minute continuous soak** | Phase B, `YTM-11` (D), Phase E §6.1 | Run **full 60 minutes** continuous playback (`30 min` local mixed formats + `30 min` `ytm://` stream) with periodic screen on/off and seeks; capture `logcat` & `meminfo` at `0m`, `30m`, `60m`. | `0` crashes, `0` `OutOfMemoryError`, `0` `AudioTrack` freeze, responsive `YouTubeStreamProxy` for full `60 min` (**never shorten**). |
| **`PHB-11`** | **Memory, jank & battery (5,000 tracks)** | `P1-8` (C), `P1-9` (C), `PROD-12` (E), Phase E §6.1 | Seed `5,000` tracks on device; capture `am start -W`, `dumpsys gfxinfo`, `dumpsys meminfo`, and `dumpsys batterystats` over `1–2h` playback. | Cold start `<= 1,200 ms`; janky frames `< 3%`; PSS `< 250 MB` (`<= 180 MB` target); battery `<= 4%/hr` local and `<= 7%/hr` streaming. |

---

## 4. Evidence Recording Template

```markdown
- **Execution Date / Tester:** YYYY-MM-DD / <name>
- **Device & Build:** BAB00016546 (vsmart Active 3, Android 10 API 29) — `1.8.5+17` (`app-release.apk` SHA-256 `7B2DCD...F16E6`)
- **BT Audio Sink / SIM:** <model / AVRCP> / <carrier or ABSENT>
- **PHB-01..PHB-11 Verdicts:**
  - `PHB-01`: PASS / FAIL / BLOCKED — <sanitized media_session summary>
  - `PHB-02`: PASS / FAIL / BLOCKED — <lock-screen timing>
  - `PHB-03`: PASS / FAIL / BLOCKED — <AVRCP + becomingNoisy result>
  - `PHB-04`: PASS / FAIL / BLOCKED — <15m foreground service status>
  - `PHB-05`: PASS / FAIL / BLOCKED — <force-stop restore result>
  - `PHB-06`: PASS / FAIL / BLOCKED — <duck / call / permanent loss result>
  - `PHB-07`: PASS / FAIL / BLOCKED — <gapless + queue edit + wrap result>
  - `PHB-08`: PASS / FAIL / BLOCKED — <5s crossfade + 3.0x early-end result>
  - `PHB-09`: PASS / FAIL / BLOCKED — <+10dB EQ/BassBoost listening + 7 formats + Android 10 scan>
  - `PHB-10`: PASS / FAIL / BLOCKED — <full 60m soak start/end UTC, PSS 0/30/60m, 0 fatals>
  - `PHB-11`: PASS / FAIL / BLOCKED — <5,000-track cold start ms, jank %, PSS MB, battery %/hr>
```
