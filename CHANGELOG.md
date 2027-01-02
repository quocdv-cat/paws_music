# Changelog

All notable changes to **Paws Music (Pawse)** are documented in this file.

This changelog follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) conventions and records only verified commits and published tags on `main`. Unreleased items in `[Unreleased]` are not yet published.

---

## [Unreleased]

---

## [2.2.0+4033] — 2027-01-02

**Git Tag:** [`v2.2.0`](https://github.com/quocdv-cat/pawse/releases/tag/v2.2.0) (`95f71c7`, GitHub Release **`Pawse v2.2.0`**, `Android Release` [`#53276359750`](https://github.com/quocdv-cat/pawse/actions/runs/53276359750)) | **Verified CI Baseline (`95f71c7`):** `Android CI` [`#53275449750`](https://github.com/quocdv-cat/pawse/actions/runs/53275449750) (`1,010` Flutter tests, `73.82%` coverage; `73.81%` in `Android Release`, `130` Kotlin JUnit tests across `13` suites, `22` Python CI tests), `Android Integration Tests (API 34)` [`#53275449747`](https://github.com/quocdv-cat/pawse/actions/runs/53275449747) (`9/9`), `Production Docs Policy` [`#53275449738`](https://github.com/quocdv-cat/pawse/actions/runs/53275449738) | **CI Release APK (`app-release.apk`):** `87,060,971` bytes (`~83.0 MiB`, `versionCode=4033`, `sha256: fba046525a8896b8a2ea8525d809cdacdf57fc3092f194a35879398d12faabaf`, OTA `paws-ota-2026-01`, `expiresAt: 2027-04-02T00:00:00Z`)

### Added
- **Ra mắt `Pawse Connect v1` — E2EE Mobile ↔ Desktop ([PR #49](https://github.com/quocdv-cat/pawse/pull/49)):**
  - Mở rộng `jam_relay/` thêm Durable Object `ConnectHub` (migration `v2`, giữ nguyên `JamRoom` v1), giao thức mật mã đầu-cuối với self-certifying `hubId`, mã hóa theo thiết bị AES-256-GCM + HMAC + Ed25519, `sessionId` chống replay, hỗ trợ 10 lệnh điều khiển phát nhạc, chống Split-Brain `<= 150ms`, cùng bảng chọn thiết bị Liquid Glass song ngữ EN/VI.
- **Deep-Link QR 1 chạm, E2EE Delta Sync & LAN Direct Stream qua mDNS ([PR #50](https://github.com/quocdv-cat/pawse/pull/50)):**
  - Đồng bộ Default Relay URL production (`wss://paws-jam-relay.dongquochn1-206.workers.dev`) và bổ sung native Android Deep-Link `pawse://connect` (`0` dependency mới, hộp thoại xác nhận đổi Hub không để lộ `secret=`).
  - Bổ sung đồng bộ thư viện gia tăng đầu-cuối E2EE (`SYNC_REQUEST` / `SYNC_DELTA`, tombstone `30 ngày`, phân mảnh gói tin `<= 48 KB`).
  - Bổ sung phát trực tiếp nhạc cục bộ lossless qua Wi-Fi LAN (`ConnectMdnsBridge.kt` + loopback proxy `127.0.0.1:0` bảo toàn nguyên vẹn `network_security_config.xml`, tự động fallback `1.5s`).

### Licensing & Documentation
- **Giấy phép mở GNU GPL-3.0-only ([PR #48](https://github.com/quocdv-cat/pawse/pull/48)):**
  - Thêm tệp `LICENSE` (`GNU GPL-3.0-only`) và cập nhật thông tin bản quyền trong `README.md`.

---

## [2.1.1+4032] — 2027-01-01

**Git Tag:** [`v2.1.1`](https://github.com/quocdv-cat/pawse/releases/tag/v2.1.1) (`0fe8909`, GitHub Release **`Pawse v2.1.1`**, `Android Release` [`#53125879191`](https://github.com/quocdv-cat/pawse/actions/runs/53125879191)) | **Verified CI Baseline (`0fe8909`):** `Android CI` [`#53125823408`](https://github.com/quocdv-cat/pawse/actions/runs/53125823408) (`988` Flutter tests, `73.28%` coverage; `73.26%` in `Android Release`, `112` Kotlin JUnit tests across `11` suites, `22` Python CI tests), `Android Integration Tests (API 34)` [`#53125823498`](https://github.com/quocdv-cat/pawse/actions/runs/53125823498) (`9/9`), `Production Docs Policy` [`#53125823418`](https://github.com/quocdv-cat/pawse/actions/runs/53125823418) | **CI Release APK (`app-release.apk`):** `85,913,731` bytes (`~81.9 MiB`, `versionCode=4032`, `sha256: 0bde4713790d9324ee6b65bd8e6534f3d48c46df53ddc0fce23b4d31c297b212`, OTA `paws-ota-2026-01`, `expiresAt: 2027-04-01T00:00:00Z`)

### Added & Fixed
- **YTM Playlist Pagination (>400 Tracks) & `Low G` RD Mix Fallback ([PR #45](https://github.com/quocdv-cat/pawse/pull/45)):**
  - Hardened `parsePlaylistTracksPage` with shelf-scoped parsing (`appendContinuationItemsAction`), blocking Suggestions/Related `sectionListContinuation` leaks and removing `musicTwoRowItemRenderer` false positives, raised `maxPages = 50` (~5,000 tracks), upgraded `PlaylistStampCache` (`v2|` + `isComplete` + `forceRefresh` bypass), and added `/youtubei/v1/next` (`maxRadioPages = 2`) fallback for `RD*` mixes and radios.
- **Delete Playlist (YTM & Local) with Two-Layer Protection ([PR #45](https://github.com/quocdv-cat/pawse/pull/45)):**
  - Added `isProtectedSystemPlaylistId` / `canDeleteYtmPlaylist` blocking system/auto playlists (`LM`, `SE`, `RD*`, `MPRE*`, `OLAK5uy_*`) in both UI and pre-HTTP `deletePlaylist`, unified post-delete cleanup (`SpotifySyncStore` + `PinnedPlaylistIdsNotifier.unpin`), and wired deletion across 4 bilingual EN/VI UI entry points.
- **Playlist Detail Info Popup & Liquid Glass Modal Suite ([PR #45](https://github.com/quocdv-cat/pawse/pull/45)):**
  - Added shared `lib/widgets/playlist_glass_dialogs.dart` powering the Playlist Detail Info popup (Hero Header tap / `...` menu), Options dialog, Track sheet, Rename/Edit/Delete dialogs, and Library long-press sheet, 100% Phase 2.2 `#9` compliant across Light/Dark/OLED (`<= 1` `BackdropFilter`/modal, `0` when Glass OFF or `reduceMotion`).
- **Spotify YTM Rate-Limit Handling (`QA-V210-P2-01`) ([PR #45](https://github.com/quocdv-cat/pawse/pull/45)):**
  - Added `YtmRateLimitException` distinguishing HTTP `429`/`503`/`RESOURCE_EXHAUSTED` from genuine `notFound`, preserving throttled tracks as `pending` and auto-pausing import with a bilingual EN/VI banner so users can `Resume` without losing tracks.

### Documentation
- **README Localization Copy ([PR #44](https://github.com/quocdv-cat/pawse/pull/44)):**
  - Updated `README.md` localization label (`English / Vietnamese`).

---

## [2.1.0+4031] — 2027-01-01

**Git Tag:** [`v2.1.0`](https://github.com/quocdv-cat/pawse/releases/tag/v2.1.0) (`aca7477`, GitHub Release **`Pawse v2.1.0`**, `Android Release` [`#53076185391`](https://github.com/quocdv-cat/pawse/actions/runs/53076185391)) | **Verified CI Baseline (`aca7477`):** `Android CI` [`#53076170667`](https://github.com/quocdv-cat/pawse/actions/runs/53076170667) (`938` Flutter tests, `72.48%` coverage across CI & Release, `112` Kotlin JUnit tests across `11` suites, `22` Python CI tests), `Android Integration Tests (API 34)` [`#53076170695`](https://github.com/quocdv-cat/pawse/actions/runs/53076170695) (`9/9`), `Production Docs Policy` [`#53076170687`](https://github.com/quocdv-cat/pawse/actions/runs/53076170687) | **CI Release APK (`app-release.apk`):** `85,667,627` bytes (`~81.7 MiB`, `versionCode=4031`, `sha256: 0d2368981f925c5e550a974bd06e91ec43316317cdae4deaaff90a598972be69`, OTA `paws-ota-2026-01`, `expiresAt: 2027-04-01T00:00:00Z`)

### Changed & Hardened
- **Repository Cutover to `quocdv-cat/pawse` & Direct OTA Endpoint ([PR #42](https://github.com/quocdv-cat/pawse/pull/42)):**
  - Switched `AppUpdateService.defaultManifestUrl` directly to `https://raw.githubusercontent.com/quocdv-cat/pawse/main/update/manifest.json` and removed the retired HTTP-`404` fallback (`migratedManifestUrl`) to `quocdv-cat/paws_music`, keeping strict fail-closed behavior on HTTP `404`, invalid/expired signatures, network errors, and disallowed redirects.
  - Retained both `/quocdv-cat/pawse/` and `/quocdv-cat/paws_music/` (and `/repos/...` API equivalents) in `UpdateManifest.allowedRepoPathPrefixes` / `allowedApiRepoPathPrefixes` for backward compatibility with Bridge Release `v2.0.9+4030` and historical release redirects.
  - Updated `test/ota_manifest_security_test.dart` to assert direct `quocdv-cat/pawse` manifest fetching and fail-closed HTTP `404` handling without requesting `quocdv-cat/paws_music`, while retaining full dual-repo allowlist, `301` rename redirect chain, and negative security coverage.
  - Synchronized active repository URLs, CI/Release badges, clone/download instructions, and OTA documentation in `README.md` and `docs/IN_APP_UPDATE_GUIDE.md` to `quocdv-cat/pawse`, audited `.github/workflows/*.yml` confirming zero hardcoded `quocdv-cat/paws_music` references, and cut over [`update/manifest.json`](update/manifest.json) `downloadUrl` directly to `https://github.com/quocdv-cat/pawse/releases/download/v2.1.0/app-release.apk`.

---

## [2.0.9+4030] — 2026-12-31

**Git Tag:** [`v2.0.9`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.9) (`29538a0`, GitHub Release **`Pawse v2.0.9`**, `Android Release` [`#52962182050`](https://github.com/quocdv-cat/paws_music/actions/runs/52962182050)) | **Verified CI Baseline (`29538a0`):** `Android CI` [`#52962142821`](https://github.com/quocdv-cat/paws_music/actions/runs/52962142821) (`938` Flutter tests, `72.48%` coverage; `72.50%` in `Android Release`, `112` Kotlin JUnit tests across `11` suites, `22` Python CI tests), `Android Integration Tests (API 34)` [`#52962142934`](https://github.com/quocdv-cat/paws_music/actions/runs/52962142934) (`9/9`), `Production Docs Policy` [`#52962142779`](https://github.com/quocdv-cat/paws_music/actions/runs/52962142779) | **CI Release APK (`app-release.apk`):** `85,667,627` bytes (`~81.7 MiB`, `versionCode=4030`, `sha256: 31d30f325bdc4f0e58c681f070dff06239d40d6594d5641d1af98b08d0af676f`, OTA `paws-ota-2026-01`, `expiresAt: 2027-03-31T00:00:00Z`)

### Changed & Hardened
- **Repo Cleanup, Pawse Rebrand & Dual-Repo OTA Bridge ([PR #39](https://github.com/quocdv-cat/paws_music/pull/39)):**
  - Removed verified orphan repository files (`.gitattributes`, `.vscode/settings.json`), tightened `.gitignore`, refreshed `README.md` under the **Pawse** brand, and aligned the final 2 UI playlist strings (`Pawse playlist` / `Danh sách phát Pawse`).
  - Updated the GitHub Release title format to **`Pawse vX.Y.Z`** while preserving the immutable `applicationId` (`com.example.paws_music`), APK/AAB asset filenames, and Android release signing certificate for seamless in-place upgrades.
  - Added a dual-repo OTA manifest allowlist (`quocdv-cat/pawse` + `quocdv-cat/paws_music`) with fail-closed HTTP-`404`-only fallback (`30/30` tests in `test/ota_manifest_security_test.dart`) so existing `v2.0.8+4029` devices upgrade seamlessly across the upcoming repository rename.

---

## [2.0.8+4029] — 2026-12-31

**Git Tag:** [`v2.0.8`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.8) (`8685547`, `Android Release` [`#52943987818`](https://github.com/quocdv-cat/paws_music/actions/runs/52943987818)) | **Verified CI Baseline (`8685547`):** `Android CI` [`#52943942888`](https://github.com/quocdv-cat/paws_music/actions/runs/52943942888) (`936` Flutter tests, `72.47%` coverage, `112` Kotlin JUnit tests across `11` suites, `22` Python CI tests), `Android Integration Tests (API 34)` [`#52943943077`](https://github.com/quocdv-cat/paws_music/actions/runs/52943943077) (`9/9`), `Production Docs Policy` [`#52943942843`](https://github.com/quocdv-cat/paws_music/actions/runs/52943942843) | **CI Release APK (`app-release.apk`):** `85,667,627` bytes (`~81.7 MiB`, `versionCode=4029`, `sha256: a346d648da2a5249ce7dfaf4049818c6e4459562fd524ccc9d43c673c793a81b`, OTA `paws-ota-2026-01`, `expiresAt: 2027-03-31T00:00:00Z`)

### Added
- **Public Spotify Playlist Link Import ([PR #34](https://github.com/quocdv-cat/paws_music/pull/34)):**
  - Added no-login public Spotify playlist link import (no OAuth, no `sp_dc` cookie): resolves playlist tracks via Pathfinder GraphQL (`limit=343`, bypassing the 100-track limit) with automatic Embed fallback, runs 2-pass YouTube Music matching with variant guards and 2-tier deduplication, and executes via a background Riverpod engine supporting Pause, Resume, and Cancel.
  - Added a bilingual VI/EN 4-stage mobile import workflow supporting Paws local WAL playlists and private YouTube Music playlist destinations, plus persistent `Keep synced` state via `SharedPreferences`.

### Fixed
- **Uniform `FloatingPillNavBar` Active Indicator ([PR #32](https://github.com/quocdv-cat/paws_music/pull/32)):**
  - Fixed active-tab pill sizing inconsistency on `FloatingPillNavBar` using a concentric sliding capsule dividing `slotWidth` evenly across all 5 tabs with `0` extra `BackdropFilter` layers (verified on `BAB00016546` with `<= 1 px` / `0.33 dp` delta).

### Changed & Toolchain
- **Toolchain PR A — `drift` 2.36 & Minor/Patch Package Updates ([PR #33](https://github.com/quocdv-cat/paws_music/pull/33)):**
  - Upgraded `drift` and `drift_dev` to `2.36.0` alongside 8 minor/patch packages (`flutter_riverpod 3.5.0`, `go_router 18.2.1`, `http 1.7.0`, `permission_handler 13.1.1`, `crypto 3.0.8`, `share_plus 13.3.1`, `shared_preferences 2.5.6`, `uuid 4.7.0`).
- **Toolchain PR B — Federated `file_picker 13.6.3` ([PR #35](https://github.com/quocdv-cat/paws_music/pull/35)):**
  - Upgraded `file_picker` from `12.2.0` to `13.6.3` (`android_file_picker 2.4.1` for AGP 9 compatibility and Android deadlock fixes) and unified test mocking in `test/helpers/fake_file_picker.dart`.
- **Toolchain PR C — AGP `androidComponents` Unified `versionCode` ([PR #36](https://github.com/quocdv-cat/paws_music/pull/36), `PROD-10`):**
  - Migrated unified `versionCode` assignment in `android/app/build.gradle.kts` from the Legacy Variant API to AGP 9/10 `androidComponents.onVariants` + `VariantOutput.versionCode`, eliminating `:app` deprecation warnings (`0` warnings).

---

## [2.0.7+4028] — 2026-12-31

**Git Tag:** [`v2.0.7`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.7) (`3765dd4`, `Android Release` [`#52893672125`](https://github.com/quocdv-cat/paws_music/actions/runs/52893672125)) | **Verified CI Baseline (`3765dd4`):** `Android CI` [`#52893657581`](https://github.com/quocdv-cat/paws_music/actions/runs/52893657581) (`865` Flutter tests, `71.92%` coverage, `112` Kotlin JUnit tests across `11` suites, `22` Python CI tests), `Android Integration Tests (API 34)` [`#52893657620`](https://github.com/quocdv-cat/paws_music/actions/runs/52893657620) (`9/9`), `Production Docs Policy` [`#52893657590`](https://github.com/quocdv-cat/paws_music/actions/runs/52893657590) | **CI Release APK (`app-release.apk`):** `84,520,087` bytes (`~80.6 MiB`, `versionCode=4028`, `sha256: 6fe1cab2fcd33b17ef0040a79be5faaef3afda800780b8e62d87b58c43845f8c`, OTA `paws-ota-2026-01`, `expiresAt: 2027-03-31T00:00:00Z`)

### Added & Hardened
- **Database Migration `v3 → v4`, Backup `v3` & Repository Integrity ([PR #27](https://github.com/quocdv-cat/paws_music/pull/27), Phase 2.1):**
  - Upgraded `AppDatabase.schemaVersion` from `3` to `4` with an atomic `v3 → v4` migration (`P2-8(C)`) that trims existing `music_songs` metadata tags (`title`, `artist`, `album`, `album_artist`, `genre`) with canonical fallbacks, normalizes write inputs, and removes index-defeating `TRIM(...)` predicates so `album`/`artist`/`genre` queries use SQLite B-tree indexes (`SEARCH music_songs USING INDEX`).
  - Upgraded `BackupService` to Backup `v3` while preserving full backwards compatibility with `v1` and `v2` payloads: added 22 previously omitted `SettingsRepository`, `adv_*` playback, and custom smart-playlist rule keys with safe clamping (zero secrets exported), fixed negative `_sanitizeBoundedInt` handling and numeric `lyrics_delay_ms` parsing, and surfaced post-commit I/O `warnings` on `BackupRestoreResult`.
  - Added `songId` path-traversal validation and atomic `.tmp` + flush + rename writes in `LyricsRepository.saveLyricsForSong`, and wrapped `FavoritesRepository.toggleFavorite` in an atomic database transaction.
- **Network-Handoff Proxy Reset, Phase C Tech-Debt Closure & Liquid Glass Fix ([PR #28](https://github.com/quocdv-cat/paws_music/pull/28), Phase 2.2):**
  - Added engine-scoped Android `NetworkHandoffMonitor.kt` (`ConnectivityManager.registerDefaultNetworkCallback`, `B6d`) wired through `PawsEngineServicesPlugin` to automatically call `YouTubeStreamProxy.instance.resetConnections()` on real network handle/transport transitions without firing on initial callback registration.
  - Closed all 6 Phase C technical-debt items: `ArtworkDiskCache` O(1) in-memory byte counter (`P2-11(C)`), `SleepTimerService.dispose()` teardown (`P2-12(C)`), `MusicLibraryService.scanDevice()` single-flight re-entrancy lock (`P2-15(C)`), `BackupService` single-pass `lyricsDir` lookup (`P3-1(C)`), configurable `PawsAudioHandler` FF/RW skip interval clamped to `[5, 60]s` (`P3-3(C)`), and transactional `HistoryRepository` retention pruning capped at `5,000` rows (`P3-4(C)`).
  - Fixed all 7 root causes behind non-responsive Glass & Appearance controls via unified `GlassRenderSpec`, a `Live Glass Preview` surface with explicit `Faster Glass` (`12 px`) cap indicators, serialized settings writes, and conditional omission of inactive `BackdropFilter` layers (`#9`), reducing Android 14 scroll `p99` frame time on `BAB00016546` from `50ms` to `32–33ms`.
- **Test Hygiene, Flake Hardening & Wave 1 Modularization ([PR #29](https://github.com/quocdv-cat/paws_music/pull/29), Phase 2.3):**
  - Consolidated `18 → 0` ad-hoc `just_audio` channel mocks into `test/helpers/just_audio_test_mock.dart`, reduced `Future.delayed` sleeps across `test/` by `57.1%` (`126 → 54`), and hardened Windows teardown & CPU-load timing assertions (`865/865` consecutive zero-flake runs).
  - Extracted `-2,293` LOC from 3 largest monoliths (`audio_player_service.dart`, `settings_screen.dart`, `player_screen.dart`) into 8 zero-circular-import modules (`PROD-08` Wave 1) with 100% public API, route, provider, and `ValueKey` parity.

---

## [2.0.6+4027] — 2026-12-30

**Git Tag:** [`v2.0.6`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.6) (`16e290d`, `Android Release` [`#52753718842`](https://github.com/quocdv-cat/paws_music/actions/runs/52753718842)) | **Verified CI Baseline (`16e290d`):** `Android CI` [`#52753704258`](https://github.com/quocdv-cat/paws_music/actions/runs/52753704258) (`808` Flutter tests, `71.23%` coverage, `104` Kotlin JUnit tests, `22` Python CI tests), `Android Integration Tests (API 34)` [`#52753704431`](https://github.com/quocdv-cat/paws_music/actions/runs/52753704431) (`9/9`), `Production Docs Policy` [`#52753704385`](https://github.com/quocdv-cat/paws_music/actions/runs/52753704385) | **CI Release APK (`app-release.apk`):** `84,454,339` bytes (`~80.5 MiB`, `versionCode=4027`, `sha256: 268583e2bcb1122ee34cd928f2f31c525e6c9b18a96d94c194e896e18292c581`, OTA `paws-ota-2026-01`, `expiresAt: 2027-03-30T00:00:00Z`)

### Fixed & Hardened
- **Android 14 MediaSession Gate 2 Hotfixes ([PR #24](https://github.com/quocdv-cat/paws_music/pull/24)):**
  - **Idempotent Native `KEYCODE_MEDIA_PLAY` & `KEYCODE_MEDIA_PAUSE` (`#1`):** Added `PawsMediaSessionBridge.kt` (registered via `PawsEngineServicesPlugin` with explicit `androidx.media:media:1.7.0` dependency and R8 keep rules in `proguard-rules.pro`) to intercept Android media-button dispatch before `audio_service 0.18.19` collapses `KEYCODE_MEDIA_PLAY` (`126`) and `KEYCODE_MEDIA_PAUSE` (`127`) into `onClick()`, keeping `KEYCODE_MEDIA_PLAY` strictly idempotent on `PLAYING` and `KEYCODE_MEDIA_PAUSE` strictly idempotent on `PAUSED` while preserving toggle semantics for `KEYCODE_MEDIA_PLAY_PAUSE` (`85`) and `KEYCODE_HEADSETHOOK` (`79`).
  - **Bounded Local Missing-File Auto-Skip & Anti-Double-Skip Race Guard (`#6`/`#7`):** Subscribed `AudioPlayerService` to `_player.errorStream` alongside `_loadIndex` pre-flight missing-file checks so deleted local files (`ENOENT` / `FileNotFoundException` / ExoPlayer source errors) automatically advance to the next playable queue track instead of stranding playback in `ProcessingState.idle` (`state=NONE(0)`), bounded by `maxConsecutiveLocalLoadErrors = 5` (reset on successful load) and protected by `_loadGeneration` + `_autoSkipInFlight` + `_activeLoadInFlight` guards against concurrent/stale double-skips while preserving YTM expired-stream recovery (`B3`) and Android 14 `content://` URIs.
  - **Clear Stale Android `MediaMetadata` on Sign-Out & Empty Queue (`#11`):** Added native `clearMediaMetadata()` in `PawsMediaSessionBridge.kt` (invoked from `PawsAudioHandler` when `mediaItem` clears to `null` on YTM sign-out or `clearQueue()`), ensuring `MediaSessionCompat.setMetadata(null)` clears residual track metadata without canceling unrelated `AudioService` handler messages.
  - **Version Metadata Alignment:** Updated `SettingsScreen` fallback version display to read `AppConstants.appVersion` (`2.0.6`) and `AppConstants.appBuildNumber` (`4027`) in lockstep with `pubspec.yaml` while preferring native `PackageInfo` at runtime.

---

## [2.0.5+4026] — 2026-12-30

**Git Tag:** [`v2.0.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.5) (`784ff27`, `Android Release` [`#52710607096`](https://github.com/quocdv-cat/paws_music/actions/runs/52710607096)) | **Verified CI Baseline (`b8b0fd4`):** `Android CI` [`#52701132737`](https://github.com/quocdv-cat/paws_music/actions/runs/52701132737) (`795` Flutter tests, `71.02%` coverage, `98` Kotlin JUnit tests, `22` Python CI tests), `Android Integration Tests (API 34)` [`#52701132754`](https://github.com/quocdv-cat/paws_music/actions/runs/52701132754) (`9/9`), `Production Docs Policy` [`#52701132876`](https://github.com/quocdv-cat/paws_music/actions/runs/52701132876) | **CI Release APK (`app-release.apk`):** `84,388,803` bytes (`versionCode=4026`, `sha256: 4f8d11e9b7e7dd8ab5f02df5fd712ddf17abc960509325261b5ba6c805817683`, OTA `paws-ota-2026-01`, `expiresAt: 2027-03-30T00:00:00Z`)

### Fixed & Hardened
- **Engine-Scoped Android Media Services, MediaSession Reliability & Least-Privilege Notification Artwork (PR #20):**
  - Moved native Android audio/media service ownership into `PawsEngineServicesPlugin.kt` scoped to `FlutterEngine` lifecycle (`M1`) and exposed pre-session `hasProbedHardware` DSP capability probing (`M6`).
  - Shared notification artwork via least-privilege `FileProvider` `content://` URIs scoped to 4 narrow subdirectories in `update_file_paths.xml` with canonical path containment and isolated `FLAG_GRANT_READ_URI_PERMISSION` grants (`SystemUI`, Android Auto, GMS), eliminating cross-UID private `file://` access errors while keeping `AndroidManifest.xml` unchanged.
  - Hardened `AudioPlayerService` and `PawsAudioHandler` across `M2`–`M8` and explicit `KEYCODE_MEDIA_PLAY` idempotency: protected duplicate idle-restore races through seek, fixed permanent vs transient `AudioSession` interruption & `becomingNoisy` handling, synchronized `MediaSession` state & cleared stale controls on live queue mutations/clear, wrapped exception boundaries across 29+ handler overrides, finalized duck/crossfade ramp & `Duration.zero` seek clamping, and fixed `PawsMediaSessionService` concurrent init & deferred `attachBrowseDelegate` ordering.
- **YouTube Music Auth, Stream Proxy, Playback Recovery & Session Security (PR #19):**
  - Hardened `SecureSessionStore.kt` with a read-only `getExistingSecretKey()` path so transient Android Keystore errors never delete `KEY_ALIAS` or wipe active sessions (`B1`), and wrapped `ytm_auth` `CookieManager` / `onDestroy` lifecycle in `YtmAuthChannelState` (`B8`).
  - Hardened `YouTubeStreamProxy` (`B2`, `B6a–d`): rejected non-`200`/`206` status in `_resolveTotalLength`, added `registrationId` guards against key resurrection, aborted cleanly on post-header `mimeType`/`contentLength` changes, added `unregisterStream` active-request cancellation, coalesced concurrent refreshes, added `chunkWriteTimeout` around `response.flush()`, and added `resetConnections()` for network handoffs.
  - Fixed `_recoverExpiredYtmStream` skip-after-error race with `_loadGeneration` + `YouTubeCancelToken` (`B3`), unified `clearSessionArtifacts()` on auth expiry and channel switch (`B4`), isolated gated auth stream cache keys from `'anon'` (`B5` / `YTM-07`), made backoff cancellation immediate & coalescing ref-counted (`B7`), expanded `CrashReporter.scrubSensitiveData` + `signInWithCookie` validation (`B8`), and added bounded InnerTube `429`/`5xx` retries, malformed-safe UTF-8 decoding in `_resolveViaIosProducer`, and deterministic TTL clocks (`B9`).
- **Database Atomicity, Library UX & Device Reliability (PRs #16, #17, #18):**
  - Rendered `ErrorStateView` with retry on `LibraryScreen` DB failures instead of silently showing `EmptyStateView.library` (PR #16).
  - Wrapped `AppDatabase` `v2 → v3` CASCADE migration and `PlaylistRepository` song removal position normalization in atomic transactions, and hardened `BackupService` / `AudioEffectsManager` (PR #17).
  - Routed all 6 `LibraryScreen` modal bottom sheets through `useRootNavigator: true`, increased `_SubSongListPage` bottom inset to `185`, escaped SQLite `LIKE` wildcards in `SongRepository.searchSongsPage()`, set `PRAGMA busy_timeout = 5000` in the background Drift isolate setup, and bounded Riverpod retries via `pawsProviderRetry` (PR #18).

### Security & CI
- **OTA Release Parity & Verification Hardening (PRs #16, #19):**
  - Fixed `v2.0.4` OTA manifest parity (`AUD-01`) and added automated `scripts/ci/check_ota_manifest_parity.py` plus full CI/Release check parity (`AUD-02`: Docs Policy, Python CI tests, 60% coverage gate, `:app:testDebugUnitTest`, and APK/AAB signer parity) in `.github/workflows/android-release.yml`.
  - Extracted `ApkSignatureVerifier.kt` with `21` Kotlin JVM unit tests covering wrong package identity, wrong/tampered/unsigned/multi-signer certificates, API 28+ vs legacy signing paths, and Dart MethodChannel contract parity.
- **Automated Regression & Integration Coverage (PRs #16–#20):**
  - Added `.github/workflows/android-integration-test.yml` running `9` strict zero-silent-skip flows (A–E, F1–F4) on Android Emulator API 34.
  - Expanded regression suites to `795` Flutter tests (`71.02%` line coverage), `98` Kotlin JUnit tests across 9 suites, and `22` Python CI unit tests.

---

## [2.0.4+4025] — 2026-12-29

**Git Tag:** [`v2.0.4`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.4) (`37c75a2`, `Android Release` [`#52456856514`](https://github.com/quocdv-cat/paws_music/actions/runs/52456856514)) | **CI:** `Android CI` [`#52456849621`](https://github.com/quocdv-cat/paws_music/actions/runs/52456849621), `Production Docs Policy` [`#52456849680`](https://github.com/quocdv-cat/paws_music/actions/runs/52456849680) | **CI Release APK:** `84,093,743` bytes (`versionCode=4025`, `sha256: a950a490303b863c6273a77dbbb9ad7bb044225bb0aa18346ab1dff0a5333090`)

### Fixed
- **Unified `versionCode = 4025` Across Universal & Split-ABI APKs (`INSTALL_FAILED_VERSION_DOWNGRADE` Hotfix):**
  - Previously, Flutter's `--split-per-abi` added ABI offsets (`+1000` `armeabi-v7a`, `+2000` `arm64-v8a`, `+4000` `x86_64`), so `v2.0.3` shipped `app-arm64-v8a-release.apk` with `versionCode=2024` and `app-x86_64-release.apk` with `versionCode=4024` while universal `app-release.apk` carried `versionCode=24`. Installing the universal APK over any prior split-ABI install (`v2.0.0–v2.0.3`) failed on Android with *"Ứng dụng chưa được cài đặt"*.
  - Overrode `output.versionCodeOverride` in `android/app/build.gradle.kts` back to `mergedFlavor.versionCode` for all outputs and added an `aapt2 dump badging` parity guard in `.github/workflows/android-release.yml`.
  - Jumped build number to `4025` (`> 4024`) so every existing user — universal (`<= 24`), `armeabi-v7a` (`<= 1024`), `arm64-v8a` (`<= 2024`), or `x86_64` (`<= 4024`) — upgrades **in-place seamlessly** via either GitHub Release APK or Ed25519 OTA without uninstalling.

---

## [2.0.3+24] — 2026-12-29

**Git Tag:** [`v2.0.3`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.3) (`e8e2a2f`, `Android Release` [`#52447616261`](https://github.com/quocdv-cat/paws_music/actions/runs/52447616261)) | **CI:** `Android CI` [`#52447607319`](https://github.com/quocdv-cat/paws_music/actions/runs/52447607319) (`680` Flutter tests, `69.32%` local coverage, `24` Kotlin JUnit, `15` Python CI tests), `Production Docs Policy` [`#52447607333`](https://github.com/quocdv-cat/paws_music/actions/runs/52447607333) | **CI Release APK:** `84,093,739` bytes (`sha256: 9c8f88f8a54ddcc69953f22211bedc74c2439e04ef25bc6a0311ae90182ef059`)

### Fixed & Improved
- **Playback Equalizer Crash Fix (`NullPointerException`):**
  - Moved Android `Equalizer` and `LoudnessEnhancer` management into native `AudioEffectsManager.kt` and routed controls through `NativeAudioEffectsService` (reporting hardware EQ capabilities and safely binding in `attachSession`).
  - Removed `AudioPipeline(androidAudioEffects: [AndroidEqualizer(), AndroidLoudnessEnhancer()])` from `AudioPlayerService._initAudioPlayer()` to eliminate `Equalizer.getNumberOfBands()` crashes on playback, and formatted global error SnackBars via `UserFriendlyError.format`.
- **YouTube Music Session Stability (Auto Sign-Out Prevention):**
  - Updated `SecureSessionStore.kt` to purge stored credentials only on real key corruption/invalidation exceptions rather than transient Keystore errors.
  - Merged `accounts.youtube.com` cookies alongside `music.youtube.com` and `youtube.com` in `YouTubeLoginActivity.kt` and `YouTubeAuthService`.
  - Fixed `isLoggedOutResponseContext` when `logged_in=1` is present, added silent `RotateCookies` / origin refresh recovery before throwing `isAuthExpired`, serialized startup cookie rotation before `_revalidateSession`, and stopped `checkIsPremium` 401 responses from signing out the `music.youtube.com` session.
- **Unified YouTube Music Primary Search:**
  - Removed the separate YouTube Music tab and unified `All / Songs / Artists / Albums` filters around `searchUnified()` / `parseUnifiedSearchResults()` (including Top Result artist fallback for embedded card-shelf songs), with deduplicated local library results and offline fallback.
- **Faster Lyrics Sync & HTML Entity Decoding:**
  - Parallelized `LyricsAggregatorService` providers and mirrors with a `4s` timeout, added duration/version scoring in `LrcLibService`, and decoded HTML entities (e.g., `&#x27;`) across synced, word-synced, and plain lyrics via `TtmlParser.decodeHtmlEntities`.
  - Extracted `videoId` from `local_ytm_` and `ytm_` IDs in `LyricsRepository`, tightened `SmoothPlaybackPositionController` (`200ms` snap threshold, `75%` forward catch-up, stale jitter rejection), and updated `LyricsMotionEngine` with a `4s` auto-resume timer and `280ms` scroll animation.
- **Centered Liquid Glass Account Switcher:**
  - Converted `showYtmAccountQuickSheet` into a centered `showGeneralDialog(useRootNavigator: true)` wrapped in `GlassContainer`, floating cleanly above the MiniPlayer and bottom navigation bar with a live channel list, rescan button, close button, and non-truncating action buttons.
- **Multi-Channel Scanning & Renamed Channel Deduplication:**
  - Updated `getAccountChannels` to omit `X-Goog-PageId` and complement `music.youtube.com` with `www.youtube.com` `WEB` `account/accounts_list`, parsing `accountItem`, `accountItemRenderer`, and `brandAccountItem` entries and deriving Brand `pageId` from `dataSyncId`.
  - Prevented duplicate phantom channels after a channel rename in `_reconcileActiveChannel` and `_mergeAccountChannels`, and refreshed stale `accountName`, `accountHandle`, and `avatarUrl` during startup `_revalidateSession` and manual rescan.

---

## [2.0.2+23] — 2026-12-25

**Git Tag:** [`v2.0.2`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.2) (`099cf2d`, `Android Release` [`#51754165628`](https://github.com/quocdv-cat/paws_music/actions/runs/51754165628)) | **CI:** `Android CI` [`#51754165539`](https://github.com/quocdv-cat/paws_music/actions/runs/51754165539) (`664` Flutter tests, `69.62%` coverage, `24` Kotlin JUnit, `15` Python CI tests), `Production Docs Policy` [`#51754165533`](https://github.com/quocdv-cat/paws_music/actions/runs/51754165533) | **CI Release APK:** `83,897,095` bytes (`sha256: 7469918f07e2089b8adf04aea342cf7273de15d4892daf32f4e6e4993283637a`)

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

**Git Tag:** [`v2.0.1`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.1) (`26cdd3b`, `Android Release` [`#51738571321`](https://github.com/quocdv-cat/paws_music/actions/runs/51738571321) — *waiting*) | **CI:** `Android CI` [`#51738559321`](https://github.com/quocdv-cat/paws_music/actions/runs/51738559321), `Production Docs Policy` [`#51738559316`](https://github.com/quocdv-cat/paws_music/actions/runs/51738559316) | **Release APK:** `83,864,427` bytes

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

**Git Tag:** [`v2.0.0`](https://github.com/quocdv-cat/paws_music/releases/tag/v2.0.0) (`fb568fe`, `Android Release` [`#51708045772`](https://github.com/quocdv-cat/paws_music/actions/runs/51708045772)) | **CI:** `Android CI` [`#51708041261`](https://github.com/quocdv-cat/paws_music/actions/runs/51708041261), `Production Docs Policy` [`#51708041291`](https://github.com/quocdv-cat/paws_music/actions/runs/51708041291) | **CI Release APK:** `83,749,651` bytes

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

**Git Tag:** [`v1.8.8`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.8) (`41510fd`, `Android Release` [`#51273591668`](https://github.com/quocdv-cat/paws_music/actions/runs/51273591668)) | **CI:** `Android CI` [`#51273551261`](https://github.com/quocdv-cat/paws_music/actions/runs/51273551261), `Production Docs Policy` [`#51273551130`](https://github.com/quocdv-cat/paws_music/actions/runs/51273551130) | **CI Release APK:** `81,782,380` bytes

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

**Git Tag:** [`v1.8.7`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.7) (`e3311e9`, `Android Release` [`#50615838060`](https://github.com/quocdv-cat/paws_music/actions/runs/50615838060)) | **CI:** `Android CI` [`#50614716306`](https://github.com/quocdv-cat/paws_music/actions/runs/50614716306), `Production Docs Policy` [`#50614716203`](https://github.com/quocdv-cat/paws_music/actions/runs/50614716203) | **CI Release APK:** `81,273,412` bytes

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
