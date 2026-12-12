# Paws Music — AAB Cryptographic Signing Verification Report

**Repository:** `quocdv-cat/paws_music`  
**Verification Date:** `2026-12-12`  
**Verified Published Artifact:** GitHub Release [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5) `app-release.aab` (`Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743))  
**Local Verification Path:** `%TEMP%\paws_v185_verify\app-release.aab` *(outside Git workspace)*  
**Status (`v1.8.5+17`):** **`RELEASE_VERIFIED`** | **Status (`v1.8.6+18`):** **`BLOCKED` (Stop Condition B)**

---

## 1. Checksum & Size Integrity (`v1.8.5+17`)

Downloaded via `gh release download v1.8.5 -D "$env:TEMP\paws_v185_verify" --clobber` and verified with PowerShell `Get-FileHash -Algorithm SHA256`:

| Field | `app-release.aab` (Observed) | `SHA256SUMS.txt` (Release Asset) | Match |
| :--- | :--- | :--- | :---: |
| **File Name** | `app-release.aab` | `app-release.aab` *(clean basename; `P3-1` verified)* | **YES** |
| **Exact Byte Size** | `77,566,709` bytes | — | **YES** |
| **SHA-256 Digest** | `B89089099F0BAFF62D0149DB080845F646246C12F87FA0376DC55F232DE1E8F2` | `b89089099f0baff62d0149db080845f646246c12f87fa0376dc55f232de1e8f2` | **YES** |

---

## 2. `jarsigner` & `keytool` Cryptographic Verification Output

**Toolchain:** JDK 17 (`C:\Program Files\Java\jdk-17\bin\jarsigner.exe` & `keytool.exe`)

### 2.1 `jarsigner -verify -verbose -certs`
**Exit Code:** `0`

```text
- Signed by "CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN"
    Digest algorithm: SHA-256
    Signature algorithm: SHA256withRSA, 2048-bit key

jar verified.
The signer certificate will expire on 2054-04-23.
```

*(Note: Self-signed certificate and missing TSA timestamp warnings are expected for standard Android release keystores.)*

### 2.2 `keytool -printcert -jarfile`
**Exit Code:** `0`

```text
Signer #1:

Certificate #1:
Owner: CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN
Issuer: CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN
Serial number: fa9ddb67a06e1c09
Valid from: Sun Dec 06 16:35:49 ICT 2026 until: Thu Apr 23 16:35:49 ICT 2054
Certificate fingerprints:
	 SHA1: 8B:CE:02:14:B2:68:3A:2F:0F:3D:87:3A:B9:42:BC:CF:4F:DB:86:C0
	 SHA256: 1D:8F:CE:67:AB:08:CA:AA:A8:77:95:FA:FA:38:77:1A:CD:CB:CC:7C:A4:C6:D4:42:8E:CD:35:A3:85:68:22:74
Signature algorithm name: SHA256withRSA
Subject Public Key Algorithm: 2048-bit RSA key
Version: 3
```

---

## 3. APK vs AAB Signer Parity Table

| Dimension | `app-release.apk` (`apksigner`) | `app-release.aab` (`keytool`) | Parity |
| :--- | :--- | :--- | :---: |
| **Signer DN** | `CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN` | `CN=Dong Quoc, OU=No, O=No, L=HaNoi, ST=TrungGia, C=VN` | **EXACT MATCH** |
| **Key Algorithm / Size** | RSA 2048-bit | RSA 2048-bit (`SHA256withRSA`) | **EXACT MATCH** |
| **Certificate SHA-1** | `8bce0214b2683a2f0f3d873ab942bccf4fdb86c0` | `8B:CE:02:14:B2:68:3A:2F:0F:3D:87:3A:B9:42:BC:CF:4F:DB:86:C0` | **EXACT MATCH** |
| **Certificate SHA-256** | `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` | `1D:8F:CE:67:AB:08:CA:AA:A8:77:95:FA:FA:38:77:1A:CD:CB:CC:7C:A4:C6:D4:42:8E:CD:35:A3:85:68:22:74` | **EXACT MATCH** |
| **Pinned CI Cert (`EXPECTED_CERT_SHA256`)** | Matches `android-release.yml:30` | Matches `android-release.yml:30` | **PASS** |

---

## 4. Distribution Policy & Next Candidate (`v1.8.6+18`) Status

- **Google Play Store Applicability:** Per [`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md) Option A, `app-release.aab` is built and signed for release-artifact completeness and parity verification, but **cannot be uploaded to Google Play Store** while `applicationId` remains `com.example.paws_music` and `REQUEST_INSTALL_PACKAGES` is declared in `AndroidManifest.xml`.
- **Next Candidate (`v1.8.6+18`) AAB Status:** **`BLOCKED` (Stop Condition B)** — requires authorized production signing via GitHub Actions `production-release` environment (`30254875862`) on tag `v1.8.6`.
