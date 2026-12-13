# Workstream 2 — CI Coverage Enforcement Report

- **Date:** `2026-12-12`
- **Branch:** `hardening/coverage-enforcement` *(branched from `origin/hardening/documentation-reconciliation` `33b67221c1856879d42158bd549ba27ac43de456`; `origin/main` `2333db588afea931f3d6588bde873e3b0d0ea5ca`)*
- **Target Version:** `1.8.5+17`
- **Related Finding:** `PROD-13` (Phase E — remains **`FIXED_PENDING_TEST`** because `integration_test/app_smoke_test.dart` is still excluded from headless CI)

---

## 1. Baseline Coverage Measurement (`coverage/lcov.info`)

Measured locally on `origin/main` (`2333db5`) and re-run on `hardening/coverage-enforcement` using `flutter test --no-pub --coverage` (`372/372` Dart unit & widget tests passing across `39` test files; branch re-run produced `15,137 / 22,673 = 66.76%` raw, `14,681 / 20,832 = 70.47%` excl. `*.g.dart`; table below details the Phase 0 `2333db5` subsystem snapshot):

| Scope / Subsystem | Files | Hit Lines (`LH`) | Found Lines (`LF`) | Line Coverage | Notes |
| :--- | :---: | :---: | :---: | :---: | :--- |
| **Raw Total (`coverage/lcov.info`)** | `99` | `15,133` | `22,673` | **`66.74%`** | `lib/main.dart` is not instrumented by host tests; Linux CI `#48951744880` reported `15,138/22,673` (`66.8%`) |
| **Generated `*.g.dart` (`app_database.g.dart`)** | `1` | `456` | `1,841` | `24.77%` | Drift generated database code |
| **Non-Generated Total (excl. `*.g.dart`)** | `98` | `14,677` | `20,832` | **`70.45%`** | Verified via `--exclude "*.g.dart"` |
| `lib/features/` | `0` | — | — | `N/A` | Repo uses `screens/`, `providers/`, `repositories/`, `widgets/`, `models/` |
| `lib/core/` (raw / non-gen) | `36` / `35` | `6,638` / `6,182` | `9,934` / `8,093` | `66.82%` / `76.39%` | Core services, DB, routes, theme, l10n, animation |
| OTA (`lib/core/services/update/` / + `update_provider.dart`) | `4` / `5` | `538` / `623` | `702` / `824` | `76.64%` / `75.61%` | `android_update_bridge.dart` `3/33` (method-channel wrapper) |
| DB & Repositories (raw / non-gen) | `13` / `12` | `1,907` / `1,451` | `3,579` / `1,738` | `53.28%` / `83.49%` | `app_database.dart` `54/103`; `lib/repositories/` `1,397/1,635` (`85.44%`) |
| Audio Engine (`lib/core/services/audio/`) | `8` | `2,425` | `3,098` | `78.28%` | Backed by `JustAudioTestMock` & channel mocks |
| YTM (`lib/core/services/youtube/` / + `online_music_provider.dart`) | `5` / `6` | `1,165` / `1,237` | `1,667` / `1,836` | `69.89%` / `67.37%` | Mocked InnerTube/HTTP fixtures |
| Offline Downloads (`youtube_music_service`, `youtube_backend`, `online_music_provider`, `song_repository`) | `4` | `1,132` | `1,627` | `69.58%` | `youtube_music_service.dart` `409/631`, `youtube_backend.dart` `147/256`, `online_music_provider.dart` `72/169`, `song_repository.dart` `504/571` |
| `lib/screens/` | `25` | `4,908` | `8,316` | `59.02%` | Largest UI surface (`add_song_to_playlist_sheet.dart` `0/76`, `explore_screen.dart` `62/297`, `home_screen.dart` `131/403`, `settings_screen.dart` `327/996`) |
| `lib/providers/` | `11` | `764` | `1,060` | `72.08%` | Riverpod 3 state layer |
| `lib/widgets/` | `14` | `1,285` | `1,525` | `84.26%` | Shared UI components |
| `lib/models/` | `1` | `117` | `117` | `100.00%` | `Song` domain model |
| `lib/app.dart` | `1` | `24` | `86` | `27.91%` | App root bootstrap & `queueSongHydrator` |

---

## 2. Threshold Policy & Ratchet Ladder

Because the real raw baseline (`66.74%`, and `70.45%` excluding `*.g.dart`) already exceeds the initial `60%` gate, Workstream 2 enforces an explicit **`>= 60.0%` raw line-coverage gate** in CI without excluding generated files:

| Stage | Target Threshold | Scope | Status & Entry Criteria |
| :---: | :---: | :--- | :--- |
| **Stage 1 (Current)** | **`>= 60.0%`** | Raw `coverage/lcov.info` (`99` files, incl. `app_database.g.dart`) | **ENFORCED NOW** in `.github/workflows/android-ci.yml` (`66.74%` raw passes with `+6.74%` margin) |
| **Stage 2 (Subsequent)** | **`>= 70.0%`** | Raw `coverage/lcov.info` (or `>= 72.0%` excl. `*.g.dart`) | **PLANNED** — raise `lib/screens/` (`59.02%`) and `lib/app.dart` (`27.91%`) widget/bootstrap coverage |
| **Stage 3 (Long-Term)** | **`>= 80.0%`** | Raw `coverage/lcov.info` | **PLANNED** — requires comprehensive screen, provider, and error-path coverage across all UI modules |

---

## 3. Implementation Summary

1. **Coverage Enforcement Script ([`scripts/ci/check_coverage.py`](../../scripts/ci/check_coverage.py)):**
   - CLI options: `--lcov` (default `coverage/lcov.info`), `--threshold` (default `60.0`, validated `0..100`), `--exclude` (repeatable glob patterns restricted strictly to generated Dart files: `.g.dart`, `.freezed.dart`, `.gr.dart`, `.mocks.dart`, `.pb.dart`, `.pbenum.dart`, `.pbjson.dart`, `.gen.dart`), and `--json-out`.
   - Fails non-zero on missing file, empty file / zero `LF`, malformed LCOV (`LH > LF`, invalid/negative integers in `LF`/`LH`/`DA`, missing `end_of_record` at EOF or before next `SF:`, duplicate/missing `LF`/`LH`, unrecognized directives), non-generated `--exclude` patterns, or coverage below `--threshold`.
   - Prints a human-readable summary plus structured JSON to stdout (and writes `--json-out` when supplied).
2. **Unit Tests ([`scripts/ci/test_check_coverage.py`](../../scripts/ci/test_check_coverage.py)):**
   - `8` `unittest` cases covering passing threshold + `--json-out`, failing below threshold, missing LCOV file, zero-`LF` and empty LCOV, malformed LCOV (`LH > LF`, invalid integers in `LF`/`DA`, missing `end_of_record` at EOF and nested `SF:`), and generated-only `--exclude` enforcement.
3. **CI Workflow ([`.github/workflows/android-ci.yml`](../../.github/workflows/android-ci.yml)):**
   - Runs `python3 -m unittest discover -s scripts/ci -p "test_*.py" -v` before coverage execution.
   - Runs `flutter test --no-pub --coverage`.
   - Runs `python3 scripts/ci/check_coverage.py --lcov coverage/lcov.info --threshold 60 --json-out coverage/coverage-summary.json`.
   - Uploads `coverage/lcov.info` (`flutter-coverage-lcov`, `retention-days: 14`) with `if: ${{ !cancelled() }}` and `if-no-files-found: warn`.
   - Keeps coverage steps separate from `Build Debug APK without release credentials` (`flutter build apk --debug --no-pub`) and `Run Android :app debug unit tests` (`./gradlew :app:testDebugUnitTest`).
4. **Governance & Changelog Sync:**
   - Updated [`FINDINGS_REGISTER.md`](../audits/remediation/FINDINGS_REGISTER.md) (`PROD-13` remains `FIXED_PENDING_TEST` pending CI `integration_test`), [`MASTER_REMEDIATION_ROADMAP.md`](../audits/remediation/MASTER_REMEDIATION_ROADMAP.md), [`REGRESSION_TEST_MATRIX.md`](../audits/remediation/REGRESSION_TEST_MATRIX.md) (`REG-PRF-01` + Section 4), [`RELEASE_ACCEPTANCE_CHECKLIST.md`](../audits/remediation/RELEASE_ACCEPTANCE_CHECKLIST.md), [`docs/audits/README.md`](../audits/README.md), and [`CHANGELOG.md`](../../CHANGELOG.md).

---

## 4. Local Verification Results (`hardening/coverage-enforcement`)

- `flutter analyze --no-pub`: `No issues found!`.
- `flutter test --no-pub --coverage`: `372/372` PASS (`15,137 / 22,673 = 66.76%` raw on `hardening/coverage-enforcement`).
- `python -m unittest discover -s scripts/ci -p "test_*.py" -v`: `Ran 8 tests ... OK`.
- `python scripts/ci/check_coverage.py --lcov coverage/lcov.info --threshold 60 --json-out coverage/coverage-summary.json`: `PASS: Flutter line coverage 15137/22673 (66.76%) vs threshold 60.00% [files: 99 included, 0 excluded]`.
- `python scripts/ci/check_coverage.py --lcov coverage/lcov.info --threshold 60 --exclude "*.g.dart"`: `PASS: Flutter line coverage 14681/20832 (70.47%) vs threshold 60.00% [files: 98 included, 1 excluded]`.
- `:app:testDebugUnitTest` (Gradle 9.7.1): `BUILD SUCCESSFUL`.
- `flutter build apk --debug --no-pub`: `Built build\app\outputs\flutter-apk\app-debug.apk`.
- Relative markdown link check across all `.md` files: `158` relative links, `0` broken.
