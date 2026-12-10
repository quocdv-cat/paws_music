# Paws Music Audit Archive & Preservation Policy

**Repository:** `quocdv-cat/paws_music` (`main`)  
**Audited Baseline:** Commit `69288e3df2bf9120e24c92607bf46e37301e0404` (`v1.8.3+15`)  
**Created:** `2026-12-06`

---

## 1. Preservation Policy

1. **Never delete historical audit or roadmap documents in feature or release commits.** Audit artifacts establish compliance, regression traceability, and release-gate evidence across versions.
2. **Preserve original Phase A–E audit reports unmodified.** The baseline reports in the repository root remain the authoritative record for commit `69288e3df2bf9120e24c92607bf46e37301e0404`:
   - `PHASE_A_RELEASE_INTEGRITY_AUDIT.md`
   - `PHASE_B_ANDROID_PLAYBACK_VALIDATION.md` *(UNAVAILABLE — no standalone report file exists in the repository as of `2026-12-06`)*
   - `PHASE_C_AUDIO_LIBRARY_STRESS_TEST.md`
   - `PHASE_D_YOUTUBE_MUSIC_RELIABILITY_AUDIT.md`
   - `PHASE_E_PRODUCTION_READINESS_AUDIT.md`
3. Track remediation progress, status transitions (`OPEN -> IN_PROGRESS -> FIXED_PENDING_TEST -> VERIFIED` or `ACCEPTED_RISK`), and post-fix verification inside [`../remediation/`](../remediation/) rather than editing past audit snapshots.

---

## 2. Historical Audit Deletion Record (Git Forensics)

During repository inspection on `2026-12-06`, Git history showed that two prior baseline audit/planning files were deleted in feature commit `f35dc89d73a88440aac29d288d06a082b16a8326` (*"feat(media,security,ota): add Android media controls, fail-closed release signing & Ed25519 OTA verification (v1.8.2+14)"*, `2026-12-06 19:52:57 +0700`):

| Deleted File | Original Lines | Originally Added In | Deleted In | Impact |
| :--- | :---: | :--- | :--- | :--- |
| `PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md` | 498 | `55553b3a111018b3b27379f4e36bb374656a5e8f` (`v1.6.0+10`, `2026-12-02`) | `f35dc89` | Removed earlier baseline security/code findings and remediation context from working tree |
| `PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md` | 578 | Prior to `f35dc89` | `f35dc89` | Removed prior multi-phase roadmap traceability (`1,076` total lines removed across both files) |

---

## 3. Recommended Safe Archival Restoration

Because Git history is intact (`main` was never rewritten), restore both deleted files into this `docs/audits/archive/` directory during **Wave 4** documentation remediation using non-destructive reads from the parent commit `f35dc89^`:

```powershell
git show f35dc89^:PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md > docs/audits/archive/2026-12-02-PAWS_MUSIC_COMPREHENSIVE_AUDIT_REPORT.md
git show f35dc89^:PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md > docs/audits/archive/2026-12-02-PAWS_MUSIC_PRODUCT_IMPROVEMENT_ROADMAP.md
```

Once restored, add a dated archive note header to those copies pointing to commit `f35dc89^` and do not alter their historical findings.
