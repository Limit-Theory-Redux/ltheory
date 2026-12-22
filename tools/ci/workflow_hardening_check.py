#!/usr/bin/env python3
"""Checks GitHub Actions workflow hardening invariants under `.github/workflows/`:

1. Every runner job (`runs-on:`) defines a positive integer `timeout-minutes`
   at job level so stalled runners cannot fall back to the 360-minute default.
2. Reusable workflow caller jobs (`uses:` without `runs-on:`) do not set
   `timeout-minutes` (unsupported by GitHub Actions).
3. Every `actions/checkout` step explicitly sets `persist-credentials: false`
   in its `with:` block so `GITHUB_TOKEN` is not persisted into `.git/config`.
4. `.github/workflows/release.yaml` sets `cancel-in-progress: false` in its
   top-level `concurrency:` block so concurrent release runs queue instead of
   cancelling an active publish during tag rotation.
5. `.github/workflows/release.yaml` enforces release integrity and availability:
   - grants `id-token: write` and `attestations: write` on the `release` job
     and runs `actions/attest-build-provenance` over `.zip` archives and
     `SHA256SUMS` for both tagged and nightly builds;
   - signs and publishes `SHA256SUMS.minisig` for tagged releases;
   - updates `refs/tags/latest` in place via `PATCH` without deleting the
     `latest` tag or release beforehand;
   - gates `build-platforms` and `release` on `v*` tag pushes or
     `workflow_dispatch` runs on `refs/heads/main`.
6. `.github/workflows/crash-relay.yaml` enforces container image provenance and
   branch guards:
   - gates `publish` on `push` or `workflow_dispatch` runs on `refs/heads/main`;
   - grants `packages: write`, `id-token: write`, and `attestations: write`
     on the `publish` job;
   - runs `actions/attest-build-provenance` with a `subject-digest` input.
7. `.github/workflows/bump-minor.yaml`, `.github/workflows/bump-patch.yaml`, and
   `.github/workflows/_bump-version.yaml` enforce bump serialization and
   fail-fast branch guards:
   - `bump-minor.yaml` and `bump-patch.yaml` declare matching top-level
     `concurrency.group` expressions (without `github.workflow`) and
     `cancel-in-progress: false`;
   - `_bump-version.yaml` keeps the `bump` job runnable on non-main refs and
     checks `GITHUB_REF` against `refs/heads/main` in its first step.
8. `.github/workflows/lua-check.yaml` lists every local Lua ratchet `.py` and
   `.json` pair imported by `tools/ci/lua_check.py` under both
   `on.pull_request.paths` and `on.push.paths`.

Exit status 1 with a list of problems, 0 when clean.
"""
from __future__ import annotations

import ast
import re
import sys
from dataclasses import dataclass
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
WORKFLOWS_DIR = REPO / ".github" / "workflows"

ON_HEADER = re.compile(r"^on:\s*(?:#.*)?$")
JOBS_HEADER = re.compile(r"^jobs:\s*(?:#.*)?$")
CONCURRENCY_HEADER = re.compile(r"^concurrency:(.*)$")
JOB_ID_LINE = re.compile(r"^([A-Za-z0-9_-]+):\s*(?:#.*)?$")
KEY_VALUE_LINE = re.compile(r"^([A-Za-z0-9_-]+):(.*)$")
POSITIVE_INT = re.compile(r"^[1-9][0-9]*$")
CHECKOUT_USES = re.compile(r"^(?:-\s*)?uses:\s*['\"]?actions/checkout@")
ATTEST_USES = re.compile(r"^(?:-\s*)?uses:\s*['\"]?actions/attest-build-provenance@")
GH_RELEASE_USES = re.compile(r"^(?:-\s*)?uses:\s*['\"]?softprops/action-gh-release@")
MINISIGN_SHA256SUMS = re.compile(r"\bminisign\b.*SHA256SUMS\.minisig")
DELETE_LATEST_TAG = re.compile(r"\bDELETE\b.*git/refs?/tags/latest\b")
DELETE_RELEASE = re.compile(
    r"(?:\bDELETE\b.*repos/[^\s\"']+/releases/(?!assets/)|\bgh\s+release\s+delete\b)"
)
PATCH_LATEST_TAG = re.compile(r"\bPATCH\b.*git/refs/tags/latest\b")
NONZERO_EXIT = re.compile(r"\bexit\s+[1-9][0-9]*\b")
BUMP_DISPATCH_WORKFLOWS = ("bump-minor.yaml", "bump-patch.yaml")
YAML_BLOCK_SCALAR = {"|", "|-", "|+", ">", ">-", ">+"}
GHA_EXPR_TOKEN = re.compile(
    r"\s*(?:(&&|\|\||==|!=|[(),!])|'([^']*)'|([A-Za-z_][A-Za-z0-9_.-]*))"
)

RELEASE_GUARD_ALLOWED = (
    ("push", "refs/tags/v0.2.0"),
    ("workflow_dispatch", "refs/heads/main"),
)
RELEASE_GUARD_BLOCKED = (
    ("workflow_dispatch", "refs/heads/feature/test"),
    ("workflow_dispatch", "refs/heads/main-copy"),
    ("push", "refs/heads/main"),
    ("push", "refs/tags/latest"),
    ("pull_request", "refs/pull/1/merge"),
)
CRASH_RELAY_GUARD_ALLOWED = (
    ("push", "refs/heads/main"),
    ("workflow_dispatch", "refs/heads/main"),
)
CRASH_RELAY_GUARD_BLOCKED = (
    ("workflow_dispatch", "refs/heads/feature/test"),
    ("workflow_dispatch", "refs/heads/main-copy"),
    ("push", "refs/heads/feature/test"),
    ("pull_request", "refs/pull/1/merge"),
)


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


@dataclass
class _TopLevelConcurrency:
    conc_line: int | None = None
    group_line: int | None = None
    group_value: str | None = None
    cancel_line: int | None = None
    cancel_value: str | None = None


def _parse_top_level_concurrency(text: str) -> _TopLevelConcurrency:
    info = _TopLevelConcurrency()
    in_concurrency = False
    conc_indent: int | None = None

    for no, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = _indent(line)
        if not in_concurrency:
            if indent == 0:
                m = CONCURRENCY_HEADER.match(stripped)
                if m:
                    info.conc_line = no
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
            if m:
                key, val = m.group(1), _strip_comment(m.group(2))
                if key == "group":
                    info.group_line = no
                    if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
                        val = val[1:-1].strip()
                    info.group_value = val or None
                elif key == "cancel-in-progress":
                    info.cancel_line = no
                    info.cancel_value = val

    return info


def _check_release_concurrency(path: str, text: str) -> list[str]:
    info = _parse_top_level_concurrency(text)

    if info.conc_line is None:
        return [
            f"{path}:1: release workflow must define top-level 'concurrency:' "
            "with 'cancel-in-progress: false'"
        ]
    if info.cancel_value is None:
        return [
            f"{path}:{info.conc_line}: release workflow concurrency must explicitly "
            "set 'cancel-in-progress: false'"
        ]
    if info.cancel_value != "false":
        return [
            f"{path}:{info.cancel_line}: release workflow must set "
            f"'cancel-in-progress: false' (found '{info.cancel_value}')"
        ]
    return []


def _check_bump_dispatch_concurrency(path: str, text: str) -> list[str]:
    info = _parse_top_level_concurrency(text)
    out: list[str] = []

    if info.conc_line is None:
        return [
            f"{path}:1: bump workflow must define top-level 'concurrency:' "
            "with a shared group and 'cancel-in-progress: false'"
        ]

    if info.group_value is None:
        line_no = info.group_line if info.group_line is not None else info.conc_line
        out.append(
            f"{path}:{line_no}: bump workflow concurrency must define a non-empty "
            "'group:' shared across bump workflows"
        )
    elif "github.workflow" in info.group_value:
        out.append(
            f"{path}:{info.group_line}: bump workflow concurrency group must not "
            "use 'github.workflow' (minor and patch bumps must share one group)"
        )

    if info.cancel_value is None:
        out.append(
            f"{path}:{info.conc_line}: bump workflow concurrency must explicitly "
            "set 'cancel-in-progress: false'"
        )
    elif info.cancel_value != "false":
        out.append(
            f"{path}:{info.cancel_line}: bump workflow must set "
            f"'cancel-in-progress: false' (found '{info.cancel_value}')"
        )

    return out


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


def _extract_job_if(job_lines: list[tuple[int, str]]) -> tuple[int | None, str | None]:
    """Extract a job's top-level `if:` expression (single-line or YAML block scalar)."""
    if not job_lines:
        return None, None

    prop_indent = _indent(job_lines[0][1])
    for idx, (no, line) in enumerate(job_lines):
        if _indent(line) != prop_indent:
            continue
        m = KEY_VALUE_LINE.match(line.strip())
        if not m or m.group(1) != "if":
            continue
        rest = _strip_comment(m.group(2))
        if not rest or rest in YAML_BLOCK_SCALAR:
            parts: list[str] = []
            for _, next_line in job_lines[idx + 1 :]:
                if _indent(next_line) <= prop_indent:
                    break
                parts.append(next_line.strip())
            expr = " ".join(parts).strip()
        else:
            expr = rest
        if len(expr) >= 2 and expr[0] == '"' and expr[-1] == '"':
            expr = expr[1:-1].strip()
        if expr.startswith("${{") and expr.endswith("}}"):
            expr = expr[3:-2].strip()
        return no, expr

    return None, None


class _GhaExprEvaluator:
    """Minimal evaluator for GitHub Actions boolean `if:` guard expressions."""

    def __init__(self, expr: str, context: dict[str, str]) -> None:
        self._tokens = self._tokenize(expr)
        self._pos = 0
        self._context = context

    @staticmethod
    def _tokenize(expr: str) -> list[tuple[str, str]]:
        tokens: list[tuple[str, str]] = []
        pos = 0
        length = len(expr)
        while pos < length:
            if expr[pos].isspace():
                pos += 1
                continue
            m = GHA_EXPR_TOKEN.match(expr, pos)
            if not m or m.end() == pos:
                raise ValueError(f"unexpected syntax near {expr[pos : pos + 20]!r}")
            op, string_val, ident = m.groups()
            if op is not None:
                tokens.append(("OP", op))
            elif string_val is not None:
                tokens.append(("STR", string_val))
            elif ident is not None:
                tokens.append(("IDENT", ident))
            pos = m.end()
        return tokens

    def _peek(self) -> tuple[str, str] | None:
        return self._tokens[self._pos] if self._pos < len(self._tokens) else None

    def _consume(self, expected_kind: str | None = None, expected_val: str | None = None) -> tuple[str, str]:
        tok = self._peek()
        if tok is None:
            raise ValueError("unexpected end of expression")
        if expected_kind is not None and tok[0] != expected_kind:
            raise ValueError(f"expected {expected_kind}, got {tok[1]!r}")
        if expected_val is not None and tok[1] != expected_val:
            raise ValueError(f"expected {expected_val!r}, got {tok[1]!r}")
        self._pos += 1
        return tok

    def evaluate(self) -> bool:
        result = self._parse_or()
        if self._peek() is not None:
            raise ValueError(f"unexpected trailing token {self._peek()!r}")
        return result

    def _parse_or(self) -> bool:
        val = self._parse_and()
        while self._peek() == ("OP", "||"):
            self._consume("OP", "||")
            rhs = self._parse_and()
            val = val or rhs
        return val

    def _parse_and(self) -> bool:
        val = self._parse_not()
        while self._peek() == ("OP", "&&"):
            self._consume("OP", "&&")
            rhs = self._parse_not()
            val = val and rhs
        return val

    def _parse_not(self) -> bool:
        if self._peek() == ("OP", "!"):
            self._consume("OP", "!")
            return not self._parse_not()
        return self._parse_primary()

    def _parse_primary(self) -> bool:
        if self._peek() == ("OP", "("):
            self._consume("OP", "(")
            val = self._parse_or()
            self._consume("OP", ")")
            return val

        left = self._parse_value()
        nxt = self._peek()
        if nxt in (("OP", "=="), ("OP", "!=")):
            _, op = self._consume("OP")
            right = self._parse_value()
            return (left == right) if op == "==" else (left != right)

        if not isinstance(left, bool):
            raise ValueError(f"expected boolean expression, got {left!r}")
        return left

    def _parse_value(self) -> str | bool:
        tok = self._consume()
        kind, val = tok
        if kind == "STR":
            return val
        if kind == "IDENT":
            if self._peek() == ("OP", "("):
                return self._parse_call(val)
            if val == "true":
                return True
            if val == "false":
                return False
            if val in self._context:
                return self._context[val]
            # A job's earlier jobs, judged as they are on a run that reaches it.
            if val.startswith("needs.") and val.endswith(".result"):
                return "success"
            raise ValueError(f"unsupported identifier {val!r}")
        raise ValueError(f"unexpected token {val!r}")

    def _parse_call(self, fn_name: str) -> bool:
        self._consume("OP", "(")
        args: list[str | bool] = []
        if self._peek() != ("OP", ")"):
            args.append(self._parse_value())
            while self._peek() == ("OP", ","):
                self._consume("OP", ",")
                args.append(self._parse_value())
        self._consume("OP", ")")

        if fn_name == "startsWith":
            if len(args) != 2 or not isinstance(args[0], str) or not isinstance(args[1], str):
                raise ValueError("startsWith requires two string arguments")
            return args[0].startswith(args[1])
        # Status functions, as they are on a run nobody cancelled whose earlier
        # jobs succeeded: the guard is then judged on event and ref alone.
        if fn_name in ("success", "always", "cancelled", "failure"):
            if args:
                raise ValueError(f"{fn_name}() takes no arguments")
            return fn_name in ("success", "always")
        raise ValueError(f"unsupported function {fn_name!r}")


def _eval_job_if(expr: str, event_name: str, ref: str) -> bool:
    return _GhaExprEvaluator(
        expr,
        {"github.event_name": event_name, "github.ref": ref},
    ).evaluate()


def _check_job_dispatch_guard(
    path: str,
    job_name: str,
    job_line: int,
    job_lines: list[tuple[int, str]],
    allowed: tuple[tuple[str, str], ...],
    blocked: tuple[tuple[str, str], ...],
    expected_desc: str,
) -> list[str]:
    if_line, if_expr = _extract_job_if(job_lines)
    if if_line is None or not if_expr:
        return [
            f"{path}:{job_line}: job '{job_name}' must define a job-level 'if:' "
            f"guard ({expected_desc})"
        ]

    try:
        for event_name, ref in allowed:
            if not _eval_job_if(if_expr, event_name, ref):
                return [
                    f"{path}:{if_line}: job '{job_name}' 'if:' guard must allow "
                    f"{event_name} on '{ref}' ({expected_desc})"
                ]
        for event_name, ref in blocked:
            if _eval_job_if(if_expr, event_name, ref):
                return [
                    f"{path}:{if_line}: job '{job_name}' 'if:' guard must block "
                    f"{event_name} on '{ref}' ({expected_desc})"
                ]
    except ValueError as exc:
        return [
            f"{path}:{if_line}: job '{job_name}' has an unsupported 'if:' guard "
            f"({exc}); expected {expected_desc}"
        ]

    return []


def _check_release_invariants(path: str, text: str) -> list[str]:
    out: list[str] = []
    expected_release_guard = "only 'v*' tag pushes or 'workflow_dispatch' on 'refs/heads/main'"

    build_line, build_lines = _extract_job_lines(text, "build-platforms")
    if build_line is None:
        out.append(f"{path}:1: release workflow must define a 'build-platforms' job")
    else:
        out.extend(
            _check_job_dispatch_guard(
                path,
                "build-platforms",
                build_line,
                build_lines,
                RELEASE_GUARD_ALLOWED,
                RELEASE_GUARD_BLOCKED,
                expected_release_guard,
            )
        )

    gen_line, gen_lines = _extract_job_lines(text, "gen-build-version")
    if gen_line is not None:
        gen_if_line, gen_if_expr = _extract_job_if(gen_lines)
        if gen_if_line is not None and gen_if_expr:
            try:
                if not _eval_job_if(gen_if_expr, "workflow_dispatch", "refs/heads/feature/test"):
                    out.append(
                        f"{path}:{gen_if_line}: job 'gen-build-version' must remain "
                        "runnable on non-main 'workflow_dispatch' runs so build_version.py "
                        "fails fast with an actionable error"
                    )
            except ValueError as exc:
                out.append(
                    f"{path}:{gen_if_line}: job 'gen-build-version' has an unsupported "
                    f"'if:' guard ({exc})"
                )

    job_line, job_lines = _extract_job_lines(text, "release")
    if job_line is None:
        out.append(f"{path}:1: release workflow must define a 'release' job")
        return out

    out.extend(
        _check_job_dispatch_guard(
            path,
            "release",
            job_line,
            job_lines,
            RELEASE_GUARD_ALLOWED,
            RELEASE_GUARD_BLOCKED,
            expected_release_guard,
        )
    )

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


def _check_checkout_credentials(path: str, text: str) -> list[str]:
    """Ensure every `actions/checkout@` step sets `persist-credentials: false`."""
    out: list[str] = []
    for job in _parse_jobs(text):
        _, job_lines = _extract_job_lines(text, job.name)
        for step in _split_job_steps(job_lines):
            if not step:
                continue

            _, first_line = step[0]
            first_after_dash = first_line.lstrip(" ")[1:]
            first_stripped = first_after_dash.lstrip()
            if first_stripped:
                step_key_indent: int | None = (
                    _indent(first_line)
                    + 1
                    + (len(first_after_dash) - len(first_stripped))
                )
            else:
                step_key_indent = _indent(step[1][1]) if len(step) > 1 else None

            checkout_line: int | None = None
            in_with = False
            with_child_indent: int | None = None
            persist_line: int | None = None
            persist_value: str | None = None

            for idx, (no, line) in enumerate(step):
                if idx == 0:
                    if not first_stripped:
                        continue
                    stripped = first_stripped
                    is_step_key = True
                else:
                    indent = _indent(line)
                    stripped = line.strip()
                    if in_with:
                        if step_key_indent is None or indent <= step_key_indent:
                            in_with = False
                        else:
                            if with_child_indent is None:
                                with_child_indent = indent
                            if indent == with_child_indent:
                                m = KEY_VALUE_LINE.match(stripped)
                                if m and m.group(1) == "persist-credentials":
                                    persist_line = no
                                    persist_value = _strip_comment(m.group(2))
                            continue
                    is_step_key = step_key_indent is not None and indent == step_key_indent

                if not is_step_key:
                    continue

                m = KEY_VALUE_LINE.match(stripped)
                if not m:
                    continue
                key, rest = m.group(1), m.group(2)
                if key == "uses" and CHECKOUT_USES.match(stripped):
                    checkout_line = no
                elif key == "with":
                    if not _strip_comment(rest):
                        in_with = True
                        with_child_indent = None

            if checkout_line is None:
                continue
            if persist_value is None:
                out.append(
                    f"{path}:{checkout_line}: job '{job.name}' checkout step must "
                    "set 'persist-credentials: false' in 'with:'"
                )
            elif persist_value != "false":
                out.append(
                    f"{path}:{persist_line}: job '{job.name}' checkout step must "
                    f"set 'persist-credentials: false' (found '{persist_value}')"
                )
    return out


def _check_crash_relay_invariants(path: str, text: str) -> list[str]:
    out: list[str] = []
    job_line, job_lines = _extract_job_lines(text, "publish")
    if job_line is None:
        return [f"{path}:1: crash-relay workflow must define a 'publish' job"]

    out.extend(
        _check_job_dispatch_guard(
            path,
            "publish",
            job_line,
            job_lines,
            CRASH_RELAY_GUARD_ALLOWED,
            CRASH_RELAY_GUARD_BLOCKED,
            "only 'push' or 'workflow_dispatch' on 'refs/heads/main'",
        )
    )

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


def _check_bump_version_invariants(path: str, text: str) -> list[str]:
    out: list[str] = []
    job_line, job_lines = _extract_job_lines(text, "bump")
    if job_line is None:
        return [f"{path}:1: bump version workflow must define a 'bump' job"]

    bump_if_line, bump_if_expr = _extract_job_if(job_lines)
    if bump_if_line is not None and bump_if_expr:
        try:
            if not _eval_job_if(bump_if_expr, "workflow_dispatch", "refs/heads/feature/test"):
                out.append(
                    f"{path}:{bump_if_line}: job 'bump' must remain runnable on "
                    "non-main refs so off-main dispatches fail fast instead of "
                    "silently skipping"
                )
        except ValueError as exc:
            out.append(
                f"{path}:{bump_if_line}: job 'bump' has an unsupported 'if:' guard ({exc})"
            )

    steps = _split_job_steps(job_lines)
    if not steps:
        out.append(
            f"{path}:{job_line}: job 'bump' must define an explicit fail-fast "
            "branch guard for 'refs/heads/main'"
        )
        return out

    first_step = steps[0]
    first_step_line = first_step[0][0]
    first_step_text = "\n".join(_strip_comment(line) for _, line in first_step)
    has_ref_check = (
        "GITHUB_REF" in first_step_text
        and "refs/heads/main" in first_step_text
        and bool(NONZERO_EXIT.search(first_step_text))
    )
    if not has_ref_check:
        out.append(
            f"{path}:{first_step_line}: first step of job 'bump' must explicitly "
            "guard GITHUB_REF against 'refs/heads/main' and exit non-zero on mismatch"
        )

    return out


def _parse_yaml_scalar(raw: str) -> str:
    stripped = raw.strip()
    if len(stripped) >= 2 and stripped[0] in ("'", '"'):
        quote = stripped[0]
        end = stripped.find(quote, 1)
        if end != -1:
            return stripped[1:end]
    return _strip_comment(stripped)


def _discover_lua_ratchet_modules(repo_root: Path) -> tuple[list[str], str | None]:
    tools_ci_dir = repo_root / "tools" / "ci"
    lua_check_path = tools_ci_dir / "lua_check.py"
    if not lua_check_path.is_file():
        return ([], "tools/ci/lua_check.py is missing")

    try:
        tree = ast.parse(
            lua_check_path.read_text(encoding="utf-8"),
            filename=str(lua_check_path),
        )
    except SyntaxError as exc:
        return ([], f"failed to parse tools/ci/lua_check.py: {exc}")

    imported: set[str] = set()
    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                imported.add(alias.name.split(".", 1)[0])
        elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module:
            imported.add(node.module.split(".", 1)[0])

    ratchets = sorted(
        mod
        for mod in imported
        if (tools_ci_dir / f"{mod}.py").is_file()
        and (tools_ci_dir / f"{mod}.json").is_file()
    )
    return (ratchets, None)


def _parse_on_event_paths(text: str) -> dict[str, tuple[int, set[str]]]:
    events: dict[str, tuple[int, set[str]]] = {}
    in_on = False
    event_indent: int | None = None
    current_event: str | None = None
    prop_indent: int | None = None
    in_paths = False
    paths_key_indent: int | None = None

    for no, line in enumerate(text.splitlines(), 1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue

        indent = _indent(line)
        if not in_on:
            if indent == 0 and ON_HEADER.match(stripped):
                in_on = True
                event_indent = None
                current_event = None
                prop_indent = None
                in_paths = False
                paths_key_indent = None
            continue

        if indent == 0:
            break

        if event_indent is None:
            event_indent = indent

        if indent == event_indent:
            in_paths = False
            paths_key_indent = None
            prop_indent = None
            m = KEY_VALUE_LINE.match(stripped)
            current_event = m.group(1) if m else None
            continue

        if indent < event_indent or current_event not in ("pull_request", "push"):
            continue

        if in_paths:
            if paths_key_indent is not None and indent > paths_key_indent:
                if stripped.startswith("-"):
                    item = _parse_yaml_scalar(stripped[1:])
                    if item:
                        events[current_event][1].add(item)
                continue
            in_paths = False
            paths_key_indent = None

        if prop_indent is None:
            prop_indent = indent

        if indent == prop_indent:
            m = KEY_VALUE_LINE.match(stripped)
            if m and m.group(1) == "paths":
                in_paths = True
                paths_key_indent = indent
                events[current_event] = (no, set())

    return events


def _check_lua_check_ratchet_paths(
    path: str, text: str, repo_root: Path
) -> list[str]:
    ratchets, err = _discover_lua_ratchet_modules(repo_root)
    if err is not None:
        return [f"{path}:1: cannot verify Lua ratchet paths ({err})"]
    if not ratchets:
        return [
            f"{path}:1: no Lua ratchet modules discovered in tools/ci/lua_check.py"
        ]

    event_paths = _parse_on_event_paths(text)
    out: list[str] = []
    for event in ("pull_request", "push"):
        if event not in event_paths:
            out.append(f"{path}:1: lua-check workflow must define 'on.{event}.paths'")
            continue
        paths_line, listed = event_paths[event]
        for mod in ratchets:
            for ext in (".py", ".json"):
                expected = f"tools/ci/{mod}{ext}"
                if expected not in listed:
                    out.append(
                        f"{path}:{paths_line}: on.{event}.paths is missing Lua "
                        f"ratchet file '{expected}' (imported by tools/ci/lua_check.py)"
                    )
    return out


def check_text(path: str, text: str, repo_root: Path = REPO) -> list[str]:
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

    out.extend(_check_checkout_credentials(path, text))

    name = Path(path).name
    if name == "release.yaml":
        out.extend(_check_release_concurrency(path, text))
        out.extend(_check_release_invariants(path, text))
    elif name == "crash-relay.yaml":
        out.extend(_check_crash_relay_invariants(path, text))
    elif name in BUMP_DISPATCH_WORKFLOWS:
        out.extend(_check_bump_dispatch_concurrency(path, text))
    elif name == "_bump-version.yaml":
        out.extend(_check_bump_version_invariants(path, text))
    elif name == "lua-check.yaml":
        out.extend(_check_lua_check_ratchet_paths(path, text, repo_root))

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
    bump_groups: dict[str, tuple[str, int, str]] = {}
    for path in files:
        rel = path.relative_to(repo_root).as_posix()
        text = path.read_text(encoding="utf-8")
        out.extend(check_text(rel, text, repo_root=repo_root))
        if path.name in BUMP_DISPATCH_WORKFLOWS:
            info = _parse_top_level_concurrency(text)
            if info.group_value is not None and info.group_line is not None:
                bump_groups[path.name] = (rel, info.group_line, info.group_value)

    if len(bump_groups) == len(BUMP_DISPATCH_WORKFLOWS):
        minor_rel, _, minor_group = bump_groups["bump-minor.yaml"]
        patch_rel, patch_line, patch_group = bump_groups["bump-patch.yaml"]
        if minor_group != patch_group:
            out.append(
                f"{patch_rel}:{patch_line}: bump workflow concurrency group "
                f"'{patch_group}' must match {minor_rel} ('{minor_group}') "
                "so minor and patch bumps serialize"
            )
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
