#!/usr/bin/env python3
"""Checks GitHub Actions workflow hardening invariants under `.github/workflows/`:

1. Every runner job (`runs-on:`) defines a positive integer `timeout-minutes`
   at job level so stalled runners cannot fall back to the 360-minute default.
2. Reusable workflow caller jobs (`uses:` without `runs-on:`) do not set
   `timeout-minutes` (unsupported by GitHub Actions).
3. `.github/workflows/release.yaml` sets `cancel-in-progress: false` in its
   top-level `concurrency:` block so concurrent release runs queue instead of
   cancelling an active publish during tag rotation.

Exit status 1 with a list of problems, 0 when clean.
"""
from __future__ import annotations

import re
import sys
from dataclasses import dataclass
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
WORKFLOWS_DIR = REPO / ".github" / "workflows"

JOBS_HEADER = re.compile(r"^jobs:\s*(?:#.*)?$")
CONCURRENCY_HEADER = re.compile(r"^concurrency:(.*)$")
JOB_ID_LINE = re.compile(r"^([A-Za-z0-9_-]+):\s*(?:#.*)?$")
KEY_VALUE_LINE = re.compile(r"^([A-Za-z0-9_-]+):(.*)$")
POSITIVE_INT = re.compile(r"^[1-9][0-9]*$")


@dataclass
class _Job:
    name: str
    line: int
    prop_indent: int | None = None
    has_runs_on: bool = False
    has_uses: bool = False
    timeout_line: int | None = None
    timeout_raw: str | None = None


def _indent(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def _strip_comment(raw: str) -> str:
    return raw.split("#", 1)[0].strip()


def _parse_jobs(text: str) -> list[_Job]:
    jobs: list[_Job] = []
    in_jobs = False
    job_indent: int | None = None
    current: _Job | None = None

    for no, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = _indent(line)
        if not in_jobs:
            if indent == 0 and JOBS_HEADER.match(stripped):
                in_jobs = True
                job_indent = None
                current = None
            continue

        if indent == 0:
            if current is not None:
                jobs.append(current)
                current = None
            in_jobs = False
            continue

        if job_indent is None:
            job_indent = indent

        if indent == job_indent:
            if current is not None:
                jobs.append(current)
                current = None
            m = JOB_ID_LINE.match(stripped)
            if m:
                current = _Job(name=m.group(1), line=no)
        elif indent > job_indent and current is not None:
            if current.prop_indent is None:
                current.prop_indent = indent
            if indent == current.prop_indent:
                m = KEY_VALUE_LINE.match(stripped)
                if m:
                    key, rest = m.group(1), m.group(2)
                    if key == "runs-on":
                        current.has_runs_on = True
                    elif key == "uses":
                        current.has_uses = True
                    elif key == "timeout-minutes":
                        current.timeout_line = no
                        current.timeout_raw = _strip_comment(rest)

    if current is not None:
        jobs.append(current)
    return jobs


def _check_release_concurrency(path: str, text: str) -> list[str]:
    in_concurrency = False
    conc_line: int | None = None
    conc_indent: int | None = None
    cancel_line: int | None = None
    cancel_value: str | None = None

    for no, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = _indent(line)
        if not in_concurrency:
            if indent == 0:
                m = CONCURRENCY_HEADER.match(stripped)
                if m:
                    conc_line = no
                    if _strip_comment(m.group(1)):
                        # Scalar concurrency shorthand does not declare cancel-in-progress.
                        break
                    in_concurrency = True
                    conc_indent = None
            continue

        if indent == 0:
            break

        if conc_indent is None:
            conc_indent = indent

        if indent == conc_indent:
            m = KEY_VALUE_LINE.match(stripped)
            if m and m.group(1) == "cancel-in-progress":
                cancel_line = no
                cancel_value = _strip_comment(m.group(2))

    if conc_line is None:
        return [
            f"{path}:1: release workflow must define top-level 'concurrency:' "
            "with 'cancel-in-progress: false'"
        ]
    if cancel_value is None:
        return [
            f"{path}:{conc_line}: release workflow concurrency must explicitly "
            "set 'cancel-in-progress: false'"
        ]
    if cancel_value != "false":
        return [
            f"{path}:{cancel_line}: release workflow must set "
            f"'cancel-in-progress: false' (found '{cancel_value}')"
        ]
    return []


def check_text(path: str, text: str) -> list[str]:
    """Return a list of hardening problems for a single workflow file."""
    out: list[str] = []

    for job in _parse_jobs(text):
        if job.has_runs_on:
            if job.timeout_raw is None:
                out.append(
                    f"{path}:{job.line}: runner job '{job.name}' is missing "
                    "'timeout-minutes' (set a positive integer)"
                )
            elif not POSITIVE_INT.match(job.timeout_raw):
                out.append(
                    f"{path}:{job.timeout_line}: runner job '{job.name}' has "
                    f"invalid timeout-minutes '{job.timeout_raw}' "
                    "(must be a positive integer)"
                )
        elif job.has_uses and job.timeout_raw is not None:
            out.append(
                f"{path}:{job.timeout_line}: reusable workflow caller job "
                f"'{job.name}' must not set 'timeout-minutes'"
            )

    if Path(path).name == "release.yaml":
        out.extend(_check_release_concurrency(path, text))

    return out


def problems(workflows_dir: Path = WORKFLOWS_DIR, repo_root: Path = REPO) -> list[str]:
    """Check all `.yaml` and `.yml` workflow files under `workflows_dir`."""
    if not workflows_dir.is_dir():
        return []
    files = sorted(
        p for p in workflows_dir.iterdir()
        if p.is_file() and p.suffix in (".yaml", ".yml")
    )
    out: list[str] = []
    for path in files:
        rel = path.relative_to(repo_root).as_posix()
        out.extend(check_text(rel, path.read_text(encoding="utf-8")))
    return out


def main() -> int:
    found = problems()
    for p in found:
        print(p)
    if found:
        print(f"workflow hardening check FAILED with {len(found)} problem(s).")
        return 1
    print("workflow hardening check PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
