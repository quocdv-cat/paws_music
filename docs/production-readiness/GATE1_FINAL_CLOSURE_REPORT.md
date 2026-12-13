# Gate 1 Final Closure Report

**Date:** 2026-12-12 (Asia/Bangkok)  
**Decision:** **FAIL — Gate 1 cannot be closed**  
**Repository:** `quocdv-cat/paws_music`  
**Branch:** `validation/gate1-final-closure`  
**Base HEAD tested:** `2333db588afea931f3d6588bde873e3b0d0ea5ca` (`origin/main` matched after `git fetch`)  
**Working tree:** Contains uncommitted source, test, and documentation changes; no commit, push, PR, merge, or release was made.

## 1. Executive summary

Host regression stability now meets the three-consecutive `-j 2` requirement: the full suite passed `377/377` in each of three consecutive runs, and a default-concurrency run also passed `377/377`. `flutter analyze`, six Android native unit tests, the focused permission widget tests, mocked YTM reliability tests, and signed OTA manifest verification passed.

Gate 1 remains **FAIL** because the installed release `1.8.5+17` failed the physical permission-state UI criterion: after `READ_EXTERNAL_STORAGE` was revoked, the app did not crash, but it still presented 33 cached database rows as accessible local files. A non-destructive, English/Vietnamese UI fix and regression tests are present on this uncommitted branch, but the fix was not installed and validated on the physical device. In one force-stop cold-launch test, the previous queue/current item was also not restored. The permission failure alone prevents Gate 1 closure.

## 2. Repository state and application identity

- Repository HEAD and fetched `origin/main`: `2333db588afea931f3d6588bde873e3b0d0ea5ca`.
- Current validation branch: `validation/gate1-final-closure`; it was created without overwriting an existing branch. Earlier uncommitted recovery documentation/checklist work was preserved.
- Current app candidate/tag: `1.8.5+17`, package `com.example.paws_music`; installed Active 3 version confirmed as version code `17`, version name `1.8.5`.
- Seven open PRs were inventoried read-only; none was changed.
- [`ADR-001-APPLICATION-IDENTITY.md`](../decisions/ADR-001-APPLICATION-IDENTITY.md) is maintainer-approved. It keeps `com.example.paws_music` for GitHub APK + Ed25519 OTA, and blocks a future Play Store target until a superseding migration decision and user migration procedure exist. Source matches the ADR: Gradle ID, OTA package checks, signer checks, SHA-256 checks, and `${applicationId}.app_updater.fileprovider` authority remain aligned. No identity migration was made.

## 3. Work completed

| Workstream | Result |
| :--- | :--- |
| Application identity (`PROD-01`) | Existing formal ADR reviewed and matches the current source. `PROD-01` remains `ACCEPTED_RISK` under the documented GitHub-only distribution decision. |
| Test stability (`PROD-03`) | Reproduced two distinct timing/event failures in the pre-fix full-suite baseline. Replaced fixed metadata sleeps with stream-event predicates and changed the fade test to wait for the observable completed envelope while keeping the `1.0` assertion. Current three-run requirement passes. |
| Permission-aware library UI | Added EN/VI text, refreshed permission state on app resume and after scan, labels cached rows as saved while access is off, and hides the cached device list until media permission is available. Database rows are retained; downloaded songs remain visible. Added widget regressions for denied/granted access, resume refresh, downloaded songs, database retention, and Vietnamese text. |
| Security/release review | Reviewed fail-closed release signing, tracked credential patterns, SecureSessionStore/backup exclusions, OTA verification, package validation, and workflow controls. No tracked signing credentials or plaintext cookie fallback were found. |
| Evidence/governance | Added raw logs and machine-readable summaries, updated the live acceptance/governance ledgers, added a partial Phase B device note, and updated unreleased notes with known physical issues. Historical Phase A/C/D/E reports were left intact. |

The permission-aware UI change is not part of release `1.8.5+17`; the installed release was not rebuilt, resigned, or replaced from this worktree.

## 4. Automated verification

Execution times are stored in UTC in the evidence files under [`evidence/gate1/`](evidence/gate1/).

| Command | Result |
| :--- | :--- |
| `flutter analyze --no-pub` | Exit 0; no issues found (15.0 s analyzer run). |
| `flutter test --no-pub -j 2 --reporter expanded` | Three consecutive runs passed, each `377/377`, zero failures/skips. Runs: `15:27:37–15:29:16Z`, `15:29:17–15:31:05Z`, `15:31:05–15:33:05Z`. |
| `flutter test --no-pub --reporter expanded` | Exit 0; `377/377`, no failures. `15:33:14–15:34:56Z`. |
| `flutter test --no-pub test/screens_widget_test.dart --plain-name 'Widget Tests - Library Screen' --reporter expanded` | Exit 0; `6/6`, including permission denial, grant, lifecycle refresh, retained DB state, downloaded page, and Vietnamese copy. |
| `flutter test --no-pub test/wave1_ytm_reliability_test.dart --reporter expanded` | Exit 0; mocked reliability suite `9/9`. This is not live YTM playback evidence. |
| `cd android && .\gradlew.bat :app:testDebugUnitTest --rerun-tasks` | `BUILD SUCCESSFUL`; all three JUnit XML suites report `6/6` passed, 0 failures/errors/skips; 207 Gradle tasks executed. |
| `dart run tool/sign_ota_manifest.dart verify --manifest update/manifest.json --public-key 'ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=' --key-id paws-ota-2026-01` | `Verification PASSED` for manifest version `1.8.5+17`. This is the source-pinned public key; no private key was accessed. |
| `git diff --check` | Pass; clean whitespace check. |

### Stability investigation

Before the timing-test changes, six full `-j 2` attempts produced four passes and two different failures: run 3 observed `artUri == null` before the asynchronous artwork metadata event; run 6 observed fade envelope `0.853553` after a fixed 140 ms wait, with one of four timer steps still pending. The metadata test now awaits the matching stream event; the fade test awaits the ramp reaching `1.0` and preserves the original assertion. The previous `media_notification_handler_test.dart:254` temp-directory locking failure and `p2_smart_stats_test.dart:473` wall-clock race were not reproduced in this current run set; static inspection found unique temp directories and injected fake timers there. The default-concurrency run after changes also passed.

## 5. Physical-device validation

**Device:** vsmart Active 3 (`BAB00016546`, product `coconut_open`), Android 10 / API 29. **Installed build:** release `1.8.5+17`, `com.example.paws_music`.

| Check | Observed result |
| :--- | :--- |
| Startup | Force-stop + manual launch returned `Status: ok`, `LaunchState: COLD`; launch samples were 457–460 ms. No app `FATAL EXCEPTION` was seen in the inspected recent logcat. |
| Permission revoke | `pm revoke` set `READ_EXTERNAL_STORAGE` to `granted=false`; cold launch did not crash. Library still displayed “Local files · 33 songs” from cached DB rows. This is the physical Gate 1 failure. |
| Permission grant and scan | `pm grant` restored permission; Pawse scan showed 33 local rows. Permission regrant restored access, but this does not prove deleted-file cleanup. |
| Audible playback and controls | The owner confirmed audible output. Android reported an app-owned `AudioTrack`; MediaSession showed playing, pause, resume, seek, next, previous, and rapid switching. Rapid next remained in playing state. The sample was an existing local-library item with `2:35` displayed duration; private filename/metadata, format, and file size were not collected, so this is a basic smoke test rather than format-matrix coverage. |
| Queue recovery | Following pause, `am force-stop`, and a manual cold launch, MediaSession was idle with no active item. Queue/current track was not restored in this run. Remember/resume settings were not separately toggled and recorded; system process reclaim and device reboot were not tested. |
| Deleted-file cleanup | Not run on this device during closure. Previous isolated test files had left cached rows after rescan. The broad cleanup was not run because current cleanup uses file existence checks that can confuse inaccessible files with deleted files and cascades into playlist/history metadata. |

Redacted device evidence: [`adb-physical-validation.json`](evidence/gate1/adb-physical-validation.json). No user media names or media files were added to Git.

## 6. UPG-185 supplemental result

The owner-authorized transition `1.8.4+16 → 1.8.5+17` completed on the Active 3: the verified `1.8.5` APK was pushed and `pm install -r` returned `Success`; package inspection confirmed version code 17 and a cold launch succeeded. This was a freshly installed `1.8.4` baseline created after uninstall, so the earlier app’s private data had already been removed. No populated favorites, playlists, settings, or playback history were seeded and compared. Installation passed; **data preservation was not verified**. The complete limitation is in [`UPG-185_VALIDATION_REPORT.md`](UPG-185_VALIDATION_REPORT.md).

## 7. Security and release safety

- ADR-001 identity retained; no `applicationId` change.
- `git ls-files` found no tracked `key.properties`, keystore, PKCS#12, or OTA private-key files. Local `android/key.properties` is ignored; its contents were never read.
- GitHub `Android CI` run [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880), on the base commit, passed both **“Verify no signing secrets exist in workspace”** and **“Verify release build fails closed without signing credentials”** steps.
- Source review found no plaintext YTM cookie fallback. `SecureSessionStore` remains AndroidKeyStore AES-GCM-backed and backup rules exclude its session data.
- OTA Ed25519 manifest signature/expiry, APK SHA-256, package identity and native signer checks remain present. Local signed release build was not run, and no local signing secret was inspected or used.
- No live signed-in YouTube Music test was performed; authenticated playback remains a Gate 2 item. Mocked `9/9` tests do not replace it.

## 8. Changed files and evidence

Changed source/tests:

- `lib/core/l10n/app_strings.dart`
- `lib/screens/library/library_screen.dart`
- `test/screens_widget_test.dart`
- `test/media_notification_handler_test.dart`
- `test/wave2a_audio_dsp_test.dart`

Governance and reports changed: `CHANGELOG.md`, `docs/audits/README.md`, `docs/audits/phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`, `docs/audits/remediation/FINDINGS_REGISTER.md`, `MASTER_REMEDIATION_ROADMAP.md`, `REGRESSION_TEST_MATRIX.md`, `RELEASE_ACCEPTANCE_CHECKLIST.md`, `GATE1_RECOVERY_FINAL_REPORT.md`, `UPG-185_VALIDATION_REPORT.md`, and this final closure report.

Machine-readable and raw evidence includes `git-baseline.json`, `security-review.json`, `android-ci-run-48951744880.json`, `adb-physical-validation.json`, Flutter analyze/full-suite/default/YTM/widget logs, Android Gradle task log and XML summary, OTA verification log, and the post-fix three-run summary.

## 9. Findings and remaining blockers

- `PROD-01`: `ACCEPTED_RISK` per maintainer-approved ADR-001; no owner decision is missing under the present GitHub APK + OTA model.
- `PROD-03`: `VERIFIED` against the required three consecutive `-j 2` runs; current working-tree test changes remain uncommitted.
- The installed `1.8.5+17` build misrepresented cached tracks as accessible after permission revocation. The branch UI fix must be built into an authorized signed candidate and physically checked on Active 3 before this criterion passes.
- Queue restoration did not occur in the observed force-stop cold-launch run; verify Remember Queue/Resume Playback settings explicitly, then repeat process kill, OS reclaim, and (if needed) reboot cases separately.
- Deleted-file cleanup policy and safe regression coverage remain open. Next action: gate pruning on a positively complete scan with permission, distinguish inaccessible from missing, define metadata/playlist cascade behavior, then add interrupted-scan/permission-loss/duplicate/reference tests. Do not run the broad cleanup against a user library before its scope is safe.
- Populated-state UPG-185 comparison remains unverified and is a supplemental Gate 2 OTA integrity item, not a reason to redefine Gate 1.
- Phase B remains partial; YTM live account checks, notification/BT/soak/performance/TalkBack checks were not started or completed here.

## 10. Final Gate decision

### **FAIL (Historical 2026-12-12 Baseline — Superseded by 2026-12-13 Addendum Below)**

Gate 1 cannot be closed on the `2026-12-12` `1.8.5+17` baseline because the released physical build failed the media-permission presentation criterion. The permission-aware fix was in the uncommitted worktree and still needed physical validation. Automated tests and audible playback smoke passing did not override that observed failure. No Gate 2 or Gate 3 remediation, merge, or release was performed in that run.

---

## 11. Gate 1 Hardware Closure Addendum — 2026-12-13 (`origin/main` `e05af1a` / `v1.8.6+18` RC)

**Closure Date:** `2026-12-13` (Asia/Bangkok)  
**Verified Base Commit:** `e05af1ae046635442eccd1d0573032b287480bad` (`origin/main`, merging PRs #8, #9, #10, #11, and #12; `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) **PASS**, `401/401` Flutter tests, `67.78%` coverage)  
**Release Prep Branch:** `chore/prepare-release-v1.8.6` (`pubspec.yaml` bumped to `1.8.6+18`; `update/manifest.json` preserved untouched at signed `v1.8.5+17` per Stop Condition B)

### 11.1 Physical-Device Verification — Active 3 (`BAB00016546`, Android 10 / API 29)
Tested candidate debug APK built from PR #11 (`d15448f`, SHA-256 `05B2C617B465D130CFB639D0A551898CFB23085577A0BA99F73E5FE43E46828F`, containing PR #8 + `G1-PERM` + `G1-QUEUE` + `G1-CLEANUP`):

- **Install & Cold Launch:** **PASS** (`adb install -r` / clean install `Success`, `versionCode=17`, `versionName=1.8.5`, `TotalTime: 9319 ms`, `FATAL EXCEPTION = 0`).
- **`G1-PERM` (Permission-Aware Library UI):** **PASS** — With `READ_EXTERNAL_STORAGE` granted, Library showed `Local files / 33 songs`. After `pm revoke` + `am force-stop` + cold launch (`TotalTime: 5792 ms`), Library displayed `Local files / 33 saved · access off`, and opening `Local files` displayed `MediaStore access is off` + `Grant access and rescan` with **zero** cached track rows exposed (`FATAL EXCEPTION = 0`).
- **`G1-CLEANUP` (Non-Destructive DB Retention):** **PASS** — Re-granting `READ_EXTERNAL_STORAGE` and tapping `Grant access and rescan` immediately restored `33/33` local songs (`FATAL EXCEPTION = 0`).
- **PR #8 (Background Auto-Advance Under Screen OFF + Unplugged + Deep Doze):** **PASS** — With Screen OFF (`KEYCODE_SLEEP`), `battery unplug`, and `deviceidle force-idle` (`DEEP=IDLE`, `mWakefulness=Dozing`), playback maintained `isForeground=true (id=1124)` and seamlessly auto-advanced from item `0` to item `1` across `+38.6 s` past track end (`FATAL EXCEPTION = 0`, `AUDIO_ERROR_LINES = 0`).
- **`G1-QUEUE` Defect Found & Fixed:** On `d15448f`, cold launch restored queue (`33` tracks), active item (`0`), position (`36585 ms`), and mini-player, **but** auto-played (`state=3`) despite pre-stop `PAUSED` (`state=2`) and hit a `2 s` `AndroidEqualizer` `TimeoutException`. Commit `d8967a6` (merged in PR #11 `510dd61` and `origin/main` `e05af1a`, CI [`#49098299086`](https://github.com/quocdv-cat/paws_music/actions/runs/49098299086) / [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) PASS) persisted `wasPlaying` before `await _player.play()` with interrupt guards and deferred `AndroidEqualizer` initialization until audio session readiness.

### 11.2 Physical-Device Re-Verification — Pixel 6a (`GR0812523261JE`, Android 17 / API 37)
Re-verified `origin/main` (`e05af1ae046635442eccd1d0573032b287480bad`) via `flutter build apk --debug --no-pub` (SHA-256 `5D290D9AB1E43583D0425C3DA50418C2D9E866A52A46F5EC08CDF13A2A7DAF0D`, `adb install -r` in-place upgrade, `READ_MEDIA_AUDIO=granted`, `POST_NOTIFICATIONS=granted`):

- **Case A (Pre-stop `PAUSED` -> Cold Launch, zero user input):** **PASS** — Pre-stop `state=2 (PAUSED)`, `active=true`, `position=7523`, `active item id=4`, `queue size=30`. After `am force-stop` (`pidof` empty) and cold launch (`TotalTime=1867 ms`), all 6 polls from `T+2s` (`4184 ms`) through `T+12s` (`14659 ms`) remained `active=false`, `state=PAUSED(2)`, `position=7523`, `active item id=4`, `queue size=30`. Sending `KEYCODE_MEDIA_PLAY` resumed cleanly (`state=3`, `position=10156 -> 13087`). `AndroidEqualizer` `TimeoutException = 0`, `AndroidEqualizer` warning = `0`, `FATAL EXCEPTION = 0`.
- **Case B (Pre-stop `PLAYING` -> Cold Launch):** **PASS** — Pre-stop `state=3 (PLAYING)`, `position=25304`, `active item id=4`, `queue size=30`. After `am force-stop` and cold launch (`TotalTime=1700 ms`), playback auto-resumed cleanly (`active=true`, `state=PLAYING(3)`, `active item id=4`, `queue size=30`, `position=22743 -> 31243` across `T+2s..T+12s`). `AndroidEqualizer` `TimeoutException = 0`, `FATAL EXCEPTION = 0`.
- **Case C (Cleanup):** **PASS** — `KEYCODE_MEDIA_PAUSE` set `state=PAUSED(2)` (`position=45994`, `active item id=4`, `queue size=30`), `READ_MEDIA_AUDIO=granted`, `POST_NOTIFICATIONS=granted`, `AndroidEqualizer` warning/timeout = `0`, `FATAL EXCEPTION = 0`.

### 11.3 Updated Final Gate Decision

### **Gate 1 — Internal Testing: PASS**

All Gate 1 mandatory criteria are verified on `origin/main` (`e05af1a`) and prepared on `chore/prepare-release-v1.8.6` (`1.8.6+18`). **Gate 2 (Controlled GitHub APK Beta)** and **Gate 3 (Stable Production)** remain **`FAIL` / `BLOCKED`** pending Phase B hardware validation (`PHB-01`–`PHB-11`), Wave 3 live YTM/offline/upgrade checks (`YTM-01`–`YTM-10`, `UPG-185`, `REG-UPD-02`), remaining Wave 2B/Phase E backlog, and maintainer-executed `v1.8.6+18` production signing & Ed25519 OTA manifest signing (Stop Condition B).
