# Paws Music — Audit & Remediation Governance System

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Historical Audit Baseline:** `1.8.3+15` | Commit `69288e3df2bf9120e24c92607bf46e37301e0404` (`2026-12-06`)  
**Current Implementation State:** `1.8.6+18` *(RC prep on `chore/prepare-release-v1.8.6` over `main` `e05af1a`; latest published signed release remains `1.8.5+17` at `2333db5` / tag `v1.8.5` at `2ff5999` with `update/manifest.json` preserved untouched per Stop Condition B)*  
**Distribution Model:** GitHub-hosted Release APKs with Ed25519-signed in-app OTA updates ([`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md))  
**Current Verification State:** `2026-12-13` *(`Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) on `main` `e05af1a` PASS — `401/401` Flutter tests, `67.78%` coverage; PRs #8 [`#48981181616`](https://github.com/quocdv-cat/paws_music/actions/runs/48981181616), #9 [`#49079009693`](https://github.com/quocdv-cat/paws_music/actions/runs/49079009693), #10 [`#49079404888`](https://github.com/quocdv-cat/paws_music/actions/runs/49079404888), #11 [`#49081582085`](https://github.com/quocdv-cat/paws_music/actions/runs/49081582085) + [`#49098299086`](https://github.com/quocdv-cat/paws_music/actions/runs/49098299086) + [`#49099672455`](https://github.com/quocdv-cat/paws_music/actions/runs/49099672455), & #12 [`#49085225801`](https://github.com/quocdv-cat/paws_music/actions/runs/49085225801) + [`#49099762959`](https://github.com/quocdv-cat/paws_music/actions/runs/49099762959) PASS; `Android Release` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) PASS; Gate 1 closed **PASS** via physical Active 3 `BAB00016546` (`G1-PERM`, `G1-CLEANUP`, PR #8 Screen-OFF/Deep-Doze) and Pixel 6a `GR0812523261JE` on `e05af1a` (Case A/B/C cold-launch `G1-QUEUE` + zero `AndroidEqualizer` timeout — see [`GATE1_FINAL_CLOSURE_REPORT.md`](../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11); full Wave 3 YTM & Phase B playback/soak hardware validation remains `BLOCKED` / `UNVERIFIED`)*

---

## 1. Purpose of the Audit & Governance System

This directory is the central engineering control plane for Paws Music's security, audio-engine, YouTube Music reliability, and release-readiness audits. It explicitly separates four distinct engineering states:
1. **Historical Audit Baseline:** `1.8.3+15` (`69288e3`, `2026-12-06`) — preserved verbatim in immutable Phase A, C, D, and E reports.
2. **Current Implementation State:** `1.8.6+18` RC over `e05af1a` (`main`, merging PRs #8–#12; latest published signed release `v1.8.5+17` at `2333db5` / tag `v1.8.5` at `2ff5999`) — Wave 0–4, Gate 1 fixes, and Phase C P2 hardening merged.
3. **Current Verification State:** Host/CI unit, widget, native JUnit, coverage gate (`67.78%`), and emulator smoke checks pass on `main` `e05af1a`; Gate 1 physical hardware verification passed on Active 3 (`BAB00016546`: `G1-PERM`, `G1-CLEANUP`, PR #8 Screen-OFF/Deep-Doze) and Pixel 6a (`GR0812523261JE`: Case A/B/C cold-launch `G1-QUEUE` + zero `AndroidEqualizer` timeout — [`GATE1_FINAL_CLOSURE_REPORT.md`](../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11), while full Phase B playback & Wave 1/2B/3/4 hardware validation remains unexecuted.
4. **Release Readiness State:** **Gate 1 = `PASS`**; **Gates 2 and 3 remain `FAIL` / `BLOCKED`** until mandatory physical-device checks, remaining backlog items, and maintainer `v1.8.6+18` signing pass with recorded telemetry.

---

## 2. Phase A–E Audit Scope & Original Reports

| Phase | Audit Domain | Authoritative Report | Historical Availability | Findings Registered |
| :---: | :--- | :--- | :---: | :---: |
| **Phase A** | Release Integrity, Signing, OTA Security & CI/CD | [`phase-reports/PHASE_A_RELEASE_INTEGRITY_AUDIT.md`](phase-reports/PHASE_A_RELEASE_INTEGRITY_AUDIT.md) | **AVAILABLE** *(unmodified snapshot from `d1ef8c5~1`)* | **13** (`0 P0`, `3 P1`, `6 P2`, `4 P3`) |
| **Phase B** | Android Physical-Device Playback Validation | [`phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) | **UNAVAILABLE AS FORMAL REPORT** *(formal validation template created; no historical report in Git history)* | **0** *(11 mandatory hardware test categories tracked as `UNVERIFIED` in Wave 4)* |
| **Phase C** | Audio Engine, Formats, DSP, Library & Database Stress | [`phase-reports/PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md`](phase-reports/PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md) | **AVAILABLE** *(unmodified snapshot from `d1ef8c5~1`)* | **28** (`0 P0`, `9 P1`, `15 P2`, `4 P3`) |
| **Phase D** | YouTube Music Reliability, Auth, Streaming & Offline | [`phase-reports/PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md`](phase-reports/PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md) | **AVAILABLE** *(unmodified snapshot from `d1ef8c5~1`)* | **18** (`1 P0`, `8 P1`, `8 P2`, `1 P3`) |
| **Phase E** | Holistic Production Readiness, A11y, Perf, Docs & CI | [`phase-reports/PHASE_E_PRODUCTION_READINESS_AUDIT.md`](phase-reports/PHASE_E_PRODUCTION_READINESS_AUDIT.md) | **AVAILABLE** *(unmodified snapshot from `d1ef8c5~1`)* | **16** (`1 P0`, `6 P1`, `7 P2`, `2 P3`) |
| **TOTAL** | **Complete Phase A–E Baseline** | — | **4 of 5 Formal Reports Available** | **75** (`2 P0`, `26 P1`, `36 P2`, `11 P3`) |

> [!NOTE]
> **Historical Path Offset Note:** The original Phase A, C, D, and E reports were preserved verbatim (byte-for-byte from `d1ef8c5~1`) when relocated into `docs/audits/phase-reports/`. Their original baseline score in Phase E was **62 / 100 (`NOT READY`)** at commit `69288e3`.

---

## 3. Remediation, Architecture & Archive Index

| Document | Purpose |
| :--- | :--- |
| [`remediation/FINDINGS_REGISTER.md`](remediation/FINDINGS_REGISTER.md) | Authoritative ledger of all **75** findings preserving original IDs, severities, cross-phase overlaps, acceptance criteria, and reconciled `v1.8.5+17` (`2333db5`) statuses & evidence. |
| [`remediation/MASTER_REMEDIATION_ROADMAP.md`](remediation/MASTER_REMEDIATION_ROADMAP.md) | 5-wave execution plan (`Wave 0`–`Wave 4`), dependency graph, commit/CI reconciliation, and code-fix vs physical-device split. |
| [`remediation/REGRESSION_TEST_MATRIX.md`](remediation/REGRESSION_TEST_MATRIX.md) | 15-subsystem traceability matrix distinguishing implemented, executed, unimplemented, and hardware-required tests. |
| [`remediation/RELEASE_ACCEPTANCE_CHECKLIST.md`](remediation/RELEASE_ACCEPTANCE_CHECKLIST.md) | Hard-stop release gates (**Gate 1: Internal Testing**, **Gate 2: Controlled GitHub APK Beta**, **Gate 3: Stable Production**). |
| [`../decisions/ADR-001-APPLICATION-IDENTITY.md`](../decisions/ADR-001-APPLICATION-IDENTITY.md) | Architecture Decision Record retaining `com.example.paws_music` for GitHub APK + OTA (Option A) and documenting Play Store exclusion. |
| [`../decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md`](../decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md) | Architecture Decision Record covering `sqlite3_flutter_libs: +eol`, `on_audio_query_pluse`, `youtube_explode_dart`, and AGP/`compileSdk` alignment (`PROD-07`). |
| [`../IN_APP_UPDATE_GUIDE.md`](../IN_APP_UPDATE_GUIDE.md) | Operational guide for Ed25519 OTA signing (`Stage 2`), `OtaKeyRing` rotation/revocation, roll-forward rollback, and troubleshooting. |
| [`../production-readiness/BASELINE_REPORT.md`](../production-readiness/BASELINE_REPORT.md) | `v1.8.5+17` (`2333db5`) Stage 0 baseline report, coverage inventory, and hardware/CI snapshot. |
| [`../production-readiness/WORKSTREAM_2_COVERAGE_REPORT.md`](../production-readiness/WORKSTREAM_2_COVERAGE_REPORT.md) | Workstream 2 CI coverage enforcement (`check_coverage.py`, `>= 60%` initial threshold, `60% -> 70% -> 80%` ladder; `Android CI` [`#48955184041`](https://github.com/quocdv-cat/paws_music/actions/runs/48955184041) PASS). |
| [`../production-readiness/WAVE3_PHYSICAL_VALIDATION_PLAN.md`](../production-readiness/WAVE3_PHYSICAL_VALIDATION_PLAN.md) | Source-verified Wave 3 physical validation & `v1.8.4+16 -> v1.8.5+17` upgrade plan (`YTM-01`–`YTM-10`). |
| [`../production-readiness/WAVE3_PHYSICAL_VALIDATION_REPORT.md`](../production-readiness/WAVE3_PHYSICAL_VALIDATION_REPORT.md) | Workstream 3 physical validation report (`BLOCKED` / `UNVERIFIED` — `BAB00016546` disconnected via ADB & no live YTM account/SIM; PR #4 `Android CI` [`#48968328323`](https://github.com/quocdv-cat/paws_music/actions/runs/48968328323) PASS). |
| [`../production-readiness/PHASE_B_REVALIDATION_PLAN.md`](../production-readiness/PHASE_B_REVALIDATION_PLAN.md) | Source-verified Phase B hardware playback, DSP, BT AVRCP, 60m soak & 5,000-track benchmark revalidation plan (`PHB-01`–`PHB-11`). |
| [`../production-readiness/PHASE_B_REVALIDATION_REPORT.md`](../production-readiness/PHASE_B_REVALIDATION_REPORT.md) | Workstream 4 Phase B revalidation report (`BLOCKED` / `UNVERIFIED` — `BAB00016546` disconnected via ADB; PR #5 `Android CI` [`#48969104894`](https://github.com/quocdv-cat/paws_music/actions/runs/48969104894) PASS). |
| [`../production-readiness/PROD07_DEPENDENCY_MIGRATION_PLAN.md`](../production-readiness/PROD07_DEPENDENCY_MIGRATION_PLAN.md) | Version-pinned migration plan & risk/test matrix for `PROD-07` (`sqlite3_flutter_libs: ^0.6.0+eol` & `on_audio_query_pluse: ^3.0.7`) without premature lockfile churn. |
| [`../production-readiness/RELEASE_CANDIDATE_REPORT.md`](../production-readiness/RELEASE_CANDIDATE_REPORT.md) | Release candidate verification & `v1.8.6+18` release prep (`v1.8.5+17` `RELEASE_VERIFIED` artifacts/OTA; PRs #8–#13 lineage; Gate 1 **PASS**; `v1.8.6+18` signing `BLOCKED` per Stop Condition B). |
| [`../production-readiness/APK_SIGNING_VERIFICATION.md`](../production-readiness/APK_SIGNING_VERIFICATION.md) | Independent `apksigner` (`v2+v3`), `aapt2`, `SHA256SUMS.txt`, and fail-closed Gradle signing verification for `v1.8.5+17`. |
| [`../production-readiness/AAB_SIGNING_VERIFICATION.md`](../production-readiness/AAB_SIGNING_VERIFICATION.md) | Independent `jarsigner`/`keytool` AAB verification and APK/AAB pinned signer parity (`1d8fce67...2274`) for `v1.8.5+17`. |
| [`../production-readiness/OTA_VALIDATION_REPORT.md`](../production-readiness/OTA_VALIDATION_REPORT.md) | Ed25519 `update/manifest.json` verification (`paws-ota-2026-01`, `expiresAt <= 90d`) and `41/41` OTA security/negative-case unit tests. |
| [`../production-readiness/FINAL_PRODUCTION_READINESS_AUDIT.md`](../production-readiness/FINAL_PRODUCTION_READINESS_AUDIT.md) | Workstream 6 final production readiness audit reconciling all 75 findings, Waves 0–4, security, coverage/performance, and Release Gates 1–3 (`NOT READY` / `FAIL`). |
| [`../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md`](../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) | Gate 1 closure revalidation report (`2026-12-12` baseline + `2026-12-13` §11 hardware closure addendum confirming **Gate 1 PASS** across Active 3 `BAB00016546` and Pixel 6a `GR0812523261JE` on `e05af1a`). |
| [`../production-readiness/GATE1_RECOVERY_FINAL_REPORT.md`](../production-readiness/GATE1_RECOVERY_FINAL_REPORT.md) | Gate 1 recovery run summary linking artifact, device-readiness, `UPG-185`, MediaStore, local playback, and `YTM-07` prep reports plus redacted `evidence/gate1/*.json` telemetry. |
| [`REPOSITORY_CURRENT_STATE_AUDIT.md`](REPOSITORY_CURRENT_STATE_AUDIT.md) | Point-in-time repository state audit documenting branch/PR/worktree alignment prior to Stage 1 integration. |
| [`GATE1_WORKTREE_PRESERVATION_REPORT.md`](GATE1_WORKTREE_PRESERVATION_REPORT.md) | Preservation inventory of the Gate 1 closure worktree changes and untracked evidence files. |
| [`archive/README.md`](archive/README.md) | Forensic archive ledger covering `d1ef8c5`, `f35dc89`, external archive artifacts (`paws_music_reports_archive`), and Git recovery commands. |

---

## 4. Finding Status Definitions

Only five statuses are permitted in [`remediation/FINDINGS_REGISTER.md`](remediation/FINDINGS_REGISTER.md):

- **`OPEN`:** Remediation has not been merged to committed `main`.
- **`IN_PROGRESS`:** Remediation is partially merged on `main` and actively continuing on an open branch/PR.
- **`FIXED_PENDING_TEST`:** Remediation code is merged and passes host unit/CI checks where mocked, but mandatory physical-device, widget, or runtime verification remains incomplete.
- **`VERIFIED`:** Remediation is implemented AND all required automated, CI, and hardware/operational acceptance criteria are verified with traceable evidence.
- **`ACCEPTED_RISK`:** Formal decision recorded (e.g., [`ADR-001`](../decisions/ADR-001-APPLICATION-IDENTITY.md)) documenting explicit rationale, boundaries, and conditions for reconsideration.

---

## 5. Historical Baseline vs Current State (`v1.8.6+18` RC over `e05af1a`, `2026-12-13`)

### Reconciled Register Totals (`2026-12-13` — `main` `e05af1a` / `v1.8.6+18` RC)
- **Total Registered Findings:** **75** (`2 P0`, `26 P1`, `36 P2`, `11 P3`)
- **`VERIFIED`:** **40** (`P1-1`–`P1-3`, `P2-1`–`P2-6`, `P3-1`, `P3-2`, `P3-4` [A]; `P1-7`, `P2-3`, `P2-7`, `P2-9`, `P2-10`, `P3-2` [C]; `YTM-02`, `YTM-04`–`YTM-06`, `YTM-08`–`YTM-10`, `YTM-12`, `YTM-13`, `YTM-15`, `YTM-17`, `YTM-18` [D]; `PROD-02`–`PROD-06`, `PROD-09`, `PROD-10`, `PROD-14`–`PROD-16` [E])
- **`ACCEPTED_RISK`:** **2** (`P3-3` [A], `PROD-01` [E] via `ADR-001`)
- **`FIXED_PENDING_TEST`:** **23** (`P1-1`–`P1-6`, `P1-8`, `P1-9`, `P2-1`, `P2-2`, `P2-4`–`P2-6`, `P2-13` [C]; `YTM-01`, `YTM-03`, `YTM-07`, `YTM-11`, `YTM-14`, `YTM-16` [D]; `PROD-11`–`PROD-13` [E])
- **`IN_PROGRESS`:** **1** (`PROD-07` [E] — `ADR-002` & [`PROD07_DEPENDENCY_MIGRATION_PLAN.md`](../production-readiness/PROD07_DEPENDENCY_MIGRATION_PLAN.md) published; `cupertino_icons` removed; EOL SQLite & `on_audio_query_pluse` swaps scheduled in isolated post-RC PRs)
- **`OPEN`:** **9** (`P2-8` [deferred to v4 schema migration], `P2-11`, `P2-12`, `P2-14`, `P2-15`, `P3-1`, `P3-3`, `P3-4` [C]; `PROD-08` [E])

### Wave 0–4 Execution Model & Current Status
- **Wave 0** *(Identity, R8, CI Cert Pinning, Flaky Tests, OTA `expiresAt`)*: **`COMPLETED`** (`5bb9917`, `fd4c15c`, `f30d94f`, `6481e80`)
- **Wave 1** *(OTA Governance, YTM Auth/Locale, 429 Backoff, Proxy & Security)*: **`REQUIRES_PHYSICAL_DEVICE_VALIDATION`** (`4f49ba8`; `YTM-07`, `YTM-01`, `YTM-11` need hardware checks)
- **Wave 2A** *(Crossfade, Gapless Window, DSP Headroom, Formats)*: **`REQUIRES_PHYSICAL_DEVICE_VALIDATION`** (`51e26f0`, `fd4c15c`; awaits Phase B hardware/listening checks)
- **Wave 2B** *(Playlist Reorder, DB Scaling, Queue v2, Android 10 Storage)*: **`PARTIALLY_COMPLETED`** (`4267baf`; core fixes merged, secondary P2/P3 backlog `OPEN`)
- **Wave 3** *(YTM Offline Downloads, Dynamic `expire=` Cache, Session Lifecycle)*: **`REQUIRES_PHYSICAL_DEVICE_VALIDATION`** (`e19298a`; `Android CI #48944445991` PASS; `9/12` `VERIFIED`, `3/12` await device OAuth/offline checks; WS3 execution on `BAB00016546` `BLOCKED` by ADB disconnection & missing YTM account/SIM — see [`WAVE3_PHYSICAL_VALIDATION_REPORT.md`](../production-readiness/WAVE3_PHYSICAL_VALIDATION_REPORT.md))
- **Wave 4** *(Phase B Device Suite, A11y/WCAG, Code/Kotlin/CI Hygiene, Coverage, Docs)*: **`PARTIALLY_COMPLETED`** (`eb5ac8b`, `2ff5999`, `2333db5`, `v1.8.5` [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) & [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880) PASS -> `PROD-04`, `06`, `09`, `10`, `16`, `P3-1`/`P3-2`/`P3-4` [A], `P3-2` [C] `VERIFIED`; `PROD-07` `IN_PROGRESS`; `PROD-08` `OPEN`; WS2 `check_coverage.py` `>= 60%` gate PASS in `Android CI` [`#48955184041`](https://github.com/quocdv-cat/paws_music/actions/runs/48955184041); Phase B `PHB-01`–`PHB-11` on physical hardware `UNVERIFIED`)

### Release Gate Status Summary
- **Gate 1 (Internal Testing):** **`PASS`** *(passes `Android CI` [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) on `e05af1a` [`401/401`, `67.78%`], `Android Release #48950695743`, Ed25519 OTA manifest `v1.8.5`, `Pixel_6a` emulator `integration_test` & R8 `v1.8.5` cold launch, physical Active 3 `BAB00016546` [`G1-PERM`, `G1-CLEANUP`, PR #8 Screen-OFF/Deep-Doze], and physical Pixel 6a `GR0812523261JE` on `e05af1a` [Case A/B/C cold-launch `G1-QUEUE` + zero `AndroidEqualizer` timeout]. See [`GATE1_FINAL_CLOSURE_REPORT.md`](../production-readiness/GATE1_FINAL_CLOSURE_REPORT.md) §11.)*
- **Gate 2 (Controlled GitHub APK Beta):** **`FAIL` / `BLOCKED`** *(blocked by `YTM-07` [`P0`], `YTM-01`, `YTM-03`, `YTM-11`, `YTM-14`, `YTM-16`, Wave 2A/2B `FIXED_PENDING_TEST` device checks, multi-device beta validation, and Stop Condition B `v1.8.6+18` production/OTA signing + `REG-UPD-02`)*
- **Gate 3 (Stable Production):** **`FAIL` / `BLOCKED`** *(blocked by Gate 2 + remaining Phase C `P2-8`/`P2-11`–`P2-15`/`P3-1`/`P3-3`/`P3-4` debt, `PROD-07`/`08`, TalkBack walkthrough, and unsigned Phase B physical-device validation)*

### Verified Commits & CI Runs
- **Commits:** `fe246c1`, `5bb9917`, `324a401`, `4f49ba8`, `d1ef8c5`, `51e26f0`, `4267baf`, `fd4c15c`, `f30d94f` (`v1.8.4`), `6481e80`, `20013a1`, `333ce43`, `55169f8`, `e19298a`, `eb5ac8b`, `2ff5999` (`v1.8.5`), `2333db5`, `56e35ee` (PR #7), `46cf6a0` (PR #8), `233e601` (PR #9), `4269fac` (PR #10), `510dd61` (PR #11 incl. `d8967a6`), `e05af1a` (PR #12)
- **GitHub Actions CI:** [`#48502561720`](https://github.com/quocdv-cat/paws_music/actions/runs/48502561720), [`#48515904098`](https://github.com/quocdv-cat/paws_music/actions/runs/48515904098), [`#48934818917`](https://github.com/quocdv-cat/paws_music/actions/runs/48934818917), [`#48936037113`](https://github.com/quocdv-cat/paws_music/actions/runs/48936037113), [`#48936695431`](https://github.com/quocdv-cat/paws_music/actions/runs/48936695431), [`#48942072386`](https://github.com/quocdv-cat/paws_music/actions/runs/48942072386), [`#48944445991`](https://github.com/quocdv-cat/paws_music/actions/runs/48944445991), [`#48947486747`](https://github.com/quocdv-cat/paws_music/actions/runs/48947486747), [`#48950691715`](https://github.com/quocdv-cat/paws_music/actions/runs/48950691715), [`#48951744880`](https://github.com/quocdv-cat/paws_music/actions/runs/48951744880), [`#48953341756`](https://github.com/quocdv-cat/paws_music/actions/runs/48953341756) (PR #2 WS1), [`#48955184041`](https://github.com/quocdv-cat/paws_music/actions/runs/48955184041) (PR #3 WS2), [`#48968328323`](https://github.com/quocdv-cat/paws_music/actions/runs/48968328323) (PR #4 WS3), [`#48969104894`](https://github.com/quocdv-cat/paws_music/actions/runs/48969104894) (PR #5 WS4), [`#48969988420`](https://github.com/quocdv-cat/paws_music/actions/runs/48969988420) (PR #6 WS5), [`#48970694754`](https://github.com/quocdv-cat/paws_music/actions/runs/48970694754) (PR #7 WS6), [`#48981181616`](https://github.com/quocdv-cat/paws_music/actions/runs/48981181616) (PR #8), [`#49079009693`](https://github.com/quocdv-cat/paws_music/actions/runs/49079009693) (PR #9), [`#49079404888`](https://github.com/quocdv-cat/paws_music/actions/runs/49079404888) (PR #10), [`#49081582085`](https://github.com/quocdv-cat/paws_music/actions/runs/49081582085) + [`#49098299086`](https://github.com/quocdv-cat/paws_music/actions/runs/49098299086) + [`#49099672455`](https://github.com/quocdv-cat/paws_music/actions/runs/49099672455) (PR #11), [`#49085225801`](https://github.com/quocdv-cat/paws_music/actions/runs/49085225801) + [`#49099762959`](https://github.com/quocdv-cat/paws_music/actions/runs/49099762959) + [`#49100254347`](https://github.com/quocdv-cat/paws_music/actions/runs/49100254347) (PR #12 / `main`)
- **GitHub Actions Release & Release Tags:** [`#48504309128`](https://github.com/quocdv-cat/paws_music/actions/runs/48504309128), [`#48517009612`](https://github.com/quocdv-cat/paws_music/actions/runs/48517009612), [`#48935327237`](https://github.com/quocdv-cat/paws_music/actions/runs/48935327237) -> [`v1.8.4`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.4), [`#48950695743`](https://github.com/quocdv-cat/paws_music/actions/runs/48950695743) -> [`v1.8.5`](https://github.com/quocdv-cat/paws_music/releases/tag/v1.8.5)

---

## 6. Documentation Governance Rules

1. **Original audit reports are immutable historical snapshots.** Never edit, rewrite, or silently merge findings inside `docs/audits/phase-reports/PHASE_{A,C,D,E}_*.md`.
2. **Remediation status is maintained in `FINDINGS_REGISTER.md`.** All status transitions use only `OPEN`, `IN_PROGRESS`, `FIXED_PENDING_TEST`, `VERIFIED`, or `ACCEPTED_RISK`.
3. **Every status transition must have traceable evidence.** Record the exact commit hash, test file/command, CI run URL, and (where required) physical-device telemetry. Never mark `VERIFIED` from a commit message alone.
4. **Every remediation PR must update relevant documentation.** Changes affecting findings, tests, OTA config, or release controls must update `FINDINGS_REGISTER.md`, `MASTER_REMEDIATION_ROADMAP.md`, `REGRESSION_TEST_MATRIX.md`, `RELEASE_ACCEPTANCE_CHECKLIST.md`, and `CHANGELOG.md`.
5. **Regression test results must distinguish automated and physical-device testing.** Never claim mocked unit tests or in-memory DB tests prove real Android hardware behavior.
6. **Release acceptance gates must reflect actual evidence.** A green CI workflow never promotes Gate 2 or Gate 3 to `PASS` without required hardware validation.
7. **Historical documents must not be silently deleted.**
8. **Superseded documents must be archived with traceable references** in [`archive/README.md`](archive/README.md).
9. **Documentation must always identify the version and commit it describes** (separating historical audit baseline from current reconciled state).
10. **Secrets and private signing material must never be committed** (`key.properties`, `*.jks`, `*.ed25519.key`, tokens, or session cookies).

---

## 7. Documentation Update Procedure & Consistency Checklist

Before merging any remediation or release PR, verify all items below:

- [ ] **Version & Commit Header:** `docs/audits/README.md`, `FINDINGS_REGISTER.md`, `MASTER_REMEDIATION_ROADMAP.md`, `REGRESSION_TEST_MATRIX.md`, and `RELEASE_ACCEPTANCE_CHECKLIST.md` identify the exact target version (`pubspec.yaml`) and commit hash.
- [ ] **Immutable Snapshots Untouched:** `PHASE_A`, `PHASE_C`, `PHASE_D`, and `PHASE_E` match their original archived Git blobs (`d1ef8c5~1`) byte-for-byte.
- [ ] **Exact Totals Match (`75` Findings):** Phase A (`13`) + Phase C (`28`) + Phase D (`18`) + Phase E (`16`) = `75` (`2 P0`, `26 P1`, `36 P2`, `11 P3`); status counts across `README.md` and `FINDINGS_REGISTER.md` sum to `75`.
- [ ] **Roadmap & Register Agreement:** Every wave status in `MASTER_REMEDIATION_ROADMAP.md` agrees with the underlying finding statuses in `FINDINGS_REGISTER.md`.
- [ ] **Matrix Honesty:** `REGRESSION_TEST_MATRIX.md` separates implemented, executed, unimplemented, and physical-device tests accurately.
- [ ] **Gate Honesty:** `RELEASE_ACCEPTANCE_CHECKLIST.md` does not mark Gate 1, Gate 2, or Gate 3 as `PASS` without full evidence for every mandatory criterion.
- [ ] **Links & Secrets:** All relative Markdown links resolve to existing files, and zero credentials, private keys, or raw cookies appear in the diff.
