# ADR-001: Application Identity Strategy (`applicationId`)

- **Status:** **ACCEPTED** *(Maintainer Approved on 2026-12-06)*
- **Current Release:** `2.1.1+4032` (`main` @ `0fe8909`, tag `v2.1.1`, GitHub Release **`Pawse v2.1.1`**, `Android Release` `#53125879191`, `app-release.apk` `85,913,731` bytes, `sha256: 0bde4713790d9324ee6b65bd8e6534f3d48c46df53ddc0fce23b4d31c297b212`, `quocdv-cat/pawse`)
- **Current Application ID:** `com.example.paws_music` (`android/app/build.gradle.kts:104`)

---

## 1. Context

**Pawse** (formerly *Paws Music*) uses Android package identifier `com.example.paws_music` across Android Gradle (`android/app/build.gradle.kts`), AndroidManifest/Kotlin components, MethodChannels, and OTA update verification. Changing `applicationId` casually after distribution breaks in-place updates for existing installs, while keeping `com.example.paws_music` blocks Google Play Store distribution.

With Pawse targeting **GitHub-hosted APK releases with Ed25519-signed in-app OTA updates** (`v1.8.2+14` and later shipped to devices under `com.example.paws_music` and RSA cert SHA-256 `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`), an explicit architectural decision governs release distribution continuity—including as the user-facing brand and GitHub repository transition to **Pawse** (`quocdv-cat/pawse`).

---

## 2. Options Considered

### Option A: Retain `com.example.paws_music` for GitHub APK + In-App OTA Distribution *(Selected)*
Keep `applicationId = "com.example.paws_music"` permanently for the GitHub-hosted APK + Ed25519 OTA channel, and record Google Play Store incompatibility as an explicit `ACCEPTED_RISK`.

### Option B: Migrate to a Permanent Reverse-DNS `applicationId` (e.g., `io.github.quocdvcat.pawsmusic`)
Change `applicationId` (while optionally keeping or aligning `namespace`, `FileProvider` authority `${applicationId}.app_updater.fileprovider`, and MethodChannel names) before any broader public launch or Play Store submission.

---

## 3. Comparative Evaluation

| Evaluation Dimension | Option A: Keep `com.example.paws_music` | Option B: Migrate to Reverse-DNS ID |
| :--- | :--- | :--- |
| **Android Upgrade Continuity (`v1.8.2` / `v1.8.3` $\rightarrow$ `v1.8.4+`)** | **Preserved 100%.** Existing production-signed `v1.8.2+14` and `v1.8.3+15` installs upgrade smoothly in place, keeping Drift SQLite (`paws_music.sqlite`), playlists, favorites, lyrics, and settings. | **Broken for all existing users.** Android OS treats the new `applicationId` as a brand-new app and refuses to upgrade over `com.example.paws_music`. |
| **`MainActivity.verifyApkInternal` Validation** | Passes `apkPkgName == installedPkgName` (`packageNameMatches = true`) across all past and future GitHub OTA releases. | Existing `v1.8.2`/`v1.8.3` clients reject any OTA APK whose `applicationId` differs (`incompatibleApk` / `packageNameMatches = false`). |
| **Signing Certificate Continuity** | Unchanged RSA-2048 cert (`1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`). | Same keystore can sign the new ID, OR Play App Signing can manage keys, but OS upgrade continuity across old installs still fails due to package ID change. |
| **OTA Manifest Validation** | `update/manifest.json` continues serving `v1.8.2` / `v1.8.3` / `v1.8.4+` on the same repository path without splitting update channels. | Requires either breaking OTA for existing `com.example.paws_music` clients or maintaining two manifests / release binaries during transition. |
| **`FileProvider` Authority** | `${applicationId}.app_updater.fileprovider` (`com.example.paws_music.app_updater.fileprovider`) stays uniform across `AndroidManifest.xml` and `MainActivity.kt` (`packageName + ".app_updater.fileprovider"`). | Dynamic `${applicationId}` / `packageName` expression handles transition cleanly once rebuilt, though `update/manifest.json` would target only the new ID. |
| **MethodChannels & Native Kotlin Package** | Zero churn across `MainActivity`, `YouTubeLoginActivity`, `YouTubeChallengeSolver`, `SecureSessionStore`, `AudioEffectsManager`, `MediaArtworkHelper`, and 8 MethodChannels (`app_updater`, `ytm_auth`, `secure_storage`, `media_scanner`, `audio_effects`, `media_artwork`, `device_info`, `ytm_solver`, under `com.example.paws_music/*`). | Requires refactoring Kotlin namespace (`namespace` vs `applicationId` decoupling or renaming MethodChannels across Kotlin + Dart + tests). |
| **GitHub Release Workflow (`android-release.yml`)** | Continues building and publishing `app-release.apk` / `app-release.aab` directly with zero pipeline split. | Same workflow works, unless maintaining dual transitional builds. |
| **Google Play Store Compatibility** | **Blocked.** Google Play prohibits `com.example.*` package names AND restricts `REQUEST_INSTALL_PACKAGES` (`AndroidManifest.xml:10`) for self-updating apps. | Required prerequisite for any future Google Play submission (alongside removing `REQUEST_INSTALL_PACKAGES` in a Play flavor). |
| **Clean Uninstall / Reinstall Impact** | **Zero impact.** No reinstall needed for `v1.8.2` / `v1.8.3` users. | **Mandatory 1-time manual uninstall/reinstall** and JSON Backup/Restore export/import for every existing user. |

### Pros & Cons Summary
- **Option A Pros:** Zero disruption to current `v1.8.2`/`v1.8.3` users, preserves single OTA stream and existing production keystore continuity, matches current GitHub-only distribution model.
- **Option A Cons:** Permanently ineligible for Google Play Store upload under `com.example.paws_music`; low theoretical collision risk only if another debug/example app on a user's phone uses `com.example.paws_music`.
- **Option B Pros:** Play Store eligible; globally unique reverse-DNS identity.
- **Option B Cons:** Breaks OTA upgrade continuity (`MainActivity.verifyApkInternal` + Android PackageInstaller) and forces every existing tester/user to wipe/reinstall or migrate via JSON backup.

---

## 4. Decision

**Adopt Option A: Retain `applicationId = "com.example.paws_music"` permanently for Pawse's GitHub-hosted APK + Ed25519 OTA distribution channel, including across the brand and GitHub repository move to `Pawse` / `quocdv-cat/pawse`.**

- **GitHub APK + OTA Scope:** Keeping `com.example.paws_music` (alongside the pinned signing certificate, Kotlin package/MethodChannels, Dart package `paws_music`, and SQLite database `paws_music.sqlite`) is an accepted, permanent architectural invariant under the **GitHub APK + OTA distribution channel** constraint documented here so existing devices upgrade in place with zero data loss.
- **Play Store Exclusion Rule:** If Pawse ever decides to launch on Google Play Store in the future, this ADR **must be superseded** by Option B *before* Play Store submission, and **Google Play builds cannot carry `com.example.paws_music` or `REQUEST_INSTALL_PACKAGES`**.

---

## 5. Consequences

1. **OTA & Upgrade Continuity:** Every future release (`v1.8.4+`) on GitHub must keep `applicationId = "com.example.paws_music"` and sign with production certificate SHA-256 `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274`.
2. **Release CI Enforcement:** `.github/workflows/android-release.yml` pins `1d8fce67ab08caaaa87795fafa38771acdcbcc7ca4c6d4428ecd35a385682274` so accidental keystore changes are caught automatically.
3. **Google Play Gate:** Any Play Store release checklist remains permanently `NOT APPLICABLE / BLOCKED` under Option A unless a separate Play flavor + migration ADR is executed.

---

## 6. Future Migration Procedure (If Option B Is Ever Executed Later)

Should the project later decide to publish on Google Play Store under a new reverse-DNS ID (`<new_id>`):
1. Instruct existing `com.example.paws_music` users via an in-app notice / final `com.example.paws_music` release to export their library via **Settings $\rightarrow$ Storage & Backup $\rightarrow$ Export Backup JSON**.
2. Cut over `android/app/build.gradle.kts` (`applicationId = "<new_id>"`), add a `playStore` product flavor removing `REQUEST_INSTALL_PACKAGES`, and update [`docs/IN_APP_UPDATE_GUIDE.md`](../IN_APP_UPDATE_GUIDE.md) + [`README.md`](../../README.md).
3. Users perform a one-time clean uninstall of `com.example.paws_music`, install `<new_id>`, and import their JSON backup (noting YTM login must be re-authenticated because AndroidKeyStore keys are app-UID-bound).
4. **OTA Compatibility & Rollback Limitation:** Because Android treats `<new_id>` as a distinct package, `<new_id>` cannot be delivered via OTA to existing `com.example.paws_music` installs, and users cannot roll back across package IDs without uninstalling. Once distributed under `com.example.paws_music`, rolling *back* from `<new_id>` to `com.example.paws_music` is also a fresh install, not an in-place downgrade.
