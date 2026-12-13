# Gate 1 Recovery Final Report

> **Snapshot notice:** This report records the initial `validation/gate1-recovery` pass. The owner-authorized UPG retry and later physical checks are appended below. The authoritative current assessment is [`GATE1_FINAL_CLOSURE_REPORT.md`](GATE1_FINAL_CLOSURE_REPORT.md); current device state is `1.8.5+17`.

**Date:** 2026-12-12 (Asia/Bangkok)  
**Repository:** `quocdv-cat/paws_music`  
**Verified baseline:** `main` / `2333db588afea931f3d6588bde873e3b0d0ea5ca`, tag `v1.8.5`  
**Execution branch:** `validation/gate1-recovery`  
**Application candidate:** `1.8.5+17`, `com.example.paws_music`

## 1. Executive summary

The published release APK identity, checksum, and signer were verified. On the physical Android 10 Active 3, the app launched; a controlled MediaStore scan and WAV player controls worked. Storage permission was denied and later restored in Android Settings, and a subsequent cold launch succeeded in 418 ms. The USB/ADB connection remained unstable during follow-up scan and cleanup.

The mandatory `UPG-185` transition could not be executed because the installed app was already `1.8.5+17`, and no valid `1.8.4+16` starting state was available. Human audible-output confirmation and post-re-grant scan retry also remain incomplete.

**GATE 1 FAIL — PHYSICAL VALIDATION BLOCKED**

## 2. Repository baseline and current HEAD

- Local `main` and `origin/main` matched `2333db588afea931f3d6588bde873e3b0d0ea5ca` at inspection; the remote `refs/heads/main` was queried directly.
- `v1.8.5` points to the release-preparation history; the live OTA manifest commit is `2333db5`.
- `pubspec.yaml`: `1.8.5+17`; Android `applicationId`: `com.example.paws_music`.
- The working tree was clean before this task. No application version, application ID, signing key, OTA key, manifest, or release tag was changed.

## 3. Branch and PR topology

GitHub CLI showed PRs #2–#8 open, each targeting `main` at the baseline SHA. All showed merge state `CLEAN` and Android CI success. The six PRs named in the supplied plan remain open; #8 was not listed there.

| PR | Head branch | Head SHA (short) | Purpose |
|---|---|---|---|
| #2 | `hardening/documentation-reconciliation` | `33b6722` | Governance reconciliation |
| #3 | `hardening/coverage-enforcement` | `7cd88a7` | Coverage enforcement |
| #4 | `validation/wave3-physical-validation` | `6683c3e` | Wave 3 hardware validation |
| #5 | `validation/phase-b-revalidation` | `df38bdd` | Phase B validation |
| #6 | `release/candidate-preparation` | `e16a80a` | Release candidate verification |
| #7 | `audit/final-production-readiness` | `cfd5923` | Final readiness audit |
| #8 | `bugfix/background-transition-foreground-wakelock` | `0274845` | Background transition wakelock fix |

No PR was merged. PR-only reports were read as reference material; they were not treated as content on `main`.

## 4. Source-code inspection summary

- MediaStore route: `LibraryScreen._scanDevice()` → `MusicLibraryService` permission/scan calls → native `MainActivity.scanDeviceAudio` on `com.example.paws_music/media_scanner`, with `on_audio_query_pluse` fallback.
- Local playback uses `AudioPlayerService`, `PawsAudioHandler`, `just_audio`, `audio_service`, and `audio_session`.
- YTM-07 source paths and test limits are recorded in [YTM-07 validation preparation](YTM-07_VALIDATION_PREPARATION.md).
- Historical Phase A/C/D/E reports and the Phase B report were not edited.

## 5. Environment readiness

| Component | Observed |
|---|---|
| Host | Windows 10.0.26100 |
| Flutter / Dart | Flutter 3.44.8 stable / Dart 3.12.2 |
| Java | 17.0.12 LTS |
| Android build tools | 37.0.0 |
| ADB | 1.0.41, platform-tools 37.0.1 |
| Gradle wrapper | 9.7.1 |

`android/key.properties` exists locally and is ignored by Git. Its contents were not read or copied. It was not changed or added to evidence.

## 6. Physical device readiness

ADB initially identified vsmart Active 3 (`coconut`, Android 10 / API 29; serial `BAB00016546`). The installed package was already `1.8.5+17`. A first launch resumed `MainActivity`. Storage permission was initially granted, denied through Android Settings during lifecycle testing, then re-granted through Settings after reconnection. A later `am force-stop` + `am start -W` returned `Status: ok`, `LaunchState: COLD`, `TotalTime: 418`, and resumed `MainActivity`.

ADB disconnected repeatedly, including during the post-re-grant rescan and test-file cleanup. The permission is recorded as granted at the last successful permission query. Detailed timeline: [device readiness report](GATE1_DEVICE_READINESS_REPORT.md).

## 7. APK artifact verification

The official GitHub `v1.8.5` APK was downloaded outside the repository and verified:

- Size: `79,281,532` bytes
- Package/version: `com.example.paws_music`, `1.8.5`, code `17`
- SHA-256: `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`
- APK signature schemes: v2 and v3 verified
- Signer certificate SHA-256: `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`
- Manifest checksum and expected pinned signer: match

The APK already in `build/app/outputs/apk/release/` is stale `1.8.3+15` and was not used. Full output: [artifact verification](GATE1_ARTIFACT_VERIFICATION.md).

## 8. UPG-185 results

**BLOCKED.** The device already had version `1.8.5+17`; the required `1.8.4+16` starting state was unavailable. The release APK was not installed as a substitute for the missing transition. No uninstall, downgrade, or app-data clear was performed. See [UPG-185 validation](UPG-185_VALIDATION_REPORT.md).

## 9. MediaStore results

**PARTIAL PASS.** Two controlled WAV files in `/sdcard/Music/PawsGate1/` were indexed and appeared in Pawse Local files after the app's Scan Device action. The exercised Android 10 path showed no `EACCES`, permission denial, or fatal exception in the inspected logcat tail. Storage denial, Settings re-grant, and a post-re-grant cold launch were observed. After deleting the test media and rescanning, their rows remained in the app database. Source inspection shows `scanDevice()` upserts scan results; missing-entry cleanup is a separate explicit settings action. That broad cleanup was not invoked to avoid pruning other missing local records. The two test files and their dedicated directory have been removed.

## 10. Local playback results

**PARTIAL PASS.** A controlled 30-second silent PCM WAV entered MediaSession playing state. Pause/resume, seek, next, and previous changed playback state/position as expected; the UI returned to the library. Cold launch later succeeded, but queue/position recovery was not asserted. Audible output was not established because the 30-second fixture contained silence. Rapid repeated switching was not tested. Details: [local playback report](GATE1_LOCAL_PLAYBACK_REPORT.md).

## 11. YTM-07 review and separate Gate 2 status

Source review confirmed authenticated/locale-aware resolution paths, retry/backoff and playability handling, timeout behavior, authentication-context cache separation, and auth-secret stripping. The mocked YTM reliability suite passed **9/9** tests. No YTM account was accessed and no live signed-in stream was tested.

`YTM-07` remains **`FIXED_PENDING_TEST`**, a Gate 2 readiness item. It does not independently fail Gate 1 under the supplied plan. See [YTM-07 preparation](YTM-07_VALIDATION_PREPARATION.md).

## 12. Automated regression results

- `flutter pub get`: completed; lockfile unchanged.
- `flutter analyze --no-pub`: **PASS**, 0 issues.
- Two unconstrained `flutter test --no-pub --coverage` runs each reported 371 passes and one different timing-test failure.
- Targeted reruns passed: `wave2a_audio_dsp_test.dart` **8/8**; `p2_audio_smart_test.dart` **12/12**.
- Full suite with reduced concurrency, `flutter test --no-pub --coverage -j 2 --reporter expanded`: **PASS, 372/372**.
- Raw line coverage: **15,135 / 22,673 = 66.75%**.
- `flutter test --no-pub test/wave1_ytm_reliability_test.dart --reporter expanded`: **PASS, 9/9** (mocked).
- `android\\gradlew.bat :app:testDebugUnitTest`: **BUILD SUCCESSFUL**; task reported `UP-TO-DATE`.
- `scripts/ci/check_coverage.py` and `scripts/ci/test_check_coverage.py` are absent from this `main` checkout. The current main CI workflow computes coverage and checks for nonzero lines but does not compare against a 60% threshold.

## 13. Code changes

No application source code or test assertions were changed. Only this evidence set and a dated addendum to the acceptance checklist were written. No commit, push, PR, or merge was made.

## 14. Findings Register changes

No finding status was upgraded because the original acceptance criteria were not all met. Findings Register totals remain as recorded there (`23` `FIXED_PENDING_TEST`, `12` `OPEN`, `1` `IN_PROGRESS`). `YTM-07` remains `FIXED_PENDING_TEST`. The Gate 1 checklist now has a dated additive revalidation section; historical Phase A/C/D/E reports remain unchanged.

## 15. Remaining blockers

1. UPG-185 update installation and cold launch passed from a clean `1.8.4+16` install; preservation of populated app state across the upgrade remains unverified.
2. The post-delete scan leaves cached database rows visible; the explicit Remove Missing Songs action was not run because it may affect other missing local records.
3. Audible local playback, rapid switching, and persisted queue/position after cold launch remain unverified.
4. Two unconstrained full-suite runs showed timing failures even though targeted reruns and a full `-j 2` run passed.
5. Local coverage-guard scripts referenced in the plan do not exist on `main`.

## 16. Evidence inventory

- [Device readiness](GATE1_DEVICE_READINESS_REPORT.md)
- [Artifact verification](GATE1_ARTIFACT_VERIFICATION.md)
- [UPG-185](UPG-185_VALIDATION_REPORT.md)
- [MediaStore](GATE1_MEDIASTORE_VALIDATION_REPORT.md)
- [Local playback](GATE1_LOCAL_PLAYBACK_REPORT.md)
- [YTM-07 preparation](YTM-07_VALIDATION_PREPARATION.md)
- [Acceptance checklist addendum](../audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md)
- PR topology and CI state were queried read-only with GitHub CLI. Temporary APK/screenshots/logs were kept outside the repository; screenshots containing private media were not added to the report set.

## 17. Gate 1 reassessment

Mandatory physical evidence remains incomplete: UPG-185 has no valid v1.8.4+16 starting state; after deleting test media and rescanning, the app retained cached database rows and its explicit cleanup action was not run; playback lacks human audible-output confirmation and cold-launch queue/position verification.

**GATE 1 FAIL — PHYSICAL VALIDATION BLOCKED**

## 18. Owner actions required

1. Provide a stable ADB connection to the Active 3.
2. Decide whether the rescan behavior should automatically remove missing library rows or retain the explicit cleanup action. If cleanup is desired, review its scope before running it against the full user library.
3. Seed controlled library state on `1.8.4+16` and verify that database, playlists, favorites, and settings survive the upgrade.
4. Verify audible playback from a known local file, rapid switching, and saved queue/position after cold relaunch.

This report does not claim Gate 2, Gate 3, or production readiness, and it does not record owner sign-off.

## 19. Device revalidation — 2026-12-12

At the owner's request, the previously installed app was uninstalled from Active 3, then the verified release APK `1.8.4+16` was installed. The device reported package `com.example.paws_music`, version code `16`, version name `1.8.4`. A force-stop followed by `am start -W` returned `Status: ok`, `LaunchState: COLD`, and `TotalTime: 2347 ms`; the inspected recent logcat contained no `FATAL EXCEPTION` for the app.

The uninstall removed the app's private data. An initial update attempt stalled while the APK transferred. On retry, the official `1.8.5+17` APK was pushed to the device and installed with Package Manager, which returned `Success`. Package inspection confirmed version code `17`, version name `1.8.5`; a force-stop and cold launch returned `Status: ok`, `LaunchState: COLD`, `TotalTime: 2339 ms`, with no app fatal exception in the inspected recent logcat. The temporary device APK was removed. This confirms update installation and cold startup from a clean 1.8.4 baseline, but does not establish preservation of populated 1.8.4 app state. Other physical blockers and the Gate result are unchanged. The device is currently on `1.8.5+17`.
