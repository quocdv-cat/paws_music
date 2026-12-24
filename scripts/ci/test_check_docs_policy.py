#!/usr/bin/env python3
"""Unit and integration tests for scripts/ci/check_docs_policy.py."""

from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_docs_policy  # noqa: E402


SCRIPT_PATH = Path(__file__).resolve().parent / "check_docs_policy.py"


def _git(cwd: Path, *args: str, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env.setdefault("GIT_AUTHOR_NAME", "Test User")
    env.setdefault("GIT_AUTHOR_EMAIL", "test@example.com")
    env.setdefault("GIT_COMMITTER_NAME", "Test User")
    env.setdefault("GIT_COMMITTER_EMAIL", "test@example.com")
    return subprocess.run(
        ["git", *args],
        cwd=cwd,
        input=input_text,
        capture_output=True,
        text=True,
        check=False,
        env=env,
    )


def _seed_allowed_docs(repo_dir: Path) -> None:
    for rel in check_docs_policy.ALLOWED_DOC_PATHS:
        target = repo_dir / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(f"# {rel}\n", encoding="utf-8")


class CheckDocsPolicyUnitTests(unittest.TestCase):
    """Covers allowlist, extension blocking, forbidden directories, and Markdown link validation."""

    def test_allows_only_six_production_docs_and_normal_source_files(self) -> None:
        valid_paths = [
            *sorted(check_docs_policy.ALLOWED_DOC_PATHS),
            "lib/main.dart",
            "lib/core/services/diagnostics/crash_reporter.dart",
            "test/audit_regression_test.dart",
            "test/comprehensive_audit_test.dart",
            "test/gate1_queue_cleanup_test.dart",
            "update/manifest.json",
            "android/app/proguard-rules.pro",
            "android/app/src/main/baseline-prof.txt",
            ".githooks/pre-commit",
            ".githooks/pre-push",
            "scripts/ci/check_docs_policy.py",
        ]
        self.assertEqual(check_docs_policy.check_paths(valid_paths), [])

    def test_rejects_unapproved_doc_extensions_and_case_variants(self) -> None:
        bad_paths = [
            "NOTES.md",
            "readme.md",
            "lib/README.md",
            "docs/decisions/ADR-003-NEW.md",
            "TODO.txt",
            "summary.pdf",
            "guide.rst",
            "draft.DOCX",
        ]
        violations = check_docs_policy.check_paths(bad_paths)
        self.assertEqual(len(violations), len(bad_paths))

    def test_rejects_any_file_under_docs_or_forbidden_directories(self) -> None:
        bad_paths = [
            "docs/random.json",
            "docs/production-readiness/FINAL_PRODUCTION_READINESS_AUDIT.md",
            "docs/production-readiness/evidence/gate1/security-review.json",
            "docs/audits/README.md",
            "audits/notes.json",
            "remediation/plan.yaml",
            ".agents/rules/graphify.md",
            "graphify-out/graph.json",
        ]
        violations = check_docs_policy.check_paths(bad_paths)
        self.assertEqual(len(violations), len(bad_paths))

    def test_markdown_link_checker_accepts_valid_links_and_ignores_code_blocks(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo_dir = Path(tmp)
            _seed_allowed_docs(repo_dir)
            (repo_dir / "pubspec.yaml").write_text("name: paws_music\n", encoding="utf-8")
            (repo_dir / "README.md").write_text(
                "\n".join(
                    [
                        "See [Guide](docs/IN_APP_UPDATE_GUIDE.md#1-current-ota-architecture-stage-2-active).",
                        "See [Pubspec](pubspec.yaml) and [GitHub](https://github.com/quocdv-cat/paws_music).",
                        "```markdown",
                        "[Ignored Broken Link](docs/audits/README.md)",
                        "```",
                        "Inline `[Also Ignored](nonexistent.md)`.",
                    ]
                ),
                encoding="utf-8",
            )
            (repo_dir / "docs/IN_APP_UPDATE_GUIDE.md").write_text(
                "See [ADR-001](decisions/ADR-001-APPLICATION-IDENTITY.md).\n",
                encoding="utf-8",
            )

            self.assertEqual(check_docs_policy.check_markdown_links(repo_dir), [])

    def test_markdown_link_checker_rejects_broken_or_escaped_links(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo_dir = Path(tmp)
            _seed_allowed_docs(repo_dir)
            (repo_dir / "README.md").write_text(
                "[Broken](docs/MISSING.md)\n[Escape](../outside.md)\n",
                encoding="utf-8",
            )
            errors = check_docs_policy.check_markdown_links(repo_dir)
            self.assertEqual(len(errors), 2)


class CheckDocsPolicyGitCliTests(unittest.TestCase):
    """End-to-end CLI tests against temporary Git repositories."""

    def _init_repo(self, repo_dir: Path) -> None:
        proc = _git(repo_dir, "init")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        _seed_allowed_docs(repo_dir)
        (repo_dir / "lib").mkdir(parents=True, exist_ok=True)
        (repo_dir / "lib/main.dart").write_text("void main() {}\n", encoding="utf-8")
        proc = _git(repo_dir, "add", ".")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        proc = _git(repo_dir, "commit", "-m", "init")
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def _run_cli(
        self,
        repo_dir: Path,
        *args: str,
        stdin_text: str | None = None,
    ) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT_PATH), "--repo-root", str(repo_dir), *args],
            input=stdin_text,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_repo_mode_passes_clean_and_fails_on_disallowed_doc(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo_dir = Path(tmp)
            self._init_repo(repo_dir)

            ok = self._run_cli(repo_dir, "--mode", "repo", "--check-links")
            self.assertEqual(ok.returncode, 0, ok.stderr)
            self.assertIn("PASS:", ok.stdout)

            bad = repo_dir / "docs/audits/REPORT.md"
            bad.parent.mkdir(parents=True, exist_ok=True)
            bad.write_text("# Audit\n", encoding="utf-8")
            _git(repo_dir, "add", "docs/audits/REPORT.md")

            staged_fail = self._run_cli(repo_dir, "--mode", "staged")
            self.assertEqual(staged_fail.returncode, 1)
            self.assertIn("docs/audits/REPORT.md", staged_fail.stderr)

            _git(repo_dir, "commit", "-m", "add bad audit doc")
            repo_fail = self._run_cli(repo_dir, "--mode", "repo")
            self.assertEqual(repo_fail.returncode, 1)

    def test_push_mode_blocks_commit_with_disallowed_doc_and_allows_deletions(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo_dir = Path(tmp)
            self._init_repo(repo_dir)
            clean_sha = _git(repo_dir, "rev-parse", "HEAD").stdout.strip()

            bad = repo_dir / "EXTRA_NOTES.md"
            bad.write_text("# Unauthorized\n", encoding="utf-8")
            _git(repo_dir, "add", "EXTRA_NOTES.md")
            _git(repo_dir, "commit", "-m", "bypass pre-commit")
            bad_sha = _git(repo_dir, "rev-parse", "HEAD").stdout.strip()

            ok_push = self._run_cli(
                repo_dir,
                "--mode",
                "push",
                stdin_text=f"refs/heads/main {clean_sha} refs/heads/main {'0' * 40}\n",
            )
            self.assertEqual(ok_push.returncode, 0, ok_push.stderr)

            bad_push = self._run_cli(
                repo_dir,
                "--mode",
                "push",
                stdin_text=f"refs/heads/feature {bad_sha} refs/heads/feature {'0' * 40}\n",
            )
            self.assertEqual(bad_push.returncode, 1)
            self.assertIn("EXTRA_NOTES.md", bad_push.stderr)

            delete_push = self._run_cli(
                repo_dir,
                "--mode",
                "push",
                stdin_text=f"(delete) {'0' * 40} refs/heads/old {bad_sha}\n",
            )
            self.assertEqual(delete_push.returncode, 0, delete_push.stderr)


if __name__ == "__main__":
    unittest.main()
