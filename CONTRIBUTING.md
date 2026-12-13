# Contributing to Paws Music

Thank you for contributing to **Paws Music (`Pawse`)**. All contributions must maintain code quality, test determinism, OTA/release security, and documentation governance traceability.

---

## 1. Repository Structure

```text
paws_music/
├── .github/workflows/        # Android CI & signed Release workflows
├── android/                  # Kotlin Android shell, R8 ProGuard, Gradle config
├── assets/                   # App logo & bundled GoogleSans fonts
├── docs/
│   ├── IN_APP_UPDATE_GUIDE.md
│   ├── decisions/            # Architecture Decision Records (ADR-001, ADR-002)
│   ├── production-readiness/ # Baseline & workstream hardening/verification reports
│   └── audits/               # Immutable Phase reports, remediation ledger & archive
├── integration_test/         # Flutter integration smoke tests
├── lib/                      # Flutter application source (core, models, providers, repositories, screens, widgets)
├── test/                     # Flutter unit & widget tests
├── tool/                     # Offline Ed25519 OTA signing & verification CLI
└── update/manifest.json      # Live signed Ed25519 OTA manifest
```

---

## 2. Local Development Environment

### Prerequisites
- **Flutter SDK:** `3.44.x` stable (Dart SDK `^3.12.2` per `pubspec.yaml`)
- **Java JDK:** **JDK 17** (Temurin 17 recommended, matching CI)
- **Android SDK:** `compileSdk 37` with Android Build Tools (`apksigner`)

### Setup & Build Commands
```powershell
flutter pub get
flutter run --debug
```

---

## 3. Branching & Pull Request Workflow

1. Never push directly to `main` (protected by branch ruleset `29181185`).
2. Create a focused branch from `main`:
   - Features: `feature/<short-description>`
   - Bug / remediation fixes: `fix/<short-description>`
   - Documentation & governance: `docs/<short-description>`
   - Hardening / verification: `hardening/<short-description>`, `validation/<short-description>`, `release/<short-description>`, `audit/<short-description>`
   - Maintenance / tooling: `chore/<short-description>`
3. Use clear Conventional Commit prefixes (`feat:`, `fix:`, `docs:`, `test:`, `chore:`).
4. Open a Pull Request targeting `main`. All PRs must pass the required `Android CI` check (`Analyze, Test, Debug Build & Fail-Closed Guard`).

---

## 4. Code Quality & Testing Requirements

Run all checks locally before opening or updating a PR:

```powershell
# 1. Static analysis (must report 0 issues)
flutter analyze --no-pub

# 2. Full Flutter test suite (run with concurrency -j 2 to catch timing/file-lock flakes)
flutter test --no-pub -j 2

# 3. Native Android Kotlin/Java unit tests
cd android
.\gradlew.bat :app:testDebugUnitTest
cd ..

# 4. Verify live OTA manifest signature if update/manifest.json changed
dart run tool/sign_ota_manifest.dart verify `
  --manifest update/manifest.json `
  --public-key "ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=" `
  --key-id paws-ota-2026-01
```

### Testing Standards
- Do **not** silence lints with new `// ignore_for_file:` directives without justification.
- Do **not** claim mocked unit tests (`JustAudioTestMock`, `http.MockClient`, `NativeDatabase.memory()`) prove physical Android hardware behavior.
- Never write private keys inside the repository (`tool/sign_ota_manifest.dart generate-key` enforces an external directory).

---

## 5. Documentation Governance Requirements

Follow the governance rules in [`docs/audits/README.md`](docs/audits/README.md):

1. **Never edit or delete immutable Phase reports** (`docs/audits/phase-reports/PHASE_{A,C,D,E}_*.md`).
2. When a PR addresses an audited finding (`P1-*`, `P2-*`, `P3-*`, `YTM-*`, `PROD-*`):
   - Update finding status and evidence in [`docs/audits/remediation/FINDINGS_REGISTER.md`](docs/audits/remediation/FINDINGS_REGISTER.md).
   - Update wave status in [`docs/audits/remediation/MASTER_REMEDIATION_ROADMAP.md`](docs/audits/remediation/MASTER_REMEDIATION_ROADMAP.md).
   - Update test traceability in [`docs/audits/remediation/REGRESSION_TEST_MATRIX.md`](docs/audits/remediation/REGRESSION_TEST_MATRIX.md).
   - Update gate evidence (without overstating readiness) in [`docs/audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md`](docs/audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md).
   - Sync summary totals and verified commits/CI links in [`docs/audits/README.md`](docs/audits/README.md).
   - Add a summary entry under `[Unreleased]` in [`CHANGELOG.md`](CHANGELOG.md).
3. Only mark a finding `VERIFIED` when **all** automated, CI, and (where required) physical-device criteria have recorded evidence. Leave hardware-dependent fixes as `FIXED_PENDING_TEST` until device telemetry is attached.

---

## 6. Release & Security Restrictions

- **NEVER commit credentials or signing secrets:** `android/key.properties`, `*.jks`, `*.keystore`, `*.ed25519.key`, API tokens, or Google/YTM session cookies must never appear in any branch or PR.
- **NEVER bypass fail-closed signing guards:** `android/app/build.gradle.kts` intentionally fails release builds when signing credentials are absent, and `.github/workflows/android-ci.yml` verifies this behavior on every PR.
- **Do NOT alter `applicationId` (`com.example.paws_music`):** Retaining `com.example.paws_music` for GitHub OTA continuity is governed by [`docs/decisions/ADR-001-APPLICATION-IDENTITY.md`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md).
- **Release tags & signing:** Production releases (`v*` tags) are built and signed exclusively through `.github/workflows/android-release.yml` under the protected `production-release` deployment environment.
