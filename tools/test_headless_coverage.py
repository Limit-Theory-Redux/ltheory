"""Unit tests for tools/headless-coverage.py."""

from __future__ import annotations

import json
import subprocess
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT = REPO_ROOT / "tools" / "headless-coverage.py"


class TestHeadlessCoverage(unittest.TestCase):
    def _run(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(SCRIPT), *args],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
            check=False,
        )

    def test_json_output_and_min_coverage_pass(self) -> None:
        proc = self._run("--json", "--min-coverage", "1.0")
        self.assertEqual(proc.returncode, 0, proc.stderr)
        data = json.loads(proc.stdout)
        self.assertGreater(data["total_modules"], 0)
        self.assertGreater(data["total_covered"], 0)
        self.assertGreaterEqual(data["coverage_pct"], 1.0)
        self.assertEqual(data["min_coverage"], 1.0)
        self.assertTrue(data["passed"])

    def test_min_coverage_fails_when_below_threshold_table(self) -> None:
        proc = self._run("--min-coverage", "99.9")
        self.assertEqual(proc.returncode, 1)
        self.assertIn("TOTAL", proc.stdout)
        self.assertIn("below minimum threshold 99.9%", proc.stderr)

    def test_min_coverage_fails_when_below_threshold_json(self) -> None:
        proc = self._run("--json", "--min-coverage", "99.9")
        self.assertEqual(proc.returncode, 1)
        data = json.loads(proc.stdout)
        self.assertFalse(data["passed"])
        self.assertEqual(data["min_coverage"], 99.9)
        self.assertIn("below minimum threshold 99.9%", proc.stderr)


if __name__ == "__main__":
    unittest.main()
