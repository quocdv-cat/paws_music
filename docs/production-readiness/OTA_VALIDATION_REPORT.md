# Paws Music — OTA Update & Manifest Validation Report

**Repository:** `quocdv-cat/paws_music`  
**Verification Date:** `2026-12-12`  
**Live Manifest Verified:** [`update/manifest.json`](../../update/manifest.json) (`v1.8.5+17`, commit `2333db588afea931f3d6588bde873e3b0d0ea5ca`)  
**OTA Stage:** Stage 2 Active (Ed25519 signature + mandatory `expiresAt <= 90` days + `maxSeenVersionCode` anti-rollback)  
**Status (`v1.8.5+17` Cryptographic & Unit):** **`RELEASE_VERIFIED`** | **Device E2E OTA & Key Rotation:** **`BLOCKED` / `UNVERIFIED`** | **`v1.8.6+18` Signing:** **`BLOCKED` (Stop Condition B)**

---

## 1. Live `update/manifest.json` (`v1.8.5+17`) Verification

### 1.1 CLI Cryptographic Verification
- **Command:**
  ```powershell
  dart run tool/sign_ota_manifest.dart verify `
    --manifest update/manifest.json `
    --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" `
    --key-id "paws-ota-2026-01"
  ```
- **Observed Output:** `Verification PASSED (keyId=paws-ota-2026-01, versionCode=17, versionName=1.8.5).`
- **Exit Code:** `0`

### 1.2 Field-by-Field Parity Audit
| Manifest Field | Live Value (`update/manifest.json`) | Policy / Artifact Cross-Check | Result |
| :--- | :--- | :--- | :---: |
| `schemaVersion` | `1` | Supported schema version `1` | **PASS** |
| `versionCode` | `17` | Matches `pubspec.yaml` (`1.8.5+17`) & APK `aapt2` (`17`) | **PASS** |
| `versionName` | `"1.8.5"` | Matches `pubspec.yaml` & GitHub Release tag `v1.8.5` | **PASS** |
| `minimumSupportedVersionCode` | `1` | `1 <= minSupported <= versionCode` | **PASS** |
| `downloadUrl` | `https://github.com/quocdv-cat/paws_music/releases/download/v1.8.5/app-release.apk` | Passes `UpdateManifest.isValidUpdateUrl` (HTTPS, port 443, `/quocdv-cat/paws_music/` prefix) | **PASS** |
| `sha256` | `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` | Exact match with downloaded `v1.8.5` `app-release.apk` & `SHA256SUMS.txt` | **PASS** |
| `fileSize` | `79281532` | Exact byte size of `v1.8.5` `app-release.apk` (`<= 250 MB`) | **PASS** |
| `releaseDate` | `"2026-12-12"` | Valid ISO calendar date | **PASS** |
| `expiresAt` | `"2027-03-12T00:00:00Z"` | UTC `Z` format; exactly `90` days after `releaseDate` (`<= 90d` policy) | **PASS** |
| `signatureAlgorithm` | `"ed25519"` | Matches `Ed25519ManifestVerifier` | **PASS** |
| `signingKeyId` | `"paws-ota-2026-01"` | Matches `OtaKeyRing.pinnedProductionKeys` (`ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=`) | **PASS** |
| `manifestSignature` | 64-byte Base64 Ed25519 signature | Verified over canonical `PAWS_MUSIC_OTA_MANIFEST_V1\n` + sorted JSON payload | **PASS** |

---

## 2. Automated OTA Security & Negative-Case Verification

Executed locally on `2026-12-12`:
- **Command:** `flutter test --no-pub test/ota_manifest_security_test.dart test/app_update_test.dart`
- **Result:** **`41/41` PASS** (`EXIT:0`) — `28` cases in [`test/ota_manifest_security_test.dart`](../../test/ota_manifest_security_test.dart) + `13` cases in [`test/app_update_test.dart`](../../test/app_update_test.dart).

### Verified Negative & Hardening Cases
1. **Fail-Closed Signature Enforcement:** Rejects missing `manifestSignature`, missing `signingKeyId`, empty keyring (`no_active_keys`), unpinned keys, non-Base64, wrong-length (`32B`/`65B`), bit-flipped signatures, and unsupported algorithms (`rsa`, `none`, `ecdsa`).
2. **Canonical Payload & Tamper Detection:** Reordering JSON keys / whitespace verifies; tampering any signed field (`versionCode`, `versionName`, `minimumSupportedVersionCode`, `downloadUrl`, `sha256`, `fileSize`, `releaseDate`, `changelog`, `expiresAt`, `signingKeyId`) fails verification. Rejects unknown top-level keys, duplicate alias keys (`signature` + `manifestSignature`, `keyId` + `signingKeyId`), and attacker-injected public key fields (`publicKey`, `jwk`, `key`).
3. **Expiry & Replay Policy (`P1-2`, `PROD-05`, `P2-3`):** Enforces `requireExpiresAt: true` in `appUpdateServiceProvider`, rejects `expiresAt > 90` days, rejects non-UTC offsets, rejects expired manifests (`manifest_expired`), and persists `app_update_max_seen_version_code` to reject replayed older signed manifests.
4. **URL & Redirect Abuse Hardening (`P2-4`):** Rejects `http://`, URL shorteners, untrusted hosts, foreign GitHub repos, unscoped `api.github.com` paths, `userInfo`, non-443 ports, path traversal (`..`, `%2e`, `%2f`), redirect loops, `> 5` redirects, and manifests `> 256 KB`.
5. **Release-Mode Key Isolation (`P2-2`, `P2-1`):** `OtaKeyRing.productionWithOverrides(isReleaseMode: true)` ignores `--dart-define` override keys; `MethodChannelAndroidUpdateBridge.getAppInfo()` throws `AppVersionUnavailableException` fail-closed when host info is unavailable.
6. **Staged Download & Pre-Install Re-Verification:** Blocks pre-download downgrades (`0` HTTP requests), cleans staging files on truncation/socket errors/oversized streams while preserving prior valid APKs, deletes on SHA-256 mismatch (`checksumMismatch`) or package/signature mismatch (`incompatibleApk`), and catches on-disk tampering in `UpdateNotifier.installReadyApk()` before invoking `installApk`.
7. **Key Rotation & Revocation Unit Coverage:** Verified dual-key overlap (`rotation-k1` + `rotation-k2`) and revocation via `isRevoked: true` and `revokedKeyIds` (`key_revoked`).

---

## 3. Unverified Hardware Checks & Stop Condition B (`v1.8.6+18`)

| Check | Status | Details |
| :--- | :---: | :--- |
| **Live In-App OTA Upgrade (`REG-UPD-02`)** | **`BLOCKED` / `UNVERIFIED`** | Requires two sequentially signed builds and an interactive physical Android device (`BAB00016546` disconnected via ADB in WS3/WS4). |
| **Live Dual-Key Rotation Dry-Run (`P1-3`)** | **`UNVERIFIED`** | Unit-tested in `ota_manifest_security_test.dart` Group 5 and documented in [`docs/IN_APP_UPDATE_GUIDE.md`](../IN_APP_UPDATE_GUIDE.md) §6; live device cutover dry-run deferred to Gate 3 key cut. |
| **`v1.8.6+18` Manifest Signing** | **`BLOCKED` (Stop Condition B)** | Private Ed25519 seed (`paws-ota-2026-01.ed25519.key`) is intentionally unavailable outside maintainer offline storage. `update/manifest.json` was **not** modified so live `v1.8.5+17` OTA remains valid. |
