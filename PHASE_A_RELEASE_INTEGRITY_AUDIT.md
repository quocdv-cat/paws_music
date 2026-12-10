# PHASE A – RELEASE INTEGRITY AUDIT
## Project: Paws Music (`Pawse` / `com.example.paws_music`)

- **Audit Date:** 2026-12-06
- **Repository:** `https://github.com/quocdv-cat/paws_music`
- **Audited Release:** `v1.8.3` (`versionCode: 15`, `versionName: "1.8.3"`)
- **Tag / Commits Audited:**
  - Tag `v1.8.3` → `8b918a60938a0ffa2771726b931eab0d2d89476f`
  - `main` HEAD (OTA manifest update) → `69288e3df2bf9120e24c92607bf46e37301e0404`
- **Mode:** Audit-Only (zero source, configuration, credential, CI secret, release, or artifact modifications performed)

---

## 1. Executive Summary

**Overall Verdict: CONDITIONAL PASS**

The core cryptographic controls for Android release signing and OTA manifest verification in Paws Music are cleanly implemented and fail closed:

1. **Android Release Signing (`PASS` with `P1` hardening needed):** Gradle enforces fail-closed signing (`signingConfig = null` + `GradleException`) whenever any required keystore property/environment variable or readable non-empty keystore file is absent. No signing secrets exist in Git history or the tracked workspace. The `v1.8.2` CI APK, `v1.8.3` CI APK, `v1.8.3` CI AAB, and local release APK are all signed with the exact same 2048-bit RSA production certificate (`CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN`, SHA-256 `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`). However, CI currently only checks that the APK does **not** use `CN=Android Debug` rather than pinning this expected production SHA-256 fingerprint (**P1-1**).
2. **OTA Manifest Security (`PASS` with `P1` operational/replay hardening needed):** Production builds unconditionally require Ed25519 manifest signature verification using a pinned public key (`paws-ota-2026-01`: `ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=`), deterministic domain-separated canonical JSON (`PAWS_MUSIC_OTA_MANIFEST_V1\n` + `SplayTreeMap`), strict schema validation, per-hop redirect validation, full-file isolate SHA-256 and byte-size checks, and native Android `PackageManager` package-name + signing-certificate-digest verification before `FileProvider` install. However, `update/manifest.json` omits `expiresAt` (allowing indefinite manifest replay/freeze if a client stays below `v1.8.3` — **P1-2**), and no key rotation/revocation SOP is documented in `docs/IN_APP_UPDATE_GUIDE.md` (**P1-3**).
3. **Release Artifact & CI/CD Integrity (`PASS`):** GitHub Actions `Android Release` run `#47660852671` (`v1.8.3`) and `Android CI` run `#47661775113` (`69288e3d`) both passed end-to-end. Downloaded `v1.8.3` APK and AAB match GitHub Release metadata, `SHA256SUMS.txt`, `pubspec.yaml`, and live `https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json` byte-for-byte.

| Severity | Count | Summary |
| :--- | :---: | :--- |
| **P0 (Critical)** | **0** | No critical vulnerabilities or fail-open release/OTA flaws observed. |
| **P1 (High)** | **3** | Missing CI production cert SHA-256 pinning; omitted manifest `expiresAt` (indefinite replay/freeze); undocumented OTA key rotation & revocation procedure. |
| **P2 (Medium)** | **6** | Stale OTA bridge fallback (`1.8.2+14`); un-scoped `--dart-define` extra keys; broad `api.github.com` host allowlist; no monotonic version high-water mark / minimum rollback pin; missing GitHub Environment approval gate & branch/tag protection governance evidence; `Android CI` / `Android Release` path/concurrency overlap. |
| **P3 (Low)** | **4** | `SHA256SUMS.txt` embeds relative CI paths instead of asset basenames; APK uses v2-only without v3 signing; `applicationId` still `com.example.paws_music`; deprecated Node 20 / `setup-java@v4` CI warnings. |

---

## 2. Files Inspected

### 2.1 Release Signing, Build & Android Security Config
- `android/app/build.gradle.kts` (lines 1–174)
- `android/key.properties` (metadata/gitignore check and key-name enumeration only: `storeFile`, `storePassword`, `keyAlias`, `keyPassword` — secret values intentionally never read or printed)
- `.gitignore` (lines 1–72) and `android/.gitignore` (lines 1–18)
- `.github/workflows/android-release.yml` (lines 1–157)
- `.github/workflows/android-ci.yml` (lines 1–87)
- `android/app/src/main/AndroidManifest.xml` (update permissions, `FileProvider`, `networkSecurityConfig`)
- `android/app/src/main/res/xml/network_security_config.xml`
- `android/app/src/main/res/xml/update_file_paths.xml`
- `android/app/src/main/res/xml/backup_rules.xml` & `android/app/src/main/res/xml/data_extraction_rules.xml`
- `pubspec.yaml` (lines 1–30)

### 2.2 OTA Update Service, Verifier & Tooling
- `lib/core/services/update/app_update_service.dart` (lines 1–836)
- `lib/core/services/update/ota_manifest_verifier.dart` (lines 1–430)
- `lib/core/services/update/update_models.dart` (lines 1–584)
- `lib/core/services/update/android_update_bridge.dart` (lines 1–118)
- `lib/providers/update_provider.dart` (lines 1–327)
- `android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt` (lines 95–354)
- `update/manifest.json` (lines 1–18, plus live endpoint at `raw.githubusercontent.com`)
- `tool/sign_ota_manifest.dart` (lines 1–376)
- `test/ota_manifest_security_test.dart` (inspected in conjunction with CI logs)
- `docs/IN_APP_UPDATE_GUIDE.md` (lines 1–122)

### 2.3 Live External Artifacts & CI Runs Audited
- GitHub Releases `v1.8.3` and `v1.8.2` via `gh release view`
- Downloaded `v1.8.3` release assets (`app-release.apk`, `app-release.aab`, `SHA256SUMS.txt`) verified locally with `Get-FileHash`, `apksigner.bat`, `aapt2.exe`, and `keytool`, then cleaned from scratch storage
- Local workspace artifact `build/app/outputs/flutter-apk/app-release.apk` verified with `apksigner.bat`
- GitHub Actions runs: `#47660852671`, `#47651761176`, `#47661775113`, `#47660849391`, `#47655006267`, `#47651761128`

---

## 3. Verified Implementation Details

### 3.1 Release Signing Verification

1. **No Fallback to Debug Signing (`PASS`):**
   - `android/app/build.gradle.kts:32-90` resolves all 4 settings (`storeFile`/`PAWS_KEYSTORE_PATH`, `storePassword`/`PAWS_KEYSTORE_PASSWORD`, `keyAlias`/`PAWS_KEY_ALIAS`, `keyPassword`/`PAWS_KEY_PASSWORD`) and verifies `releaseKeystoreFile` exists, is a regular file, is readable, and has `length() > 0L`.
   - `buildTypes.release.signingConfig` (`lines 125-131`) is set to `signingConfigs.getByName("release")` only when `hasReleaseSigningConfig` is `true`, and `null` otherwise (explicitly avoiding `signingConfigs.getByName("debug")`).
   - `gradle.taskGraph.whenReady` (`lines 150-159`) matches release tasks via `^(assemble|bundle|package|sign|install|publish|validateSigning|compileFlutterBuild).*Release.*` and throws `GradleException("Release signing configuration is invalid or missing. Refusing to fall back to debug signing...")`.
   - **Runtime Proof:** `Android CI` run `#47661775113` step *"Verify release build fails closed without signing credentials"* cleared all 4 `PAWS_*` env vars in a clean workspace and logged:
     `Blocked release task(s): :app:compileFlutterBuildRelease, :app:packageReleaseResources, :app:packageRelease, :app:assembleRelease` → `PASS: Release build failed closed as expected (exit 1).`

2. **Credential Hygiene & Storage (`PASS`):**
   - Root `.gitignore` (`lines 58-72`) ignores `key.properties`, `android/key.properties`, `*.jks`, `*.keystore`, `*.p12`, `*.pfx`, `*.pepk`, `*.pk8`, `*.ed25519`, `*.ed25519.key`, `*ota*private*.key`, `*ota*signing*.pem`, `ota-private-key*`.
   - `android/.gitignore` (`lines 12-18`) ignores `key.properties`, `**/*.keystore`, `**/*.jks`, `**/*.p12`, `**/*.pfx`, `**/*.pepk`, `**/*.pk8`.
   - `git ls-files`, `git log --all --full-history --stat -- ...`, and recursive workspace file scans confirm **zero** keystore or private OTA key files are tracked or present in the repository history or working directory.
   - Local `android/key.properties` (`110` bytes, containing keys `storeFile`, `storePassword`, `keyAlias`, `keyPassword`) is confirmed ignored by `git check-ignore -v`.
   - `.github/workflows/android-release.yml` (`lines 33-63`, `88-96`, `155-157`) materializes `${{ secrets.PAWS_KEYSTORE_BASE64 }}` to `${{ runner.temp }}/paws-music-release.jks` with `chmod 600` (not echoing secrets), builds APK + AAB, and deletes the temporary keystore under `if: always()`.

3. **Certificate Fingerprint & APK/AAB/History Consistency (`PASS`):**
   Direct cryptographic inspection across all produced release binaries shows an identical 2048-bit RSA certificate:

   | Artifact Verified | Tool | Certificate DN | SHA-256 Certificate Digest |
   | :--- | :--- | :--- | :--- |
   | `v1.8.3` CI `app-release.apk` (downloaded) | `apksigner verify --verbose --print-certs` | `CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN` | `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` |
   | `v1.8.3` CI `app-release.aab` (downloaded) | `keytool -printcert -jarfile` | `CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN` | `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` |
   | `v1.8.2` CI `app-release.apk` (run `#47651761176` log) | `apksigner` (CI log) | `CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN` | `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` |
   | Local `build/app/outputs/flutter-apk/app-release.apk` | `apksigner verify --print-certs` | `CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN` | `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` |

   - **Additional Certificate Properties (`v1.8.3` APK & AAB):**
     - Key Algorithm: `RSA` (2048 bits), Public Key SHA-256: `d9f58c6e03e11f879231fe32aa0e29aa7e130809b02ea19ec165372e84964508`
     - Validity: `2026-12-06 16:35:49 ICT` to `2054-04-23 16:35:49 ICT`
     - APK Signing Schemes: `v1=false`, `v2=true`, `v3=false`, `v4=false`.
   - **Upgrade Continuity (`PASS`):** `v1.8.2` (`versionCode 14`) and `v1.8.3` (`versionCode 15`) share identical `packageName` (`com.example.paws_music`) and signing certificate digest (`1d8fce67...`). Existing `v1.8.2` users can upgrade in place without uninstalling or losing app data (`Drift`, playlists, lyrics, settings). Legacy `<= v1.8.1` debug-signed users require a one-time uninstall as documented in `docs/IN_APP_UPDATE_GUIDE.md:49`.
   - **CI Fingerprint Gap (`P1-1`):** `android-release.yml:98-115` verifies `Verifies`, blocks `"CN=Android Debug"`, and runs `jarsigner -verify` on the AAB, but does **not** assert the expected production SHA-256 digest (`1d8fce67...`) or confirm APK and AAB share the same signer.

### 3.2 OTA Manifest Security Verification

1. **Mandatory Signature Verification & Production Pinned Keys (`PASS`):**
   - `AppUpdateService` constructor (`app_update_service.dart:66-67`): `requireManifestSignature = kReleaseMode ? true : requireManifestSignature` — even if instantiated with `requireManifestSignature: false`, release builds force signature verification ON.
   - `appUpdateServiceProvider` (`update_provider.dart:10-15`) injects `Ed25519ManifestVerifier(keyRing: OtaKeyRing.production()).asVerifier()` and `requireManifestSignature: true`.
   - `OtaKeyRing.pinnedProductionKeys` (`ota_manifest_verifier.dart:121-127`) pins key `paws-ota-2026-01` → `ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=` (32-byte Ed25519 public key).

2. **Key Validation, Canonical Serialization & Fail-Closed Handling (`PASS`):**
   - `OtaKeyRing.resolveKey` (`ota_manifest_verifier.dart:172-256`) rejects empty active key rings (`no_active_keys`), `revokedKeyIds` or `matched.isRevoked` (`key_revoked`), unknown key IDs (`unknown_key_id`), `now < notBefore` (`key_not_yet_valid`), `now > notAfter` (`key_expired`), whitespace/invalid Base64 (`invalid_public_key*`), and non-32-byte public keys (`invalid_public_key_length`).
   - `Ed25519ManifestVerifier.verifyManifest` (`ota_manifest_verifier.dart:292-418`) rejects dual alias fields (`manifestSignature` + `signature`, `signingKeyId` + `keyId`), non-`ed25519` algorithms, expired manifests (`now > expiresAt`), missing/whitespace/malformed/non-64-byte signatures, and catches all exceptions returning `.invalid(...)`.
   - `OtaCanonicalPayload.buildCanonicalString` (`ota_manifest_verifier.dart:39-63`) prepends `PAWS_MUSIC_OTA_MANIFEST_V1\n` and encodes a `SplayTreeMap<String, Object>` of strictly normalized fields (sorted lexicographically, uppercase SHA-256, normalized UTC `expiresAt`).
   - `UpdateManifest.fromJson` (`update_models.dart:187-420`) rejects unknown top-level keys, enforces `schemaVersion == 1`, calendar-validated dates, `1 <= minimumSupportedVersionCode <= versionCode`, `0 < fileSize <= 250 MiB`, and strict HTTPS GitHub URL validation (no userinfo, non-443 ports, URL-encoded traversal, or shorteners).
   - Direct CLI verification of repository `update/manifest.json`:
     `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" --key-id paws-ota-2026-01` → `Verification PASSED (keyId=paws-ota-2026-01, versionCode=15, versionName=1.8.3)`.

3. **Artifact Checksum, Native Package/Signature & Rollback Protection (`PASS`):**
   - `AppUpdateService._sendGetWithValidatedRedirects` (`app_update_service.dart:192-263`) disables auto-redirects and validates every hop against `UpdateManifest.isValidUpdateUrl` (`maxRedirects = 5`, loop detection).
   - `AppUpdateService.downloadAndVerifyApk` (`app_update_service.dart:595-765`) downloads to a unique `*.staging.apk`, checks `receivedBytes <= manifest.fileSize`, checks exact final byte length, computes full SHA-256 inside `Isolate.run`, invokes native `MainActivity.verifyApkInternal` to confirm `apkPkgName == packageName`, `apkDigests == installedDigests` (exact SHA-256 signer set equality), and `pkgVersionCode == manifest.versionCode > currentVersion.versionCode`. Failures delete the staging APK before rethrowing.
   - `UpdateNotifier.installReadyApk` (`update_provider.dart:239-272`) re-runs `verifyPreparedApk` (size + SHA-256 + native APK package/signature + versionCode) right before launching Android installer (`MainActivity.kt:174-201` verifies `canonicalPath` stays within `cacheDir/updates/` and uses non-exported `FileProvider`).
   - Network security (`network_security_config.xml`) blocks cleartext traffic globally (`cleartextTrafficPermitted="false"`, permitting localhost `127.0.0.1`/`localhost` only for the local audio stream proxy). SharedPreferences backup/extraction are disabled (`backup_rules.xml`, `data_extraction_rules.xml`).

4. **OTA Private Key Storage & Signing Tool Safeguards (`PASS`):**
   - `tool/sign_ota_manifest.dart:145-192` rejects generating private keys inside any directory whose ancestry contains `.git` or `pubspec.yaml`.
   - Private key `paws-ota-2026-01.ed25519.key` is stored outside the repository under `C:\Users\Windows\.paws-ota-keys\`. No private keys exist in Git.
   - OTA gaps identified (`P1-2`, `P1-3`, `P2-1`–`P2-3`, `P2-6`) are detailed in Sections 5–7.

### 3.3 Release Artifact Integrity (`v1.8.3` Cross-Verification)

| Property | `pubspec.yaml` / Tag `v1.8.3` | CI `app-release.apk` (Downloaded) | CI `app-release.aab` (Downloaded) | GitHub Release API + `SHA256SUMS.txt` | `update/manifest.json` (`repo` & `raw.githubusercontent`) | Match Status |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Version Name** | `1.8.3` | `1.8.3` (`aapt2`) | N/A (`bundletool` not run; from same Gradle build) | `Pawse v1.8.3` (`tagName: v1.8.3`) | `"1.8.3"` | **MATCH** |
| **Version Code** | `15` | `15` (`aapt2`) | Built from commit `8b918a60` | Release `v1.8.3` | `15` | **MATCH** |
| **Package ID** | `com.example.paws_music` | `com.example.paws_music` (`aapt2`) | Same `build.gradle.kts` | Same | Same | **MATCH** |
| **File Size (bytes)** | N/A | `77359573` | `75691180` | `77359573` (APK) / `75691180` (AAB) / `227` (`SHA256SUMS.txt`) | `77359573` | **MATCH** |
| **SHA-256** | N/A | `7AA5916B0C9431AD047A5B1F37DAF1CBCA6B7BEA78E4BB304A4D21626BE480CA` | `86C736F05FF39F5BCEA06457A2D0127FFB4FB5A87DCB7F41428AFADA5D588D69` | Matches both digests & `SHA256SUMS.txt` | `7AA5916B0C9431AD047A5B1F37DAF1CBCA6B7BEA78E4BB304A4D21626BE480CA` | **MATCH** |
| **Download URL** | N/A | `.../releases/download/v1.8.3/app-release.apk` | `.../releases/download/v1.8.3/app-release.aab` | Exact URL | `https://github.com/quocdv-cat/paws_music/releases/download/v1.8.3/app-release.apk` | **MATCH** |
| **Source Commit** | `8b918a60938a0ffa2771726b931eab0d2d89476f` | CI run `#47660852671` checked out `8b918a60` | Same run `#47660852671` | Tag `v1.8.3` (`8b918a60`) | `69288e3df2bf9120e24c92607bf46e37301e0404` on `main` | **MATCH** |

Release notes on `v1.8.3` (`gh release view v1.8.3`) accurately describe the exact 3 changes in commit `8b918a60` (LrcLib auto-lyrics, 4-field Credits tab with `311synd.`, Driving Mode removal).

---

## 4. CI/CD Evidence and Links

| Workflow | Run ID | Ref / Commit | Created (UTC) | Status | Verified Steps / Observations | Link |
| :--- | :--- | :--- | :--- | :---: | :--- | :--- |
| **Android Release** | `47660852671` | `v1.8.3` / `8b918a60` | 2026-12-06 14:26:28Z | **PASS** | All 19 steps succeeded (`8m16s`): secrets validation, `flutter analyze --no-pub`, `flutter test --no-pub` (incl. `ota_manifest_security_test.dart`, `app_update_test.dart`), release APK + AAB builds, `apksigner` (`1d8fce67...`), `jarsigner` (`jar verified.`), `sha256sum`, artifact upload, GitHub Release attach, keystore cleanup. | https://github.com/quocdv-cat/paws_music/actions/runs/47660852671 |
| **Android CI** | `47661775113` | `main` / `69288e3d` | 2026-12-06 14:35:39Z | **PASS** | All steps succeeded on latest `main` commit (`69288e3d` with signed `v1.8.3` manifest): workspace secret check clean, `flutter analyze`, `flutter test` (`ota_manifest_security_test.dart` passed against live `update/manifest.json`), debug APK build, `:app:testDebugUnitTest`, fail-closed signing guard verified (`PASS: Release build failed closed as expected (exit 1)`). | https://github.com/quocdv-cat/paws_music/actions/runs/47661775113 |
| **Android CI** | `47660849391` | `main` / `8b918a60` | 2026-12-06 14:26:26Z | **CANCELLED** | Automatically cancelled by `cancel-in-progress: true` when `69288e3d` pushed; superseded by passing run `#47661775113`. | https://github.com/quocdv-cat/paws_music/actions/runs/47660849391 |
| **Android CI** | `47655006267` | `main` / `bb135c72` | 2026-12-06 13:26:37Z | **PASS** | Verified signed `v1.8.2` manifest state & fail-closed signing guard. | https://github.com/quocdv-cat/paws_music/actions/runs/47655006267 |
| **Android Release** | `47651761176` | `v1.8.2` / `f35dc89d` | 2026-12-06 12:53:06Z | **PASS** | Signed `v1.8.2` APK + AAB using identical certificate SHA-256 `1d8fce67...`. | https://github.com/quocdv-cat/paws_music/actions/runs/47651761176 |
| **Android CI** | `47651761128` | `main` / `f35dc89d` | 2026-12-06 12:53:06Z | **PASS** | All CI checks + fail-closed signing guard passed for `v1.8.2` source commit. | https://github.com/quocdv-cat/paws_music/actions/runs/47651761128 |

**CI/CD Aspects Classified as `UNVERIFIED`:**
- GitHub Repository Settings (branch protection on `main`, tag protection rules preventing force-push/deletion of `v*` tags, required PR reviewers, Secrets audit log & secret rotation policy, and GitHub Environment protection rules) — not exposed by standard read-only workflow logs.
- Developer local keystore backup/encryption posture outside the repository (only `android/key.properties` key names and local APK signer match were verified; keystore password strength and backup redundancy were not audited).
- Google Play App Signing / Play Console upload behavior (if AAB is later uploaded to Google Play, Play App Signing certificate alignment cannot be verified from GitHub alone).

---

## 5. Findings (Categorized P0 / P1 / P2 / P3) & Security Risk Assessment

### 5.1 Findings Register

#### P0 – Critical
- *None identified.*

#### P1 – High
1. **P1-1: Release CI does not pin the expected production certificate SHA-256 fingerprint or compare APK vs AAB signers**
   - **Location:** `.github/workflows/android-release.yml:98-115`
   - **Detail:** Step *"Verify APK signature with apksigner"* only rejects `"CN=Android Debug"`, and *"Verify AAB signature with jarsigner"* only checks signature validity (`jar verified.`) without comparing the certificate digest against a pinned production SHA-256 (`1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`).
   - **Risk:** If GitHub Secrets (`PAWS_KEYSTORE_*`) are accidentally rotated or misconfigured with a different non-debug keystore, CI will pass silently and publish updates that fail `MainActivity.verifyApkInternal` (`apkDigests == installedDigests`) for every existing user.
   - **Current Release Status:** Verified clean for `v1.8.2` and `v1.8.3` via manual audit, but automated guard is missing.

2. **P1-2: Production OTA `update/manifest.json` omits `expiresAt`, enabling indefinite manifest replay / freeze attacks**
   - **Location:** `update/manifest.json`, `lib/core/services/update/update_models.dart:298-330`, `lib/core/services/update/ota_manifest_verifier.dart:340-347`
   - **Detail:** `expiresAt` is optional in both `UpdateManifest.fromJson` and `Ed25519ManifestVerifier`, and was omitted when signing `v1.8.3`.
   - **Risk:** Even though `v1.8.2` → `v1.8.3` downgrades on `v1.8.3+` clients are blocked by `manifest.versionCode > current.versionCode`, a compromised CDN/MITM or replayed `v1.8.3` manifest remains cryptographically valid **forever**. Any client still on `v1.8.2` can be frozen on `v1.8.3` (even after `v1.8.4` fixes a critical vulnerability) or served a stale manifest indefinitely.

3. **P1-3: Missing documented OTA Ed25519 key rotation, revocation, and expiry runbook**
   - **Location:** `docs/IN_APP_UPDATE_GUIDE.md`, `lib/core/services/update/ota_manifest_verifier.dart:121-163`
   - **Detail:** `OtaKeyRing` implements `notBefore`, `notAfter`, `isRevoked`, and `revokedProductionKeyIds`, and `tool/sign_ota_manifest.dart` supports `generate-key` and `--expires-at`. However, `docs/IN_APP_UPDATE_GUIDE.md` still shows an older unsigned manifest example (no `schemaVersion`, `signatureAlgorithm`, `signingKeyId`, `manifestSignature`, `expiresAt`) and has **no** runbook for: (a) staged dual-key overlap before rotating `paws-ota-2026-01`, (b) revoking a compromised key via `revokedProductionKeyIds` + emergency app release, or (c) signing manifests with bounded `--expires-at` windows.
   - **Risk:** Operational error during key rotation could brick OTA updates for older installed app versions whose `OtaKeyRing.pinnedProductionKeys` only knows `paws-ota-2026-01`.

#### P2 – Medium
1. **P2-1: `MethodChannelAndroidUpdateBridge._fallbackInfo` hardcodes stale `versionName: '1.8.2'`, `versionCode: 14`**
   - **Location:** `lib/core/services/update/android_update_bridge.dart:21-25`
   - **Risk:** On Android `getAppInfo()` reads `PackageManager` dynamically; however, if `MethodChannel` fails or on non-Android platforms, `1.8.3+15` reports itself as `14`, causing false `v1.8.3` update prompts. Should use `package_info_plus` or fail closed (`versionCode` unavailable error) instead of a hardcoded version fallback.

2. **P2-2: `OtaKeyRing.production()` trusts `--dart-define` keys (`PAWS_OTA_KEY_ID`, `PAWS_OTA_SECONDARY_KEY_ID`) unconditionally without debug-only or override-protection guards**
   - **Location:** `lib/core/services/update/ota_manifest_verifier.dart:131-163`
   - **Detail:** Compiled `String.fromEnvironment(...)` values are baked at build time (cannot be changed at runtime), and checked after `pinnedProductionKeys` only by appending. However, if a malicious/compromised build environment or local developer sets `PAWS_OTA_KEY_ID` matching a test key ID (or different `keyId`), that build trusts extra OTA signing keys alongside `pinnedProductionKeys`.
   - **Note:** Only `OtaKeyRing` `keyId` lookup iterates first-match, so overriding an existing `pinnedProductionKeys` entry is prevented (`paws-ota-2026-01` comes first), but adding an extra active key ID via build flags is still silently accepted in `kReleaseMode`.

3. **P2-3: No client-side monotonic `maxSeenVersionCode` / minimum version persistence across checks**
   - **Location:** `lib/core/services/update/app_update_service.dart:151-182`
   - **Detail:** Client rejects `manifest.versionCode <= installed.versionCode`, preventing downgrade below what is currently installed. However, if a user sees `v1.8.4` (`UpdateManifest` verified with `versionCode: 16`, or `minimumSupportedVersionCode` rises) and defers installation, a replayed valid `v1.8.3` manifest could still look valid until `expiresAt` or `v1.8.4` is installed.

4. **P2-4: `UpdateManifest.allowedHosts` includes all paths on `api.github.com`, `objects.githubusercontent.com`, and `release-assets.githubusercontent.com`**
   - **Location:** `lib/core/services/update/update_models.dart:75-81, 179-182`
   - **Detail:** Repo prefix `/quocdv-cat/paws_music/` is enforced for `github.com` and `raw.githubusercontent.com`, whereas `api.github.com` is not path-scoped (`objects.githubusercontent.com` and `release-assets.githubusercontent.com` cannot easily be repo-scoped because GitHub CDN URLs use content-addressed paths, which is acceptable since SHA-256 + signing cert protect payloads, though `api.github.com` could be scoped to `/repos/quocdv-cat/paws_music/` or removed if unused).

5. **P2-5: Release CI lacks GitHub Deployment `environment:` protection and tag-protection governance evidence**
   - **Location:** `.github/workflows/android-release.yml:23-28`
   - **Detail:** Job `build-signed-release` accesses `secrets.PAWS_KEYSTORE_*` on any `v*` tag push or `workflow_dispatch` with no `environment: production-release` gate/required-reviewer protection configured in the workflow, and GitHub tag/branch protection rules are `UNVERIFIED`.

6. **P2-6: Local `android/key.properties` path indirection & dual-path check caveat**
   - **Location:** `android/app/build.gradle.kts:32-40`
   - **Detail:** If both `android/key.properties` and CI `PAWS_KEYSTORE_*` env vars somehow existed, `android/key.properties` wins (`?: System.getenv(...)`). While CI verifies `android/key.properties` is absent (`android-ci.yml:44`), adding the same explicit assertion to `android-release.yml` prevents an accidental dirty self-hosted/workspace state from overriding CI secrets. Also verify keystore backup safety offline.

#### P3 – Low
1. **P3-1: `SHA256SUMS.txt` includes `build/app/outputs/.../` directory prefixes**
   - **Location:** `.github/workflows/android-release.yml:117-122` and `v1.8.3` `SHA256SUMS.txt`
   - **Detail:** Produces `7aa591...  build/app/outputs/flutter-apk/app-release.apk`, so running `sha256sum -c SHA256SUMS.txt` inside a flat release download folder fails unless paths are stripped (`sha256sum` on basenames or staging folder).
2. **P3-2: APK signed only with v2 scheme (`v3=false`), and no v3 key-rotation block**
   - **Evidence:** `apksigner` reported `Verified using v2 scheme: true`, `v3: false`. Acceptable for a stable single keystore, though AGP/v3 enables future Android APK signing key rotation if needed.
3. **P3-3: Default template `applicationId` (`com.example.paws_music`)**
   - **Location:** `android/app/build.gradle.kts:104`
   - **Detail:** Noted `TODO` in `build.gradle.kts`. **Warning:** Do **NOT** change `applicationId` lightly, because changing it breaks in-place updates for all existing users and triggers `MainActivity.verifyApkInternal` `pkgMatches` failure (`Android` treats it as a separate app). Keep consistent or plan a deliberate migration if ever publishing to Google Play.
4. **P3-4: Deprecated GitHub Actions Node.js 20 / `setup-java@v4` warnings**
   - **Evidence:** CI run `#47660852671` annotations warn `actions/checkout@v4`, `actions/setup-java@v4`, and `actions/upload-artifact@v4` target Node.js 20 (forced onto Node 24 by runner deprecation timeline).

### 5.2 Security Risk Assessment Matrix

| Threat Vector | Mitigation Implemented | Residual Risk & Rating |
| :--- | :--- | :--- |
| **1. Signing key compromise** | Keystore not in Git; `.gitignore` rules verified; CI uses encrypted GitHub Secrets with `chmod 600` temp file + `if: always()` cleanup; backup exclusions configured on Android prefs. | **Low–Medium** (P1-1, P2-5): CI lacks SHA-256 cert pinning + deployment environment approval gate; GitHub Secret access/backup hygiene `UNVERIFIED`. |
| **2. OTA private key exposure** | `sign_ota_manifest.dart` blocks key generation inside any `.git` or `pubspec.yaml` tree; key stored externally (`C:\Users\Windows\.paws-ota-keys\paws-ota-2026-01.ed25519.key`); zero private keys in Git history/tree. | **Low** (P1-3): Need documented rotation/revocation SOP + `--expires-at` before operational mistakes occur. |
| **3. Debug/release config confusion** | `build.gradle.kts` explicitly sets `signingConfig = null` & throws `GradleException` blocking release tasks without valid creds (proven by CI `#47661775113`); `AppUpdateService` forces `requireManifestSignature = true` and disables custom URLs in `kReleaseMode`. | **Low** (P2-1, P2-2): Clean fail-closed architecture; minor cleanup on `_fallbackInfo` & `--dart-define` keys in release builds. |
| **4. Artifact substitution** | Ed25519 signature binds `downloadUrl`, `sha256`, `fileSize`, `versionCode`; download verifies exact byte size + isolate SHA-256; native `MainActivity` verifies `packageName` + exact cert SHA-256 digest equality before install & re-verifies pre-install. | **Low**: Triple defense (Ed25519 manifest → SHA-256+size → Android `PackageManager` cert match) stops binary substitution. |
| **5. Manifest replay** | `expiresAt` field and clock check (`now > expiresAt`) are supported in schema & verifier. | **Medium–High** (**P1-2**, P2-3): `update/manifest.json` omits `expiresAt`, so signed `v1.8.3` manifest never expires and can be replayed indefinitely to older clients (`<= v1.8.2`). |
| **6. Version rollback** | Client rejects `manifest.versionCode <= currentVersion.versionCode`; native check verifies `apkVersionCode == manifest.versionCode > currentVersion.versionCode`; Android OS blocks downgrade of signed packages. | **Low** (P2-3): Rollback below installed version is blocked; adding `expiresAt` + client high-water `maxSeenVersionCode` closes freeze/stale-offer edge cases. |
| **7. Inconsistent signing identity** | `v1.8.2` APK, `v1.8.3` APK, `v1.8.3` AAB, and local release APK all carry exact cert SHA-256 `1d8fce67...`; `MainActivity` compares `apkDigests == installedDigests`. | **Low–Medium** (**P1-1**): Currently consistent, but CI does not enforce expected SHA-256 digest assertion automatically. |
| **8. Untrusted download sources** | HTTPS-only GitHub host allowlist (`_blockedShorteners`, repo prefix on `github.com`/`raw.githubusercontent.com`), manual per-hop redirect validation (`maxRedirects = 5`), `network_security_config.xml` blocks cleartext externally. | **Low** (P2-4): Strong URL/redirect defense; `api.github.com` path prefix could also be restricted. |

---

## 6. PASS / FAIL / UNVERIFIED Status Matrix

| Audit Area | Requirement Checked | Status | Evidence |
| :--- | :--- | :---: | :--- |
| **1. Release Signing** | Release builds cannot fall back to debug signing | **PASS** | `build.gradle.kts:125-160` + `Android CI` `#47661775113` step 11 (`exit 1`) |
| | Missing keystore or credentials cause explicit failure | **PASS** | `GradleException` lists missing fields & blocked release tasks |
| | Signing credentials not committed or exposed in logs | **PASS** | `.gitignore`, `android/.gitignore`, `git log --all` clean, CI `android-ci.yml:42-47` |
| | CI retrieves production signing credentials securely | **PASS** | `secrets.PAWS_KEYSTORE_BASE64` decoded to temp `chmod 600`, deleted `if: always()` |
| | APK and AAB signed using intended production certificate | **PASS** | `apksigner` & `keytool` show `CN=Dong Quoc...` RSA 2048 (`1d8fce67...`) |
| | APK and AAB certificate fingerprints consistent | **PASS** | Both `v1.8.3` APK & AAB match `1d8fce67...`; matches `v1.8.2` APK (`47651761176`) |
| | CI verifies expected production SHA-256 cert fingerprint | **FAIL (P1-1)** | `android-release.yml:98-115` only checks `! grep "CN=Android Debug"` |
| | Existing users can upgrade without uninstalling | **PASS** | `v1.8.2` → `v1.8.3` shares `com.example.paws_music` + cert `1d8fce67...` |
| **2. OTA Security** | Ed25519 signature verification mandatory in production | **PASS** | `kReleaseMode ? true` in `AppUpdateService` & `update_provider.dart:14` |
| | Public keys pinned securely | **PASS** | `OtaKeyRing.pinnedProductionKeys` (`paws-ota-2026-01`) compiled in binary |
| | Unknown, revoked, expired, malformed keys rejected | **PASS** | `OtaKeyRing.resolveKey` + `Ed25519ManifestVerifier` + `ota_manifest_security_test.dart` |
| | Invalid signatures fail closed | **PASS** | Non-matching/malformed sigs & verifier errors reject manifest |
| | Canonical JSON serialization deterministic | **PASS** | `OtaCanonicalPayload`: `PAWS_MUSIC_OTA_MANIFEST_V1\n` + `SplayTreeMap` |
| | SHA-256 and file size checked against downloaded artifacts | **PASS** | Isolate `sha256`, byte-size check, and pre-install `verifyPreparedApk` |
| | Version downgrade handled | **PASS** | Strict `apkVersionCode == manifest.versionCode > currentVersion.versionCode` |
| | Manifest replay / freeze protection active in production | **FAIL (P1-2)** | Schema supports `expiresAt`, but `update/manifest.json` omits it |
| | Key rotation and revocation procedure documented | **FAIL (P1-3)** | Not documented in `docs/IN_APP_UPDATE_GUIDE.md` (and guide still shows unsigned schema) |
| | Private signing keys absent from repository | **PASS** | Verified externally at `C:\Users\Windows\.paws-ota-keys\`, absent from Git |
| | Debug/test configs cannot weaken production verification | **PASS** | `kReleaseMode` locks `requireManifestSignature = true` and disables custom URLs |
| **3. Artifact Integrity** | GitHub Release, APK, AAB, `manifest.json`, hashes, tags match | **PASS** | Exact match across `v1.8.3` (`15`), `8b918a60`, `69288e3d`, `77359573` bytes, `7AA591...` |
| **4. CI/CD Validation** | Executed workflow evidence (not definitions alone) | **PASS** | Runs `#47660852671` (v1.8.3 Release), `#47651761176` (v1.8.2 Release), `#47661775113` (CI) |
| **Governance / External** | Branch/tag protection, Secret rotation, local keystore backup, Play App Signing | **UNVERIFIED** | Outside observable workspace and read-only CLI workflow logs |

---

## 7. Recommended Remediation

Ordered strictly by priority (do not alter existing release artifacts retroactively; apply ahead of `v1.8.4+`):

### P1 (Address Before Next Production Release)
1. **Pin Expected Production Certificate Digest & Cross-Check AAB in CI (`P1-1`):**
   In `.github/workflows/android-release.yml`, add a non-secret workflow constant or repo variable `EXPECTED_CERT_SHA256="1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274"` and fail the workflow unless:
   - `apksigner verify --verbose --print-certs` outputs `certificate SHA-256 digest: ${EXPECTED_CERT_SHA256}`
   - `keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab` normalized SHA-256 equals `${EXPECTED_CERT_SHA256}`
   - `android/key.properties` does not exist on the CI runner.
2. **Always Sign `update/manifest.json` with Bounded `expiresAt` (`P1-2`):**
   - Pass `--expires-at` (e.g. 60–90 days from `releaseDate`, or CI-enforced check) when running `tool/sign_ota_manifest.dart sign`, or make `expiresAt` mandatory in `Ed25519ManifestVerifier` once `v1.8.4` ships.
   - Re-sign cleanly on any expiry extension or new version release.
3. **Document & Exercise OTA Key Rotation & Revocation SOP (`P1-3`):**
   Update `docs/IN_APP_UPDATE_GUIDE.md` to match the Ed25519-signed `schemaVersion: 1` manifest format, include `tool/sign_ota_manifest.dart` steps with `--expires-at`, and document:
   - **Planned rotation:** Add new `OtaSigningPublicKey(keyId: 'paws-ota-2027-01', ...)` alongside `paws-ota-2026-01` across at least one transitional app release (`N`), then switch manifest signing in `N+1` once adoption threshold is met, then set `notAfter` / `isRevoked` on the old key.
   - **Emergency revocation:** Add compromised `keyId` to `OtaKeyRing.revokedProductionKeyIds`, ship an app update signed with a clean APK release key + new OTA key, and invalidate/overwrite `update/manifest.json`.

### P2 (Next Engineering Sprint)
4. **Eliminate Stale Fallback in `android_update_bridge.dart` (`P2-1`):** Replace hardcoded `1.8.2` / `14` `_fallbackInfo` with `package_info_plus` or explicit failure if platform package info cannot be read.
5. **Lock `--dart-define` Extra OTA Keys Behind Debug/Non-Release Only (`P2-2`):** Gate `_envPrimary*`/`_envSecondary*` loading in `OtaKeyRing.production()` under `!kReleaseMode` (unless intentionally required for staged pre-release builds) so `kReleaseMode` strictly trusts only `pinnedProductionKeys`.
6. **Persist Client `maxSeenVersionCode` High-Water Mark (`P2-3`):** Store the highest verified `manifest.versionCode` observed in `SharedPreferences` to resist manifest-freeze/downgrade between `vN` discovery and installation.
7. **Scope `api.github.com` in `UpdateManifest.isValidUpdateUrl` (`P2-4`):** Restrict `api.github.com` paths to `/repos/quocdv-cat/paws_music/` (or drop `api.github.com` if unused).
8. **Configure GitHub Release Environment & Tag Protection (`P2-5`, `P2-6`):** Enable `environment: production-release` with required reviewer approval on `build-signed-release`, protect `v*` tags and `main` branch in GitHub Settings, and audit encrypted offline backups for both `paws-music-release.jks` and `paws-ota-2026-01.ed25519.key`.

### P3 (Maintenance)
9. **Fix `SHA256SUMS.txt` Format (`P3-1`):** `cd` or strip path prefixes so `SHA256SUMS.txt` lists `app-release.apk` and `app-release.aab` basenames directly.
10. **Upgrade Workflow Actions (`P3-4`):** Plan migration from `actions/checkout@v4`, `actions/setup-java@v4`, `actions/upload-artifact@v4` to Node 24-supported versions (`v5`/`v6` as published).
