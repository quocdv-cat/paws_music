# In-App OTA Update & Signing Key Governance Guide — Pawse

**Application ID:** `com.example.paws_music` ([`ADR-001`](decisions/ADR-001-APPLICATION-IDENTITY.md))<br />
**Brand / Repository:** **Pawse** ([`quocdv-cat/pawse`](https://github.com/quocdv-cat/pawse), formerly *Paws Music* / `quocdv-cat/paws_music`)<br />
**Current Version:** `2.1.0+4031` (Phase A repo cutover; latest published OTA baseline **`Pawse v2.0.9+4030`**, tag `v2.0.9` @ `29538a0`, `Android Release` [`#52962182050`](https://github.com/quocdv-cat/pawse/actions/runs/52962182050))<br />
**Distribution Channel:** [GitHub Releases](https://github.com/quocdv-cat/pawse/releases) (`app-release.apk`, split-ABI APKs, `app-release.aab`) + [`update/manifest.json`](../update/manifest.json)

---

## 1. Current OTA Architecture (Stage 2 Active)

**Pawse** (formerly *Paws Music*) distributes signed Android APKs via **GitHub Releases** and checks for updates in-app using [`AppUpdateService`](../lib/core/services/update/app_update_service.dart), [`Ed25519ManifestVerifier`](../lib/core/services/update/ota_manifest_verifier.dart), [`UpdateManifest`](../lib/core/services/update/update_models.dart), [`appUpdateServiceProvider`](../lib/providers/update_provider.dart), and native Android verification in [`MainActivity.kt`](../android/app/src/main/kotlin/com/example/paws_music/MainActivity.kt) / [`ApkSignatureVerifier.kt`](../android/app/src/main/kotlin/com/example/paws_music/ApkSignatureVerifier.kt).

```mermaid
flowchart LR
    App["AppUpdateService.checkForUpdates()"] -->|"HTTPS GET (Allowlisted Host + Redirects <= 5)"| Manifest["update/manifest.json"]
    Manifest -->|"UpdateManifest.fromJson + expiresAt <= 90d"| Verifier["Ed25519ManifestVerifier (OtaKeyRing.production(), requireExpiresAt: true)"]
    Verifier -->|"Check maxSeenVersionCode"| Download["Download APK to <cache>/updates/*.staging.apk"]
    Download -->|"Isolate SHA-256 + fileSize check"| Native["MainActivity.verifyApkPackage()"]
    Native -->|"pkgMatches + signingCert SHA-256 parity"| Install["FileProvider -> ACTION_VIEW Installer"]
```

### Security Invariants Enforced by Code
1. **Fail-Closed Dual-Repo HTTPS Allowlist & Redirect Checks (`UpdateManifest.isValidUpdateUrl`):**
   - Only `HTTPS` on default port (`443`) without `userInfo`, blocked URL shorteners, path traversal (`..`, `%2e`, `%2f`, `\`), or control characters.
   - Allowed hosts: `github.com` and `raw.githubusercontent.com` strictly scoped to `UpdateManifest.allowedRepoPathPrefixes` (`/quocdv-cat/pawse/` and `/quocdv-cat/paws_music/`), `api.github.com` strictly scoped to `UpdateManifest.allowedApiRepoPathPrefixes` (`/repos/quocdv-cat/pawse/` and `/repos/quocdv-cat/paws_music/`), `objects.githubusercontent.com`, and `release-assets.githubusercontent.com`.
   - Trailing slashes on every repository prefix prevent prefix-confusion attacks (`pawse-evil`, `paws_music_evil`), and every HTTP redirect (`301`/`302`/`303`/`307`/`308`, up to `maxRedirects = 5`, loop-checked) is re-validated against the same allowlist before following—enabling legacy `v2.0.9+4030` clients to follow `quocdv-cat/paws_music` -> `301 quocdv-cat/pawse` -> `302 release-assets.githubusercontent.com` seamlessly after the repository rename.
2. **Release-Mode Hardening (`kReleaseMode == true`):**
   - Manifest URL is locked to `AppUpdateService.defaultManifestUrl`:
     `https://raw.githubusercontent.com/quocdv-cat/pawse/main/update/manifest.json`
   - As of `v2.1.0+4031` (post-rename cutover), `AppUpdateService.fetchManifest()` queries `quocdv-cat/pawse` directly and **fails closed** on HTTP 404 (`UpdateErrorType.manifestNotFound`), invalid/expired/tampered signatures, network errors, and disallowed redirects—with **no fallback** to the retired `quocdv-cat/paws_music` slug.
   - Both `/quocdv-cat/pawse/` and `/quocdv-cat/paws_music/` remain in `UpdateManifest.allowedRepoPathPrefixes` (and `/repos/...` in `allowedApiRepoPathPrefixes`) for backward compatibility with Bridge Release `v2.0.9+4030` and historical release redirects.
   - `requireManifestSignature` is forced `true`.
   - `appUpdateServiceProvider` (`lib/providers/update_provider.dart`) sets `requireExpiresAt: true`.
   - `OtaKeyRing.production()` ignores `--dart-define` override keys when `bool.fromEnvironment('dart.vm.product')` is `true`, trusting only compiled `OtaKeyRing.pinnedProductionKeys`.
3. **Anti-Replay & Anti-Downgrade Protection:**
   - `app_update_max_seen_version_code` in `SharedPreferences` rejects any verified manifest whose `versionCode` is lower than the highest previously observed verified `versionCode`.
   - `AppUpdateService.evaluateUpdate()` compares integer `versionCode` strictly (never string `versionName`).
   - Manifests expire at `expiresAt` (`<= releaseDate + 90 days`).

> [!IMPORTANT]
> **Repository Rename Completed (`quocdv-cat/paws_music` -> `quocdv-cat/pawse`):** Bridge Release **`Pawse v2.0.9+4030`** (tag `v2.0.9` @ `29538a0`, `Android Release` [`#52962182050`](https://github.com/quocdv-cat/pawse/actions/runs/52962182050)) shipped the dual-repo allowlist and 404-only migration fallback prior to the rename so `v2.0.9+4030` clients seamlessly follow `quocdv-cat/paws_music` -> `quocdv-cat/pawse` (`301`) and upgrade to `v2.1.0+4031`. Starting with **`v2.1.0+4031`**, `AppUpdateService.defaultManifestUrl` points directly to `quocdv-cat/pawse` while retaining the dual-repo allowlist. Do **not** recreate `quocdv-cat/paws_music` so GitHub's built-in redirect remains active for older installs; devices still on `<= v2.0.8+4029` must install a `Pawse v2.0.9+` APK directly from [GitHub Releases](https://github.com/quocdv-cat/pawse/releases) once to adopt the `quocdv-cat/pawse` allowlist.

---

## 2. GitHub APK Distribution vs Google Play Store Policy

Per [`ADR-001`](decisions/ADR-001-APPLICATION-IDENTITY.md) (Option A), Pawse is distributed **exclusively via GitHub Releases + Ed25519 OTA**:

| Aspect | GitHub APK + OTA (Current Model) | Google Play Store (Blocked under `ADR-001`) |
| :--- | :--- | :--- |
| **`applicationId`** | `com.example.paws_music` | Requires globally unique reverse-DNS ID (Play rejects `com.example.*`) |
| **`REQUEST_INSTALL_PACKAGES`** | Declared in `AndroidManifest.xml` to launch `FileProvider` APK installs | Heavily restricted by Google Play Device/Network Abuse policy; self-updating APKs are rejected |
| **Update Delivery** | Ed25519 manifest (`update/manifest.json`) + `app-release.apk` (`85,667,627` bytes / `~81.7 MiB` in `v2.0.9+4030`, `sha256: 31d30f325bdc4f0e58c681f070dff06239d40d6594d5641d1af98b08d0af676f`, plus split-ABI APKs with unified `versionCode=4030`) | Google Play App Bundle (`app-release.aab`) delivery & Play In-App Updates |
| **Upgrade Continuity** | Enforced by Android `PackageManager` + `MainActivity.verifyApkInternal` (`pkgMatches` & cert SHA-256 equality) | Managed by Play App Signing key; cannot cross-install between `com.example.*` and a new ID |

---

## 3. Manifest Schema (`schemaVersion: 1`) & Canonical Payload

Current schema in [`update/manifest.json`](../update/manifest.json) (live `Pawse v2.0.9+4030` baseline, `Android Release` `#52962182050`; Phase B of `v2.1.0+4031` will update `downloadUrl` directly to `https://github.com/quocdv-cat/pawse/releases/download/...`, and values must always match the published GitHub Release `SHA256SUMS.txt`):

```json
{
  "schemaVersion": 1,
  "versionCode": 4030,
  "versionName": "2.0.9",
  "minimumSupportedVersionCode": 1,
  "downloadUrl": "https://github.com/quocdv-cat/paws_music/releases/download/v2.0.9/app-release.apk",
  "sha256": "31D30F325BDC4F0E58C681F070DFF06239D40D6594D5641D1AF98B08D0AF676F",
  "fileSize": 85667627,
  "releaseDate": "2026-12-31",
  "expiresAt": "2027-03-31T00:00:00Z",
  "changelog": [
    "Release summary item 1"
  ],
  "signatureAlgorithm": "ed25519",
  "signingKeyId": "paws-ota-2026-01",
  "manifestSignature": "<BASE64_64_BYTE_ED25519_SIGNATURE>"
}
```

> [!WARNING]
> **Operational Guardrail — Sign Only From the Final CI Release APK:** Always compute `sha256` and `fileSize` from the **final CI-built** GitHub Release `app-release.apk` (`SHA256SUMS.txt`), **never** from a pre-push local build. Pre-push local signing can cause byte-level differences (e.g., 100-byte mismatch) that trigger `checksumMismatch` for live OTA clients.

> [!NOTE]
> **Unified `versionCode` Across Universal & Split-ABI APKs (from `main` post-`v2.0.3`, migrated to AGP `androidComponents` in `v2.0.8+4029`):** Flutter's `--split-per-abi` normally adds ABI offsets (`+1000` for `armeabi-v7a`, `+2000` for `arm64-v8a`, `+4000` for `x86_64`), which caused `INSTALL_FAILED_VERSION_DOWNGRADE` when upgrading a split-ABI install with the universal OTA APK (`app-release.apk`). `android/app/build.gradle.kts` sets unified `VariantOutput.versionCode` via AGP 9/10 `androidComponents.onVariants` (`PROD-10`) for all outputs, and `.github/workflows/android-release.yml` enforces `versionCode` parity across all 4 APKs via `aapt2`.

### Canonical Signature Payload (`OtaCanonicalPayload`)
- **Domain Prefix:** `PAWS_MUSIC_OTA_MANIFEST_V1\n`
- **Body:** UTF-8 JSON of a `SplayTreeMap` (lexicographically sorted keys) containing `changelog`, `downloadUrl`, `expiresAt` (normalized UTC `YYYY-MM-DDTHH:MM:SSZ` via `formatCanonicalUtc`), `fileSize`, `keyId` (`signingKeyId`), `minimumSupportedVersionCode`, `releaseDate`, `schemaVersion`, `sha256` (uppercased), `versionCode`, and `versionName`.
- **Fail-Closed Ambiguity Guards:** Rejects manifests containing unexpected fields, both `manifestSignature` and `signature`, both `signingKeyId` and `keyId`, whitespace inside signatures/keys, or non-`ed25519` algorithms.

---

## 4. Trusted Key Separation & Configuration

Two independent cryptographic key pairs protect Pawse:

1. **Android APK/AAB Release Keystore (`.jks`):**
   - Stored **outside Git** (local `android/key.properties` for authorized local builds, or GitHub Actions Secrets `PAWS_KEYSTORE_BASE64` / `PAWS_KEYSTORE_PASSWORD` / `PAWS_KEY_ALIAS` / `PAWS_KEY_PASSWORD` scoped to deployment environment `production-release`).
   - `.github/workflows/android-release.yml` pins the production signing certificate SHA-256 digest:
     `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`
   - CI fails closed if `android/key.properties` exists in workspace, or if `app-release.apk` (`apksigner`) and `app-release.aab` (`keytool`) differ from the pinned digest.
2. **OTA Manifest Signing Key (Ed25519 Seed `.ed25519.key`):**
   - 32-byte private seed stored **strictly outside the Git repository** (`tool/sign_ota_manifest.dart` refuses to generate keys inside any `.git` or `pubspec.yaml` tree).
   - Compiled public key in `OtaKeyRing.pinnedProductionKeys` (`lib/core/services/update/ota_manifest_verifier.dart`):
     - `keyId`: `paws-ota-2026-01`
     - `publicKeyBase64`: `ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=`

---

## 5. Offline Signing CLI (`tool/sign_ota_manifest.dart`)

> [!CAUTION]
> Never store `.ed25519.key`, `.jks`, or `key.properties` inside the repository or pass secrets into logs/commits.

### Generate a New Key Pair (Outside Repository)
```powershell
dart run tool/sign_ota_manifest.dart generate-key `
  --out-dir D:\secure-keys\paws-ota `
  --key-id paws-ota-2026-02
```

### Sign `update/manifest.json` (with 90-Day Expiry)
*(If `--expires-at` is omitted, the CLI defaults to `releaseDate + 90 days` UTC.)*
```powershell
dart run tool/sign_ota_manifest.dart sign `
  --manifest update/manifest.json `
  --private-key D:\secure-keys\paws-ota\paws-ota-2026-01.ed25519.key `
  --key-id paws-ota-2026-01 `
  --expires-at 2027-03-31T00:00:00Z
```

### Verify Signed Manifest Locally
```powershell
dart run tool/sign_ota_manifest.dart verify `
  --manifest update/manifest.json `
  --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" `
  --key-id paws-ota-2026-01
```

### Standard Release Workflow
1. Bump `version: X.Y.Z+N` in `pubspec.yaml`, pass `flutter analyze --no-pub`, `flutter test --no-pub -j 2`, and `./gradlew :app:testDebugUnitTest`.
2. Push tag `vX.Y.Z` -> approve `production-release` deployment in GitHub Actions `Android Release`.
3. Download `app-release.apk` and `SHA256SUMS.txt` from the GitHub Release; record exact `fileSize` (bytes) and 64-char `sha256`.
4. Update `update/manifest.json`, sign with `tool/sign_ota_manifest.dart sign`, run `verify`, commit `update/manifest.json`, and push to `main`.

---

## 6. Key Rotation, Revocation & Emergency Compromise SOP

### 6.1 Planned Two-Release Dual-Key Rotation
1. **Generate next key** (`paws-ota-2026-02`) outside the repository.
2. **Release `vN` (Bridge Release):** Add `paws-ota-2026-02` alongside `paws-ota-2026-01` in `OtaKeyRing.pinnedProductionKeys`, while still signing `update/manifest.json` with `paws-ota-2026-01` so existing `< vN` clients accept `vN`.
3. **Cut over signing (`vN+1`):** Once `vN` is released, sign future manifests with `paws-ota-2026-02`.
4. **Retire old key:** Remove `paws-ota-2026-01` from `pinnedProductionKeys` only after older versions (`< vN`) are no longer supported for direct OTA (set `minimumSupportedVersionCode >= N` or revoke).

### 6.2 Emergency Key Revocation (Key Compromise)
If a private `.ed25519.key` seed is suspected compromised:
1. Generate a replacement key (`<new-key-id>`) outside the repo and isolate/destroy the compromised `.ed25519.key`.
2. Update `OtaKeyRing` in `lib/core/services/update/ota_manifest_verifier.dart`:
   - Add `<new-key-id>` to `pinnedProductionKeys`.
   - Add the compromised `keyId` to `revokedProductionKeyIds` (or set `isRevoked: true`). Any manifest signed by a revoked key fails closed with `errorCode: 'key_revoked'`.
3. Immediately build and publish an emergency GitHub Release (`vN+1`) signed with the production Android `.jks` certificate (`1d8fce67...2274`) and sign `update/manifest.json` with `<new-key-id>`.
   - **Operational Caveat:** Clients on versions older than `vN+1` do not yet have the updated `revokedProductionKeyIds` list; users on older builds may need to install the emergency GitHub Release APK directly once to receive the updated keyring.

---

## 7. APK Download, Verification, Rollback & Recovery

### 7.1 Client Download & Install Flow
1. `AppUpdateService.downloadAndVerifyApk` validates `manifest.versionCode > current.versionCode`, URL allowlist, and `fileSize <= 250 MB` (`maxApkSizeBytes`).
2. Clears stale `*.staging.apk` / `*.part` files, then checks free space via `getAvailableStorageBytes` requiring `fileSize + 20 MB` buffer (`insufficientStorage` if unknown or short).
3. Streams APK to `<temp>/updates/paws_music_v<versionCode>_<ts>.staging.apk`, computes SHA-256 in a background `Isolate.run`, and deletes the file immediately on mismatch (`checksumMismatch`).
4. Calls `MainActivity.verifyApkPackage` -> `verifyApkInternal` and validates in Dart + Kotlin:
   - `MainActivity.verifyApkInternal` verifies `archiveInfo.packageName == applicationContext.packageName` (`com.example.paws_music`) and signing certificate SHA-256 digests match the currently installed app.
   - `AppUpdateService._verifyApkChecksumAndPackage` verifies `apkVersionCode == manifest.versionCode` and `> currentVersion.versionCode`, then promotes the verified file to `<temp>/updates/paws_music_v<versionCode>.apk` and deletes obsolete APKs.
5. Launches `ACTION_VIEW` via `${packageName}.app_updater.fileprovider` (`android/app/src/main/res/xml/update_file_paths.xml`).

### 7.2 Rollback Limitations & Roll-Forward Recovery
- **Downgrades are blocked at three layers:** Android `PackageManager` forbids installing a lower `versionCode` over a higher one without uninstalling (which wipes app data), `MainActivity.verifyApkInternal` / `AppUpdateService` enforce strictly higher `versionCode`, and `app_update_max_seen_version_code` blocks replaying older manifests.
- **Standard Bad-Release Recovery (Roll-Forward SOP):**
  1. Immediately mark the faulty GitHub Release as pre-release / withdraw assets if needed.
  2. `git revert <bad-commit>` on `main` (or apply hotfix).
  3. Increment `versionCode` (`N + 1`) and `versionName` in `pubspec.yaml`.
  4. Build via `Android Release` CI, sign new `update/manifest.json` with `--expires-at` `<= 90` days, and publish. Both prior-version users and affected `vN` users upgrade cleanly to `vN+1` preserving Drift SQLite data.

---

## 8. Troubleshooting Reference

| Error / Code | Cause | Resolution |
| :--- | :--- | :--- |
| `missing_expires_at` | `requireExpiresAt: true` (enforced since `v1.8.4+16`) rejected manifest lacking `expiresAt` | Re-sign `update/manifest.json` with `tool/sign_ota_manifest.dart sign` |
| `expires_at_exceeds_policy` | `expiresAt` is `> 90` days after `releaseDate` | Set `--expires-at` within `90` days UTC of `releaseDate` |
| `manifest_expired` | Current UTC time is past `expiresAt` (or device clock is wrong) | Re-sign `update/manifest.json` with a fresh 90-day window; check device UTC time |
| `unknown_key_id` / `key_revoked` | `signingKeyId` missing from `OtaKeyRing.pinnedProductionKeys` or listed in `revokedProductionKeyIds` | Sign with active pinned key or update binary keyring |
| `checksumMismatch` | `sha256` or `fileSize` does not match uploaded GitHub Release APK | Recompute from the exact CI-built `app-release.apk` (never a local build) |
| `incompatibleApk` | `applicationId` or APK signing cert differs from installed app | Ensure `com.example.paws_music` and cert `1d8fce67...2274` |
| `AppVersionUnavailableException` | `com.example.paws_music/app_updater` `getAppInfo` failed (fail-closed) | Inspect native channel wiring in `MainActivity.kt` |
