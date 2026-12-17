#!/usr/bin/env python3
"""Install versioned .githooks/pre-commit and .githooks/pre-push into .git/hooks/."""

from __future__ import annotations

import os
from pathlib import Path
import stat
import subprocess
import sys

MANAGED_HOOKS: tuple[str, ...] = ("pre-commit", "pre-push")


def _resolve_git_hooks_dir(repo_root: Path) -> Path:
    proc = subprocess.run(
        ["git", "rev-parse", "--git-path", "hooks"],
        cwd=repo_root,
        capture_output=True,
        text=True,
        check=True,
    )
    hooks_path = Path(proc.stdout.strip())
    if not hooks_path.is_absolute():
        hooks_path = (repo_root / hooks_path).resolve()
    return hooks_path


def install_hooks(repo_root: Path) -> list[Path]:
    """Copy managed hooks with LF line endings without touching other existing hooks."""
    source_dir = repo_root / ".githooks"
    if not source_dir.is_dir():
        raise FileNotFoundError(f"Missing .githooks directory under {repo_root}")

    hooks_dir = _resolve_git_hooks_dir(repo_root)
    hooks_dir.mkdir(parents=True, exist_ok=True)

    installed: list[Path] = []
    for hook_name in MANAGED_HOOKS:
        src = source_dir / hook_name
        if not src.is_file():
            raise FileNotFoundError(f"Missing managed hook script: {src}")
        content = src.read_bytes().replace(b"\r\n", b"\n")
        dest = hooks_dir / hook_name
        dest.write_bytes(content)
        if os.name != "nt":
            mode = dest.stat().st_mode
            dest.chmod(mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        installed.append(dest)
    return installed


def main() -> int:
    repo_root = Path(__file__).resolve().parents[2]
    installed = install_hooks(repo_root)
    for path in installed:
        print(f"Installed hook: {path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
