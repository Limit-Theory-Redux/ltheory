#!/usr/bin/env python3
"""Checks GitHub Actions workflow hardening invariants under `.github/workflows/`:

1. Every runner job (`runs-on:`) defines a positive integer `timeout-minutes`
   at job level so stalled runners cannot fall back to the 360-minute default.
2. Reusable workflow caller jobs (`uses:` without `runs-on:`) do not set
   `timeout-minutes` (unsupported by GitHub Actions).
3. `.github/workflows/release.yaml` sets `cancel-in-progress: false` in its
   top-level `concurrency:` block so concurrent release runs queue instead of
   cancelling an active publish during tag rotation.
4. `.github/workflows/release.yaml` enforces release integrity and availability:
   - grants `id-token: write` and `attestations: write` on the `release` job
     and runs `actions/attest-build-provenance` over `.zip` archives and
     `SHA256SUMS` for both tagged and nightly builds;
   - signs and publishes `SHA256SUMS.minisig` for tagged releases;
   - updates `refs/tags/latest` in place via `PATCH` without deleting the
     `latest` tag or release beforehand.
5. `.github/workflows/crash-relay.yaml` enforces container image provenance:
   - grants `packages: write`, `id-token: write`, and `attestations: write`
     on the `publish` job;
   - runs `actions/attest-build-provenance` with a `subject-digest` input.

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
ATTEST_USES = re.compile(r"^(?:-\s*)?uses:\s*['\"]?actions/attest-build-provenance@")
GH_RELEASE_USES = re.compile(r"^(?:-\s*)?uses:\s*['\"]?softprops/action-gh-release@")
MINISIGN_SHA256SUMS = re.compile(r"\bminisign\b.*SHA256SUMS\.minisig")
DELETE_LATEST_TAG = re.compile(r"\bDELETE\b.*git/refs?/tags/latest\b")
DELETE_RELEASE = re.compile(
    r"(?:\bDELETE\b.*repos/[^\s\"']+/releases/(?!assets/)|\bgh\s+release\s+delete\b)"
)
PATCH_LATEST_TAG = re.compile(r"\bPATCH\b.*git/refs/tags/latest\b")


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


def _extract_job_lines(text: str, target_job: str) -> tuple[int | None, list[tuple[int, str]]]:
    """Return (job_header_line, [(line_no, line), ...]) for `target_job` under `jobs:`."""
    in_jobs = False
    job_indent: int | None = None
    in_target = False
    target_line: int | None = None
    collected: list[tuple[int, str]] = []

    for no, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = _indent(line)
        if not in_jobs:
            if indent == 0 and JOBS_HEADER.match(stripped):
                in_jobs = True
                job_indent = None
            continue

        if indent == 0:
            break

        if job_indent is None:
            job_indent = indent

        if indent == job_indent:
            if in_target:
                break
            m = JOB_ID_LINE.match(stripped)
            if m and m.group(1) == target_job:
                in_target = True
                target_line = no
        elif in_target and indent > job_indent:
            collected.append((no, line))

    return target_line, collected


def _parse_job_permissions(job_lines: list[tuple[int, str]]) -> dict[str, str]:
    """Extract key/value pairs from a job's `permissions:` mapping."""
    perms: dict[str, str] = {}
    if not job_lines:
        return perms

    prop_indent = _indent(job_lines[0][1])
    in_perms = False
    perm_indent: int | None = None

    for _, line in job_lines:
        indent = _indent(line)
        stripped = line.strip()
        if not in_perms:
            if indent == prop_indent:
                m = KEY_VALUE_LINE.match(stripped)
                if m and m.group(1) == "permissions":
                    if not _strip_comment(m.group(2)):
                        in_perms = True
                        perm_indent = None
            continue

        if indent <= prop_indent:
            break
        if perm_indent is None:
            perm_indent = indent
        if indent == perm_indent:
            m = KEY_VALUE_LINE.match(stripped)
            if m:
                perms[m.group(1)] = _strip_comment(m.group(2))

    return perms


def _split_job_steps(job_lines: list[tuple[int, str]]) -> list[list[tuple[int, str]]]:
    """Split a job's `steps:` block into a list of per-step `(line_no, line)` lists."""
    if not job_lines:
        return []

    prop_indent = _indent(job_lines[0][1])
    in_steps = False
    step_indent: int | None = None
    steps: list[list[tuple[int, str]]] = []
    current: list[tuple[int, str]] = []

    for no, line in job_lines:
        indent = _indent(line)
        stripped = line.strip()
        if not in_steps:
            if indent == prop_indent:
                m = KEY_VALUE_LINE.match(stripped)
                if m and m.group(1) == "steps":
                    in_steps = True
                    step_indent = None
            continue

        if indent <= prop_indent:
            break
        if step_indent is None:
            step_indent = indent
        if indent == step_indent and stripped.startswith("-"):
            if current:
                steps.append(current)
            current = [(no, line)]
        elif current:
            current.append((no, line))

    if current:
        steps.append(current)
    return steps


def _check_release_invariants(path: str, text: str) -> list[str]:
    out: list[str] = []
    job_line, job_lines = _extract_job_lines(text, "release")
    if job_line is None:
        return [f"{path}:1: release workflow must define a 'release' job"]

    perms = _parse_job_permissions(job_lines)
    for perm in ("contents", "id-token", "attestations"):
        if perms.get(perm) != "write":
            out.append(
                f"{path}:{job_line}: release job must grant '{perm}: write' "
                "in its permissions block"
            )

    steps = _split_job_steps(job_lines)

    # 1. SLSA build provenance attestation for both tagged and nightly builds.
    attest_step: list[tuple[int, str]] | None = None
    for step in steps:
        if any(ATTEST_USES.match(line.strip()) for _, line in step):
            attest_step = step
            break

    if attest_step is None:
        out.append(
            f"{path}:{job_line}: release job must run "
            "'actions/attest-build-provenance' for both tagged and nightly builds"
        )
    else:
        attest_line = attest_step[0][0]
        step_text = "\n".join(line for _, line in attest_step)
        for no, line in attest_step:
            stripped = line.strip()
            if stripped.startswith("- "):
                stripped = stripped[2:].lstrip()
            m = KEY_VALUE_LINE.match(stripped)
            if m and m.group(1) == "if" and "outputs.kind" in _strip_comment(m.group(2)):
                out.append(
                    f"{path}:{no}: build provenance attestation step must run "
                    "for both tagged and nightly builds (remove kind guard)"
                )
        if ".zip" not in step_text or "SHA256SUMS" not in step_text:
            out.append(
                f"{path}:{attest_line}: build provenance attestation step must "
                "cover both .zip archives and SHA256SUMS"
            )

    # 2. SHA256SUMS.minisig signing and publishing on tagged releases.
    has_minisign_sums = any(
        MINISIGN_SHA256SUMS.search(line) for _, line in job_lines
    )
    if not has_minisign_sums:
        out.append(
            f"{path}:{job_line}: release job must sign SHA256SUMS to "
            "SHA256SUMS.minisig with minisign"
        )

    publish_step: list[tuple[int, str]] | None = None
    for step in steps:
        if any(GH_RELEASE_USES.match(line.strip()) for _, line in step):
            publish_step = step
            break

    if publish_step is None or not any(
        "SHA256SUMS.minisig" in line for _, line in publish_step
    ):
        publish_line = publish_step[0][0] if publish_step is not None else job_line
        out.append(
            f"{path}:{publish_line}: release publish step must upload "
            "SHA256SUMS.minisig"
        )

    # 3. Atomic in-place `latest` tag/release rotation (no delete-before-create).
    for no, line in job_lines:
        if DELETE_LATEST_TAG.search(line):
            out.append(
                f"{path}:{no}: release workflow must not delete refs/tags/latest "
                "(update in place via PATCH instead)"
            )
        if DELETE_RELEASE.search(line):
            out.append(
                f"{path}:{no}: release workflow must not delete the latest release "
                "before publishing (update in place and prune stale assets after)"
            )

    if not any(PATCH_LATEST_TAG.search(line) for _, line in job_lines):
        out.append(
            f"{path}:{job_line}: release workflow must update refs/tags/latest "
            "in place via PATCH"
        )

    return out


def _check_crash_relay_invariants(path: str, text: str) -> list[str]:
    out: list[str] = []
    job_line, job_lines = _extract_job_lines(text, "publish")
    if job_line is None:
        return [f"{path}:1: crash-relay workflow must define a 'publish' job"]

    perms = _parse_job_permissions(job_lines)
    for perm in ("packages", "id-token", "attestations"):
        if perms.get(perm) != "write":
            out.append(
                f"{path}:{job_line}: publish job must grant '{perm}: write' "
                "in its permissions block"
            )

    steps = _split_job_steps(job_lines)

    attest_step: list[tuple[int, str]] | None = None
    for step in steps:
        if any(ATTEST_USES.match(line.strip()) for _, line in step):
            attest_step = step
            break

    if attest_step is None:
        out.append(
            f"{path}:{job_line}: publish job must run "
            "'actions/attest-build-provenance' for the pushed container image"
        )
    else:
        attest_line = attest_step[0][0]
        has_subject_digest = False
        for _, line in attest_step:
            stripped = line.strip()
            m = KEY_VALUE_LINE.match(stripped)
            if m and m.group(1) == "subject-digest" and _strip_comment(m.group(2)):
                has_subject_digest = True
                break
        if not has_subject_digest:
            out.append(
                f"{path}:{attest_line}: build provenance attestation step must "
                "set 'subject-digest'"
            )

    return out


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
        out.extend(_check_release_invariants(path, text))
    elif Path(path).name == "crash-relay.yaml":
        out.extend(_check_crash_relay_invariants(path, text))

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
