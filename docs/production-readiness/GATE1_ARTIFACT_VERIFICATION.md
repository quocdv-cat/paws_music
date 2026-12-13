# Gate 1 Artifact Verification

**Date:** 2026-12-12 (Asia/Bangkok)  
**Candidate:** GitHub release `v1.8.5`, version `1.8.5+17`, package `com.example.paws_music`

## Verified release APK

Downloaded `app-release.apk` from the `v1.8.5` GitHub Release using `gh release download`. The verified file was kept outside the repository under the local temporary directory `paws-music-v1.8.5-verify`.

| Check | Result |
|---|---|
| File size | 79,281,532 bytes |
| SHA-256 | `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` |
| `aapt dump badging` package | `com.example.paws_music` |
| Version | `versionName=1.8.5`, `versionCode=17` |
| APK v2 signature | Verified |
| APK v3 signature | Verified |
| Signer certificate SHA-256 | `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` |
| Expected manifest checksum | Match |

## Local build distinction

The APK already present at `build/app/outputs/apk/release/app-release.apk` is **not** the candidate: its identity is `1.8.3+15`, its size is 78,278,794 bytes, and its SHA-256 is `BC6A2F862CC759634DEAE808D0357267441BA61FD0A81852FE3F5A18B13EB5B6`. It was not installed or used for Gate 1 candidate verification.

## Decision

**PASS — artifact identity, checksum, and certificate verified** for the downloaded GitHub release APK. This does not establish the in-place upgrade criterion; see [UPG-185 validation](UPG-185_VALIDATION_REPORT.md).
