# UPG-185 In-Place Upgrade Validation

**Date:** 2026-12-12 (Asia/Bangkok)  
**Required transition:** `1.8.4+16 → 1.8.5+17`  
**Device:** vsmart Active 3, Android 10 / API 29

## Result: INCOMPLETE — update install and cold launch passed; state preservation not verified

Before any install operation, ADB reported `com.example.paws_music` already installed at version name `1.8.5`, version code `17` (first install `2026-12-06 20:27:12`; last update `2026-12-12 16:04:18`). The device therefore did not provide the required `1.8.4+16` baseline.

The verified v1.8.5+17 APK was not installed over this state as a substitute for the required transition. The app was not uninstalled, downgraded, or cleared; no app data was removed. The older APK in the local build directory was `1.8.3+15`, not a valid v1.8.4+16 baseline, and was not used.

## Evidence and next action

- Candidate artifact identity and signature: [Gate 1 artifact verification](GATE1_ARTIFACT_VERIFICATION.md).
- Current installed identity came from `adb shell dumpsys package com.example.paws_music`.
- To execute UPG-185, restore a legitimate signed `1.8.4+16` install while preserving the app's data, then install the verified `1.8.5+17` APK with `adb install -r` and confirm package, signer continuity, database readability, playlists, favorites, settings, and startup. Any data-restoring or uninstall action requires explicit owner authorization.

**Status before device revalidation:** `BLOCKED`; see the dated addenda below for the executed update.

## Owner-authorized device revalidation — 2026-12-12

The owner subsequently authorized uninstalling the current app and installing the verified `1.8.4+16` release on the Active 3. The clean install and cold launch succeeded, but uninstall removed the prior app data. An initial follow-on `adb install -r` attempt stalled during the 79 MB APK transfer and was stopped; the installed package remained `1.8.4+16`.

## Retry result — 2026-12-12

The official `1.8.5+17` APK was pushed to `/data/local/tmp` (`79,281,532` bytes; SHA-256 `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`). The device Package Manager completed `pm install -r` with `Success`. Package inspection confirmed `com.example.paws_music`, `versionCode=17`, `versionName=1.8.5`. Force-stop followed by launch returned `Status: ok`, `LaunchState: COLD`, `TotalTime: 2339 ms`; no app `FATAL EXCEPTION` was present in the inspected recent logcat. The temporary APK on the device was removed.

This confirms the 1.8.4-to-1.8.5 update install path and cold launch from a freshly installed 1.8.4 baseline. It does **not** verify preservation of a populated 1.8.4 database, playlists, favorites, or settings: the uninstall before installing 1.8.4 removed the old app data, and no controlled library state was seeded before upgrade. The device is currently on `1.8.5+17`.
