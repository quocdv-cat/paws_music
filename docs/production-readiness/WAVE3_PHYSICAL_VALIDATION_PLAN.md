# Wave 3 — Physical Device Validation Plan (`v1.8.5+17`)

- **Date:** `2026-12-12`
- **Branch:** `validation/wave3-physical-validation` *(branched from `origin/hardening/coverage-enforcement` `7cd88a79d085676dae6e42a6e8b9844bd230dcc8`; `origin/main` `2333db588afea931f3d6588bde873e3b0d0ea5ca`)*
- **Target Build:** `1.8.5+17` (`com.example.paws_music`, `versionCode=17`, `versionName="1.8.5"`)
- **Signed APK Artifact:** `$env:TEMP\paws_v185_verify\app-release.apk` (`79,281,532` bytes, SHA-256 `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`)
- **Target Physical Hardware:** `BAB00016546` (`vsmart Active 3` / `coconut`, Android 10 / API 29)
- **Host Shell:** Windows PowerShell 5.1 *(use `;`, never `&&`)*

> [!IMPORTANT]
> **Sanitization & Evidence Policy:** Never fabricate device telemetry. Never record or commit raw `Cookie` headers, `SAPISID`, `__Secure-*`, `SAPISIDHASH`, `X-Goog-Visitor-Id`, `X-Goog-PageId`, `lsig`/`sig`/`token=` URL params, account emails, or personal filenames/notifications. Always apply `CrashReporter.scrubSensitiveData` / `AppLogger.scrub` and sanitize any captured `logcat` snippets before committing.

---

## 1. Required Device & Environment Configuration

| Requirement | Purpose | Required State Before Execution |
| :--- | :--- | :--- |
| **ADB Connection** | Install, launch, `dumpsys`, `logcat` | `adb devices -l` lists `BAB00016546` as `device` (not `offline` or missing) |
| **Pre-Upgrade Baseline** | Verify real in-place upgrade compatibility | `com.example.paws_music` `1.8.4+16` (`versionCode=16`) installed with local Drift library / preferences |
| **Release Artifact Parity** | Verify signed release upgrade (`v1.8.4+16 -> v1.8.5+17`) | `$env:TEMP\paws_v185_verify\app-release.apk` SHA-256 equals `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` |
| **Debug Build (Side-by-Side / Separate Check)** | `run-as` inspection of `app_webview/Default/Cookies` (`YTM-01`) | `flutter build apk --debug --no-pub` installed on test device (non-rooted release builds block `run-as`) |
| **Wi-Fi + Active SIM** | Streaming & Wi-Fi $\leftrightarrow$ LTE/5G handoff (`YTM-06` / Phase D `YTM-11`) | Validated Wi-Fi plus active SIM (`gsm.sim.state` != `ABSENT,ABSENT`) |
| **YouTube Music Test Account** | Live OAuth WebView, cookie import, Premium/age-restricted playback, library pagination | Dedicated non-personal QA Google/YTM account with Liked Songs (`> 100` tracks if testing continuation) & playlists |
| **Storage Headroom** | Free-disk floor (`50 MB`) & quota (`2 GB` default) checks | `/data` free space recorded via `df -h /data`; optional low-quota override test via `ytm_offline_download_quota_bytes` |

---

## 2. Pre-Upgrade Verification & In-Place Upgrade Procedure (`1.8.4+16 -> 1.8.5+17`)

Run in Windows PowerShell 5.1:

```powershell
# 1. Verify signed v1.8.5 APK SHA-256
Get-FileHash "$env:TEMP\paws_v185_verify\app-release.apk" -Algorithm SHA256
# Expected: 7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6

# 2. Verify connected device and pre-upgrade v1.8.4+16 state
adb devices -l
adb -s BAB00016546 shell dumpsys package com.example.paws_music | findstr /I "versionCode versionName firstInstallTime lastUpdateTime"
# Expected pre-upgrade: versionCode=16 minSdk=24 targetSdk=36, versionName=1.8.4

# 3. Record pre-upgrade app data footprint (counts only; no personal filenames)
adb -s BAB00016546 shell ls -la /sdcard/Android/data/com.example.paws_music/files 2>$null
adb -s BAB00016546 logcat -c

# 4. Perform in-place upgrade to v1.8.5+17
adb -s BAB00016546 install -r "$env:TEMP\paws_v185_verify\app-release.apk"
# Expected: Performing Streamed Install ... Success

# 5. Verify post-upgrade package metadata and cold launch (0 fatal crashes)
adb -s BAB00016546 shell dumpsys package com.example.paws_music | findstr /I "versionCode versionName lastUpdateTime"
# Expected: versionCode=17, versionName=1.8.5
adb -s BAB00016546 shell am start -W -n com.example.paws_music/.MainActivity
# Expected: Status: ok, LaunchState: COLD, TotalTime recorded

# 6. Verify 0 fatal runtime crashes and clean startup orphan .part cleanup
adb -s BAB00016546 logcat -d | findstr /I "FATAL AndroidRuntime E/flutter YTM-"
```

**Expected Pass Criteria (`UPG-185`):**
1. `adb install -r` returns `Success` without uninstalling (proving signing certificate parity between `v1.8.4+16` and `v1.8.5+17`).
2. `dumpsys package` reports `versionCode=17` and `versionName=1.8.5`.
3. `am start -W` reaches `Status: ok` with `0` `FATAL EXCEPTION` / `AndroidRuntime` crashes.
4. Existing Drift SQLite library, playlists, favorites, and playback settings remain intact after upgrade.

---

## 3. Sanitized `logcat` & Diagnostic Log Collection Commands

`AppLogger` (`lib/core/services/diagnostics/app_logger.dart`) and `CrashReporter` (`lib/core/services/diagnostics/crash_reporter.dart`) scrub `Authorization`, `Cookie`, `Set-Cookie`, `SAPISID`, `__Secure-*`, `LOGIN_INFO`, `YSC`, `X-Goog-Visitor-Id`, `X-Goog-PageId`, and query parameters (`lsig`, `sig`, `expire`, `token`, `cpn`, `ip`, `n`). Use the following sanitized capture commands during test runs:

```powershell
# Clear ring buffer before a test case
adb -s BAB00016546 logcat -c

# Capture relevant app/audio/WebView/crash tags only and scrub sensitive tokens if any appear in OS logs
adb -s BAB00016546 logcat -d -v time |
  Select-String -Pattern "flutter|YTM-Proxy|YTM-InnerTube|AudioService|MediaSession|AndroidRuntime|FATAL EXCEPTION|chromium|WebView" |
  ForEach-Object {
    $line = $_.Line
    $line = $line -replace '(?i)(Cookie|Set-Cookie|Authorization)\s*[:=]\s*[^\r\n;]+', '$1=[REDACTED]'
    $line = $line -replace '(?i)((?:\?|&)(?:lsig|sig|expire|token|cpn|ip|n)=)[^&\s]+', '$1[REDACTED]'
    $line = $line -replace '(?i)(X-Goog-(?:Visitor-Id|PageId)\s*[:=]\s*)[^\s,;]+', '$1[REDACTED]'
    $line
  }
```

---

## 4. Source-Verified Wave 3 Test Procedures (`YTM-01`–`YTM-10`)

Each `YTM-01`–`YTM-10` procedure below is derived directly from Wave 1 & Wave 3 production code and mapped to its corresponding Phase D / Phase E findings in [`FINDINGS_REGISTER.md`](../audits/remediation/FINDINGS_REGISTER.md).

### `YTM-01` — WebView Login, Hardened `WebSettings`, & Chromium SQLite Cookie Purge
- **Maps to Findings:** Phase D `YTM-01` (`P1`), `YTM-03` (`P2`)
- **Source Verification:**
  - `YouTubeLoginActivity.kt:183-196` sets `javaScriptEnabled = true`, `domStorageEnabled = true`, `allowFileAccess = false`, `allowContentAccess = false`, and omits deprecated `databaseEnabled`.
  - `YouTubeLoginActivity.kt:206-215` enforces `scheme == "https" && isAllowedLoginHost(uri.host)` across the 9 allowlisted Google/YouTube hosts (`accounts.google.com`, `music.youtube.com`, `youtube.com`, `www.youtube.com`, `m.youtube.com`, `myaccount.google.com`, `consent.google.com`, `consent.youtube.com`, `accounts.youtube.com`).
  - `YouTubeLoginActivity.kt:321-370, 379` runs `clearWebViewArtifacts()` on login completion (`tryCompleteLogin`) and on cancel (`onDestroy`), clearing `WebStorage`, `webView.clearCache(true)`, `clearHistory()`, `clearFormData()`, and `CookieManager.removeSessionCookies`/`removeAllCookies` + `flush()`.
- **Procedure:**
  1. On a **debug APK** (`flutter build apk --debug --no-pub`) installed on `BAB00016546`, open **Settings -> YouTube Music -> Sign in**.
  2. Test back/close cancellation mid-flow before completing login; verify `RESULT_CANCELED` returns cleanly to Settings.
  3. Re-open WebView login, sign in with QA Google/YTM account, confirm `music.youtube.com` loads, and wait for auto-completion (or tap `Done`).
  4. Inspect Chromium WebView storage via `adb`:
     ```powershell
     adb -s BAB00016546 shell "run-as com.example.paws_music strings app_webview/Default/Cookies 2>/dev/null | grep -E 'SAPISID|__Secure-3PAPISID|__Secure-1PAPISID|SIDCC|LOGIN_INFO' || echo CLEAN_NO_AUTH_COOKIES"
     ```
- **Expected Result:** Both post-cancel and post-login inspections report `CLEAN_NO_AUTH_COOKIES` (`0` plaintext auth cookies left in Chromium SQLite), while Settings shows the signed-in QA profile name/avatar.

### `YTM-02` — Encrypted Session Persistence & Synchronous `commit()` Durability
- **Maps to Findings:** Phase D `YTM-06` (`P3`), `YTM-05` (`P2`), Phase E `PROD-15` (`P3`)
- **Source Verification:**
  - `SecureSessionStore.kt:18-24, 82-158` encrypts `ytm_account_session_v1` under `PREFS_NAME = "paws_secure_session"` using `AndroidKeyStore` AES-256-GCM (`KEY_ALIAS = "paws_music_ytm_session_key"`) and uses synchronous `.commit()` on lines `86, 103, 114, 118`.
  - `YouTubeAuthService.loadSession()` (`youtube_auth_service.dart:303-333`) migrates any legacy plaintext `SharedPreferences` entry and deletes the legacy key (`_deleteLegacyPrefsKey()`).
- **Procedure:**
  1. After completing `YTM-01` sign-in, wait `< 1s` and immediately terminate the app process:
     ```powershell
     adb -s BAB00016546 shell am force-stop com.example.paws_music
     adb -s BAB00016546 shell am start -W -n com.example.paws_music/.MainActivity
     ```
  2. Check Settings -> YouTube Music after cold relaunch.
  3. Trigger Sign Out, immediately run `am force-stop com.example.paws_music`, relaunch, and verify signed-out state persists.
- **Expected Result:** Sign-in survives immediate process kill without data loss; sign-out survives immediate process kill without session resurrection (`commit()` durability verified).

### `YTM-03` — Multi-Account `X-Goog-AuthUser`, Cookie Import (`signInWithCookie`), & Startup Revalidation
- **Maps to Findings:** Phase D `YTM-05` (`P2`)
- **Source Verification:**
  - `SettingsScreen` (`settings_screen.dart:312-386`) exposes `ytmSignInWithCookie` (`_showCookieSignInDialog`) wired to `ytmAccountProvider.notifier.signInWithCookie(...)`.
  - `YouTubeAuthService.buildAuthHeaders()` (`youtube_auth_service.dart:259-272`) sets `X-Goog-AuthUser` dynamically from `session.authUser`.
  - `YtmAccountNotifier.build()` (`online_music_provider.dart:91-97, 107-134`) calls `_revalidateSession(backend, session)` on startup and triggers `markSessionExpired()` + `ytmAuthExpiredProvider` banner on HTTP `401`/`403` (`YouTubeInnerTubeException.isAuthExpired`).
- **Procedure:**
  1. Sign out, tap **Sign in with Cookie** in Settings, and test: (a) invalid/empty cookie rejected with snackbar/error; (b) valid QA cookie with `authUser != "0"` (if Brand/secondary account available) accepted and profile enriched.
  2. Simulate expired/revoked cookie (or sign out remotely), cold-restart app, and observe `YtmAccountNotifier` startup revalidation.
- **Expected Result:** Cookie import validates `SAPISID`/`__Secure-*PAPISID`, loads profile cleanly, and expired `401`/`403` credentials trigger `ytmAuthExpiredProvider` expiry state and clear the invalid session without crashing.

### `YTM-04` — Authenticated & Locale-Aware YTM Stream Playback & Zero Secret Leakage
- **Maps to Findings:** Phase D `YTM-07` (`P0`), `YTM-04` (`P2`), Phase E `PROD-14` (`P2`)
- **Source Verification:**
  - `YouTubeMusicService.resolveAudioStream()` + `_resolveViaVisionOs()` (`youtube_music_service.dart:461-495, 812-1014`) forward active `YouTubeAccountSession` (`buildAuthHeaders`) and `resolveLocale()` (`hl`/`gl`), falling back cleanly to anonymous resolution on `401`/`403` without leaking cookies/auth headers into `ResolvedAudioStream.headers`.
  - `CrashReporter.scrubSensitiveData()` (`crash_reporter.dart:29-61, 117-150`) redacts cookies, `Authorization`, `X-Goog-*`, and signed URL params.
- **Procedure:**
  1. Signed in with QA YTM account, search and play: (a) a standard YTM track, (b) an age-restricted or account/Premium-tier track, (c) a region/locale track matching device locale.
  2. Inspect `adb logcat -d` and `app_diagnostic.log` / `crash_reports.log` (via debug `run-as` if using debug build).
  3. Confirm audio plays cleanly and `dumpsys media_session` shows `state=3` (`PLAYING`).
- **Expected Result:** Authenticated/restricted tracks resolve and play without `LOGIN_REQUIRED` failure; zero raw cookies, `SAPISIDHASH`, `X-Goog-*`, or signed `lsig`/`sig`/`token=` values appear in `logcat` or app diagnostic files.

### `YTM-05` — Dynamic `expire=` Stream Cache TTL, LRU 64 Bound, & Rapid-Skip HTTP Cancel
- **Maps to Findings:** Phase D `YTM-09` (`P1`), `YTM-10` (`P2`), `YTM-17` (`P2`)
- **Source Verification:**
  - `YouTubeMusicService.computeEffectiveStreamExpiry()` (`youtube_music_service.dart:333-368`) clamps cache expiry to `min(expire - 120s, expiresInSeconds - 120s, 15m)`.
  - `YouTubeMusicService._maxStreamCacheEntries = 64` and `YouTubeBackend._maxStreamCacheEntries = 64` enforce LRU eviction + proactive `sweepExpiredCaches()`.
  - `AudioPlayerService._loadIndex()` (`audio_player_service.dart:2102-2108`) cancels `_activeYtmResolveToken?.cancel()` (`YouTubeCancelToken`) before starting a new `ytm://` track load.
- **Procedure:**
  1. Queue `>= 10` YTM tracks and rapidly tap **Next** 6–8 times within 3 seconds (`< 500 ms` per tap).
  2. Let the final selected track buffer and play; verify earlier aborted resolutions do not overwrite the current track or log unhandled exceptions.
  3. Let playback sit paused past `15m` (or past URL `expire=` window if observable), then resume or seek to verify cache miss re-resolves cleanly without `403 Forbidden` stale-URL crash.
- **Expected Result:** Rapid skips settle cleanly on the final target track with zero stale-track audio takeover and zero unhandled `YouTubeCancelledException` crashes; post-expiry resume refreshes stream URL cleanly.

### `YTM-06` — Loopback Proxy `?token=`, Backpressure, `429`/Fail-Fast, & Wi-Fi $\leftrightarrow$ Cellular Handoff
- **Maps to Findings:** Phase D `YTM-08` (`P1`), `YTM-11` (`P1`), `YTM-12` (`P1`), `YTM-13` (`P2`), Phase E `PROD-14` (`P2`)
- **Source Verification:**
  - `YouTubeStreamProxy` (`youtube_stream_proxy.dart:30, 140-145, 220-350`) binds `127.0.0.1:<port>`, requires 128-bit `?token=` (`403` on mismatch), uses `sub.pause()` + `response.flush()` backpressure, retries transient chunks (`maxChunkRetries = 2`), and refreshes expired `403`/`410` URLs via `onRefreshStream`.
  - `AudioPlayerService` enforces `maxYtmRecoveriesPerTrack = 3` (`15s` cooldown).
- **Procedure:**
  1. Start streaming a `ytm://` track over Wi-Fi (`logcat` confirms `YTM-Proxy: Listening on 127.0.0.1:...`).
  2. Mid-track (`~00:30`), disable Wi-Fi so the device hands off to active SIM mobile data (LTE/5G), wait `15s`, then re-enable Wi-Fi.
  3. Check `logcat` for `YTM-Proxy` retries/recovery and verify `meminfo` remains stable (`PSS < 250 MB`).
- **Expected Result:** Playback continues or recovers automatically across Wi-Fi $\leftrightarrow$ LTE handoff within recovery budget (`<= 3` per track) with zero proxy OOM or unhandled socket crash.

### `YTM-07` — Offline Download Concurrency Lock & Interactive `YouTubeCancelToken` Cancellation
- **Maps to Findings:** Phase D `YTM-14` (`P1`)
- **Source Verification:**
  - `YouTubeMusicService.downloadTrackToLocal()` (`youtube_music_service.dart:1235-1257`) coalesces concurrent calls per `videoId` via `_activeDownloads[videoId]`.
  - `PlaylistDetailScreen._downloadTrack` / `_downloadAllTracks` (`playlist_detail_screen.dart:312-415`) creates `_batchDownloadCancelToken = YouTubeCancelToken()` and cancels in-flight HTTP downloads on user cancel or screen dispose.
- **Procedure:**
  1. Open a YTM playlist with `>= 5` tracks and tap **Download All**, then immediately tap **Download** on one of those tracks (or navigate away / cancel mid-download).
  2. Observe `downloads/` directory (via debug `run-as` or UI snackbar/library count) and `logcat`.
- **Expected Result:** Duplicate download taps coalesce without `.part` corruption; cancelling/exiting aborts remaining downloads promptly with zero partial/corrupt final `.m4a`/`.webm` files committed to the library DB.

### `YTM-08` — HTTP `206` `Range` Download Resume & Startup Orphan `.part` Cleanup
- **Maps to Findings:** Phase D `YTM-14` (`P1`)
- **Source Verification:**
  - `_executeDownloadTrackToLocal()` (`youtube_music_service.dart:1289-1367`) checks `partFile.length()`, sends `Range: bytes=$existingLen-`, appends on HTTP `206`, preserves `.part` on `YouTubeCancelledException` (`lines 1365-1367`), and verifies exact `expectedBytes` in `_finalizePartFile()`.
  - `App._runStartupTasks()` (`lib/app.dart:72`) calls `unawaited(YouTubeBackend.instance.cleanupOrphanPartFiles())` (`maxAge = 24h` by default).
- **Procedure:**
  1. Cancel a track download partway through (keeping `.part` on disk) and re-trigger download of the same track; confirm download completes cleanly and plays offline.
  2. On a debug build (`run-as`), verify no stale `.part` file remains after completion and test `cleanupOrphanPartFiles` behavior across app restarts (with an aged `.part` if testing >24h cleanup).
- **Expected Result:** Resumed `.part` download produces a byte-accurate playable audio file; startup sweep cleans orphaned `.part` files older than `24h` without touching active downloads.

### `YTM-09` — Offline Free-Disk Safety Floor (`50 MB`), Storage Quota (`2 GB`), `ytClients` Fallback, & Quality Honoring
- **Maps to Findings:** Phase D `YTM-15` (`P1`), `YTM-16` (`P1`)
- **Source Verification:**
  - `YouTubeMusicService` (`youtube_music_service.dart:203-205, 1086-1150`) queries `MainActivity.getAvailableStorageBytes` (`StatFs`), enforces `minFreeDiskSafetyBytes = 50 * 1024 * 1024` (`50 MB`) and `ytm_offline_download_quota_bytes` (`defaultDownloadQuotaBytes = 2 GB`), throwing `DownloadStorageException` when exceeded.
  - `_executeDownloadTrackToLocal` honors user `StreamQuality` (`low`/`medium`/`high`) and falls back through `_clientFallbackOrder` (5 `YoutubeApiClient` profiles).
- **Procedure:**
  1. Set Stream Quality to **Low** vs **High** in Settings and download two tracks; inspect `Song Details` (`bitrate` / `fileSize` / `format`).
  2. Verify `StatFs` available bytes and quota enforcement (on debug/testable device, lower `ytm_offline_download_quota_bytes` below current usage and trigger a download).
- **Expected Result:** Downloaded track format/bitrate reflects selected `StreamQuality`; quota breach surfaces a clean `DownloadStorageException` snackbar without creating partial DB entries or crashing.

### `YTM-10` — Persistent Offline Cover Art, Airplane-Mode Playback, `signOut()` Queue Teardown, & Continuation Pagination
- **Maps to Findings:** Phase D `YTM-16` (`P1`), `YTM-02` (`P2`), `YTM-18` (`P2`)
- **Source Verification:**
  - `_saveOfflineArtwork()` (`youtube_music_service.dart:1180-1220`) writes `<appDocs>/downloads/art/<videoId>.jpg` atomically via `.part` rename.
  - `AudioPlayerService.stopAndStripYouTubeTracksOnSignOut()` (`audio_player_service.dart:3328-3420`) stops active `ytm://` playback on sign-out while preserving local tracks in mixed queues; `YouTubeAuthService._clearSavedYtmQueue()` filters saved v1/v2 queues selectively.
  - `YouTubeInnerTubeService._fetchBrowseSongsPaginated()` (`youtube_innertube_service.dart:152-196`) follows `continuation` tokens up to `maxPages = 10` with `seenTokens` loop protection.
- **Procedure:**
  1. Download a YTM track, clear temporary image cache (or reboot), enable **Airplane Mode**, and play the downloaded `local_ytm_<videoId>` track from Library. Confirm audio plays and cover art renders without network.
  2. Disable Airplane Mode, build a mixed queue (`local` + `ytm://`), play a `ytm://` track, tap **Sign Out** in Settings -> verify playback stops immediately and only `ytm://` items are stripped from the queue (then repeat while playing a `local` track -> verify local playback continues uninterrupted).
  3. Open Liked Songs / a playlist with `> 100` tracks and confirm tracks beyond index `100` load via continuation pagination.
- **Expected Result:** Offline track + artwork work in Airplane Mode; `signOut()` isolates `ytm://` vs local tracks cleanly; Liked Songs / playlists paginate beyond 100 tracks.

---

## 5. Evidence Recording Template (Complete on Hardware Execution)

```markdown
- **Execution Date / Tester:** YYYY-MM-DD / <name>
- **Device & Build:** BAB00016546 (vsmart Active 3, Android 10 API 29) — `1.8.5+17` (`app-release.apk` SHA-256 `7B2DCD...F16E6`)
- **Upgrade (`1.8.4+16 -> 1.8.5+17`):** PASS / FAIL (`versionCode=17`, `TotalTime=____ ms`, `FATAL_COUNT=0`)
- **YTM-01..YTM-10 Verdicts:**
  - `YTM-01`: PASS / FAIL / BLOCKED — <sanitized debug run-as output>
  - `YTM-02`: PASS / FAIL / BLOCKED — <force-stop persistence notes>
  - `YTM-03`: PASS / FAIL / BLOCKED — <cookie import + revalidation notes>
  - `YTM-04`: PASS / FAIL / BLOCKED — <sanitized logcat + playback notes>
  - `YTM-05`: PASS / FAIL / BLOCKED — <rapid skip + post-expiry notes>
  - `YTM-06`: PASS / FAIL / BLOCKED — <Wi-Fi <-> LTE handoff notes>
  - `YTM-07`: PASS / FAIL / BLOCKED — <concurrency lock + cancel notes>
  - `YTM-08`: PASS / FAIL / BLOCKED — <Range 206 resume + orphan .part notes>
  - `YTM-09`: PASS / FAIL / BLOCKED — <quality + quota exception notes>
  - `YTM-10`: PASS / FAIL / BLOCKED — <airplane art + signOut mixed queue + >100 pagination notes>
```
