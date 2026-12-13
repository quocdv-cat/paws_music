# Gate 1 Device Readiness Report

**Date:** 2026-12-12 (Asia/Bangkok)  
**Repository baseline:** `main` / `2333db588afea931f3d6588bde873e3b0d0ea5ca` (`v1.8.5`)  
**Execution branch:** `validation/gate1-recovery`  
**Physical target:** vsmart Active 3 / `coconut` / Android 10, API 29

## Host and toolchain

| Component | Observed |
|---|---|
| Windows | Windows 10.0.26100 |
| Flutter | 3.44.8 stable, revision `058e0af2c2` |
| Dart | 3.12.2 stable |
| Java | 17.0.12 LTS |
| Android SDK build tools | 37.0.0 (`aapt`, `apksigner`) |
| ADB | 1.0.41, platform-tools 37.0.1 |
| Gradle wrapper | 9.7.1 |

## Device state

ADB initially reported serial `BAB00016546` in `device` state. Properties read from the device were manufacturer `vsmart`, model `Active 3`, codename `coconut`, Android `10`, API `29`, fingerprint `vsmart/coconut_open/coconut:10/QP1A.190711.020/V530A_OPN_U_B11_211108:user/release-keys`.

The package `com.example.paws_music` was already installed as version name `1.8.5`, version code `17`. The app launched into its home screen and the resumed activity was `MainActivity`. The app's Storage permission was initially granted. During the permission-denial check it was revoked using Android Settings. On a later reconnection, Storage was granted again through Android Settings; `READ_EXTERNAL_STORAGE` reported `granted=true`. A forced stop followed by `am start -W` produced `Status: ok`, `LaunchState: COLD`, `TotalTime: 418 ms`, and resumed `MainActivity`. The test WAV files and dedicated test directory were later removed. ADB remained intermittent during the final library-state check.

## Readiness decision

**PARTIAL / BLOCKED.** The device was available for candidate identity, app launch, MediaStore scan, playback-control checks, Storage denial/re-grant in Android Settings, successful cold launch, and removal of the isolated test files. The post-delete Scan Device action left the corresponding database rows visible in the app. In-place `1.8.4+16 → 1.8.5+17` upgrade evidence is unavailable because the installed app was already `1.8.5+17`. A stable connection is still needed for further inspection.

No device identity, application data, or existing media was removed. Test audio created for this run was placed only in `/sdcard/Music/PawsGate1/`; clean up that dedicated test directory after the device reconnects.
