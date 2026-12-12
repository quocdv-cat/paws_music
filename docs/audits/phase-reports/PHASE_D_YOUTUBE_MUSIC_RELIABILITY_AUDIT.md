# PHASE D – YOUTUBE MUSIC RELIABILITY & SECURITY AUDIT
**Project:** Paws Music (`com.example.paws_music`, `1.8.3+15`)  
**Audit Date:** 2026-12-06  
**Repository Baseline:** `main` (`69288e3`)  
**Audit Mode:** Audit-Only (zero source, configuration, test, or workflow edits performed)

---

## Executive Summary & Scope

This audit evaluates the security, stream-resolution resilience, network reliability, offline/cache integrity, API maintainability, and test coverage of the YouTube Music integration in Paws Music.

### Files Inspected
- **YouTube Core Services:**
  - `lib/core/services/youtube/youtube_backend.dart`
  - `lib/core/services/youtube/youtube_auth_service.dart`
  - `lib/core/services/youtube/youtube_innertube_service.dart`
  - `lib/core/services/youtube/youtube_music_service.dart`
  - `lib/core/services/youtube/youtube_stream_proxy.dart`
- **State, Routing & UI Integration:**
  - `lib/providers/online_music_provider.dart`
  - `lib/app.dart`
  - `lib/core/routes/app_router.dart`
  - `lib/screens/playlists/playlist_detail_screen.dart`
  - `lib/screens/explore/explore_screen.dart`
  - `lib/screens/settings/settings_screen.dart`
- **Audio, Storage, Backup & Diagnostics:**
  - `lib/core/services/audio/audio_player_service.dart`
  - `lib/core/services/media/artwork_disk_cache.dart`
  - `lib/core/services/backup/backup_service.dart`
  - `lib/repositories/song_repository.dart`
  - `lib/core/services/diagnostics/app_logger.dart`
  - `lib/core/services/diagnostics/crash_reporter.dart`
- **Android Native & Manifest Configuration:**
  - `android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt`
  - `android/app/src/main/kotlin/com/example/paws_music/SecureSessionStore.kt`
  - `android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt`
  - `android/app/src/main/AndroidManifest.xml`
  - `android/app/src/main/res/xml/backup_rules.xml`
  - `android/app/src/main/res/xml/data_extraction_rules.xml`
  - `android/app/src/main/res/xml/network_security_config.xml`
  - `pubspec.yaml`
- **Automated Test Suites Executed (`flutter test --no-pub -j 2`):**
  - `test/square_upgrades_test.dart`
  - `test/audit_regression_test.dart`
  - `test/comprehensive_audit_test.dart`
  - `test/p1_crash_cache_test.dart`
  - `test/p2_audio_smart_test.dart`

### Overall Assessment
Paws Music implements several solid foundational security and isolation controls:
- Account cookies are stored in Android `SharedPreferences` encrypted via **AndroidKeyStore AES-256-GCM** (`SecureSessionStore.kt`), excluded from Android cloud/device backups, excluded from JSON user backups, and scrubbed in `CrashReporter` / `AppLogger`.
- Local playback is strictly isolated from YouTube failures: online tracks use virtual `ytm://<videoId>` URIs (never persisting ephemeral `googlevideo.com` URLs), cold-start queue restoration defers network resolution until explicit playback, and `SongRepository.removeMissingSongs` preserves `ytm://` items.

However, **significant reliability, authentication, and offline-download gaps remain**:
- **P0:** Audio stream resolution (`_resolveViaVisionOs` and `youtube_explode_dart` fallback) is **completely unauthenticated** (ignores user cookies/`SAPISID`) and hardcodes `hl: 'en', gl: 'US'`, breaking age-restricted, uploaded, private, and YouTube Music Premium / high-bitrate streams even when signed in.
- **P1:** Zero HTTP 429 / exponential backoff handling; discarded `playabilityStatus` failure reasons; **un-timeouted** sequential 5-client `youtube_explode_dart` fallback (60–120+ second worst-case stalls); flat 15-minute TTL ignoring signed `expire=` parameters + dual caching with an unbounded cache in `YouTubeMusicService`; un-backpressured stream proxy forwarding; single-shot mid-track error recovery; residual WebView cookies in Chromium SQLite after login/cancel; and offline download deficiencies (no cancellation, no `Range` resume, no disk-space/quota guard, no concurrency lock, missing fallback client list, and volatile remote artwork paths).

> [!IMPORTANT]
> **Verification Scope Boundary:** All automated YouTube tests in the repository use mocked `http.Client` / fake MethodChannel bridges (`86/86` passing on 2026-12-06). Live account authentication (valid/invalid/expired/revoked), Wi-Fi-to-mobile switching mid-stream, HTTP 429 rate limiting, and future compatibility with upstream YouTube/InnerTube protocol changes are **NOT** verified by automated tests and are explicitly marked **UNVERIFIED** where unexecuted. Future compatibility with unofficial YouTube APIs cannot be guaranteed.

---

## 1. Architecture & End-to-End Request / Playback Flow

```mermaid
flowchart TD
    UI["UI Screens (Home, Explore, Playlist, Player, Settings, AppRouter Banner)"]
    Prov["Riverpod Providers (ytmAccountProvider, ytmTracksProvider, ytmLikedSongsProvider)"]
    Backend["YouTubeBackend (Facade + LRU Caches max 64 + authExpiredStream)"]

    UI --> Prov
    Prov --> Backend

    subgraph Auth["Authentication & Secure Storage"]
        AuthSvc["YouTubeAuthService (SAPISIDHASH + Cookie Validator)"]
        Bridge["MainActivity MethodChannel (ytm_auth / secure_storage)"]
        WebLogin["YouTubeLoginActivity (WebView + ytcfg JS Extract)"]
        Keystore["SecureSessionStore (AndroidKeyStore AES-256-GCM)"]
        AuthSvc <--> Bridge
        Bridge --> WebLogin
        Bridge <--> Keystore
    end

    subgraph Browse["Authenticated Metadata & Browse (InnerTube)"]
        InnerTube["YouTubeInnerTubeService (WEB_REMIX 1.20260101.01.00)"]
        YtmApi["music.youtube.com/youtubei/v1/* (20s timeout, 401/403 -> authExpired)"]
        InnerTube -->|SAPISIDHASH + Cookie| YtmApi
    end

    subgraph Stream["Unauthenticated Stream Resolution"]
        MusicSvc["YouTubeMusicService"]
        Primary["Primary: IOS visitor_id + VISIONOS 0.1 player"]
        Probes["Range Probe head 0-1023 & tail (6s timeout each)"]
        Fallback["Fallback: youtube_explode_dart (5 clients, no timeout)"]
        Proxy["YouTubeStreamProxy (127.0.0.1:0, 256KB chunks, max 16 streams)"]
        MusicSvc --> Primary
        Primary --> Probes
        Primary -->|Fail| Fallback
        Fallback --> Proxy
    end

    subgraph Playback["Playback & Offline Persistence"]
        Player["AudioPlayerService (_loadGeneration guard + 1x error recovery)"]
        Exo["just_audio / ExoPlayer"]
        DlFile["<appDocs>/downloads/videoId.ext (.part atomic rename)"]
        DriftDB["Drift SQLite (ytm://videoId vs local_ytm_videoId)"]
        Player --> Exo
        Player -.->|Mid-stream Error 1x| Backend
    end

    Backend <--> AuthSvc
    Backend --> InnerTube
    Backend --> MusicSvc
    Probes -->|requiresProxy: false (direct HTTPS / HLS)| Player
    Proxy -->|requiresProxy: true (http://127.0.0.1:port/stream/id)| Player
    UI -->|downloadToLocal| Backend
    MusicSvc -->|Stream.high + size check| DlFile
    UI -->|upsertSongs| DriftDB
```

### Component Responsibilities

| Component | Primary Role | Observed File |
| :--- | :--- | :--- |
| **YouTubeBackend** | Singleton facade coordinating auth, InnerTube browse, stream resolution/prefetching, and offline downloads; maintains bounded `LinkedHashMap` caches (`max 64`, 15m stream TTL, 10m home/explore/related, 30m playlist) and broadcasts `authExpiredStream`. | `lib/core/services/youtube/youtube_backend.dart` |
| **YouTubeAuthService** | Manages `YouTubeAccountSession` via `MethodChannelYouTubeSecureStorage`, migrates/deletes legacy plaintext `SharedPreferences`, validates `SAPISID` cookies, prevents CRLF injection, generates `SAPISIDHASH` (`SHA-1`), and cleans up WebView/cache/queue on sign-out. | `lib/core/services/youtube/youtube_auth_service.dart` |
| **YouTubeInnerTubeService** | Executes authenticated `POST` calls (`20s` timeout) to `music.youtube.com/youtubei/v1/*` (`account/account_menu`, `browse`) using `WEB_REMIX` (`1.20260101.01.00`), emits `YouTubeInnerTubeException(isAuthExpired: true)` on `401`/`403`, and parses recursive renderer JSON. | `lib/core/services/youtube/youtube_innertube_service.dart` |
| **YouTubeMusicService** | Searches/explores/fetches related tracks, resolves playable audio URLs (`VISIONOS` InnerTube primary + 5-client `youtube_explode_dart` fallback), extracts `loudnessDb`, and downloads tracks to `<appDocs>/downloads/`. | `lib/core/services/youtube/youtube_music_service.dart` |
| **YouTubeStreamProxy** | Binds `127.0.0.1:0` loopback HTTP server (`maxRegisteredStreams = 16`), serves `256 KB` bounded upstream Range chunks (`15s` connect, `20s` read timeouts), and halves chunk size down to `64 KB` on `403`. | `lib/core/services/youtube/youtube_stream_proxy.dart` |
| **SecureSessionStore (Kotlin)** | Encrypts/decrypts cookie session JSON in `paws_secure_session` using `AndroidKeyStore` AES-256-GCM (`GCM_TAG_LENGTH_BITS = 128`, randomized IV); purges corrupt/invalidated entries. | `android/app/src/main/kotlin/com/example/paws_music/SecureSessionStore.kt` |
| **YouTubeLoginActivity (Kotlin)** | Embedded WebView for Google/YTM login (`exported="false"`), restricts navigation to 9 HTTPS `ALLOWED_HOSTS`, detects `SAPISID` on `music.youtube.com`, reads `ytcfg` (`VISITOR_DATA`, `DATASYNC_ID`), and returns credentials. | `android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt` |
| **online_music_provider.dart** | Riverpod `YtmAccountNotifier` + `FutureProvider`s for liked songs, playlists, personalized home, explore, new releases, music videos, search, and related tracks; toggles `ytmAuthExpiredProvider` banner. | `lib/providers/online_music_provider.dart` |
| **AudioPlayerService** | Resolves `ytm://` URIs at playback time (never at cold-start restore), wraps `requiresProxy` streams in `YouTubeStreamProxy`, retries initial load failures once, prefetches next `ytm://` track, and attempts single-shot mid-stream recovery. | `lib/core/services/audio/audio_player_service.dart` |

---

## 2. Authentication & Session Security Findings

### Verified Positive Controls
1. **Platform-Backed Encrypted Storage (`SecureSessionStore.kt`):** Uses `AndroidKeyStore` alias `paws_music_ytm_session_key` with `AES/GCM/NoPadding`, `256`-bit key, `128`-bit authentication tag, and `setRandomizedEncryptionRequired(true)` (`SecureSessionStore.kt:20-25, 146-154`). Corrupt/un-decryptable entries are deleted cleanly (`SecureSessionStore.kt:85-88, 101-104`).
2. **Fail-Closed Storage Abstraction (`youtube_auth_service.dart`):** `MethodChannelYouTubeSecureStorage` refuses to silently fall back to plaintext `SharedPreferences` on non-Android targets outside `FLUTTER_TEST` (`UnsupportedError`). On first `loadSession()`, any legacy `SharedPreferences` key `ytm_account_session_v1` is migrated into secure storage and removed from `SharedPreferences` (`youtube_auth_service.dart:298-315`).
3. **Backup & Extraction Isolation:**
   - `AndroidManifest.xml:16-18` sets `android:allowBackup="false"` and binds `@xml/backup_rules` & `@xml/data_extraction_rules`, both excluding `paws_secure_session.xml` and `FlutterSharedPreferences.xml`.
   - `BackupService` exports/imports user library tables and non-secret app settings only; it never exports `ytm_account_session_v1` or secure-storage contents.
4. **Input & Transport Safeguards:**
   - `YouTubeAuthService.signInWithCookie` rejects `\r`/`\n` (CRLF header injection protection) and validates presence of `SAPISID`, `__Secure-3PAPISID`, or `__Secure-1PAPISID` (`youtube_auth_service.dart:202-219, 396-419`).
   - `YouTubeLoginActivity` has `android:exported="false"` (`AndroidManifest.xml:46`), limits WebView redirects to `https://` + 9 explicit Google/YouTube `ALLOWED_HOSTS` (`YouTubeLoginActivity.kt:35-45, 164-174`), and does **not** override `onReceivedSslError` to ignore TLS errors.
5. **Diagnostic Log Scrubbing:**
   - Zero raw `print()` or `debugPrint()` calls exist in `lib/core/services/youtube/`, `lib/providers/`, or `lib/screens/`.
   - `AppLogger` passes every message/tag/error/stack trace through `CrashReporter.scrubSensitiveData` (`app_logger.dart:47, 169-177`), which redacts `Authorization` (`SAPISIDHASH`/`Bearer`/`Basic`), `Cookie`/`Set-Cookie` headers, primary Google session cookies (`SAPISID`, `APISID`, `HSID`, `SSID`, `SID`, `__Secure-*`), and signed stream query params (`lsig`, `sig`, `expire`, `token`, `cpn`, `ip`, `n`) (`crash_reporter.dart:29-56, 112-141`).
6. **401/403 Expiration Handling:** `YouTubeInnerTubeService._post` throws `YouTubeInnerTubeException(isAuthExpired: true)` on `401`/`403` (`youtube_innertube_service.dart:99-105`), broadcast via `YouTubeBackend.authExpiredStream`, which clears session state in `YtmAccountNotifier` and raises the top re-sign-in banner (`app_router.dart:467-483`).

### Authentication & Security Findings

| ID | Severity | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **YTM-01** | **P1** | **Unencrypted residual WebView cookie & storage persistence:** `YouTubeLoginActivity` calls `cookieManager.flush()` (`YouTubeLoginActivity.kt:234`) upon login completion and never clears `CookieManager`, `WebStorage`, or cache in `onDestroy()`. Google/YouTube auth cookies remain readable in unencrypted Chromium WebView SQLite on disk until the user explicitly triggers `signOut()` (and persist indefinitely if login is cancelled mid-flow). | `YouTubeLoginActivity.kt:138-140, 234, 282-288`; `MainActivity.kt:72-89` |
| **YTM-02** | **P2** | **Incomplete `signOut()` playback & queue teardown:** `YouTubeAuthService.signOut()` (`youtube_auth_service.dart:342-373`) clears storage, WebView cookies, and proxy streams, **but**: (a) it never stops or clears an actively playing `ytm://` track in `AudioPlayerService`; (b) `_clearSavedYtmQueue()` deletes the **entire** `player_saved_queue` if even one `ytm://` song is mixed with local songs, while leaving `player_saved_position_ms` orphaned. | `youtube_auth_service.dart:342-373`; `online_music_provider.dart:164-170` |
| **YTM-03** | **P2** | **`YouTubeLoginActivity` WebView hardening & UA spoofing risks:** WebView leaves default `allowFileAccess`/`allowContentAccess` enabled (not explicitly set `false`), enables deprecated `databaseEnabled = true`, and strips `; wv` / `Version/4.0 ` from `userAgentString` (`YouTubeLoginActivity.kt:151-153`). Stripping `; wv` works around Google's embedded WebView policy block and risks OAuth rejection or Google account security flags. | `YouTubeLoginActivity.kt:142-154` |
| **YTM-04** | **P2** | **Incomplete cookie/header redaction in `CrashReporter.scrubSensitiveData`:** The regex list (`crash_reporter.dart:29-56`) misses standalone Google session/anti-abuse cookies (`LOGIN_INFO`, `SIDCC`, `__Secure-1PSIDCC`, `__Secure-3PSIDCC`, `__Secure-1PSIDTS`, `__Secure-3PSIDTS`, `YSC`, `VISITOR_INFO1_LIVE`) and `X-Goog-Visitor-Id` / `X-Goog-PageId` headers if logged outside a `Cookie:` line. | `crash_reporter.dart:29-56, 112-141` |
| **YTM-05** | **P2** | **Hardcoded `X-Goog-AuthUser: '0'`, no startup session freshness validation, and unwired cookie import UI:** `buildAuthHeaders` always sets `X-Goog-AuthUser: '0'` (`youtube_auth_service.dart:249`), limiting multi-account switching; `loadSession()` checks only non-empty `SAPISID` without revalidating expired server sessions on startup; `signInWithCookie()` and localized strings (`ytmSignInWithCookie`) exist in service/provider layers but are not exposed anywhere in `SettingsScreen` (`settings_screen.dart:202-316`). | `youtube_auth_service.dart:249, 298-340`; `settings_screen.dart:202-316` |
| **YTM-06** | **P3** | **Async `SharedPreferences.apply()` for secure key write/delete & intra-app Intent transport:** `SecureSessionStore.kt:86, 103, 114, 118` uses asynchronous `apply()` instead of `commit()` for encrypted session writes and deletion; raw cookie strings transit through intra-app `Intent` extras (`YouTubeLoginActivity.kt:262-268`). | `SecureSessionStore.kt:86, 103, 114, 118`; `YouTubeLoginActivity.kt:262-268` |

---

## 3. Stream Resolution Findings

### Resolution Pipeline Observed (`youtube_music_service.dart`)
1. **Cache lookup:** Checks `YouTubeBackend._streamCache` (LRU capped at `64`, `15m` TTL) **and** `YouTubeMusicService._streamCache` (`15m` TTL) unless `forceRefresh == true`.
2. **Primary Strategy (`_resolveViaVisionOs`):**
   - Calls unauthenticated `POST https://www.youtube.com/youtubei/v1/visitor_id` spoofing `IOS 20.10.4` (`8s` timeout; `visitorData` cached `30m`).
   - Calls unauthenticated `POST https://www.youtube.com/youtubei/v1/player` spoofing `VISIONOS 0.1` (`10s` timeout), extracting `playerConfig.audioConfig.loudnessDb`.
   - Filters `streamingData.adaptiveFormats` with `mimeType` starting `audio/` and non-empty direct `url` (skipping `signatureCipher`), orders by `StreamQuality`, probes both head (`bytes=0-1023`, `6s` timeout) and tail (`bytes=(len-1024)..(len-1)`, `6s` timeout), returning `requiresProxy: false`; else falls back to `hlsManifestUrl` (`bitrateKbps: 128`, `format: 'HLS'`).
3. **Fallback Strategy (`youtube_explode_dart`):**
   - Sequentially iterates `[androidSdkless, android, ios, androidVr, tv]` calling `_yt.videos.streamsClient.getManifest(videoId, ytClients: [client])`.
   - Orders `audioOnly` streams by `StreamQuality`, probes head `bytes=0-1023` (`6s` timeout), and returns `requiresProxy: true`.

### Stream Resolution Findings

| ID | Severity | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **YTM-07** | **P0** | **Stream resolution is 100% unauthenticated and region-locked (`en`/`US`):** Neither `_resolveViaVisionOs` nor the `youtube_explode_dart` fallback attaches the user's YouTube Music session cookies or `SAPISIDHASH`, and `VISIONOS` hardcodes `'hl': 'en', 'gl': 'US'` (`youtube_music_service.dart:360-386`). Signed-in users cannot stream age-restricted tracks, private/uploaded library items, or YouTube Music Premium high-bitrate (`256 kbps AAC`) streams, and face unnecessary regional restrictions. | `youtube_music_service.dart:251-300, 349-484`; `youtube_backend.dart:154-230` |
| **YTM-08** | **P1** | **Missing HTTP 429 rate-limit backoff, discarded `playabilityStatus`, and un-timeouted 5-client fallback:** `_resolveViaVisionOs` silently returns `null` on non-200 HTTP responses (`line 389`) and ignores `playabilityStatus.status`/`reason` (`LOGIN_REQUIRED`, `UNPLAYABLE`, `AGE_CHECK_REQUIRED`). The `youtube_explode_dart` fallback has **no per-client timeout** and **no backoff**, hammering all 5 clients sequentially even on `429 Too Many Requests` or permanently dead videos—creating **60–120+ second worst-case stalls**. | `youtube_music_service.dart:251-300, 389-410` |
| **YTM-09** | **P1** | **Cache TTL ignores YouTube signed `expire=` timestamp + dual cache inconsistency:** Both `YouTubeBackend` and `YouTubeMusicService` cache resolved URLs for a static `15 minutes` without parsing the `expire=` Unix timestamp inside `googlevideo.com` URLs or `expiresInSeconds`. Worse, `YouTubeBackend._streamCache` is bounded (`64`), while `YouTubeMusicService._streamCache` is an **unbounded** `Map` (`youtube_music_service.dart:69-72`). | `youtube_music_service.dart:66-72, 232-249`; `youtube_backend.dart:41-59` |
| **YTM-10** | **P2** | **No active request cancellation & codec-agnostic quality selection:** Skipping rapidly between `ytm://` tracks does not abort in-flight HTTP `player`/`getManifest` requests (`AudioPlayerService` only discards results after completion via `_loadGeneration`). `_orderByQuality` ranks formats purely by numeric bitrate (`low`/`medium`/`high`) without distinguishing Opus vs AAC efficiency, and `hlsManifestUrl` ignores user quality (`bitrateKbps: 128`). | `youtube_music_service.dart:448-515`; `audio_player_service.dart:1925-2010` |

---

## 4. Network & Playback Reliability Findings

### Verified Positive Controls
- **Local Music Isolation:** Songs whose `filePath` does not start with `ytm://` never invoke `YouTubeBackend`, `YouTubeMusicService`, or `YouTubeStreamProxy`. Cold-start queue restoration in `AudioPlayerService` defers resolving `ytm://` URLs until explicit `play()`.
- **Race Protection:** `_loadGeneration` monotonic counters in `AudioPlayerService` ignore stale stream resolutions after the user skips tracks (`comprehensive_audit_test.dart`, `audio_player_service.dart:857-914`).
- **Loopback & TLS Posture:** `YouTubeStreamProxy` binds strictly to `127.0.0.1:0` (never `0.0.0.0`) with `maxRegisteredStreams = 16`, while `network_security_config.xml` enforces `cleartextTrafficPermitted="false"` globally with cleartext allowed solely for `127.0.0.1` and `localhost`.

### Network & Playback Findings

| ID | Severity | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **YTM-11** | **P1** | **Brittle mid-stream recovery on network switches, 429s, or DNS/TLS resets:** `YouTubeStreamProxy` only retries upstream HTTP `403` (by halving chunk size down to `64 KB`); mid-track transient socket resets, DNS/TLS glitches (e.g., Wi-Fi $\rightarrow$ cellular handoff), HTTP `429`, or `5xx` immediately close the socket (`youtube_stream_proxy.dart:152-215`). Upstream recovery in `AudioPlayerService._handlePlaybackStreamError` is capped at **1 attempt per track load** (`_lastStreamRecoveryGen != _loadGeneration` at `audio_player_service.dart:857-914`), so a second drop stops playback. | `youtube_stream_proxy.dart:152-215`; `audio_player_service.dart:857-914` |
| **YTM-12** | **P1** | **Un-backpressured streaming in `YouTubeStreamProxy`:** Inside `_handleRequest`, chunks read from upstream (`chunkSizeBytes = 256 KB`) are piped via synchronous `response.add(data)` without `await response.flush()` or stream backpressure (`youtube_stream_proxy.dart:192-210`). When network bandwidth exceeds ExoPlayer's playback/buffer rate, buffered chunks queue unboundedly in Dart VM memory. | `youtube_stream_proxy.dart:192-210` |
| **YTM-13** | **P2** | **Unauthenticated loopback proxy & missing in-flight request deduplication:** Any local Android app on the device can query `http://127.0.0.1:<port>/stream/<videoId>` without an ephemeral per-session token (`youtube_stream_proxy.dart:94-119`). Additionally, despite declaring `ACCESS_NETWORK_STATE` (`AndroidManifest.xml:3`), YTM services perform no pre-flight connectivity check and do not coalesce concurrent identical `searchTracks` / `getHomeFeed` / `getRelatedTracks` calls. | `youtube_stream_proxy.dart:94-119`; `youtube_backend.dart:240-505` |

---

## 5. Cache & Offline Functionality Findings

### Verified Positive Controls
- **Clear Separation of Ephemeral Stream URLs vs Offline Audio Files:** Online YTM tracks are stored in Drift SQLite with `filePath: 'ytm://<videoId>'`—temporary signed `googlevideo.com` URLs are **never** persisted to the database or `SharedPreferences`. Offline downloaded tracks receive distinct records (`id: 'local_ytm_<videoId>'`, `filePath: '<appDocs>/downloads/<videoId>.<ext>'`).
- **Atomic Download Finalization:** `YouTubeMusicService.downloadTrackToLocal` streams into `<target>.part`, verifies byte counts (`actualSize == expectedBytes` when known, > 0 always), and atomically renames to the final path.
- **Artwork Disk Cache Bounds:** `ArtworkDiskCache` caps thumbnail disk cache at `100 MB` LRU and `30-day` TTL.

### Cache & Offline Findings

| ID | Severity | Finding | Evidence |
| :--- | :--- | :--- | :--- |
| **YTM-14** | **P1** | **No download cancellation, no `Range` resume, no concurrency guard, and orphan `.part` accumulation:** Neither `downloadToLocal` nor `downloadTrackToLocal` accepts a cancellation token; leaving `YtmPlaylistDetailScreen` leaves `_downloadAllTracks` running un-cancellably (`playlist_detail_screen.dart:337-390`). Starting a download unconditionally deletes `<file>.part` (`youtube_music_service.dart:592, 660`)—losing 100% progress on interruption, and tapping twice concurrently races on the same `.part` file. Orphaned `.part` files from crashes are never cleaned on startup. | `youtube_music_service.dart:566-699`; `playlist_detail_screen.dart:313-390` |
| **YTM-15** | **P1** | **Missing disk-space check & offline storage quota:** Unlike `AppUpdateService`, `downloadTrackToLocal` performs no free-space check before downloading audio and enforces no maximum disk budget for `<appDocs>/downloads/`. | `youtube_music_service.dart:566-699` |
| **YTM-16** | **P1** | **Broken offline artwork, omitted fallback clients, and ignored quality preference on downloads:** Downloaded `Song` entries retain the remote `https://` `artworkPath` (`ytmSong.copyWith(...)`); because `ArtworkDiskCache` lives in volatile `getTemporaryDirectory()`, Android OS cache pruning removes cover art offline. Furthermore, the `youtube_explode_dart` download fallback (`youtube_music_service.dart:647-698`) does **not** cycle through the 5 `ytClients` fallback list (causing 403 failures whenever `VISIONOS` fails), and primary downloads hardcode `StreamQuality.high` ignoring user preference (`line 585`). | `youtube_music_service.dart:585, 616-637, 647-698`; `artwork_disk_cache.dart` |
| **YTM-17** | **P2** | **Unbounded `YouTubeMusicService._streamCache` and lazy-only cache eviction:** `YouTubeMusicService._streamCache` lacks the 64-entry LRU eviction present in `YouTubeBackend`, and expired metadata/stream entries are only purged lazily when the same key is requested again. | `youtube_music_service.dart:69-72`; `youtube_backend.dart:41-59` |

---

## 6. API Compatibility, Maintenance & Policy Risks

### Hardcoded Upstream Identifiers & Dependencies

| Identifier / Dependency | Hardcoded Value | Location | Risk |
| :--- | :--- | :--- | :--- |
| **InnerTube Web Client** | `WEB_REMIX`, `clientVersion: '1.20260101.01.00'` | `youtube_innertube_service.dart:57, 71-72` | Server deprecation or schema change breaks Account, Liked Songs, Playlists, Home, and Explore. |
| **Auth Browser Spoof** | `Chrome/126.0.0.0 Mobile` | `youtube_auth_service.dart:250-251` | Aging UA string may trigger Google anti-bot challenges or `401`/`403`. |
| **Primary Visitor Client** | `IOS`, `clientVersion: '20.10.4'` | `youtube_music_service.dart` | Hardcoded visitor ID client; can return `400`/`403` when retired by YouTube. |
| **Primary Player Client** | `VISIONOS 0.1`, `osVersion: 1.3.21O771`, `RealityDevice14,1` | `youtube_music_service.dart:360-386` | Spoofing an obscure client avoids PO-token/n-sig checks today, but YouTube frequently patches client loopholes without warning. |
| **Stream Extractor SDK** | `youtube_explode_dart: ^3.1.0` | `pubspec.yaml:56` | Dependent on library updates whenever YouTube updates player JS cipher / PO-token enforcement. |

### Fragile Parsing, Missing Fallbacks & Distribution Risks
1. **Fragile Recursive Parsing & Missing Pagination (`YTM-18`, P2):** `YouTubeInnerTubeService` uses deep recursive tree walks (`_findAllByKey`, `_findFirstByKey` at `youtube_innertube_service.dart:544-579`) over `musicResponsiveListItemRenderer` and `musicTwoRowItemRenderer`. Badge filtering (`_looksLikeMetadataBadge`, `lines 495-504`) only matches English strings (`song`, `video`, `album`, `plays`, `views`), even though localized responses can differ if locale ever changes. **No `continuation` token fetching is implemented**: Liked Songs, Playlists, Search, and Playlist Tracks silently truncate after page 1 (~100 items).
2. **Silent Empty-State Degradation:** `_runInnerTube` in `YouTubeBackend` logs errors while some playlist/home/explore methods or providers catch non-auth errors and return `[]`, making upstream InnerTube breakage indistinguishable from an empty library to the user.
3. **Terms-of-Service & Play Store Policy Risks:**
   - Scraping unauthenticated/spoofed (`VISIONOS`/`IOS`) InnerTube `player` endpoints, bypassing WebView OAuth markers (`; wv`), extracting raw audio streams outside official YouTube Android SDK/IFrame players, supporting background audio playback of YouTube content, and downloading YouTube audio to local storage (`downloadTrackToLocal`) conflict with **YouTube Terms of Service** and **Google Play Store Device and Network Abuse / Unauthorized YouTube Downloader policies**.
   - **No compatibility claim:** Nothing in static code or pinned client versions guarantees continued operation against future YouTube server changes (PO tokens, cipher rotation, or InnerTube renderer changes).

---

## 7. Test Coverage Matrix

### Executed Automated Run (Verified 2026-12-06)
```text
flutter test --no-pub -j 2 test/square_upgrades_test.dart test/audit_regression_test.dart test/comprehensive_audit_test.dart test/p1_crash_cache_test.dart test/p2_audio_smart_test.dart
-> 00:12 +86: All tests passed! (Exit code 0)
```
*(All 86 tests in these suites passed using mocked `http.Client`, fake `YouTubeAuthBridge`, and in-memory `InMemoryYouTubeSecureStorage`.)*

| # | Scenario | Automated (Mocked / Unit) Status | Real YouTube Account & Live Network Status | Coverage Gaps |
| :--- | :--- | :--- | :--- | :--- |
| 1 | **Valid login** | **PASS (Mocked):** `YouTubeAuthService` WebView persistence (`square_upgrades_test.dart`), profile fetch (`AccountInfo`) | **UNVERIFIED:** Automated suite does not test real Google OAuth / `YouTubeLoginActivity` WebView flow on device | Real `ytcfg` extraction & multi-account/2FA WebView flow untested |
| 2 | **Invalid login** | **PASS (Mocked):** Rejects missing `SAPISID` / CRLF injection (`youtube_auth_service.dart`) | **UNVERIFIED:** Live invalid/cancelled Google login not tested automatically | Android `YouTubeLoginActivity` UI cancel/error paths untested |
| 3 | **Expired session** | **PASS (Mocked):** InnerTube HTTP `401`/`403` emits `authExpiredStream`, clears session, sets `ytmAuthExpiredProvider` (`comprehensive_audit_test.dart:1089`) | **UNVERIFIED:** No live expired-cookie test against `music.youtube.com` | Startup check of stale cached cookie before user action missing |
| 4 | **Revoked session** | **PASS (Mocked):** Covered identically via HTTP `401`/`403` and explicit `signOut()` (`square_upgrades_test.dart:210`) | **UNVERIFIED:** Google account password/token revocation live behavior unverified | Active `ytm://` playback stops only at next chunk 403/expire, not immediately on `signOut()` |
| 5 | **Cookie import** | **PASS (Mocked):** `signInWithCookie` extraction & `SAPISIDHASH` header formatting tested in unit suite | **UNVERIFIED:** No UI entry point exists in `SettingsScreen` | Dead feature in UI; needs UI wiring or removal |
| 6 | **Search** | **PASS (Mocked):** Unit parsing helpers tested (`YouTubeMusicService` / `YouTubeInnerTubeService`) | **UNVERIFIED (Audit Window):** No automated live search test; prior manual Pixel 6a test is outside automated CI | Search network error differentiation & pagination untested |
| 7 | **Track details** | **PASS (Mocked):** `Yt` `loudnessDb`, duration parsing, and YouTube description credits tested (`p2_audio_smart_test.dart`, `auto_lyrics_and_credits_test.dart`) | **UNVERIFIED:** Live `getHomeFeed`/`getRelatedTracks` against real InnerTube unverified | Multi-artist / localized metadata badge edge cases |
| 8 | **Stream resolution** | **PASS (Mocked):** `VISIONOS` + `visitor_id`, `forceRefresh: true`, and `loudnessDb` mocked (`square_upgrades_test.dart:731`, `comprehensive_audit_test.dart:1205`) | **UNVERIFIED:** 5-client `youtube_explode_dart` fallback, Premium/age-restricted/geo-blocked tracks untested against live YouTube | Fallback client timeouts, unauthenticated Premium/private rejection |
| 9 | **Playback** | **PASS (Mocked):** `YouTubeStreamProxy` chunking (`square_upgrades_test.dart:638`), LRU limit 64 (`audit_regression_test.dart:212`), cold-start deferral (`comprehensive_audit_test.dart`) | **UNVERIFIED (Audit Window):** No instrumented ExoPlayer live YTM playback test in automated CI | Long-duration YTM playback, mid-track proxy backpressure, HLS seek |
| 10 | **Network switching** | **FAIL / UNCOVERED:** No automated test simulates socket reset / interface switch during proxy chunk streaming | **UNVERIFIED:** Wi-Fi $\leftrightarrow$ LTE handoff not tested in this audit | Single-shot recovery (`_lastStreamRecoveryGen`) & proxy lack of socket retry |
| 11 | **Offline downloads** | **FAIL / UNCOVERED:** Zero automated unit/integration tests for `downloadTrackToLocal` or `downloadToLocal` | **UNVERIFIED:** Live download cancellation, partial `.part` resume, disk-full handling untested | Cancellation, resume, concurrency guard, quota, local artwork |
| 12 | **Offline playback** | **PASS (Partial):** Local `removeMissingSongs` & cold-start `ytm://` offline deferral tested (`comprehensive_audit_test.dart:1051`) | **UNVERIFIED:** End-to-end offline playback of downloaded `local_ytm_<videoId>` without network untested | Remote `artworkPath` breaks album art offline once temp cache clears |
| 13 | **Rate limiting** | **FAIL / UNCOVERED:** Zero automated tests for HTTP `429` in InnerTube, `VISIONOS`, `youtube_explode_dart`, or proxy | **UNVERIFIED:** Live YouTube throttling behavior unverified | No backoff / `Retry-After` logic anywhere in stack |
| 14 | **Missing tracks** | **PASS (Mocked):** Unavailable/empty browse responses and `removeMissingSongs` tested | **UNVERIFIED:** Live deleted/unavailable `playabilityStatus: ERROR/UNPLAYABLE` video behavior unverified | `playabilityStatus.reason` discarded, triggering slow fallback loop |
| 15 | **Backend unavailable** | **PASS (Partial):** `app_update_test` / InnerTube non-200 handling tested; local audio engine unaffected by YTM failures | **UNVERIFIED:** Live `music.youtube.com` outage / DNS failure resilience on physical device | 60–120s sequential resolution stall without timeout/cancellation |

---

## 8. Findings Summary Categorized by Severity (P0 / P1 / P2 / P3)

| ID | Severity | Domain | Summary | Location |
| :--- | :--- | :--- | :--- | :--- |
| **YTM-07** | **P0** | Stream Resolution | Stream resolution (`VISIONOS` + `youtube_explode_dart`) is unauthenticated and hardcodes `hl: 'en', gl: 'US'`, breaking Premium, age-restricted, private, and uploaded tracks | `youtube_music_service.dart:251-300, 360-386` |
| **YTM-01** | **P1** | Auth Security | Unencrypted WebView cookies persist in Chromium SQLite after login and on cancelled login until explicit `signOut()` | `YouTubeLoginActivity.kt:138-140, 234, 282-288` |
| **YTM-08** | **P1** | Stream Resolution | No HTTP `429`/backoff handling, discarded `playabilityStatus` reasons, and un-timeouted 5-client `youtube_explode_dart` fallback (60–120+ sec stalls) | `youtube_music_service.dart:251-300, 389` |
| **YTM-09** | **P1** | Stream / Cache | Flat 15m cache TTL ignores signed `expire=` param / `expiresInSeconds`; `YouTubeMusicService._streamCache` is unbounded | `youtube_music_service.dart:66-72, 232-249` |
| **YTM-11** | **P1** | Network Reliability | `YouTubeStreamProxy` fails immediately on transient socket/DNS/429/5xx mid-stream; `AudioPlayerService` caps track recovery at 1 attempt per load | `youtube_stream_proxy.dart:152-215`; `audio_player_service.dart:857-914` |
| **YTM-12** | **P1** | Network / Memory | `YouTubeStreamProxy` calls `response.add(data)` without `flush()` or stream backpressure | `youtube_stream_proxy.dart:192-210` |
| **YTM-14** | **P1** | Offline Downloads | No download cancellation, unconditional `.part` deletion (no `Range` resume), no per-`videoId` concurrency guard, no orphan `.part` cleanup | `youtube_music_service.dart:566-699`; `playlist_detail_screen.dart:313-390` |
| **YTM-15** | **P1** | Offline Downloads | No free-disk-space pre-check or offline downloads storage quota | `youtube_music_service.dart:566-699` |
| **YTM-16** | **P1** | Offline Downloads | Offline `Song` keeps volatile remote `https://` artwork, fallback omits 5-client `ytClients`, and download quality hardcodes `StreamQuality.high` | `youtube_music_service.dart:585, 616-637, 650` |
| **YTM-02** | **P2** | Auth Lifecycle | `signOut()` does not stop active `ytm://` playback; `_clearSavedYtmQueue` wipes local songs if mixed with `ytm://`, leaving `player_saved_position_ms` | `youtube_auth_service.dart:342-373` |
| **YTM-03** | **P2** | Auth WebView | `YouTubeLoginActivity` omits `allowFileAccess = false` / `allowContentAccess = false`, enables deprecated `databaseEnabled`, and strips `; wv` UA | `YouTubeLoginActivity.kt:142-154` |
| **YTM-04** | **P2** | Log Scrubbing | `CrashReporter.scrubSensitiveData` misses `LOGIN_INFO`, `*SIDCC`, `*PSIDTS`, `YSC`, `VISITOR_INFO1_LIVE`, and `X-Goog-Visitor-Id`/`X-Goog-PageId` | `crash_reporter.dart:29-56` |
| **YTM-05** | **P2** | Auth Multi-Account | Hardcoded `X-Goog-AuthUser: '0'`, no startup session validity check, and unwired `signInWithCookie` UI | `youtube_auth_service.dart:249`; `settings_screen.dart:202-316` |
| **YTM-10** | **P2** | Stream Resolution | No active HTTP request cancellation on rapid skips; bitrate sorting ignores codec differences; HLS hardcodes 128 kbps | `youtube_music_service.dart:448-515` |
| **YTM-13** | **P2** | Proxy / Network | Loopback proxy lacks per-session auth token; no connectivity check or in-flight browse/search request deduplication | `youtube_stream_proxy.dart:94-119`; `youtube_backend.dart` |
| **YTM-17** | **P2** | Cache | Expired entries in backend metadata caches are purged only lazily on cache hit | `youtube_backend.dart:41-59` |
| **YTM-18** | **P2** | API / Parsing | Deep recursive JSON scans, English-only badge heuristics, and missing `continuation` pagination (playlists/Liked Songs capped at page 1) | `youtube_innertube_service.dart:128-181, 495-579` |
| **YTM-06** | **P3** | Secure Storage | `SecureSessionStore.kt` uses async `apply()` instead of synchronous `commit()` on security-critical prefs mutations; Intent extra cookie transfer | `SecureSessionStore.kt:86, 103, 114, 118` |

---

## 9. Domain PASS / FAIL / UNVERIFIED Scorecard

| Audit Domain | Status | Rationale |
| :--- | :--- | :--- |
| **Encrypted Session Persistence (`AndroidKeyStore` AES-GCM)** | **PASS** | `SecureSessionStore.kt` uses AES-256-GCM with randomized IV, fail-closed `MethodChannel`, and legacy `SharedPreferences` cleanup. |
| **Backup & Data Extraction Isolation** | **PASS** | `allowBackup="false"`, XML rules exclude `paws_secure_session.xml`, and `BackupService` omits account secrets. |
| **Local Playback Isolation from YTM Failures** | **PASS** | Non-`ytm://` tracks bypass YTM services completely; cold-start `ytm://` deferral passes automated verification. |
| **Auth Hygiene (WebView Cookies, Log Scrubbing, Sign-Out)** | **FAIL** | Residual WebView cookie jar in `YouTubeLoginActivity`, missing secondary cookie scrub regexes, and incomplete active-playback/queue cleanup on `signOut()`. |
| **Authenticated Stream Resolution** | **FAIL** | Primary & fallback stream resolvers ignore user credentials (`P0`) and hardcode `en`/`US`. |
| **Rate-Limit, Timeout & Cancellation Resilience** | **FAIL** | No HTTP `429` backoff, un-timeouted 5-client `youtube_explode_dart` loop, unbounded `YouTubeMusicService._streamCache`, and un-backpressured proxy writes. |
| **Offline Download & Cache Robustness** | **FAIL** | Missing cancellation, resume, quota, disk-space check, concurrency lock, fallback client list, and offline persistent artwork. |
| **Mocked Unit & Regression Suite (`86` tests)** | **PASS** | `86/86` automated unit/widget tests across 5 suites passed on `2026-12-06`. |
| **Live YouTube Account, Network Switching & Upstream Compatibility** | **UNVERIFIED** | Not exercised against live Google OAuth / `music.youtube.com` / cellular handoff during this audit; future YouTube API compatibility cannot be claimed. |

---

## 10. Recommended Remediation Roadmap

### Priority 1 — Critical Reliability & Security Fixes (P0 / P1)
1. **Pass Optional Authenticated Context to Stream Resolution (`YTM-07`):** Forward active `YouTubeAccountSession` (`buildAuthHeaders`) and device/app locale into `_resolveViaVisionOs` / authenticated `WEB_REMIX` or `ANDROID` player requests when signed in, falling back gracefully to unauthenticated playback only when anonymous.
2. **Add Strict Timeouts, `playabilityStatus` Handling & 429 Backoff (`YTM-08`, `YTM-10`):**
   - Inspect `playabilityStatus.status` (`LOGIN_REQUIRED`, `UNPLAYABLE`, `AGE_CHECK_REQUIRED`, `ERROR`) and fail fast with user-actionable reasons instead of cycling all fallback clients on permanently unavailable videos.
   - Wrap each `youtube_explode_dart` `getManifest` call in `.timeout(const Duration(seconds: 10))` and attach a cancellable token (`CancelableOperation` / generation check) when the user switches tracks.
   - Implement bounded exponential backoff + circuit breaker cooldown on HTTP `429` responses.
3. **Clear WebView Cookies Immediately After Extraction (`YTM-01`, `YTM-03`):** In `YouTubeLoginActivity.onDestroy()` (after `cookie` + `ytcfg` are extracted or cancelled), clear `CookieManager` session cookies, `WebStorage`, and cache (`webView.clearCache(true)`), and set `allowFileAccess = false` / `allowContentAccess = false`.
4. **Harden `YouTubeStreamProxy` Backpressure, Recovery & Ephemeral Token (`YTM-11`, `YTM-12`, `YTM-13`):**
   - Backpressure writes using chunked `await response.flush()` (or `addStream`) and add 2–3 bounded retries with exponential backoff on transient socket/TLS/`429`/`5xx` upstream chunk errors; allow limited multi-retry recovery in `AudioPlayerService` with cooldown.
   - Require a random per-process Bearer/query token on `http://127.0.0.1:<port>/stream/<videoId>?t=<token>`.
5. **Respect Signed `expire=` Parameter & Unify Bounded Stream Cache (`YTM-09`):** Parse `expire=` from resolved `googlevideo.com` URLs (`min(expire - 120s, 15m)`), remove duplicate caching in `YouTubeMusicService`, or bound it with an LRU limit.
6. **Overhaul Offline Download Pipeline (`YTM-14`, `YTM-15`, `YTM-16`):**
   - Add per-`videoId` in-flight lock, `CancelToken` abort handling, free-disk-space pre-check + configurable quota, startup sweep of stale `.part` files, HTTP `Range` resume, `ytClients` fallback list in offline fallback, user-configured `StreamQuality`, and persistent local artwork saving under `<appDocs>/downloads/art/<videoId>.jpg`.

### Priority 2 — Defense-in-Depth & API Resilience (P2 / P3)
7. **Complete `signOut()` & Scrubbing Hardening (`YTM-02`, `YTM-04`, `YTM-06`):** Stop active `ytm://` playback on sign-out, strip only `ytm://` items when cleaning saved queues (preserving local queue tracks), expand `CrashReporter.scrubSensitiveData` to cover `*SIDCC`/`*PSIDTS`/`LOGIN_INFO`/`X-Goog-Visitor-Id`/`X-Goog-PageId`, and switch `SecureSessionStore` security-critical writes/deletes to `commit()`.
8. **Expose or Remove Dead `signInWithCookie` Path & Support Pagination (`YTM-05`, `YTM-18`):** Either wire manual cookie import in `SettingsScreen` behind an advanced option or remove unused code/strings, add InnerTube `continuation` pagination for Liked Songs / Playlists, and localize badge filtering independently of English literals.
9. **Add Automated Stress & Fault-Injection Tests:** Add unit/integration tests covering HTTP `429` throttling, `youtube_explode_dart` timeouts, proxy mid-stream socket resets, download cancellation/corruption/partial-`.part` resume, and `expire=` URL expiry clamping.
