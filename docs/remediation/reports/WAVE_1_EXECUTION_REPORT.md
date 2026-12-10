# Wave 1 Execution Report — Release Security, OTA Integrity & YouTube Music Critical Reliability

- **Project:** Paws Music (`Pawse` / `com.example.paws_music`, `1.8.3+15`)
- **Wave:** **Wave 1** (`Release Security, OTA Integrity & YouTube Music Critical Reliability`)
- **Date:** `2026-12-10`
- **Base Commit (`HEAD` pre-Wave-1):** `5bb99175af5e1e25575774a7a2b6e9fcb7c71ba8` *(Wave 0 reports split into a dedicated Wave 0 documentation commit; Wave 1 code, test, workflow & governance changes prepared as a separate Wave 1 commit for Linux `Android CI`)*
- **Wave Status:** **`IMPLEMENTED — PENDING DEVICE & CI CLOSURE`** *(`9/14` code/doc Wave 1 findings **`VERIFIED (Local Windows)`** via automated tests & CLI — promotes to full **`VERIFIED`** once `Android CI` on Linux passes on the Wave 1 commit; `5/14` **`FIXED_PENDING_TEST`** awaiting real YTM account playback, device WebView SQLite & network handoff checks, and GitHub CI run)*

---

## 1. Wave 1 Scope & Guardrail Compliance

- Implemented strictly within official Wave 1 Finding IDs mapped in [`MASTER_REMEDIATION_ROADMAP.md`](../../audits/remediation/MASTER_REMEDIATION_ROADMAP.md) & [`FINDINGS_REGISTER.md`](../../audits/remediation/FINDINGS_REGISTER.md).
- Kept `lib/providers/update_provider.dart` (`requireExpiresAt: false`) and `update/manifest.json` unchanged (preserving Stage 2 for the `v1.8.4` release cut).
- Did **not** modify original `PHASE_{A,C,D,E}_*.md` baseline audit reports.
- Did **not** implement Wave 2 Audio Engine/DSP changes or mix the Android 10 (API 29) `/storage/emulated/0` `EACCES` local-library issue into Wave 1 (documented as a Wave 2 follow-up note in `FINDINGS_REGISTER.md` §4 & §5 below).
- Kept Release **Gate 2** and **Gate 3** strictly **`FAIL`**.

---

## 2. Wave 1 Findings Summary (`14` Wave 1 Items + `PROD-04` Partial Scope)

| Finding ID | Phase (Sev) | Before | After | Action Taken & Rationale | Verification Evidence |
| :--- | :---: | :---: | :---: | :--- | :--- |
| **`YTM-07`** | D (`P0`) | `OPEN` | **`FIXED_PENDING_TEST`** | Added `origin` support to `YouTubeAuthService.buildAuthHeaders`; wired active `YouTubeAccountSession` & `resolveLocale()` (`hl`/`gl`) through `YouTubeBackend.resolveStream` and `YouTubeMusicService._resolveViaVisionOs` (with 401/403 anonymous fallback and zero auth headers leaked into `ResolvedAudioStream.headers`). | Mocked signed-in, locale, no-leak, & 401 fallback tests PASS in [`wave1_ytm_reliability_test.dart`](../../../test/wave1_ytm_reliability_test.dart); needs real YTM account playback on Android device. |
| **`YTM-08`** | D (`P1`) | `OPEN` | **`VERIFIED (Local Windows)`** | Added `YouTubeStreamException` + `YouTubePlayabilityError`, fail-fast parsing for `UNPLAYABLE`/`LOGIN_REQUIRED`/`AGE_CHECK_REQUIRED`/`LIVE_STREAM_OFFLINE`, `_postWithBackoff` honoring `Retry-After` + exponential backoff/jitter for `429`/`5xx`, and configurable `10s` per-client timeout on `youtube_explode_dart`. | [`wave1_ytm_reliability_test.dart`](../../../test/wave1_ytm_reliability_test.dart) PASS (`2026-12-10`); promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`YTM-11`** | D (`P1`) | `OPEN` | **`FIXED_PENDING_TEST`** | Added bounded chunk retries (`maxChunkRetries = 2`, `429`/`5xx`/socket/mid-chunk), single-shot `onRefreshStream` for expired `403`/`410` URLs in `YouTubeStreamProxy`, and bounded cooldown-guarded recovery (`maxYtmRecoveriesPerTrack = 3`, `15s` cooldown) in `AudioPlayerService`. | Proxy 503 retry & 403 URL refresh PASS in [`wave1_ytm_reliability_test.dart`](../../../test/wave1_ytm_reliability_test.dart); needs physical-device Wi-Fi↔cellular handoff check. |
| **`YTM-12`** | D (`P1`) | `OPEN` | **`VERIFIED (Local Windows)`** | Replaced unbounded `response.add(data)` buffering in `YouTubeStreamProxy._pipeChunkWithBackpressure` with `sub.pause()` + `response.flush().then((_) => sub.resume())` backpressure and clean disconnect abort. | Slow paused-consumer & early-cancel tests PASS in [`wave1_ytm_reliability_test.dart`](../../../test/wave1_ytm_reliability_test.dart); promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`YTM-01`** | D (`P1`) | `OPEN` | **`FIXED_PENDING_TEST`** | Made `clearWebViewArtifacts()` idempotent (`AtomicBoolean`), removed `cookieManager.flush()` on capture, invoked `clearWebViewArtifacts { ... finish() }` (`WebStorage.deleteAllData()`, cache/history/form clear, `(webView.parent as? ViewGroup)?.removeView(webView)`, `removeSessionCookies`, `removeAllCookies` + `flush()` + `1500ms` timeout) immediately after setting `RESULT_OK`, and retained `onDestroy()` cleanup as backup on cancel. | `:app:testDebugUnitTest` PASS; needs post-login Chromium SQLite `Cookies` verification on device. |
| **`P1-3`** | A (`P1`) | `OPEN` | **`VERIFIED (Local Windows)`** | Rewrote [`docs/IN_APP_UPDATE_GUIDE.md`](../../IN_APP_UPDATE_GUIDE.md) for `schemaVersion: 1` Ed25519 signing, `expiresAt <= 90d`, 2-release dual-key rotation (`pinnedProductionKeys`), emergency revocation (`revokedProductionKeyIds`), and roll-forward rollback SOP. | Verified exact CLI commands against `tool/sign_ota_manifest.dart verify --manifest update/manifest.json ...` (`PASS`); promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`PROD-04`** *(partial)* | E (`P1`) | `OPEN` | **`OPEN`** | Completed the Wave 1 OTA runbook portion (`P1-3`) in `docs/IN_APP_UPDATE_GUIDE.md`; full `README.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, & audit archive restore remain in **Wave 4**. | [`docs/IN_APP_UPDATE_GUIDE.md`](../../IN_APP_UPDATE_GUIDE.md) |
| **`P2-1`** | A (`P2`) | `OPEN` | **`VERIFIED (Local Windows)`** | Removed stale `1.8.2+14` `_fallbackInfo` from `MethodChannelAndroidUpdateBridge`; added `AppVersionUnavailableException` failing closed when host metadata is missing/invalid. | [`ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) Group 6 PASS; promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`P2-2`** | A (`P2`) | `OPEN` | **`VERIFIED (Local Windows)`** | Gated `--dart-define` keys in `OtaKeyRing.production()` behind `!_isReleaseMode` (`bool.fromEnvironment('dart.vm.product')` keeping standalone Dart CLI functional) + testable `OtaKeyRing.productionWithOverrides`. | [`ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) Group 6 PASS + `sign_ota_manifest.dart verify` PASS; promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`P2-3`** | A (`P2`) | `OPEN` | **`VERIFIED (Local Windows)`** | Persisted monotonic `app_update_max_seen_version_code` in `AppUpdateService.checkForUpdates()` and rejected verified manifests with `versionCode < maxSeen`. | [`ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) Group 6 (`v16` followed by replayed `v15` rejected); promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`P2-4`** | A (`P2`) | `OPEN` | **`VERIFIED (Local Windows)`** | Scoped `api.github.com` in `UpdateManifest.isValidUpdateUrl` to `allowedApiRepoPathPrefix = '/repos/quocdv-cat/paws_music/'`. | [`ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) Group 6 PASS; promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`P2-5`** | A (`P2`) | `OPEN` | **`FIXED_PENDING_TEST`** | Added `environment: production-release` to `.github/workflows/android-release.yml` job `build-signed-release`. | Workflow diff verified; awaits live GitHub Actions run + maintainer confirmation of Environment reviewers & tag protection rules. |
| **`YTM-04`** | D (`P2`) | `OPEN` | **`VERIFIED (Local Windows)`** | Expanded `CrashReporter.scrubSensitiveData` to redact `LOGIN_INFO`, `SIDCC`, `__Secure-1PSIDCC`, `__Secure-3PSIDCC`, `__Secure-1PSIDTS`, `__Secure-3PSIDTS`, `YSC`, `VISITOR_INFO1_LIVE`, `X-Goog-Visitor-Id`, and `X-Goog-PageId`. | [`test/p1_crash_cache_test.dart`](../../../test/p1_crash_cache_test.dart) PASS; promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`YTM-13`** | D (`P2`) | `OPEN` | **`VERIFIED (Local Windows)`** | Added 128-bit `Random.secure()` ephemeral `?token=` + constant-time validation (`403` on mismatch) on `YouTubeStreamProxy`, plus `connectivityChecker` offline short-circuit & in-flight request coalescing (`resolveStream`, `getPersonalizedHome`, `getExploreFeed`, `getLikedSongs`, `getUserPlaylists`, `getPlaylistTracks`, `searchTracks`, `getRelatedTracks`) in `YouTubeBackend`. | [`wave1_ytm_reliability_test.dart`](../../../test/wave1_ytm_reliability_test.dart) (`403` token tests, offline `SocketException`, concurrent `resolveStream` & `getPersonalizedHome` coalescing PASS); promotes to full `VERIFIED` after Linux `Android CI` passes. |
| **`PROD-14`** | E (`P2`) | `OPEN` | **`FIXED_PENDING_TEST`** | Completed `YTM-04` and `YTM-13` code remediations; Play Store `REQUEST_INSTALL_PACKAGES` split remains N/A under `ADR-001` Option A (GitHub APK + OTA channel). | Automated tests (`342/342`) PASS; pending post-Wave-1 CI run confirmation. |

---

## 3. Files Added & Modified in Wave 1

### Created
- [`test/wave1_ytm_reliability_test.dart`](../../../test/wave1_ytm_reliability_test.dart) — Unit & local loopback server tests for `YTM-07`, `YTM-08`, `YTM-11`, `YTM-12`, and `YTM-13`.
- `docs/remediation/reports/WAVE_1_EXECUTION_REPORT.md` *(this report)*

### Modified (Code, Config & Runbook)
- [`lib/core/services/diagnostics/crash_reporter.dart`](../../../lib/core/services/diagnostics/crash_reporter.dart) — Expanded cookie & `X-Goog-*` header scrubbing (`YTM-04`).
- [`android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt`](../../../android/app/src/main/kotlin/com/example/paws_music/YouTubeLoginActivity.kt) — Idempotent `clearWebViewArtifacts()` immediately after `setResult(RESULT_OK, ...)` (awaiting `removeAllCookies` callback before `finish()`) plus `onDestroy()` backup cleanup (`YTM-01`).
- [`lib/core/services/youtube/youtube_auth_service.dart`](../../../lib/core/services/youtube/youtube_auth_service.dart) — Added `origin` parameter to `buildAuthHeaders` (`YTM-07`).
- [`lib/core/services/youtube/youtube_music_service.dart`](../../../lib/core/services/youtube/youtube_music_service.dart) — Authenticated + locale-aware stream resolution, `YouTubeStreamException`, fail-fast `playabilityStatus`, `_postWithBackoff`, and `10s` per-client timeout (`YTM-07`, `YTM-08`).
- [`lib/core/services/youtube/youtube_stream_proxy.dart`](../../../lib/core/services/youtube/youtube_stream_proxy.dart) — Ephemeral `?token=` validation, `sub.pause()` + `response.flush()` backpressure, bounded retries, and `onRefreshStream` (`YTM-11`, `YTM-12`, `YTM-13`).
- [`lib/core/services/audio/audio_player_service.dart`](../../../lib/core/services/audio/audio_player_service.dart) — Wired `onRefreshStream` on proxy registrations and bounded cooldown recovery (`maxYtmRecoveriesPerTrack = 3`, `15s`) (`YTM-11`).
- [`lib/core/services/youtube/youtube_backend.dart`](../../../lib/core/services/youtube/youtube_backend.dart) — Coalesced active session resolution, forwarded session/locale to `resolveStream`, added `connectivityChecker` short-circuit and in-flight dedup (`YTM-07`, `YTM-13`).
- [`lib/core/services/update/update_models.dart`](../../../lib/core/services/update/update_models.dart) — Added `AppVersionUnavailableException` and `allowedApiRepoPathPrefix` check (`P2-1`, `P2-4`).
- [`lib/core/services/update/android_update_bridge.dart`](../../../lib/core/services/update/android_update_bridge.dart) — Removed stale `1.8.2+14` fallback and failed closed (`P2-1`).
- [`lib/core/services/update/ota_manifest_verifier.dart`](../../../lib/core/services/update/ota_manifest_verifier.dart) — Gated `--dart-define` keys under `!_isReleaseMode` (`bool.fromEnvironment('dart.vm.product')`) preserving standalone Dart CLI compatibility (`P2-2`).
- [`lib/core/services/update/app_update_service.dart`](../../../lib/core/services/update/app_update_service.dart) — Persisted monotonic `maxSeenVersionCode` anti-rollback enforcement (`P2-3`).
- [`.github/workflows/android-release.yml`](../../../.github/workflows/android-release.yml) — Added `environment: production-release` (`P2-5`).
- [`docs/IN_APP_UPDATE_GUIDE.md`](../../IN_APP_UPDATE_GUIDE.md) — Updated OTA schema, signing commands, 2-release dual-key rotation, revocation, and roll-forward rollback SOP (`P1-3`).

### Modified (Tests & Governance Docs)
- [`test/p1_crash_cache_test.dart`](../../../test/p1_crash_cache_test.dart) — Expanded `scrubSensitiveData` coverage (`YTM-04`).
- [`test/ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) — Added Group 6 (`P2-1`–`P2-4`).
- [`docs/audits/remediation/FINDINGS_REGISTER.md`](../../audits/remediation/FINDINGS_REGISTER.md)
- [`docs/audits/remediation/REGRESSION_TEST_MATRIX.md`](../../audits/remediation/REGRESSION_TEST_MATRIX.md)
- [`docs/audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md`](../../audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md)
- [`docs/audits/README.md`](../../audits/README.md)

*(Wave 0 reports [`WAVE_0_CLOSURE_VERIFICATION.md`](WAVE_0_CLOSURE_VERIFICATION.md) and [`WAVE_0_COMPLETION_REPORT_VI.md`](WAVE_0_COMPLETION_REPORT_VI.md) are isolated in their own preceding documentation commit so Wave 1 history remains self-contained.)*

---

## 4. Verification Commands & Observed Results (`2026-12-10`)

| Command | Outcome | Observed Counts & Duration |
| :--- | :---: | :--- |
| `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01` | **PASS** | `Verification PASSED (keyId=paws-ota-2026-01, versionCode=15, versionName=1.8.3)` |
| `flutter analyze --no-pub` *(post-final-code)* | **PASS** | `No issues found! (ran in 35.3s)` |
| `flutter test --no-pub test/wave1_ytm_reliability_test.dart test/p1_crash_cache_test.dart test/ota_manifest_security_test.dart test/app_update_test.dart test/square_upgrades_test.dart` | **PASS** | **`73/73`** passed (`00:12 +73: All tests passed!`) |
| `flutter test --no-pub -j 2` *(post-final-code)* | **PASS** | **`342/342`** passed (`01:15 +342: All tests passed!`) |
| `.\gradlew.bat :app:testDebugUnitTest` *(inside `android/`, post-final-code)* | **PASS** | `BUILD SUCCESSFUL in 59s` (`207 actionable tasks: 8 executed, 199 up-to-date`) |
| Static secret-leak grep across modified Dart/Kotlin services | **PASS** | `0` unredacted cookie/SAPISID/Authorization/`sessionToken` log statements |
| `git status -sb` & protected-file diff check *(post-final-code)* | **PASS** | Zero secrets (`key.properties`/`*.jks`/`.env`), zero diffs on `update_provider.dart`, `update/manifest.json`, or `PHASE_{A,C,D,E}_*.md` |

---

## 5. Risks, Limitations & Pending Closure Checklist

1. **Mock vs Real Hardware Boundary (`YTM-07`, `YTM-11`, `YTM-01`):**
   - `wave1_ytm_reliability_test.dart` verifies `YTM-07` headers/locale and `YTM-11` proxy fault injection against mocked InnerTube/loopback servers. Physical Android verification is still required to close these three findings:
     - Sign in with a real YouTube Music account via `YouTubeLoginActivity`, verify `app_webview/Default/Cookies` contains zero residual Google auth cookies post-login (`YTM-01`).
     - Play Premium/age-restricted/geo-matched `ytm://` tracks while signed in (`YTM-07`).
     - Toggle Wi-Fi $\leftrightarrow$ mobile data mid-stream on a proxied YTM track (`YTM-11`).
2. **GitHub Settings & CI Confirmation (`P2-5`, `PROD-14`):**
   - Verified in `.github/workflows/android-release.yml` that `build-signed-release` declares `environment: production-release` while referencing `${{ secrets.PAWS_KEYSTORE_* }}`: in GitHub Actions, an environment without overriding Environment Secrets automatically inherits Repository Secrets, so existing signing continues to work without breaking builds.
   - Manual checks required for maintainer in GitHub Repository Settings UI before cutting a tag:
     - Configure **Required reviewers** on environment `production-release`.
     - Restrict deployment branches/tags for `production-release` to `main` and `v*`.
     - Enable branch protection rules on `main` and tag protection ruleset on `v*`.
     - Optionally scope `PAWS_KEYSTORE_*` directly into `production-release` Environment Secrets once reviewers/rules are active, and verify `Android CI` / `Android Release` on the pushed Wave 1 commit.
3. **Android 10 (API 29) Scoped Storage Note (Wave 2 Handoff):**
   - Pre-existing `FileNotFoundException: open failed: EACCES` on `/storage/emulated/0/...` local audio paths on Android 10 (`BAB00016546`, `targetSdk=36`) remains logged for **Wave 2** local-library remediation and was intentionally left untouched in Wave 1.
4. **Release Gates (`RELEASE_ACCEPTANCE_CHECKLIST.md`):**
   - **Gate 1 (Internal Testing):** **`FAIL`** *(Wave 0 OTA Stage 2 `PROD-05`/`P1-2` remains `FIXED_PENDING_TEST`; Wave 1 awaiting GitHub Actions Linux `Android CI` + physical-device verification)*
   - **Gate 2 (Controlled GitHub APK Beta):** **`FAIL`** *(awaits Wave 1 hardware/CI checks, Wave 0 `v1.8.4` OTA `expiresAt` Stage 2, and Wave 2 Phase C audio/DB P1 fixes)*
   - **Gate 3 (Stable Production):** **`FAIL`** *(Waves 2–4 open)*
