# Gate 1 MediaStore Validation

**Date:** 2026-12-12 (Asia/Bangkok)  
**Device:** vsmart Active 3, Android 10 / API 29  
**Candidate installed on device:** `1.8.5+17`

## Source path inspected

The UI scan path is `LibraryScreen._scanDevice()` → `MusicLibraryService.requestMediaPermission()/scanDevice()` → native `MainActivity.scanDeviceAudio` on the `com.example.paws_music/media_scanner` channel, with the `on_audio_query_pluse` fallback.

## Executed physical checks

| Check | Result | Evidence / limitation |
|---|---|---|
| Storage permission initially available | PASS | Android Settings showed Pawse Storage permission allowed before the test. |
| Controlled media indexed | PASS | Two generated WAV files in the dedicated `/sdcard/Music/PawsGate1/` directory appeared in Pawse Local files with durations 0:04 and 0:30. |
| App scan interaction | PASS | Used Pawse's Local files **Scan Device** control after Android MediaScanner indexed the test files; the app displayed the new 30-second test item. |
| Android 10 access / EACCES | PASS for the exercised WAV path | Scan and file open succeeded; the inspected logcat tail showed no `EACCES`, permission denial, or fatal exception. This is not coverage of every format or storage location. |
| Denied-permission state | PARTIAL | Revoked Storage permission through Android Settings UI and confirmed `READ_EXTERNAL_STORAGE: granted=false`. ADB disconnected before the app could be exercised in that state. |
| Re-grant and relaunch | PASS for permission restoration and cold launch | Storage was re-granted through Android Settings UI; `READ_EXTERNAL_STORAGE` returned to `granted=true`. After force-stop, `am start -W` returned `Status: ok`, `LaunchState: COLD`, and `MainActivity` resumed. |
| Rescan after deleting test media | OBSERVED: cached rows remain | The two test files and their dedicated directory were removed; Pawse's Scan Device action was run again, but the two corresponding rows remained visible. Source inspection shows `scanDevice()` upserts current scan results and exposes `removeMissingSongs()` separately; LibraryScreen's Scan Device handler does not call it. The app also has an explicit Remove Missing Songs setting. That cleanup was not invoked because it could prune other missing local entries in the user's library. |
| First-time prompt, permanent denial in-app, empty/inaccessible folder, cancellation | NOT EXECUTED | No evidence collected for these paths. |

## Result

The real MediaStore discovery and scan control worked for controlled WAV files on API 29 while Storage permission was granted. The denied state and Settings re-grant were verified, as was a cold launch afterward. After test-file deletion, a rescan did not remove the cached database rows; the repository has a separate explicit cleanup action. Broader format/path coverage remains **UNVERIFIED**. The physical test files and directory were removed; no user media was copied or deleted.
