#!/usr/bin/env python3
"""Parse Flutter LCOV coverage reports and enforce minimum line coverage."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
import fnmatch
import json
from pathlib import Path, PurePosixPath
import sys
from typing import Sequence

GENERATED_EXCLUDE_SUFFIXES: tuple[str, ...] = (
    ".g.dart",
    ".freezed.dart",
    ".gr.dart",
    ".mocks.dart",
    ".pb.dart",
    ".pbenum.dart",
    ".pbjson.dart",
    ".gen.dart",
)

_ALLOWED_RECORD_PREFIXES: tuple[str, ...] = (
    "TN:",
    "FN:",
    "FNDA:",
    "FNF:",
    "FNH:",
    "BRDA:",
    "BRF:",
    "BRH:",
)


class LcovValidationError(ValueError):
    """Raised when an LCOV file is missing, empty, or structurally invalid."""


@dataclass(frozen=True)
class FileCoverage:
    """Line coverage counts for a single source file record in LCOV."""

    path: str
    lines_found: int
    lines_hit: int


def _parse_non_negative_int(raw: str, field_name: str, line_no: int) -> int:
    """Parse a non-negative integer field from an LCOV directive."""
    if not raw or not raw.isdigit():
        raise LcovValidationError(
            f"Invalid integer for {field_name} at line {line_no}: {raw!r}"
        )
    return int(raw)


def parse_lcov(text: str) -> list[FileCoverage]:
    """Parse LCOV text into validated FileCoverage records."""
    records: list[FileCoverage] = []
    current_path: str | None = None
    current_lf: int | None = None
    current_lh: int | None = None

    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        line = raw_line.strip()
        if not line:
            continue

        if line.startswith("TN:") and current_path is None:
            continue

        if line.startswith("SF:"):
            if current_path is not None:
                raise LcovValidationError(
                    f"Missing end_of_record before SF at line {line_no}"
                )
            sf_path = line[3:].strip().replace("\\", "/")
            if not sf_path:
                raise LcovValidationError(f"Empty SF path at line {line_no}")
            current_path = sf_path
            current_lf = None
            current_lh = None
            continue

        if current_path is None:
            raise LcovValidationError(
                f"Unexpected LCOV directive outside SF record at line {line_no}: {line!r}"
            )

        if line == "end_of_record":
            if current_lf is None or current_lh is None:
                raise LcovValidationError(
                    f"Record for {current_path!r} missing LF or LH before end_of_record at line {line_no}"
                )
            if current_lh > current_lf:
                raise LcovValidationError(
                    f"Malformed record for {current_path!r}: LH ({current_lh}) > LF ({current_lf})"
                )
            records.append(
                FileCoverage(
                    path=current_path,
                    lines_found=current_lf,
                    lines_hit=current_lh,
                )
            )
            current_path = None
            current_lf = None
            current_lh = None
            continue

        if line.startswith("LF:"):
            if current_lf is not None:
                raise LcovValidationError(
                    f"Duplicate LF directive for {current_path!r} at line {line_no}"
                )
            current_lf = _parse_non_negative_int(line[3:].strip(), "LF", line_no)
            continue

        if line.startswith("LH:"):
            if current_lh is not None:
                raise LcovValidationError(
                    f"Duplicate LH directive for {current_path!r} at line {line_no}"
                )
            current_lh = _parse_non_negative_int(line[3:].strip(), "LH", line_no)
            continue

        if line.startswith("DA:"):
            parts = line[3:].split(",")
            if len(parts) < 2:
                raise LcovValidationError(
                    f"Malformed DA directive at line {line_no}: {line!r}"
                )
            _parse_non_negative_int(parts[0].strip(), "DA line", line_no)
            _parse_non_negative_int(parts[1].strip(), "DA count", line_no)
            continue

        if line.startswith(_ALLOWED_RECORD_PREFIXES):
            continue

        raise LcovValidationError(
            f"Unrecognized LCOV directive at line {line_no}: {line!r}"
        )

    if current_path is not None:
        raise LcovValidationError(
            f"Missing end_of_record at EOF for {current_path!r}"
        )

    if not records:
        raise LcovValidationError("LCOV file contains no coverage records")

    return records


def validate_exclude_patterns(patterns: Sequence[str]) -> list[str]:
    """Ensure --exclude patterns only target generated Dart files."""
    normalized: list[str] = []
    for raw in patterns:
        pattern = raw.strip().replace("\\", "/")
        if not pattern or not pattern.endswith(GENERATED_EXCLUDE_SUFFIXES):
            allowed = ", ".join(GENERATED_EXCLUDE_SUFFIXES)
            raise ValueError(
                f"Invalid --exclude pattern {raw!r}: exclusions are permitted for generated files only ({allowed})"
            )
        normalized.append(pattern)
    return normalized


def _matches_any_exclude(path: str, patterns: Sequence[str]) -> bool:
    """Return True if a normalized POSIX path matches any generated-file glob."""
    if not patterns:
        return False
    basename = PurePosixPath(path).name
    for pattern in patterns:
        if fnmatch.fnmatch(path, pattern) or fnmatch.fnmatch(basename, pattern):
            return True
    return False


def evaluate_coverage(
    lcov_path: Path,
    threshold: float,
    exclude_patterns: Sequence[str] = (),
) -> dict[str, object]:
    """Read, validate, and evaluate an LCOV file against a percentage threshold."""
    if not 0.0 <= threshold <= 100.0:
        raise ValueError(f"Threshold must be between 0 and 100, got {threshold}")

    validated_excludes = validate_exclude_patterns(exclude_patterns)

    if not lcov_path.exists() or not lcov_path.is_file():
        raise LcovValidationError(f"LCOV file not found: {lcov_path}")

    text = lcov_path.read_text(encoding="utf-8")
    records = parse_lcov(text)

    included: list[FileCoverage] = []
    excluded: list[FileCoverage] = []
    for record in records:
        if _matches_any_exclude(record.path, validated_excludes):
            excluded.append(record)
        else:
            included.append(record)

    lines_found = sum(r.lines_found for r in included)
    lines_hit = sum(r.lines_hit for r in included)
    if lines_found == 0:
        raise LcovValidationError("Total instrumented lines (LF) is 0")

    excluded_lf = sum(r.lines_found for r in excluded)
    excluded_lh = sum(r.lines_hit for r in excluded)

    coverage_pct = (lines_hit / lines_found) * 100.0
    passed = coverage_pct >= threshold

    return {
        "status": "pass" if passed else "fail",
        "lcov_path": lcov_path.as_posix(),
        "threshold_percent": round(threshold, 2),
        "coverage_percent": round(coverage_pct, 2),
        "lines_hit": lines_hit,
        "lines_found": lines_found,
        "files_included": len(included),
        "files_excluded": len(excluded),
        "excluded_lines_hit": excluded_lh,
        "excluded_lines_found": excluded_lf,
        "exclude_patterns": validated_excludes,
    }


def build_parser() -> argparse.ArgumentParser:
    """Create the CLI argument parser for coverage enforcement."""
    parser = argparse.ArgumentParser(
        description="Validate Flutter coverage/lcov.info and enforce line coverage threshold."
    )
    parser.add_argument(
        "--lcov",
        default="coverage/lcov.info",
        help="Path to the LCOV file (default: coverage/lcov.info).",
    )
    parser.add_argument(
        "--threshold",
        type=float,
        default=60.0,
        help="Minimum required line coverage percentage 0-100 (default: 60.0).",
    )
    parser.add_argument(
        "--exclude",
        action="append",
        default=[],
        help="Optional glob pattern for generated files only (e.g. '*.g.dart').",
    )
    parser.add_argument(
        "--json-out",
        default=None,
        help="Optional path to write the JSON evaluation report.",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    """CLI entrypoint returning 0 on pass and 1 on validation or threshold failure."""
    args = build_parser().parse_args(argv)
    lcov_path = Path(args.lcov)

    try:
        report = evaluate_coverage(
            lcov_path=lcov_path,
            threshold=args.threshold,
            exclude_patterns=args.exclude,
        )
    except (LcovValidationError, ValueError, OSError) as exc:
        error_payload = {
            "status": "error",
            "lcov_path": lcov_path.as_posix(),
            "threshold_percent": args.threshold,
            "error": str(exc),
        }
        if args.json_out:
            out_path = Path(args.json_out)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(json.dumps(error_payload, indent=2) + "\n", encoding="utf-8")
        print(f"ERROR: {exc}", file=sys.stderr)
        print(json.dumps(error_payload, indent=2))
        return 1

    if args.json_out:
        out_path = Path(args.json_out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

    status_label = "PASS" if report["status"] == "pass" else "FAIL"
    print(
        f"{status_label}: Flutter line coverage {report['lines_hit']}/{report['lines_found']} "
        f"({report['coverage_percent']:.2f}%) vs threshold {report['threshold_percent']:.2f}% "
        f"[files: {report['files_included']} included, {report['files_excluded']} excluded]"
    )
    print(json.dumps(report, indent=2))

    return 0 if report["status"] == "pass" else 1


if __name__ == "__main__":
    raise SystemExit(main())
