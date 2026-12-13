# Paws Music — APK Cryptographic Signing Verification Report

**Repository:** `quocdv-cat/paws_music`  
**Verification Date:** `2026-12-12`  
**Verified Published Artifact:** GitHub Release [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) `app-release.apk` (`Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743))  
**Local Verification Path:** `%TEMP%\paws_v185_verify\app-release.apk` *(outside Git workspace)*  
**Status (`v1.8.5+17`):** **`RELEASE_VERIFIED`** | **Status (`v1.8.6+18`):** **`BLOCKED` (Stop Condition B)**

---

## 1. Checksum & Size Integrity (`v1.8.5+17`)

Downloaded via `gh release download v1.8.5 -D "$env:TEMP\paws_v185_verify" --clobber` and verified with PowerShell `Get-FileHash -Algorithm SHA256`:

| Field | `app-release.apk` (Observed) | `SHA256SUMS.txt` (Release Asset) | `update/manifest.json` (`2333db5`) | Match |
| :--- | :--- | :--- | :--- | :---: |
| **File Name** | `app-release.apk` | `app-release.apk` *(clean basename; `P3-1` verified)* | `.../v1.8.5/app-release.apk` | **YES** |
| **Exact Byte Size** | `79,281,532` bytes | — | `79281532` | **YES** |
| **SHA-256 Digest** | `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` | `7b2dcd5fbb5a348a31de194ff3ff3a698d069934ca4d31478f3941b1841f16e6` | `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` | **YES** |

---

## 2. `apksigner` Cryptographic Verification Output

**Tool:** Android SDK `build-tools\36.0.0\apksigner.bat`  
**Command:** `apksigner.bat verify --verbose --print-certs "$env:TEMP\paws_v185_verify\app-release.apk"`  
**Exit Code:** `0`

```text
Verifies
Verified using v1 scheme (JAR signing): false
Verified using v2 scheme (APK Signature Scheme v2): true
Verified using v3 scheme (APK Signature Scheme v3): true
Verified using v3.1 scheme (APK Signature Scheme v3.1): false
Verified using v4 scheme (APK Signature Scheme v4): false
Verified for SourceStamp: false
Number of signers: 1
Signer #1 certificate DN: CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN
Signer #1 certificate SHA-256 digest: 1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274
Signer #1 certificate SHA-1 digest: 8bce0214b2683a2f0f3d873ab942bccf4fdb86c0
Signer #1 certificate MD5 digest: 389aa07ed510a8a7ad6dda4cac8fe48e
Signer #1 key algorithm: RSA
Signer #1 key size (bits): 2048
Signer #1 public key SHA-256 digest: d9f58c6e03e11f879231fe32aa0e29aa7e130809b02ea19ec165372e84964508
Signer #1 public key SHA-1 digest: fbee81fb974e409de6179f6a3250a14cf6380f34
Signer #1 public key MD5 digest: 90dc46ddbb44d5bfc1ae96bd54c20d46
```

### Cryptographic Assertions
- **APK Signature Scheme v2:** `true` (**PASS**)
- **APK Signature Scheme v3:** `true` (**PASS** — `P3-2` verified)
- **Debug Certificate Check:** Absent (`CN=Android Debug` not present; **PASS**)
- **Pinned Production Cert SHA-256 Match:** `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` matches `.github/workflows/android-release.yml` (`EXPECTED_CERT_SHA256`) and [`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md) (**PASS**)
- **APK/AAB Signer Parity:** Matches `app-release.aab` signer digest identically (see [`AAB_SIGNING_VERIFICATION.md`](AAB_SIGNING_VERIFICATION.md); **PASS**)

---

## 3. APK Package Metadata & Manifest Security Inspection

Verified via `aapt2.exe dump badging` (`build-tools\36.0.0`) and `apkanalyzer.bat`:

| Property | Observed Value | Expected / Policy |
| :--- | :--- | :--- |
| **Package Name (`applicationId`)** | `com.example.paws_music` | Matches [`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md) Option A |
| **`versionCode`** | `17` | Matches `pubspec.yaml` (`1.8.5+17`) & `update/manifest.json` |
| **`versionName`** | `1.8.5` | Matches `pubspec.yaml` & tag `v1.8.5` |
| **`minSdkVersion` / `targetSdkVersion` / `compileSdkVersion`** | `24` / `36` / `37` | Matches `android/app/build.gradle.kts` |
| **Application Label** | `Pawse` | Expected |
| **Launchable Activity** | `com.example.paws_music.MainActivity` | `exported="true"` |
| **Native ABIs (`native-code`)** | `arm64-v8a`, `armeabi-v7a`, `x86_64` | Multi-ABI universal APK |
| **Declared Permissions** | `INTERNET`, `ACCESS_NETWORK_STATE`, `READ_MEDIA_AUDIO`, `WAKE_LOCK`, `READ_EXTERNAL_STORAGE` (`maxSdkVersion=32`), `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_MEDIA_PLAYBACK`, `POST_NOTIFICATIONS`, `REQUEST_INSTALL_PACKAGES` | Expected for GitHub APK + OTA distribution (`ADR-001`) |
| **Manifest Hardening** | `allowBackup="false"`, `networkSecurityConfig="@xml/network_security_config"`, `YouTubeLoginActivity` `exported="false"`, `FileProvider` `exported="false"` | Verified in `AndroidManifest.xml` |

---

## 4. Fail-Closed Local Release Signing Verification

Executed locally without `android/key.properties` or `PAWS_KEYSTORE_*` environment variables:
- **Command:** `flutter build apk --release --no-pub`
- **Exit Code:** `1` (expected failure)
- **Observed Error:**
  ```text
  Release signing configuration is invalid or missing. Refusing to fall back to debug signing.
  Validation error(s):
    - Missing release keystore path (storeFile in android/key.properties or PAWS_KEYSTORE_PATH env var).
    - Missing release store password (storePassword in android/key.properties or PAWS_KEYSTORE_PASSWORD env var).
    - Missing release key alias (keyAlias in android/key.properties or PAWS_KEY_ALIAS env var).
    - Missing release key password (keyPassword in android/key.properties or PAWS_KEY_PASSWORD env var).
  Blocked release task(s): :app:compileFlutterBuildRelease, :app:packageReleaseResources, :app:packageRelease, :app:assembleRelease
  ```
- **Result:** **PASS** — Gradle refuses to fall back to debug signing.

---

## 5. Next Candidate (`v1.8.6+18`) APK Signing Status

- **Status:** **`BLOCKED` (Stop Condition B)**
- **Reason:** Production `.jks` keystore credentials are intentionally absent from the agent workspace and restricted to GitHub Actions deployment environment `production-release` (`30254875862`). Maintainer must trigger `.github/workflows/android-release.yml` on tag `v1.8.6` after merging hardening PRs and bumping `pubspec.yaml` to `1.8.6+18`.
