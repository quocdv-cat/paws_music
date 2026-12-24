#!/usr/bin/env python3
"""Enforce the strict Production Documentation allowlist and link integrity."""

from __future__ import annotations

import argparse
from pathlib import Path, PurePosixPath
import re
import subprocess
import sys
from typing import Iterable

ALLOWED_DOC_PATHS: frozenset[str] = frozenset(
    {
        "README.md",
        "CHANGELOG.md",
        "CONTRIBUTING.md",
        "docs/IN_APP_UPDATE_GUIDE.md",
        "docs/decisions/ADR-001-APPLICATION-IDENTITY.md",
        "docs/decisions/ADR-002-DEPENDENCY-TOOLCHAIN-STRATEGY.md",
    }
)

ALLOWED_NON_DOC_PATHS: frozenset[str] = frozenset(
    {
        # Android Gradle Plugin requires Baseline Profiles at this exact .txt path.
        "android/app/src/main/baseline-prof.txt",
    }
)

DOC_EXTENSIONS: frozenset[str] = frozenset(
    {
        ".md",
        ".markdown",
        ".mdx",
        ".txt",
        ".rst",
        ".adoc",
        ".asciidoc",
        ".pdf",
        ".doc",
        ".docx",
        ".rtf",
        ".odt",
        ".org",
    }
)

FORBIDDEN_DIR_SEGMENTS: frozenset[str] = frozenset(
    {
        "audits",
        "audit",
        "remediation",
        "production-readiness",
        "phase-reports",
        "evidence",
        "reports",
        ".agents",
        "graphify-out",
    }
)

_ZERO_SHA = "0" * 40
_FENCE_RE = re.compile(r"```.*?```", re.DOTALL)
_INLINE_CODE_RE = re.compile(r"`[^`\n]+`")
_LINK_RE = re.compile(r"(?<!!)\[[^\]]*\]\(([^)]+)\)")


def normalize_repo_path(raw_path: str) -> str:
    """Normalize a repository-relative path to POSIX forward slashes."""
    normalized = raw_path.strip().replace("\\", "/")
    while normalized.startswith("./"):
        normalized = normalized[2:]
    return normalized


def check_paths(paths: Iterable[str]) -> list[str]:
    """Validate candidate repository paths against the Production Documentation policy."""
    violations: list[str] = []
    for raw in paths:
        path = normalize_repo_path(raw)
        if not path:
            continue
        posix = PurePosixPath(path)
        parts = posix.parts
        dir_parts_lower = {segment.lower() for segment in parts[:-1]}

        if parts and parts[0].lower() in {"docs", "doc"} and path not in ALLOWED_DOC_PATHS:
            violations.append(
                f"Disallowed file inside docs directory: {path} "
                "(only allowlisted Production Documentation files are permitted under docs/)"
            )
            continue

        forbidden_hits = sorted(dir_parts_lower & FORBIDDEN_DIR_SEGMENTS)
        if forbidden_hits:
            violations.append(
                f"Forbidden directory segment(s) {forbidden_hits} in path: {path}"
            )
            continue

        suffix = posix.suffix.lower()
        if (
            suffix in DOC_EXTENSIONS
            and path not in ALLOWED_DOC_PATHS
            and path not in ALLOWED_NON_DOC_PATHS
        ):
            violations.append(
                f"Unapproved documentation file ({suffix}): {path} "
                "(only the 6 allowlisted Production Documentation files are permitted)"
            )

    return violations


def _strip_code_spans(markdown_text: str) -> str:
    """Remove fenced code blocks and inline code spans before scanning links."""
    without_fences = _FENCE_RE.sub("", markdown_text)
    return _INLINE_CODE_RE.sub("", without_fences)


def _extract_link_target(raw_target: str) -> str:
    """Normalize a Markdown link destination, stripping optional title and angle brackets."""
    target = raw_target.strip()
    if target.startswith("<") and ">" in target:
        target = target[1 : target.index(">")].strip()
    else:
        # Strip optional title (`path "title"` or `path 'title'`)
        for sep in (' "', " '"):
            if sep in target:
                target = target[: target.index(sep)].strip()
    return target


def check_markdown_links(
    repo_root: Path,
    doc_paths: Iterable[str] = ALLOWED_DOC_PATHS,
) -> list[str]:
    """Verify all relative Markdown links inside allowlisted docs resolve inside the repo."""
    errors: list[str] = []
    resolved_root = repo_root.resolve()

    for raw_doc in sorted(doc_paths):
        doc_rel = normalize_repo_path(raw_doc)
        doc_file = resolved_root / doc_rel
        if not doc_file.is_file():
            errors.append(f"Allowlisted Production Documentation file is missing: {doc_rel}")
            continue

        text = doc_file.read_text(encoding="utf-8")
        cleaned = _strip_code_spans(text)
        for match in _LINK_RE.finditer(cleaned):
            target = _extract_link_target(match.group(1))
            if not target or target.startswith("#"):
                continue
            lower_target = target.lower()
            if lower_target.startswith(("http://", "https://", "mailto:", "tel:")):
                continue

            path_part = target.split("#", 1)[0].split("?", 1)[0].strip()
            if not path_part:
                continue

            candidate = (doc_file.parent / path_part).resolve()
            try:
                rel_candidate = candidate.relative_to(resolved_root)
            except ValueError:
                errors.append(
                    f"Broken link in {doc_rel}: '{target}' escapes repository root"
                )
                continue

            rel_posix = rel_candidate.as_posix()
            if any(
                seg.lower() in FORBIDDEN_DIR_SEGMENTS
                for seg in PurePosixPath(rel_posix).parts[:-1]
            ):
                errors.append(
                    f"Forbidden link target in {doc_rel}: '{target}' -> {rel_posix}"
                )
                continue

            if not candidate.exists():
                errors.append(
                    f"Broken link in {doc_rel}: '{target}' (resolved {rel_posix} does not exist)"
                )

    return errors


def _run_git(repo_root: Path, args: list[str]) -> bytes:
    """Execute a git subcommand and return raw stdout bytes."""
    proc = subprocess.run(
        ["git", *args],
        cwd=repo_root,
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        stderr = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"git {' '.join(args)} failed (exit {proc.returncode}): {stderr}")
    return proc.stdout


def _split_nul_paths(raw: bytes) -> list[str]:
    """Decode NUL-delimited git path output."""
    if not raw:
        return []
    return [
        entry.decode("utf-8", errors="surrogateescape")
        for entry in raw.split(b"\x00")
        if entry
    ]


def collect_repo_paths(repo_root: Path) -> list[str]:
    """List all git-tracked paths in the repository."""
    return _split_nul_paths(_run_git(repo_root, ["ls-files", "-z"]))


def collect_staged_paths(repo_root: Path) -> list[str]:
    """List all staged added/copied/modified/renamed paths."""
    return _split_nul_paths(
        _run_git(
            repo_root,
            ["diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z"],
        )
    )


def collect_push_trees(
    repo_root: Path,
    stdin_lines: list[str] | None = None,
) -> list[tuple[str, list[str]]]:
    """Collect full file lists for every commit ref being pushed."""
    if stdin_lines is None:
        if sys.stdin is not None and not sys.stdin.isatty():
            stdin_lines = sys.stdin.read().splitlines()
        else:
            stdin_lines = []

    trees: list[tuple[str, list[str]]] = []
    for line in stdin_lines:
        stripped = line.strip()
        if not stripped:
            continue
        parts = stripped.split()
        if len(parts) < 2:
            continue
        local_ref, local_sha = parts[0], parts[1]
        if local_sha == _ZERO_SHA:
            # Branch/tag deletion has no tree to validate.
            continue
        paths = _split_nul_paths(
            _run_git(repo_root, ["ls-tree", "-r", "--name-only", "-z", local_sha])
        )
        trees.append((f"{local_ref}@{local_sha[:12]}", paths))

    if not trees and not stdin_lines:
        paths = _split_nul_paths(
            _run_git(repo_root, ["ls-tree", "-r", "--name-only", "-z", "HEAD"])
        )
        trees.append(("HEAD", paths))

    return trees


def _parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Enforce the Paws Music Production Documentation allowlist."
    )
    parser.add_argument(
        "--mode",
        choices=("repo", "staged", "push"),
        default="repo",
        help="Inspection scope: tracked repo, staged index changes, or pre-push commit trees.",
    )
    parser.add_argument(
        "--check-links",
        action="store_true",
        help="Also verify all relative Markdown links inside the allowlisted Production Docs.",
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path.cwd(),
        help="Repository root directory (defaults to current working directory).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = _parse_args(argv)
    repo_root = args.repo_root.resolve()
    violations: list[str] = []

    try:
        if args.mode == "repo":
            paths = collect_repo_paths(repo_root)
            violations.extend(check_paths(paths))
        elif args.mode == "staged":
            paths = collect_staged_paths(repo_root)
            violations.extend(check_paths(paths))
        elif args.mode == "push":
            for label, paths in collect_push_trees(repo_root):
                for item in check_paths(paths):
                    violations.append(f"[{label}] {item}")
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    if args.check_links:
        violations.extend(check_markdown_links(repo_root, ALLOWED_DOC_PATHS))

    if violations:
        print(
            "FAIL: Production Documentation Policy violation(s) detected:",
            file=sys.stderr,
        )
        for violation in violations:
            print(f"  - {violation}", file=sys.stderr)
        print(
            "\nOnly these 6 Production Documentation files are allowed (see CONTRIBUTING.md):",
            file=sys.stderr,
        )
        for allowed in sorted(ALLOWED_DOC_PATHS):
            print(f"  * {allowed}", file=sys.stderr)
        return 1

    print(
        f"PASS: Production Documentation Policy verified (mode={args.mode}, "
        f"allowlist={len(ALLOWED_DOC_PATHS)}, check_links={args.check_links})."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
