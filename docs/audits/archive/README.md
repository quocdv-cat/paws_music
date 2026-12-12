# Paws Music — Audit Archive & Preservation Policy

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Historical Audit Baseline:** `1.8.3+15` | Commit `69288e3df2bf9120e24c92607bf46e37301e0404`  
**Current Reconciled Release:** `1.8.5+17` | Commit `2333db588afea931f3d6588bde873e3b0d0ea5ca` *(tag `v1.8.5` at `2ff5999`)*  
**Updated:** `2026-12-12`

---

## 1. Preservation Policy

1. **Never delete historical audit, ADR, or roadmap documents in feature or release commits.**
2. **Keep Phase A, C, D, and E reports immutable.** Their restored copies in [`../phase-reports/`](../phase-reports/) match the original Git blobs at `d1ef8c5~1` byte-for-byte for baseline commit `69288e3df2bf9120e24c92607bf46e37301e0404`.
3. **Never fabricate missing historical reports.** No standalone `PHASE_B_ANDROID_PLAYBACK_VALIDATION.md` exists anywhere in Git history; [`../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md`](../phase-reports/PHASE_B_ANDROID_PLAYBACK_VALIDATION.md) explicitly preserves that gap as a formal validation template.
4. **Track ongoing progress in [`../remediation/`](../remediation/)** rather than altering past audit snapshots.

---

## 2. Archival Event Log in Git History

### 2.1 Commit `d1ef8c5` (`2026-12-12`) — External Archival of 16 Governance & Report Files
In commit `d1ef8c5ad5fe5a8973bb3a8f244e8065588d855f` (*"chore(repo): archive audit and wave reports outside repository"*), 16 documentation files were removed from the repository tree and moved to an external folder (`paws_music_reports_archive/` outside the Git repo). On branch `docs/restore-audit-remediation-system`, authoritative governance files were restored into the repository as shown below:

| File at `d1ef8c5~1` | Originally Added In | Disposition in Current Repository | Current Path / Location |
| :--- | :---: | :--- | :--- |
| `PHASE_A_RELEASE_INTEGRITY_AUDIT.md` | `fe246c1` | **Recovered verbatim from Git (`dd489a46`)** | [`../phase-reports/PHASE_A_RELEASE_INTEGRITY_AUDIT.md`](../phase-reports/PHASE_A_RELEASE_INTEGRITY_AUDIT.md) |
| `PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md` | `fe246c1` | **Recovered verbatim from Git (`913b27a2`)** | [`../phase-reports/PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md`](../phase-reports/PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md) |
| `PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md` | `fe246c1` | **Recovered verbatim from Git (`23dc1ffb`)** | [`../phase-reports/PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md`](../phase-reports/PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md) |
| `PHASE_E_PRODUCTION_READINESS_AUDIT.md` | `fe246c1` | **Recovered verbatim from Git (`8d4771f2`)** | [`../phase-reports/PHASE_E_PRODUCTION_READINESS_AUDIT.md`](../phase-reports/PHASE_E_PRODUCTION_READINESS_AUDIT.md) |
| `docs/decisions/ADR-001-APPLICATION-IDENTITY.md` | `5bb9917` | **Recovered verbatim from Git (`20919fba`)** | [`../../decisions/ADR-001-APPLICATION-IDENTITY.md`](../../decisions/ADR-001-APPLICATION-IDENTITY.md) |
| `docs/IN_APP_UPDATE_GUIDE.md` | Prior + `4f49ba8` | **Restored in PR #1 (`55169f8`) & reconciled for `v1.8.5+17`** | [`../../IN_APP_UPDATE_GUIDE.md`](../../IN_APP_UPDATE_GUIDE.md) |
| `docs/audits/README.md` | `fe246c1` + `4f49ba8` | **Restored in PR #1 (`55169f8`) & reconciled for `v1.8.5+17`** | [`../README.md`](../README.md) |
| `docs/audits/archive/README.md` | `fe246c1` | **Restored & updated with `d1ef8c5` ledger** | [`README.md`](README.md) |
| `docs/audits/remediation/FINDINGS_REGISTER.md` | `fe246c1` + `4f49ba8` | **Restored in PR #1 (`55169f8`) & reconciled for `v1.8.5+17`** | [`../remediation/FINDINGS_REGISTER.md`](../remediation/FINDINGS_REGISTER.md) |
| `docs/audits/remediation/MASTER_REMEDIATION_ROADMAP.md` | `fe246c1` | **Restored in PR #1 (`55169f8`) & reconciled for `v1.8.5+17`** | [`../remediation/MASTER_REMEDIATION_ROADMAP.md`](../remediation/MASTER_REMEDIATION_ROADMAP.md) |
| `docs/audits/remediation/REGRESSION_TEST_MATRIX.md` | `fe246c1` + `4f49ba8` | **Restored in PR #1 (`55169f8`) & reconciled for `v1.8.5+17`** | [`../remediation/REGRESSION_TEST_MATRIX.md`](../remediation/REGRESSION_TEST_MATRIX.md) |
| `docs/audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md` | `fe246c1` + `4f49ba8` | **Restored in PR #1 (`55169f8`) & reconciled for `v1.8.5+17`** | [`../remediation/RELEASE_ACCEPTANCE_CHECKLIST.md`](../remediation/RELEASE_ACCEPTANCE_CHECKLIST.md) |
| `docs/remediation/reports/WAVE_0_CLOSURE_VERIFICATION.md` | `5bb9917` + `324a401` | **Intentionally kept outside repo** *(history intact in `d1ef8c5~1`)* | External archive / `git show d1ef8c5~1:...` |
| `docs/remediation/reports/WAVE_0_COMPLETION_REPORT_VI.md` | `324a401` | **Intentionally kept outside repo** *(history intact in `d1ef8c5~1`)* | External archive / `git show d1ef8c5~1:...` |
| `docs/remediation/reports/WAVE_0_EXECUTION_REPORT.md` | `5bb9917` | **Intentionally kept outside repo** *(history intact in `d1ef8c5~1`)* | External archive / `git show d1ef8c5~1:...` |
| `docs/remediation/reports/WAVE_1_EXECUTION_REPORT.md` | `4f49ba8` | **Intentionally kept outside repo** *(history intact in `d1ef8c5~1`)* | External archive / `git show d1ef8c5~1:...` |

### 2.2 Commit `f35dc89` (`2026-12-06`) — Pre-v1.8.2 Audit & Roadmap Deletions
Two earlier audit/planning documents (`1,076` lines total) were deleted in feature commit `f35dc89d73a88440aac29d288d06a082b16a8326` (*"feat(media,security,ota): add Android media controls, fail-closed release signing & Ed25519 OTA verification (v1.8.2+14)"*):

| Deleted File | Original Lines | Originally Added In | Deleted In | Disposition |
| :--- | :---: | :---: | :---: | :--- |
| `PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md` | 498 | `55553b3a111018b3b27379f4e36bb374656a5e8f` (`v1.6.0+10`) | `f35dc89` | Preserved in Git history (`f35dc89^`) & external archive |
| `PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md` | 578 | `37851a3` (prior to `f35dc89`) | `f35dc89` | Preserved in Git history (`f35dc89^`) & external archive |

### 2.3 Artifacts Never Committed to Git (Kept Externally)
The parent workspace archive (`paws_music_reports_archive/`) also holds files that were **never committed to Git** (e.g., `buildlog.txt`, `flutter_run.log`, `coverage/lcov.info` from `2026-12-02`, pre-v1.8.2 implementation reports, `WAVE_1_CLOSURE_VERIFICATION.md`, `WAVE_2A_EXECUTION_REPORT.md`, `WAVE_2B_AND_V184_RELEASE_REPORT.md`, `WAVE_3_EXECUTION_PLAN.md`). Those files were not "recovered from Git history" and remain intentionally outside the Git repository, while verified facts from Wave 0–2B execution are cross-referenced into [`../remediation/`](../remediation/).

---

## 3. Non-Destructive Git Recovery Commands

Because `main` history was never rewritten, any archived file in Git can be inspected or extracted without altering history. On Windows PowerShell, use Python or `git cat-file` to preserve UTF-8 encoding without BOM corruption:

```powershell
# Inspect list of files archived in d1ef8c5
git show --stat d1ef8c5

# Read an archived Wave report directly
git show d1ef8c5~1:docs/remediation/reports/WAVE_0_CLOSURE_VERIFICATION.md

# Read pre-v1.8.2 audit documents from f35dc89^
git show f35dc89^:PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md
git show f35dc89^:PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md

# Extract exact UTF-8 bytes to disk (avoids PowerShell UTF-16 redirection)
python -c "import subprocess; open('recovered.md','wb').write(subprocess.check_output(['git','show','f35dc89^:PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md']))"
```
