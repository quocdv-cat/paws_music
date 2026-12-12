# Wave 3 — Physical Device Validation Report (`v1.8.5+17`)

- **Report Date:** `2026-12-12`
- **Branch:** `validation/wave3-physical-validation` *(branched from `origin/hardening/coverage-enforcement` `7cd88a79d085676dae6e42a6e8b9844bd230dcc8`; `origin/main` `2333db588afea931f3d6588bde873e3b0d0ea5ca`)*
- **Target Build:** `1.8.5+17` (`com.example.paws_music`, tag [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5))
- **Verified APK Artifact:** `$env:TEMP\paws_v185_verify\app-release.apk` (`79,281,532` bytes, SHA-256 `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6`)
- **Overall Physical Validation Verdict:** **`BLOCKED` / `UNVERIFIED`** *(Stop Condition A & Section 2.4 applied — zero simulated or fabricated results)*

> [!CAUTION]
> **Physical Hardware & Credential Blocker (Stop Condition A):** At Workstream 3 execution time (`2026-12-12`), `adb devices -l` returned **no attached devices** (`BAB00016546` / `vsmart Active 3` disconnected; Windows PnP confirmed `USB\VID_0E8D&PID_201C\BAB00016546` `Present: False`). Furthermore, no live YouTube Music account credentials, no active SIM card (historically `gsm.sim.state=ABSENT,ABSENT`), and no debug APK `run-as` session were available. In accordance with governance Section 2.4 and Stop Condition A, **no device execution results were simulated or fabricated**; all interactive/device checks (`1.8.4+16 -> 1.8.5+17` upgrade and `YTM-01`–`YTM-10`) remain **`BLOCKED` / `UNVERIFIED`**, and all hardware-dependent Wave 1 & Wave 3 findings remain **`FIXED_PENDING_TEST`**.

---

## 1. Host, Artifact & CI State Verified Directly in Workstream 3

| Dimension | Verified Value / Output | Status |
| :--- | :--- | :---: |
| **`origin/main` HEAD** | `2333db588afea931f3d6588bde873e3b0d0ea5ca` (`git rev-parse origin/main`) | **VERIFIED** |
| **Base Branch (`origin/hardening/coverage-enforcement`)** | `7cd88a79d085676dae6e42a6e8b9844bd230dcc8` (PR #3) | **VERIFIED** |
| **PR #3 `Android CI` Run (`48955184041`)** | `status: completed`, `conclusion: success` ([run #48955184041](https://github.com/quocdv-cat/paws_music/actions/runs/48955184041)) | **VERIFIED** |
| **Signed `v1.8.5` APK Hash (`Get-FileHash`)** | `7B2DCD5FBB5A348A31DE194FF3FF3A698D069934CA4D31478F3941B1841F16E6` (matches `SHA256SUMS.txt` & `update/manifest.json`) | **VERIFIED** |
| **ADB Device Presence (`adb devices -l`)** | Empty (`0` devices attached; `BAB00016546` `Present: False` in PnP) | **DISCONNECTED (`BLOCKED`)** |

---

## 2. Historical Pre-Disconnection Device Baseline (`BAB00016546` — Read-Only Phase 0 Inventory)

Recorded earlier on `2026-12-12` during Phase 0 prior to USB/ADB disconnection *(preserved strictly as historical inventory, **not** re-observed during Workstream 3)*:

- **Device & OS:** `vsmart Active 3` (`coconut` / `coconut_open`), Android `10` (API `29`), security patch `2021-11-01`, build `QP1A.190711.020.V530A_OPN_U_B11_211108`.
- **Installed App State:** `com.example.paws_music` (`uid=10167`), **`versionCode=16`, `versionName=1.8.4`** (`firstInstallTime=2026-12-06 20:27:12`, `lastUpdateTime=2026-12-12 12:25:07`).
- **Storage & Corpus:** `/data` `53G` total, `11G` used, `42G` free (`22%`); MediaStore `31` audio rows (`30` `audio/flac`, `1` `audio/mpeg`).
- **Connectivity & SIM:** Wi-Fi `CONNECTED`, `NOT_METERED`, `VALIDATED`; **`gsm.sim.state=ABSENT,ABSENT`** (no active SIM card).
- **Audio & Power:** BT `ON` (`STATE_DISCONNECTED`, `A2DP Source State: Enabled`), `STREAM_MUSIC` on `speaker`, `AudioService` `PID 27542`, `MediaSession` `active=false, state=0`, `netpolicy` `rules=0 (NONE)`.

*Note:* `Pixel_6a` API 37 emulator previously verified signed `v1.8.5+17` R8 APK cold launch (`versionCode=17`, `PID=8379`, `FATAL_COUNT=0`) in `v1.8.5` release prep (`2ff5999`), which does **not** substitute for real `BAB00016546` hardware validation.

---

## 3. In-Place Upgrade Check (`1.8.4+16 -> 1.8.5+17`)

| Check ID | Procedure | Verdict | Observed Evidence / Blocker |
| :--- | :--- | :---: | :--- |
| **`UPG-185`** | `adb -s BAB00016546 install -r "$env:TEMP\paws_v185_verify\app-release.apk"` -> verify `versionCode=17`, `0` fatal crashes, Drift/prefs preservation | **`BLOCKED` / `UNVERIFIED`** | Signed `v1.8.5` APK SHA-256 verified on host (`7B2DCD...F16E6`), but `BAB00016546` was disconnected (`adb devices -l` empty), preventing in-place `1.8.4+16 -> 1.8.5+17` upgrade execution. |

---

## 4. Wave 3 Test Execution Ledger (`YTM-01`–`YTM-10`)

Full test procedures and ADB/logcat commands are specified in [`WAVE3_PHYSICAL_VALIDATION_PLAN.md`](WAVE3_PHYSICAL_VALIDATION_PLAN.md).

| Case ID | Test Scope | Related Findings | Host / CI Source & Unit Status | Device Execution Verdict | Specific Blocker on `BAB00016546` |
| :---: | :--- | :--- | :--- | :---: | :--- |
| **`YTM-01`** | WebView login, hardened `WebSettings`, & Chromium SQLite cookie purge | `YTM-01` (`P1`), `YTM-03` (`P2`) | `YouTubeLoginActivity.kt` & `YouTubeLoginActivityHelperTest.kt` (`2/2` JUnit PASS in CI) | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected; requires debug APK (`run-as`) + live Google/YTM account interaction |
| **`YTM-02`** | `SecureSessionStore.kt` AES-256-GCM `.commit()` durability across immediate `force-stop` | `YTM-06` (`P3`), `PROD-15` (`P3`), `YTM-05` (`P2`) | `SecureSessionStore.kt` `.commit()` verified in source + Wave 3 CI `#48944445991` PASS | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected; requires signed-in session on hardware |
| **`YTM-03`** | Multi-account `X-Goog-AuthUser`, `signInWithCookie` dialog, & startup `_revalidateSession` `401`/`403` expiry | `YTM-05` (`P2`) | `wave3_ytm_lifecycle_downloads_test.dart` PASS (`#48944445991`); `settings_screen.dart` wired | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected; requires live YTM cookie / account |
| **`YTM-04`** | Authenticated & locale-aware stream playback + zero secret leaks in `logcat`/logs | `YTM-07` (`P0`), `YTM-04` (`P2`), `PROD-14` (`P2`) | `wave1_ytm_reliability_test.dart` & `p1_crash_cache_test.dart` PASS (mocked HTTP) | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected; requires live signed-in YTM account |
| **`YTM-05`** | Dynamic `expire=` TTL (`min(expire - 120s, 15m)`), LRU 64 cap, & rapid-skip `YouTubeCancelToken` | `YTM-09` (`P1`), `YTM-10` (`P2`), `YTM-17` (`P2`) | `wave3_ytm_lifecycle_downloads_test.dart` PASS (`#48944445991`) | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected |
| **`YTM-06`** | Loopback proxy `?token=`, backpressure, `429`/fail-fast, & Wi-Fi $\leftrightarrow$ LTE/5G handoff | `YTM-08` (`P1`), `YTM-11` (`P1`), `YTM-12` (`P1`), `YTM-13` (`P2`) | `wave1_ytm_reliability_test.dart` PASS (loopback harness) | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected + lacked active SIM (`gsm.sim.state=ABSENT,ABSENT`) |
| **`YTM-07`** | Offline download per-`videoId` lock & interactive `YouTubeCancelToken` abort | `YTM-14` (`P1`) | `wave3_ytm_lifecycle_downloads_test.dart` PASS (mocked FS/HTTP) | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected |
| **`YTM-08`** | HTTP `206` `Range` download resume & startup `cleanupOrphanPartFiles` (`24h`) | `YTM-14` (`P1`) | `wave3_ytm_lifecycle_downloads_test.dart` + `app.dart:72` verified | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected |
| **`YTM-09`** | `50 MB` free-disk floor, `2 GB` quota, 5-client `ytClients` fallback, & `StreamQuality` honoring | `YTM-15` (`P1`), `YTM-16` (`P1`) | `wave3_ytm_lifecycle_downloads_test.dart` PASS + `MainActivity.getAvailableStorageBytes` | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected |
| **`YTM-10`** | Persistent offline artwork, Airplane Mode playback, `signOut()` queue teardown, & InnerTube continuation (`> 100` tracks) | `YTM-16` (`P1`), `YTM-02` (`P2`), `YTM-18` (`P2`) | `wave3_ytm_lifecycle_downloads_test.dart` PASS (mocked HTTP/FS) | **`BLOCKED` / `UNVERIFIED`** | `BAB00016546` disconnected; continuation >100 requires live YTM account with large playlist |

---

## 5. Finding Status & Release Gate Impact

1. **Wave 1 & Wave 3 Finding Statuses Preserved:** Because physical hardware validation is `BLOCKED` / `UNVERIFIED`, **zero** `FIXED_PENDING_TEST` findings are promoted to `VERIFIED`:
   - **`YTM-07` (`P0`)**, **`YTM-01` (`P1`)**, **`YTM-03` (`P2`)**, **`YTM-11` (`P1`)**, **`YTM-14` (`P1`)**, **`YTM-16` (`P1`)** remain **`FIXED_PENDING_TEST`** in [`FINDINGS_REGISTER.md`](../audits/remediation/FINDINGS_REGISTER.md).
   - Host/CI-only `VERIFIED` Wave 1 & Wave 3 findings (`YTM-02`, `YTM-04`, `YTM-05`, `YTM-06`, `YTM-08`, `YTM-09`, `YTM-10`, `YTM-12`, `YTM-13`, `YTM-15`, `YTM-17`, `YTM-18`, `PROD-14`, `PROD-15`) remain unchanged (`37 VERIFIED`, `2 ACCEPTED_RISK`, `23 FIXED_PENDING_TEST`, `1 IN_PROGRESS`, `12 OPEN` = `75` total).
2. **Release Gates:** Gates 1, 2, and 3 remain **`FAIL`**.

---

## 6. Next Steps to Unblock

1. Reconnect `BAB00016546` (or equivalent Android 10+ physical device) over USB with ADB authorized (`adb devices -l` showing `device`).
2. Execute Section 2 of [`WAVE3_PHYSICAL_VALIDATION_PLAN.md`](WAVE3_PHYSICAL_VALIDATION_PLAN.md) (`adb install -r "$env:TEMP\paws_v185_verify\app-release.apk"`) to upgrade `v1.8.4+16` $\rightarrow$ `v1.8.5+17` and confirm `versionCode=17` + `0` fatal crashes (also satisfying Gate 1 & WS5.6 real-device upgrade evidence).
3. Insert an active SIM card and configure a dedicated QA YouTube Music account (plus a debug APK build for `YTM-01` `run-as` inspection), then execute `YTM-01`–`YTM-10` alongside Workstream 4 Phase B validation ([`PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../audits/phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md)).
