# Contributing to Paws Music

Thank you for contributing to **Paws Music (`Pawse`)**. All contributions must maintain code quality, test determinism, OTA/release security, and the repository's strict Production Documentation policy.

---

## 1. Repository Structure

```text
paws_music/
├── .github/workflows/        # Android CI, signed Release & Production Docs Policy workflows
├── .githooks/                # Versioned pre-commit & pre-push documentation policy hooks
├── android/                  # Kotlin Android shell, R8 ProGuard, Gradle config
├── assets/                   # App logo & bundled GoogleSans fonts
├── docs/
│   ├── IN_APP_UPDATE_GUIDE.md
│   └── decisions/            # Architecture Decision Records (ADR-001, ADR-002)
├── integration_test/         # Flutter integration smoke tests
├── lib/                      # Flutter application source (core, models, providers, repositories, screens, widgets)
├── scripts/ci/               # CI coverage gate, docs policy checker & local hook installer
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
python scripts/ci/install_git_hooks.py
flutter run --debug
```

---

## 3. Branching & Pull Request Workflow

1. Never push directly to `main` (protected by branch ruleset `29181185`).
2. Create a focused branch from `main`:
   - Features: `feature/<short-description>`
   - Bug / remediation fixes: `fix/<short-description>`
   - Documentation updates: `docs/<short-description>`
   - Hardening / verification: `hardening/<short-description>`, `validation/<short-description>`, `release/<short-description>`
   - Maintenance / tooling: `chore/<short-description>`
3. Use clear Conventional Commit prefixes (`feat:`, `fix:`, `docs:`, `test:`, `chore:`).
4. Open a Pull Request targeting `main`. All PRs must pass the required `Android CI` check (`Analyze, Test, Debug Build & Fail-Closed Guard`) and `Production Docs Policy`.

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

# 4. Verify Production Documentation allowlist & Markdown links
python3 scripts/ci/check_docs_policy.py --mode repo --check-links
python3 -m unittest discover -s scripts/ci -p "test_*.py" -v

# 5. Verify live OTA manifest signature if update/manifest.json changed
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

## 5. Production Documentation Policy (Strict Allowlist)

This repository permits **only** the following six Production Documentation files:

1. [`README.md`](README.md)
2. [`CHANGELOG.md`](CHANGELOG.md)
3. [`CONTRIBUTING.md`](CONTRIBUTING.md)
4. [`docs/IN_APP_UPDATE_GUIDE.md`](docs/IN_APP_UPDATE_GUIDE.md)
5. [`docs/decisions/ADR-001-APPLICATION-IDENTITY.md`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md)
6. [`docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md`](docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md)

### Prohibited Documentation
- Audit reports, remediation ledgers, validation reports/plans, readiness checklists, evidence dumps, scratch notes, and any other `.md`, `.markdown`, `.txt`, `.rst`, `.adoc`, `.pdf`, `.doc`, or `.docx` files are **strictly prohibited** from being committed or pushed to the repository.
- Any PR that introduces unapproved documentation or breaks relative Markdown links inside the six allowlisted documents is automatically rejected.

### Multi-Layer Enforcement
1. **`.gitignore`:** Ignores local non-production paths (`/docs/audits/`, `/docs/production-readiness/`, `/audits/`, `/audit/`, `/remediation/`, `/.agents/`, `/graphify-out/`).
2. **Local Git Hooks (`.githooks/pre-commit`, `.githooks/pre-push`):** Installed via `python3 scripts/ci/install_git_hooks.py` to block staging, committing, or pushing any commit tree containing unapproved documentation.
3. **CI Gate (`scripts/ci/check_docs_policy.py`):** Enforced in both `.github/workflows/docs-policy.yml` (on every branch push and PR) and `.github/workflows/android-ci.yml` (`Analyze, Test, Debug Build & Fail-Closed Guard`, required by GitHub branch ruleset `29181185`).
4. **Release Changelog Updates:** User-facing or security-relevant changes merged to `main` should be summarized concisely under `[Unreleased]` in [`CHANGELOG.md`](CHANGELOG.md).

---

## 6. Release & Security Restrictions

- **NEVER commit credentials or signing secrets:** `android/key.properties`, `*.jks`, `*.keystore`, `*.ed25519.key`, API tokens, or Google/YTM session cookies must never appear in any branch or PR.
- **NEVER bypass fail-closed signing guards:** `android/app/build.gradle.kts` intentionally fails release builds when signing credentials are absent, and `.github/workflows/android-ci.yml` verifies this behavior on every PR.
- **Do NOT alter `applicationId` (`com.example.paws_music`):** Retaining `com.example.paws_music` for GitHub OTA continuity is governed by [`docs/decisions/ADR-001-APPLICATION-IDENTITY.md`](docs/decisions/ADR-001-APPLICATION-IDENTITY.md).
- **Release tags & signing:** Production releases (`v*` tags) are built and signed exclusively through `.github/workflows/android-release.yml` under the protected `production-release` deployment environment.
