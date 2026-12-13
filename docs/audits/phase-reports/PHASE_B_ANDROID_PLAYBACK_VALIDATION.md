# Phase B — Android Physical-Device Playback Validation (Template & Evidence Ledger)

**Status:** **UNAVAILABLE AS HISTORICAL SIGNED REPORT — FORMAL HARDWARE VALIDATION PENDING (`UNVERIFIED`)**  
**Repository:** `quocdv-cat/paws_music` (`main`)  
**Historical Audit Baseline:** `v1.8.3+15` (`69288e3df2bf9120e24c92607bf46e37301e0404`)  
**Current Reconciled Release:** `v1.8.5+17` *(main HEAD `2333db588afea931f3d6588bde873e3b0d0ea5ca`, tag `v1.8.5` at `2ff5999`)*  
**Package / Application ID:** `com.example.paws_music`  
**Document Purpose:** Preserve the historical Phase B record accurately without fabricating a missing report, and provide the formal sign-off template required to close Wave 4 and Release Gate 3.

> [!IMPORTANT]
> **Strict Evidence Policy:** A standalone `PHASE_B_ANDROID_PLAYBACK_VALIDATION.md` report was **never committed** to Git history (verified via `git log --all` across the repository). This document **does not fabricate** historical Phase B telemetry. All untested hardware behaviors remain **`UNVERIFIED`** until executed and recorded on real Android hardware running **`v1.8.5+17`** (or later), because Wave 2A/2B/3/4 audio engine, DSP headroom, gapless window, Android 10 storage, YTM lifecycle, and accessibility changes supersede earlier informal listening impressions.

---

## 1. Historical vs Observed Hardware Evidence Ledger

### 1.1 Historical Owner-Reported Smoke Checks (`v1.8.3`, Pixel 6a) — Informal / Non-Telemetry
Referenced in [`PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md`](PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md) and [`PHASE_E_PRODUCTION_READINESS_AUDIT.md`](PHASE_E_PRODUCTION_READINESS_AUDIT.md) as owner-reported manual smoke checks prior to Waves 0–2B:

| Item | Owner-Reported Scope (`v1.8.3`, Pixel 6a) | Independent Verification Status | Revalidation Required on `v1.8.5+17`? |
| :--- | :--- | :--- | :---: |
| Local MP3 basic playback | Owner reported basic playback worked (e.g., *prod. GAZ* MP3) | **Owner-Reported Only** (no attached `logcat` / `dumpsys` report) | **Yes** (Wave 2A/2B modified audio & `content://` paths) |
| YouTube Music basic playback | Owner reported basic streaming worked | **Owner-Reported Only** | **Yes** (Wave 1 modified proxy, auth, backoff & retry) |
| Auto-fetched LrcLib lyrics & 4-field Credits | Owner reported working on Pixel 6a | **Owner-Reported Only** | **Yes** (Wave 2B updated `content://` credits parsing) |
| Prior OTA check | Owner reported prior OTA update check worked | **Owner-Reported Only** | **Yes** (Wave 0/2B enabled OTA Stage 2 `requireExpiresAt: true`) |
| Gapless transitions, DSP acoustic clipping, BT AVRCP, lock-screen controls, audio focus interruptions, 60m soak | **Not formally verified** | **UNVERIFIED** | **Yes (Mandatory for Gate 3)** |

### 1.2 Independently Observed Partial Telemetry (`BAB00016546` — Active 3, Android 10 / API 29)
Captured during Wave 0 (`2026-12-10`) and Wave 2B (`2026-12-12`) automated execution logs archived outside the repo (`paws_music_reports_archive`):

1. **Wave 0 R8 Smoke on `v1.8.3+15` (`5bb9917`, `2026-12-10`, Device `BAB00016546` / `Active_3`, Android 10 / API 29):**
   - **Observed PASS:** R8 release APK (`78,278,794` B) cold boot (`538 ms`, `PID 15583`), Drift library load (`31 songs`), Equalizer (`audio_effects` 5-band), App Update check (`1.8.3 (Build 15)`), Radio stream playback (`MediaSession state=3 PLAYING`, `AudioTrack piid:255 state:started`) with zero R8/JNI errors.
   - **Observed Pre-Existing Defect:** Local `.flac` under raw `/storage/emulated/0/...` hit Android 10 Scoped Storage `EACCES` (subsequently addressed in Wave 2B commit `4267baf`, pending interactive device verification).
2. **Wave 1 Signed APK Install on `v1.8.3+15` (`4f49ba8`, `2026-12-10`, Device `BAB00016546` / `Active_3`, Android 10 / API 29):**
   - **Observed PASS:** `adb install -r` streamed install succeeded (`versionCode=15`).
   - **Blocked:** Device ADB disconnected (`offline`) immediately before `am start -W` and interactive YTM/Wi-Fi tests could run. `BAB00016546` also lacked a SIM card (`gsm.sim.state=ABSENT,ABSENT`).
3. **Wave 2B / `v1.8.4+16` Upgrade & Cold Launch (`6481e80`, `2026-12-12`, Device `BAB00016546` / `Active_3`, Android 10 / API 29):**
   - **Observed PASS:** In-place `adb -s BAB00016546 install -r app-release.apk` succeeded from `versionCode=15` to `versionCode=16` (`1.8.4`), proving signing certificate parity. Cold launch `am start -W -n com.example.paws_music/.MainActivity` succeeded (`LaunchState: COLD`, `TotalTime: 2654 ms`, `PID 27542`, active `AvrcpMediaPlayerList` registration, 0 `FATAL EXCEPTION` entries).
   - **Blocked:** ADB went `offline` post-launch; interactive playback, MediaStore scan, DSP, and YTM verification could not execute.
4. **Phase 0 Device Baseline (`2026-12-12`, Device `BAB00016546` / `vsmart Active 3`, Android 10 / API 29):**
   - **Observed State:** Device was last observed at `com.example.paws_music` `1.8.4+16` (`versionCode=16`, `lastUpdateTime=2026-12-12 12:25:07`), active Wi-Fi (`CONNECTED`, `NOT_METERED`, `VALIDATED`), `gsm.sim.state=ABSENT,ABSENT`, `/data` `42G` free, MediaStore `31` rows (`30` `audio/flac`, `1` `audio/mpeg`), `AudioService` `PID 27542`, `MediaSession` inactive (`state=0`).
5. **Workstream 3 & Workstream 4 Revalidation Attempt (`2026-12-12`, `v1.8.5+17`):**
   - **Observed Blocker (Stop Condition A):** `adb devices -l` returned empty (`BAB00016546` disconnected via USB/ADB) during both Workstream 3 (`validation/wave3-physical-validation`, PR #4 `Android CI` [`#48968328323`](https://github.com/quocdv-cat/paws_music/actions/runs/48968328323) PASS) and Workstream 4 (`validation/phase-b-revalidation`). Per Section 2.4 & Stop Condition A, no playback, DSP, BT AVRCP, or 60-minute soak telemetry was simulated; full source-verified procedures and `BLOCKED` / `UNVERIFIED` ledgers are recorded in [`PHASE_B_REVALIDATION_PLAN.md`](../../production-readiness/PHASE_B_REVALIDATION_PLAN.md) and [`PHASE_B_REVALIDATION_REPORT.md`](../../production-readiness/PHASE_B_REVALIDATION_REPORT.md).

---

## 2. Target Test Environment Metadata *(Complete Before Signing)*

| Field | Required Entry |
| :--- | :--- |
| **Tested Build Version & Tag** | `1.8.5+17` (`v1.8.5`, or newer) — Commit: `________________` |
| **Build Variant** | Signed Release APK (`app-release.apk` from CI `Android Release`, R8 enabled) |
| **Device Model & SoC** | *e.g., Pixel 6a / Active 3 / ...* (`________________`) |
| **Android OS & API Level** | *e.g., Android 10 (API 29) / Android 14 (API 34)* (`________________`) |
| **Bluetooth Audio Sink** | *Device model & AVRCP version* (`________________`) |
| **Network Setup** | Wi-Fi + Active SIM Mobile Data (LTE/5G) for handoff tests |
| **Test Corpus** | Local mixed corpus (`MP3`, `FLAC`, `M4A`, `OGG`, `OPUS`, `WAV`) + 5,000-track benchmark DB + YTM signed-in account |
| **Tester / Date** | `________________` / `YYYY-MM-DD` |

---

## 3. Formal Physical-Device Playback Validation Test Cases (`v1.8.5+17`)

> All 11 test suites below are currently **`UNVERIFIED`** on `v1.8.5+17` and **must be executed and signed off** to satisfy Wave 4 and Release Gate 3.

| Case ID | Subsystem / Category | Related Findings | Preconditions & Procedure | Telemetry / Verification Command | Expected Pass Criteria | Status | Observed Evidence / Notes |
| :---: | :--- | :--- | :--- | :--- | :--- | :---: | :--- |
| **`PHB-01`** | **Notification playback controls** | `PROD-02`, Phase B | Start local & `ytm://` playback, open Android notification shade; test Play/Pause, Next, Previous, Seek bar scrub, and swipe-dismiss while paused vs playing. | `adb shell dumpsys media_session \| findstr /I "com.example.paws_music state= actions="` | Notification displays accurate track title, artist, album art (`MediaArtworkHelper` / `NotificationArtworkResolver`), live position, and every action updates playback immediately without Binder lag or crash. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-02`** | **Lock-screen controls** | Phase B | Lock screen during active local and `ytm://` playback; trigger Play/Pause, Next, Previous, and lock-screen scrubber; verify artwork visibility and wake/unlock transition. | `adb shell dumpsys media_session` | Lock-screen widget updates within 1s on track changes (including gapless auto-advance) and controls stay responsive with screen off. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-03`** | **Bluetooth AVRCP** | Phase B, `P3-3` (C) | Connect Bluetooth headphones/speaker; trigger AVRCP Play, Pause, Next, Prev, Fast-Forward, Rewind, and check track metadata on sink; disconnect BT mid-playback. | `adb shell dumpsys bluetooth_manager` + `dumpsys media_session` | Track title/artist/duration sync over AVRCP; hardware buttons control `PawsAudioHandler`; BT disconnect pauses playback cleanly (`becomingNoisy`) without speaker blast. | **UNVERIFIED** | Only passive `AvrcpMediaPlayerList` registration observed on `BAB00016546` launch (`2026-12-12`); active BT AVRCP untested |
| **`PHB-04`** | **Background playback** | Phase B | Start a multi-track queue, press Home, switch to heavy apps (browser/camera) for 15 minutes with screen off; verify service stays alive via `AudioService` foreground notification. | `adb shell dumpsys activity services com.example.paws_music` | Foreground service stays active without Android background execution kill or audio stutter. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-05`** | **Playback recovery after process termination** | `P1-8` (C), Phase B | Build queue (local + `ytm://`), play track `N` to `00:45`, swipe app from Recents (or `am force-stop com.example.paws_music` after debounce), relaunch app. | `adb logcat -d \| findstr /I "FATAL AndroidRuntime PawsAudio"` | App restarts cleanly, restores exact queue order and saved position (`v2` compact JSON + `queueSongHydrator`), and resumes playback on tap without crash. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-06`** | **Audio focus & interruptions** | `P1-5` (C), Phase B | Play track with ReplayGain enabled (`+4 dB` to `+6 dB`); trigger: (a) short notification chime / turn-by-turn nav prompt (transient duck), (b) incoming/outgoing phone call (transient loss), (c) competing music app (permanent loss). | `adb shell dumpsys audio \| findstr /I "Focus"` | Transient duck smoothly lowers both player volume and `AndroidLoudnessEnhancer` (`0.25x`) and restores smoothly; call pauses playback and resumes after hangup; competing app pauses permanently without reclaiming focus. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-07`** | **Gapless playback** | `P1-2` (C), `P2-2` (C), `P2-6` (C) | Play seamless album (`FLAC` or `MP3` LAME gapless) with Gapless ON, Crossfade OFF: (a) let tracks advance naturally, (b) call Next/Reorder/Shuffle mid-queue, (c) wrap last -> first under `RepeatMode.all`, (d) verify tracks with differing ReplayGain values. | Aural inspection + `adb logcat -d \| findstr /I "AudioPlayer"` | Zero audible click/gap between continuous tracks; after queue/shuffle edits, next track matches mutated queue (no stale ExoPlayer window); `RepeatMode.all` wraps seamlessly; ReplayGain updates synchronously on transition. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-08`** | **Crossfade** | `P1-1` (C), `P2-1` (C), `P1-5` (C) | Enable Crossfade (`5s`): (a) let normal track crossfade to next, (b) play VBR MP3 at `3.0x` speed so track ends mid-fadeout, (c) start paused/buffering `ytm://` track switch. | Aural inspection + `adb logcat` | Exactly 1 track advance on early completion (no double-skip); fade-in holds silent until `playing && ready`; ReplayGain ramps smoothly without volume step-jump at fade boundary. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-09`** | **DSP clipping & headroom** | `P1-4` (C), `P1-5` (C), `P1-3` (C) | Play a hot/loud mastered track (`-6 dBFS` peakless) + positive ReplayGain track; enable 5-band EQ (`+10 dB` across bands) + `BassBoost (100%)` + `Virtualizer` + `Reverb`; also test opening an unsupported `.aiff`/`.alac` file if present. | Aural inspection + `adb logcat -d \| findstr /I "AudioEffects Equalizer"` | Auto-headroom (`computeAutoHeadroomDb()`) attenuates output cleanly with zero audible digital clipping/crackling; unsupported files fail gracefully with clear message without crashing player. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-10`** | **60-minute playback soak** | Phase B, `YTM-11` (D), Phase E §6.1 | Run continuous playback for **60 minutes** (30 min local mixed formats + 30 min `ytm://` stream with screen off/on transitions and periodic seeks). | `adb logcat -d \| findstr /I "FATAL OutOfMemoryException AudioTrack"` | Zero crashes, zero `AudioTrack` underrun freeze, zero `OutOfMemoryError`, and stream proxy remains responsive for full 60 minutes. | **UNVERIFIED** | Pending device run on `v1.8.5+17` |
| **`PHB-11`** | **Memory, frame jank & battery behavior** | `P1-8` (C), `P1-9` (C), `PROD-12` (E), Phase E §6.1 | Seed **5,000 tracks** on device; measure cold start, Library/Search/Smart Queue scrolling, and 1-2h playback battery drain. | `adb shell am start -W com.example.paws_music/.MainActivity`<br>`adb shell dumpsys gfxinfo com.example.paws_music`<br>`adb shell dumpsys meminfo com.example.paws_music`<br>`adb shell dumpsys batterystats com.example.paws_music` | Cold start `<= 1,200 ms`; janky frames `< 3%`; PSS `< 250 MB` (`<= 180 MB` target); battery drain `<= 4%/hr` local and `<= 7%/hr` streaming. | **UNVERIFIED** | Only empty/small-library cold boot measured (`2654 ms` on older `BAB00016546` API 29); 5,000-track benchmark & battery untested |

---

## 4. Additional Wave 1 & Wave 2B Device Checks Required Alongside Phase B

Before closing Wave 1 and Wave 2B on hardware, execute and append telemetry for:
1. **`YTM-01` (Debug build `run-as` check):** Sign in via `YouTubeLoginActivity`, cancel once, complete login once, then inspect `app_webview/Default/Cookies` via `adb shell run-as com.example.paws_music` to verify zero residual Google auth cookies remain on disk.
2. **`YTM-07` (Signed-in YTM Playback):** Sign in with an active YTM account and play Premium/age-restricted/locale-sensitive `ytm://` tracks cleanly with zero cookie/token leaks in `logcat`.
3. **`YTM-11` (Wi-Fi $\leftrightarrow$ Cellular Handoff):** Stream `ytm://` on Wi-Fi, disable Wi-Fi mid-track to switch to LTE/5G, wait 10s, re-enable Wi-Fi; confirm uninterrupted recovery.
4. **Wave 2B Android 10 Scoped Storage (`P2-4`, `P2-5`, `P2-13`):** Scan local MediaStore tracks on Android 10+ (including `/storage/emulated/0/...` and `content://` URIs), verify album art rendering via `MediaArtworkHelper`, import files via `file_picker` (verify non-zero duration/tags), and verify ReplayGain + 4-field Credits on `content://` FLAC/MP4/MP3 tracks.

---

## 5. Sign-Off Record

| Role | Name | Verdict (`PASS` / `FAIL` / `UNVERIFIED`) | Date | Notes |
| :--- | :--- | :---: | :---: | :--- |
| **Device QA / Maintainer** | *Pending* | **UNVERIFIED (`BLOCKED`)** | `2026-12-12` | WS4 (`validation/phase-b-revalidation`): `BAB00016546` disconnected via ADB (`adb devices -l` empty); `PHB-01`–`PHB-11` remain `BLOCKED` / `UNVERIFIED` per [`PHASE_B_REVALIDATION_REPORT.md`](../../production-readiness/PHASE_B_REVALIDATION_REPORT.md) |
| **Release Gate 3 Impact** | — | **BLOCKED (`FAIL`)** | `2026-12-12` | Gate 3 cannot pass until this Phase B validation is executed and signed off |

---

## Additive partial hardware evidence — 2026-12-12 (`v1.8.5+17`)

This is a partial, unsigned device addendum. It does not complete Phase B (`PHB-01`–`PHB-11`) or convert the original template into a formal sign-off.

- **Device:** vsmart Active 3 (`BAB00016546`), Android 10 / API 29; installed package `com.example.paws_music`, `1.8.5+17`.
- **Startup:** `adb shell am force-stop com.example.paws_music` then `adb shell am start -W -n com.example.paws_music/.MainActivity` returned `Status: ok`, `LaunchState: COLD` (cold-launch samples 457–460 ms in this validation); no app `FATAL EXCEPTION` in the inspected recent logcat.
- **Permission/scan:** ADB revoke set `READ_EXTERNAL_STORAGE` to `granted=false`; cold launch did not crash. Library nevertheless showed 33 cached rows as accessible `Local files · 33 songs`. Regrant via `pm grant` and a library scan restored the 33-song list. This is a confirmed released-build UI defect. A permission-aware UI fix with EN/VI widget coverage was subsequently split onto PR #9 (`fix/gate1-permission-ui-and-test-stability`, `b50ba3b`) and has not yet been installed or revalidated on hardware.
- **Local audio:** Owner confirmed audible output. MediaSession reported playing, pause, resume, seek, next, previous and rapid next operations; Android reported an app-owned `AudioTrack`; no app fatal exception was observed.
- **Queue recovery:** After pausing, `adb am force-stop`, then manual cold launch, MediaSession returned idle with no active item; queue/current track were not restored in this run. This was a force-stop test only; Android system reclaim and device reboot were not tested.
- **Still not executed:** notification shade controls/background service recovery, supported-format matrix beyond the played local item, Bluetooth/AVRCP, YTM auth/handoff/offline, battery/thermal soak, 5,000-track device benchmark, jank/memory budgets, and TalkBack traversal.

Machine-readable redacted evidence: [`adb-physical-validation.json`](../../production-readiness/evidence/gate1/adb-physical-validation.json). No user track names or audio files were added to the repository.
