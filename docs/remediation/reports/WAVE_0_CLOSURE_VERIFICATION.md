# Wave 0 Closure Verification Report

- **Executive Verdict:** **`NOT_READY_TO_CLOSE`**
- **Wave 0 Status:** **`PARTIALLY COMPLETED`** *(Retained per closure rule: every mandatory exit criterion must have sufficient verification evidence before marking Wave 0 `COMPLETE`.)*
- **Verification Date:** `2026-12-10`
- **Repository / Branch / `HEAD`:** `quocdv-cat/paws_music` / `main` / `69288e3df2bf9120e24c92607bf46e37301e0404` *(matches audited baseline `v1.8.3+15`)*
- **Primary Execution Record Audited:** [`WAVE_0_EXECUTION_REPORT.md`](WAVE_0_EXECUTION_REPORT.md)

---

## 1. Executive Summary

Independent read-only verification confirms that Wave 0's local engineering changes match [`WAVE_0_EXECUTION_REPORT.md`](WAVE_0_EXECUTION_REPORT.md) cleanly: working-tree edits are strictly scoped to the 10 expected modified files (`+409 / -20`), `ADR-001` is recorded as maintainer-approved, deterministic test synchronization achieved **3/3 consecutive full-suite passes (`329/329`)** in persisted Windows test logs, R8 release artifacts (`app-release.apk`, `app-release.aab`, `mapping.txt`) exist on disk, `.github/workflows/android-release.yml` pins the production SHA-256 certificate and checks APK/AAB signer parity and `key.properties` absence, and Stage 1 of the 90-day OTA `expiresAt` policy is implemented without breaking `v1.8.3` backwards compatibility.

However, **Wave 0 is `NOT_READY_TO_CLOSE`** because three mandatory closure blockers remain incomplete:
1. **GitHub Actions CI verification on Wave 0 changes (`PROD-03` Linux CI, `P1-1`, `P2-6`, `PROD-02` CI):** Wave 0 edits remain uncommitted locally, so neither `Android CI` nor `Android Release` has executed against them.
2. **Interactive R8 physical-device smoke verification (`PROD-02`):** Device `BAB00016546` has the `versionCode=15` release binary installed, but zero interactive audio playback, library browsing, MethodChannel, or OTA check UI testing has been performed.
3. **OTA `expiresAt` Stage 2 production migration (`PROD-05`, `P1-2`):** Live `update/manifest.json` still omits `expiresAt` and `appUpdateServiceProvider` keeps `requireExpiresAt: false` until the `v1.8.4` release signing cut, per the agreed two-stage rollout and release acceptance criteria.

*(Separately, overly broad ProGuard keep rules in [`android/app/proguard-rules.pro`](../../../android/app/proguard-rules.pro) and ongoing release-cut practices are tracked below as non-blocking technical debt and future release operational requirements—not Wave 0 closure blockers.)*

---

## 2. Finding-by-Finding Closure Status & Evidence

| Finding ID | Source & Severity | Closure Status | Direct Verification Evidence & Remaining Gap |
| :--- | :--- | :---: | :--- |
| **`PROD-01`** | Phase E (`P0`) | **`ACCEPTED_RISK`** | [`docs/decisions/ADR-001-APPLICATION-IDENTITY.md`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) (lines 3, 52–55) records maintainer approval (`2026-12-06`) retaining `com.example.paws_music` for the GitHub APK + Ed25519 OTA channel and explicitly blocking Google Play Store distribution unless superseded by Option B. Verified unchanged in [`android/app/build.gradle.kts`](../../../android/app/build.gradle.kts#L93-L104) and asserted by [`test/ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart) group 5. |
| **`P3-3`** | Phase A (`P3`) | **`ACCEPTED_RISK`** | Covered by the same `ADR-001` Option A decision; template `applicationId = "com.example.paws_music"` is intentionally retained to preserve in-place upgrades (`v1.8.2`/`v1.8.3` → `v1.8.4+`). |
| **`PROD-03`** | Phase E (`P1`) | **`VERIFIED (Local Windows)` / `CI Pending (Linux)`** | Deterministic fixes verified in diff: `ArtworkDiskCache.waitForPendingIo()` ([`artwork_disk_cache.dart`](../../../lib/core/services/media/artwork_disk_cache.dart#L276-L285)) awaited in [`media_notification_handler_test.dart`](../../../test/media_notification_handler_test.dart#L303) & line 449; injectable timer factories + `flushPendingWork()` in [`playback_tracker.dart`](../../../lib/core/services/audio/playback_tracker.dart#L30-L36) & lines 288–313 with `_FakeTimer` in [`p2_smart_stats_test.dart`](../../../test/p2_smart_stats_test.dart#L43-L73). Persisted log `task-4697.log` confirms 3/3 consecutive `flutter test --no-pub -j 2` runs passing (`329/329`: `01:15`, `01:08`, `01:09`). **Gap:** Linux `Android CI` has not yet run these uncommitted edits. |
| **`PROD-02`** | Phase E (`P0`) | **`FIXED_PENDING_TEST`** | R8 minification & resource shrinking enabled in [`android/app/build.gradle.kts`](../../../android/app/build.gradle.kts#L125-L131) with fail-closed `signingConfig` (no debug fallback; `gradle.taskGraph.whenReady` guard lines 141–160+). [`android/app/proguard-rules.pro`](../../../android/app/proguard-rules.pro) (53 lines) added. Artifacts on disk (`2026-12-07 00:03–00:04`): `app-release.apk` (`78,278,794` B), `app-release.aab` (`76,750,680` B), `mapping.txt` (`17,217,741` B). **Closure Gaps:** (1) interactive R8 physical-device playback/OTA UI smoke is `PENDING`; (2) no GitHub Actions `Android Release` R8 build run yet. *(Non-blocking technical debt: broad ProGuard keep rules are tracked separately as post-Wave-0 hardening in §4.2.)* |
| **`P1-1`** | Phase A (`P1`) | **`FIXED_PENDING_TEST`** | [`.github/workflows/android-release.yml`](../../../.github/workflows/android-release.yml#L29) pins `EXPECTED_CERT_SHA256: "1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274"`, checks APK via `apksigner` (lines 107–126), checks AAB via `jarsigner`/`keytool` (lines 128–142), and asserts `aab_sha256 == EXPECTED_CERT_SHA256` and `aab_sha256 == APK_CERT_SHA256`. **Gap:** `gh run list --limit 5` confirms zero CI runs have executed this workflow yet (report cites local `apksigner`/`keytool` runs only). |
| **`P2-6`** | Phase A (`P2`) | **`FIXED_PENDING_TEST`** | [`.github/workflows/android-release.yml`](../../../.github/workflows/android-release.yml#L35-L40) adds a pre-build fail-closed check rejecting `android/key.properties` or `key.properties` in CI workspaces. **Gap:** Not yet executed in GitHub Actions CI. *(Note: local [`android/app/build.gradle.kts`](../../../android/app/build.gradle.kts#L32-L34) intentionally retains `key.properties` precedence over env vars for developer builds while CI relies on the workflow guard.)* |
| **`PROD-05`** | Phase E (`P1`) | **`FIXED_PENDING_TEST`** | Stage 1 implemented cleanly: `maxManifestValidityDays = 90` in [`update_models.dart`](../../../lib/core/services/update/update_models.dart#L73-L75) & lines 332–336; `requireExpiresAt` + 90-day & UTC checks in [`ota_manifest_verifier.dart`](../../../lib/core/services/update/ota_manifest_verifier.dart#L285) & lines 344–374; CLI `+90d` default & `requireExpiresAt: true` self-check in [`tool/sign_ota_manifest.dart`](../../../tool/sign_ota_manifest.dart#L285-L318); 4 new security tests (`+215` lines) in [`test/ota_manifest_security_test.dart`](../../../test/ota_manifest_security_test.dart). **Gap (Stage 2 pending):** live [`update/manifest.json`](../../../update/manifest.json) has no `expiresAt`, and [`appUpdateServiceProvider`](../../../lib/providers/update_provider.dart#L10-L18) remains `requireExpiresAt: false`. |
| **`P1-2`** | Phase A (`P1`) | **`FIXED_PENDING_TEST`** | Shares the same Stage 1 / Stage 2 state as `PROD-05`. Indefinite manifest freeze/replay protection is implemented in the verifier and CLI, but live production manifests and default `appUpdateServiceProvider` enforcement stay deferred until the `v1.8.4` release signing cut. |

---

## 3. Scope-by-Scope Verification Details

### 3.1 Source and Working-Tree Integrity
- **Git Branch & Commit:** `git rev-parse --abbrev-ref HEAD` $\rightarrow$ `main`; `git rev-parse HEAD` $\rightarrow$ `69288e3df2bf9120e24c92607bf46e37301e0404` (exact baseline match, no commits/tags pushed).
- **Modified Tracked Files (`git diff --stat`):** Exactly **10 files**, `+409 / -20` lines, 100% consistent with `WAVE_0_EXECUTION_REPORT.md` §5:
  1. `.github/workflows/android-release.yml` (`+34` diff hunk lines)
  2. `android/app/build.gradle.kts` (`+6`)
  3. `lib/core/services/audio/playback_tracker.dart` (`+42`)
  4. `lib/core/services/media/artwork_disk_cache.dart` (`+11`)
  5. `lib/core/services/update/ota_manifest_verifier.dart` (`+33`)
  6. `lib/core/services/update/update_models.dart` (`+8`)
  7. `test/media_notification_handler_test.dart` (`+5`)
  8. `test/ota_manifest_security_test.dart` (`+215`)
  9. `test/p2_smart_stats_test.dart` (`+59`)
  10. `tool/sign_ota_manifest.dart` (`+16`)
- **Untracked Files (`git status -sb`):** `PHASE_{A,C,D,E}_*.md`, `android/app/proguard-rules.pro`, `docs/audits/`, `docs/decisions/`, `docs/remediation/`.
- **Out-of-Scope Check:** `update/manifest.json`, `lib/providers/update_provider.dart`, signing keystores/public keys, and Waves 1–4 application code are untouched. Zero unexpected modifications detected.

### 3.2 R8 Release Verification & ProGuard Rules Review
- **Gradle Configuration:** Verified `isMinifyEnabled = true`, `isShrinkResources = true`, and `proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")` in [`android/app/build.gradle.kts`](../../../android/app/build.gradle.kts#L125-L131). Fail-closed `signingConfig` sets `null` when missing and fails the `gradle.taskGraph.whenReady` check before any release build task can run.
- **Generated Artifacts Verified on Disk (No Rebuild Performed):**
  - `build/app/outputs/flutter-apk/app-release.apk` — `78,278,794` bytes (`2026-12-07 00:03:4x`)
  - `build/app/outputs/bundle/release/app-release.aab` — `76,750,680` bytes (`2026-12-07 00:04:2x`)
  - `build/app/outputs/mapping/release/mapping.txt` — `17,217,741` bytes (`2026-12-07 00:03:4x`)
- **Critical Review of [`android/app/proguard-rules.pro`](../../../android/app/proguard-rules.pro) (53 lines) — Non-Blocking Technical Debt:**
  - R8 executed and produced obfuscation/shrinking output (`mapping.txt` `17,217,741` B), and the added `-dontwarn com.google.android.play.core.*` rules safely accommodate Flutter's optional deferred-components stubs. Universal APK size (`78,278,794` B vs `77,359,573` B baseline) and `mapping.txt` size reflect bundled multi-ABI native `.so` binaries and added Wave 0/feature code, and are not standalone evidence that DEX optimization was ineffective.
  - **Conservative Wildcard Keep Rules Observed (Post-Wave-0 Hardening Task):**
    1. `-keep class com.example.paws_music.** { *; }` and `-keepclassmembers class com.example.paws_music.** { *; }` (lines 5–6): preserves the entire app Kotlin package instead of narrowing to `MainActivity`, `YouTubeLoginActivity`, and reflection/JNI entry points.
    2. `-keep class io.flutter.** { *; }` (line 13): subsumes lines 9–12 & 14 (`io.flutter.app/plugin/util/view/plugins`), broadly preserving the Flutter embedding package tree.
    3. `-keep class androidx.media.** { *; }`, `androidx.media3.**`, `com.google.android.exoplayer2.**`, `android.support.v4.media.**` (lines 29–32): preserves broad media package trees (`exoplayer2` may also be unused legacy alongside Media3).
    4. `-keep class android.media.audiofx.** { *; }` (line 36): redundant because `android.*` framework classes reside in the Android SDK boot classpath, not app DEX.
  - **Classification:** Functionally safe for Wave 0 closure. Rule narrowing is deferred to a separate post-Wave-0 hardening task (§4.2) without changing code or rules now.

### 3.3 Signing and GitHub Actions
- **Pinned Production Certificate:** [`.github/workflows/android-release.yml`](../../../.github/workflows/android-release.yml#L29) sets `EXPECTED_CERT_SHA256: "1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274"`, matching `ADR-001`.
- **Parity & Guard Verification in Workflow:**
  - Lines 35–40 reject `android/key.properties` or `key.properties` if present.
  - Lines 107–126 reject `CN=Android Debug` and enforce `apk_sha256 == EXPECTED_CERT_SHA256`.
  - Lines 128–142 run `jarsigner -verify` + `keytool -printcert -jarfile`, enforcing `aab_sha256 == EXPECTED_CERT_SHA256` and `aab_sha256 == APK_CERT_SHA256`.
  - *Minor Portability Note:* Line 133 (`grep -E '^\s*SHA256:'`) relies on GNU `grep` (`\s`) on Ubuntu runners (`[[:space:]]*` would be strict POSIX ERE); under default `set -e` bash failure handling, non-matches fail closed cleanly.
- **GitHub Actions Evidence (`gh run list --limit 5`):**
  - Latest `Android CI` run: `#47661775113` (`success`, `2026-12-06T14:35:39Z`, commit `69288e3d`) — **predates Wave 0 edits**.
  - Latest `Android Release` run: `#47660852671` (`success`, `2026-12-06T14:26:28Z`, tag `v1.8.3`) — **predates Wave 0 edits**.
  - **Conclusion:** All workflow hardening (`P1-1`, `P2-6`, `PROD-02` CI) has **local workflow/CLI verification only** and **zero live GitHub Actions execution evidence**.

### 3.4 OTA `expiresAt` Migration
- **90-Day Policy:** Enforced identically in [`UpdateManifest.fromJson`](../../../lib/core/services/update/update_models.dart#L73-L75) (`maxManifestValidityDays = 90`, `parsedExpiresAt.difference(releaseDateUtc) > maxManifestValidity`) and [`Ed25519ManifestVerifier.verifyManifest`](../../../lib/core/services/update/ota_manifest_verifier.dart#L350-L367) (`expires_at_exceeds_policy`).
- **Absent-Field Compatibility:** `requireExpiresAt` defaults to `false` ([`ota_manifest_verifier.dart`](../../../lib/core/services/update/ota_manifest_verifier.dart#L285)), [`appUpdateServiceProvider`](../../../lib/providers/update_provider.dart#L10-L18) does not pass `requireExpiresAt: true`, and live [`update/manifest.json`](../../../update/manifest.json) (`v1.8.3+15`, `releaseDate: 2026-12-06`) remains unmodified without `expiresAt`, preserving compatibility for current `v1.8.3` installs.
- **CLI Signing & Stage 2 Sequencing (`v1.8.4`):** [`tool/sign_ota_manifest.dart`](../../../tool/sign_ota_manifest.dart#L285-L318) auto-populates `expiresAt` to `releaseDate + 90 days` when omitted and self-verifies using `requireExpiresAt: true`. **Operational Ordering Requirement for Stage 2:** `update/manifest.json` on `main` **must** carry a valid signed `expiresAt` ($\le$ 90 days) **before or atomically with** shipping `v1.8.4` binaries that flip `requireExpiresAt: true`, otherwise `v1.8.4` clients reading an un-updated manifest will fail closed with `missing_expires_at`.

### 3.5 Test Stability & Reproducibility (`PROD-03`)
- **Code Inspection:** Confirmed root causes were resolved deterministically (awaited cache I/O queue in `ArtworkDiskCache`; deterministic `_FakeTimer` + `flushPendingWork()` in `PlaybackTracker` / `p2_smart_stats_test.dart`; 4 explicit `expiresAt` / identity tests in `ota_manifest_security_test.dart`). No arbitrary `Future.delayed` padding and no relaxed assertions.
- **Reproducible Persisted Evidence vs Execution Report Claims:**
  - **Directly verified from persisted log (`task-4697.log`, lines 1–4304):** 3/3 consecutive runs of `flutter test --no-pub -j 2` passed cleanly (`329/329` in `01:15`, `01:08`, `01:09`, ending with `ALL 3 CONSECUTIVE FULL SUITE RUNS PASSED!`).
  - **Reported in `WAVE_0_EXECUTION_REPORT.md` (not re-executed during this read-only audit):** `flutter analyze --no-pub`, `.\gradlew.bat :app:testDebugUnitTest`, `dart run tool/sign_ota_manifest.dart verify`, and local `apksigner`/`jarsigner`/`keytool` CLI verification commands.

### 3.6 Physical-Device Verification (`BAB00016546`, Read-Only)
- **Read-Only `adb` Check (`2026-12-10`):**
  - Device connected: `BAB00016546` (`device`).
  - `adb -s BAB00016546 shell pidof com.example.paws_music`: empty *(process not currently running; no launch or UI input was simulated)*.
  - `dumpsys package com.example.paws_music`:
    - `codePath=/data/app/com.example.paws_music-OpXBcj-Dw8JDjalStQby4g==`
    - `versionCode=15`, `versionName=1.8.3`, `minSdk=24`, `targetSdk=36`
    - `flags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ]` *(release flags; not debuggable)*
    - `firstInstallTime=2026-12-06 20:27:12`, `lastUpdateTime=2026-12-07 00:04:52` *(matches Wave 0 R8 APK build timestamp)*
    - `signatures=PackageSignatures{780704c version:2, signatures:[192a83a9], past signatures:[]}`
- **Interactive Verification Status:** **`PENDING`**. While release package installation metadata matches the Wave 0 R8 build window, end-to-end interactive UI verification on the R8 binary (local audio playback, library/Drift SQLite access, MethodChannel features, and **Settings $\rightarrow$ Check for updates**) has **not** been performed.

---

## 4. Closure Blockers, Non-Blocking Debt & Future Release Requirements

### 4.1 Mandatory Wave 0 Closure Blockers (3 Items)

Wave 0 cannot transition from `PARTIALLY COMPLETED` to `COMPLETE` until all three items below are verified with recorded evidence:

1. **GitHub Actions CI Verification on Wave 0 Changes (`PROD-03` Linux CI, `P1-1`, `P2-6`, `PROD-02` CI):** Wave 0 changes have not been committed or pushed yet, so neither `Android CI` (Linux unit/widget suite) nor `Android Release` (R8 build + `key.properties` guard + pinned SHA-256 + APK/AAB parity) has run on GitHub Actions.
2. **Interactive R8 Physical-Device Smoke Verification (`PROD-02` on `BAB00016546`):** Installed `versionCode=15` release binary on `BAB00016546` has static install verification only and lacks interactive verification of local audio playback, library browsing, MethodChannels, and the OTA update check UI under R8.
3. **OTA `expiresAt` Stage 2 Production Migration (`PROD-05`, `P1-2`):** Live `update/manifest.json` does not yet contain a signed `expiresAt` ($\le$ 90 days), and `lib/providers/update_provider.dart` still keeps `requireExpiresAt: false`; completing Stage 2 on the agreed release acceptance schedule is required to enforce expiry protection in production.

### 4.2 Non-Blocking Technical Debt (Post-Wave-0 Hardening Tasks)

The items below are explicitly **non-blocking** for Wave 0 closure and do not require edits during Wave 0:

1. **ProGuard Keep-Rule Tightening (`android/app/proguard-rules.pro`):** Narrow wildcard keep rules (`com.example.paws_music.**`, `io.flutter.**`, `androidx.media3.**`), remove legacy `com.google.android.exoplayer2.**` if unused, and drop redundant framework rule `android.media.audiofx.**` in a separate post-Wave-0 hardening task paired with R8 regression testing.
2. **CI Workflow & Build Script Hygiene:** Consider switching GNU-specific `grep -E '^\s*SHA256:'` in `.github/workflows/android-release.yml:133` to POSIX ERE `[[:space:]]*`, and keep local developer `android/key.properties` precedence in `android/app/build.gradle.kts:32-34` clearly documented alongside the CI `key.properties` absence check.

### 4.3 Future Release Operational Requirements (Ongoing / Next Release Cut)

1. **90-Day OTA Manifest Renewal & Atomic Stage 2 Sequencing:** Every future release manifest (`v1.8.4+`) must be signed with `expiresAt` ($\le$ 90 days) **before or atomically with** distributing clients that set `requireExpiresAt: true`, and renewed at least every 90 days to prevent client expiry lockouts.
2. **`ADR-001` Identity & Keystore Continuity Governance:** Continue shipping GitHub APK + OTA updates under `applicationId = "com.example.paws_music"` and certificate SHA-256 `1d8fce67...2274`; any future Google Play submission requires a superseding Option B migration ADR.
3. **Remediation Governance Synchronization:** Update `FINDINGS_REGISTER.md` and `RELEASE_ACCEPTANCE_CHECKLIST.md` only after the three mandatory closure blockers in §4.1 produce verified CI, device, and Stage 2 release evidence.

---

## 5. Evidence Provenance Matrix

| Wave 0 Area / Finding | Locally Verified (This Audit) | CI Verified (GitHub Actions) | Device Verified (`BAB00016546`) | Pending Maintainer Actions |
| :--- | :--- | :--- | :--- | :--- |
| **`PROD-01` / `P3-3`** (`ADR-001`) | `ADR-001` Option A documented & matched against `build.gradle.kts` + unit test diff | Unit test pending `Android CI` push | Installed `com.example.paws_music` (`versionCode=15`) verified read-only | Commit & push `ADR-001` *(policy decision already closed as `ACCEPTED_RISK`)* |
| **`PROD-03`** (Test Determinism) | Deterministic fixes inspected; **3/3 full-suite passes (`329/329`) verified in `task-4697.log`** | **Not Verified** (`Android CI` last ran on `69288e3d` pre-Wave 0) | N/A | Commit/push Wave 0 and confirm green `Android CI` on Linux |
| **`PROD-02`** (R8 & Hardening) | Gradle R8 config, 53-line `proguard-rules.pro`, & `apk`/`aab`/`mapping.txt` artifacts verified on disk *(report also notes Gradle unit test)* | **Not Verified** (`Android Release` last ran on `v1.8.3` pre-Wave 0) | **Partial (Static Metadata Only):** `versionCode=15` release install (`2026-12-07 00:04:52`) confirmed; **Interactive Playback/UI `PENDING`** | **Mandatory:** Run 2-min interactive R8 smoke on `BAB00016546` & verify R8 build in `Android Release` CI. *(Non-blocking post-Wave-0 debt: tighten broad ProGuard rules per §4.2)* |
| **`P1-1` / `P2-6`** (Cert Pin & Guard) | `.github/workflows/android-release.yml` pinning (`1d8fce67...2274`), parity & `key.properties` checks inspected *(report cites local `apksigner`/`keytool` parity)* | **Not Verified** (workflow edits uncommitted) | N/A *(cert fingerprint continuity matches v2 signature on device)* | Trigger `Android Release` CI (on tag/dispatch) and verify green pinned SHA-256 + AAB parity + `key.properties` guard |
| **`PROD-05` / `P1-2`** (OTA `expiresAt`) | 90-day parser/verifier/CLI diffs & 4 unit tests inspected; live `manifest.json` & `update_provider.dart` verified Stage 1 compatible | **Not Verified** (`ota_manifest_security_test` Linux CI run pending) | **Interactive OTA UI Check `PENDING`** | On `v1.8.4` release cut: sign `update/manifest.json` with `expiresAt` ($\le$ 90d), then flip `requireExpiresAt: true` in `update_provider.dart` |

---

## 6. Recommendation on Wave 1 Start

**Verdict:** **Retain Wave 0 as `PARTIALLY COMPLETED` (`NOT_READY_TO_CLOSE`); COMMIT Wave 0 first, then CONDITIONAL GO for Wave 1 engineering work — DO NOT cut a public beta or production release until all Wave 0 exit criteria close.**

Recommended execution sequence:
1. **Commit & Push Wave 0 Baseline Boundary:** Review and commit the 10 modified files + Wave 0 docs/ProGuard rules, then confirm `Android CI` passes on Linux (`PROD-03`).
2. **Complete Interactive R8 Device Smoke (`BAB00016546`):** Manually launch the installed `v1.8.3+15` R8 APK, test local audio playback, library/playlists, Equalizer/AudioEffects, and **Settings $\rightarrow$ Check for updates** to close `PROD-02` physical-device verification.
3. **Begin Wave 1 Code Remediation in Parallel (Allowed Once Step 1 Is Committed):** Wave 1 items (`YTM-07`, `YTM-01`, `YTM-08`, `YTM-11`/`YTM-12`, `P1-3` key rotation runbook) touch YouTube/proxy/docs paths orthogonal to Wave 0's remaining release/OTA operational steps and will not conflict once Wave 0 sits cleanly in Git history.
4. **Close Remaining Wave 0 Gate on `v1.8.4` Release Cut (§4.1 #3 & §4.3):** Verify a green `Android Release` workflow run (`P1-1`, `P2-6`, `PROD-02` CI), sign `update/manifest.json` with `expiresAt` ($\le$ 90 days) **before or alongside** enabling `requireExpiresAt: true` in [`lib/providers/update_provider.dart`](../../../lib/providers/update_provider.dart) (`PROD-05`, `P1-2`), and update `FINDINGS_REGISTER.md` + `RELEASE_ACCEPTANCE_CHECKLIST.md` only after all CI, device, and Stage 2 evidence is recorded. *(Broad ProGuard keep-rule tightening remains tracked independently as non-blocking post-Wave-0 hardening in §4.2.)*


---

## 7. Addendum (`2026-12-10` — Post-Push CI & Interactive R8 Device Verification)

Following the push of commits `fe246c1` and `5bb9917` to `origin/main`, two of the three mandatory closure blockers in §4.1 were executed and verified:

1. **Blocker #1 Resolved — GitHub Actions CI Verified:**
   - **`Android CI` (`#48502561720`, Linux, `8m30s`):** [Run `#48502561720`](https://github.com/quocdv-cat/paws_music/actions/runs/48502561720) passed all steps on `5bb9917` (`flutter analyze --no-pub`, `flutter test --no-pub`, debug APK build, `:app:testDebugUnitTest`, and fail-closed signing guard), confirming `PROD-03` on Linux CI.
   - **`Android Release` dry-run (`#48504309128`, `publish_release=false`, `6m47s`):** [Run `#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128) passed with `Attach assets to GitHub Release` cleanly skipped:
     - `Verify no local key.properties overrides CI signing secrets`: **PASS** (`P2-6` $\rightarrow$ **`VERIFIED`**).
     - R8 build produced `app-release.apk` (`78.3MB`, `sha256: 4ff737a5cddbd9731a138897f50670d53c9a9e0d362b8ac03b138368ac220664`) and `app-release.aab` (`76.7MB`, `sha256: 7e44b71798923dac4f1ffe8432daa25e1bc748907889f1e0ad9d4efb339f2f58`).
     - Parity step output: `PASS: APK and AAB verified with identical pinned production certificate (1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274).` (`P1-1` $\rightarrow$ **`VERIFIED`**).

2. **Blocker #2 Resolved — Interactive R8 Physical-Device Smoke (`BAB00016546`):**
   - Installed R8 `1.8.3+15` binary exercised interactively via `adb` + `uiautomator`: cold launch (`538 ms`), Drift Library (`Local files: 31 songs`, artists), `Equalizer` (`audio_effects` 5-band active, Bass Boost `0%`), `App Update` check (`You are using the latest version (1.8.3 (Build 15))`), and live Radio stream playback (`SomaFM: Groove Salad`, `PlaybackState state=3`, `AudioTrack player piid:255 state:started`). Mid-session logcat showed zero `FATAL EXCEPTION`, `ClassNotFoundException`, `NoSuchMethodError`, `MissingPluginException`, or `UnsatisfiedLinkError` (`PROD-02` $\rightarrow$ **`VERIFIED`**).
   - **Separate Non-R8 Hardware Observation:** Playing local `/storage/emulated/0/Music/HVL - MCK (Flac)/08. Đao Của Anh Vừa.flac` on Android 10 (API 29, `targetSdk=36`) failed with `FileNotFoundException: open failed: EACCES (Permission denied)` because `AndroidManifest.xml` omits `android:requestLegacyExternalStorage="true"` (pre-existing Scoped Storage issue for Android 10 local file paths; tracked for Wave 2 local-library remediation). *(Note: USB disconnected right after the Radio `MediaSession` check before running a separate post-Radio pause/logcat capture.)*

3. **Remaining Mandatory Blocker (`1 of 3`):**
   - **Blocker #3 (`PROD-05`, `P1-2` — OTA `expiresAt` Stage 2):** Still **`FIXED_PENDING_TEST`** / `PARTIALLY COMPLETED` until `v1.8.4` signs `update/manifest.json` with `expiresAt` ($\le$ 90 days) and flips `requireExpiresAt: true` in `lib/providers/update_provider.dart`. See [`WAVE_0_COMPLETION_REPORT_VI.md`](WAVE_0_COMPLETION_REPORT_VI.md) for full Vietnamese summary.
