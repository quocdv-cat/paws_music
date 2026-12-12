#!/usr/bin/env python3
"""Unit tests for scripts/ci/check_coverage.py."""

from __future__ import annotations

import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import check_coverage  # noqa: E402


SCRIPT_PATH = Path(__file__).resolve().parent / "check_coverage.py"


class CheckCoverageTests(unittest.TestCase):
    """Covers passing/failing thresholds, exclusions, and malformed LCOV handling."""

    def _write_lcov(self, directory: Path, content: str, name: str = "lcov.info") -> Path:
        path = directory / name
        path.write_text(content, encoding="utf-8")
        return path

    def _run_cli(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT_PATH), *args],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_passes_when_coverage_meets_threshold_and_writes_json(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            lcov = self._write_lcov(
                tmp_dir,
                "SF:lib/core/service.dart\nDA:1,1\nDA:2,1\nDA:3,0\nLF:10\nLH:7\nend_of_record\n",
            )
            json_out = tmp_dir / "out" / "coverage.json"

            proc = self._run_cli(
                "--lcov",
                str(lcov),
                "--threshold",
                "60",
                "--json-out",
                str(json_out),
            )

            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("PASS: Flutter line coverage 7/10 (70.00%)", proc.stdout)
            payload = json.loads(json_out.read_text(encoding="utf-8"))
            self.assertEqual(payload["status"], "pass")
            self.assertEqual(payload["lines_hit"], 7)
            self.assertEqual(payload["lines_found"], 10)
            self.assertEqual(payload["coverage_percent"], 70.0)
            self.assertEqual(payload["threshold_percent"], 60.0)

    def test_fails_when_coverage_below_threshold(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            lcov = self._write_lcov(
                tmp_dir,
                "SF:lib/core/service.dart\nLF:100\nLH:59\nend_of_record\n",
            )
            json_out = tmp_dir / "result.json"

            proc = self._run_cli(
                "--lcov",
                str(lcov),
                "--threshold",
                "60",
                "--json-out",
                str(json_out),
            )

            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("FAIL: Flutter line coverage 59/100 (59.00%)", proc.stdout)
            payload = json.loads(json_out.read_text(encoding="utf-8"))
            self.assertEqual(payload["status"], "fail")
            self.assertEqual(payload["coverage_percent"], 59.0)

    def test_fails_on_missing_lcov_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            missing = Path(tmp) / "does_not_exist.info"
            proc = self._run_cli("--lcov", str(missing), "--threshold", "60")

            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("LCOV file not found", proc.stderr)

    def test_fails_on_zero_lf_and_empty_lcov(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            zero_lf = self._write_lcov(
                tmp_dir,
                "SF:lib/empty.dart\nLF:0\nLH:0\nend_of_record\n",
                "zero.info",
            )
            empty = self._write_lcov(tmp_dir, "", "empty.info")

            proc_zero = self._run_cli("--lcov", str(zero_lf), "--threshold", "60")
            proc_empty = self._run_cli("--lcov", str(empty), "--threshold", "60")

            self.assertNotEqual(proc_zero.returncode, 0)
            self.assertIn("Total instrumented lines (LF) is 0", proc_zero.stderr)
            self.assertNotEqual(proc_empty.returncode, 0)
            self.assertIn("no coverage records", proc_empty.stderr)

    def test_fails_on_malformed_lcov_lh_greater_than_lf(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            lcov = self._write_lcov(
                Path(tmp),
                "SF:lib/bad.dart\nLF:5\nLH:6\nend_of_record\n",
            )
            with self.assertRaises(check_coverage.LcovValidationError):
                check_coverage.evaluate_coverage(lcov, 60.0)

            proc = self._run_cli("--lcov", str(lcov), "--threshold", "60")
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("LH (6) > LF (5)", proc.stderr)

    def test_fails_on_malformed_lcov_invalid_integers(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            bad_lf = self._write_lcov(
                tmp_dir,
                "SF:lib/bad_int.dart\nLF:abc\nLH:1\nend_of_record\n",
                "bad_lf.info",
            )
            bad_da = self._write_lcov(
                tmp_dir,
                "SF:lib/bad_da.dart\nDA:10,xyz\nLF:1\nLH:1\nend_of_record\n",
                "bad_da.info",
            )

            self.assertNotEqual(
                self._run_cli("--lcov", str(bad_lf), "--threshold", "60").returncode,
                0,
            )
            self.assertNotEqual(
                self._run_cli("--lcov", str(bad_da), "--threshold", "60").returncode,
                0,
            )

    def test_fails_on_malformed_lcov_missing_end_of_record(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            eof_missing = self._write_lcov(
                tmp_dir,
                "SF:lib/unclosed.dart\nLF:10\nLH:8\n",
                "eof.info",
            )
            nested_sf = self._write_lcov(
                tmp_dir,
                "SF:lib/first.dart\nLF:10\nLH:8\nSF:lib/second.dart\nLF:5\nLH:5\nend_of_record\n",
                "nested.info",
            )

            proc_eof = self._run_cli("--lcov", str(eof_missing), "--threshold", "60")
            proc_nested = self._run_cli("--lcov", str(nested_sf), "--threshold", "60")

            self.assertNotEqual(proc_eof.returncode, 0)
            self.assertIn("Missing end_of_record", proc_eof.stderr)
            self.assertNotEqual(proc_nested.returncode, 0)
            self.assertIn("Missing end_of_record", proc_nested.stderr)

    def test_exclude_generated_files_only(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            lcov = self._write_lcov(
                Path(tmp),
                "SF:lib\\core\\db.dart\nLF:10\nLH:8\nend_of_record\n"
                "SF:lib\\core\\db.g.dart\nLF:90\nLH:10\nend_of_record\n",
            )
            report = check_coverage.evaluate_coverage(
                lcov,
                threshold=75.0,
                exclude_patterns=["*.g.dart"],
            )
            self.assertEqual(report["status"], "pass")
            self.assertEqual(report["lines_hit"], 8)
            self.assertEqual(report["lines_found"], 10)
            self.assertEqual(report["files_included"], 1)
            self.assertEqual(report["files_excluded"], 1)

            with self.assertRaises(ValueError):
                check_coverage.evaluate_coverage(
                    lcov,
                    threshold=60.0,
                    exclude_patterns=["lib/core/db.dart"],
                )


if __name__ == "__main__":
    unittest.main()
