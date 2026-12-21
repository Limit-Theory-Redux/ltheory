#!/usr/bin/env python3
"""Per-file ratchet for LuaLS `no-unknown` diagnostics.

When LuaLS cannot infer a concrete type for an expression, it types it as
`unknown` and silently skips `undefined-field`, `need-check-nil`, and
`param-type-mismatch` checks on everything derived from it.

Existing `no-unknown` diagnostics are tracked per file in `no_unknown.json` as
a ratchet: a file may not gain any, an unlisted file may have none, and a file
whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-no-unknown-baseline`.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Protocol, TypeVar

BASELINE_PATH = Path(__file__).resolve().parent / "no_unknown.json"
DIAGNOSTIC_CODE = "no-unknown"


class _HasFileAndCode(Protocol):
    @property
    def file(self) -> str: ...
    @property
    def code(self) -> str: ...


class _HasLocation(Protocol):
    @property
    def file(self) -> str: ...
    @property
    def line(self) -> int: ...
    @property
    def col(self) -> int: ...


T = TypeVar("T", bound=_HasFileAndCode)
L = TypeVar("L", bound=_HasLocation)


def partition_diagnostics(diagnostics: Iterable[T]) -> tuple[list[T], dict[str, list[T]]]:
    """Split `no-unknown` diagnostics from all other LuaLS diagnostics."""
    other: list[T] = []
    by_file: dict[str, list[T]] = {}
    for diag in diagnostics:
        if diag.code == DIAGNOSTIC_CODE:
            by_file.setdefault(diag.file, []).append(diag)
        else:
            other.append(diag)
    return other, by_file


def intersect_findings(
    first: dict[str, list[L]],
    second: dict[str, list[L]],
) -> dict[str, list[L]]:
    """Keep only `no-unknown` diagnostics present at the same (file, line, col) in both runs.

    LuaLS 3.19.2's type inference can occasionally emit spurious `no-unknown`
    diagnostics on cyclic self-reassignments depending on Lua 5.4's randomized
    `pairs()` hash order. Intersecting two independent passes filters out
    hash-order flakes while retaining every deterministic `no-unknown` site.
    """
    confirmed: dict[str, list[L]] = {}
    for file, diags in first.items():
        other = second.get(file)
        if not other:
            continue
        other_positions = {(d.line, d.col) for d in other}
        kept = [d for d in diags if (d.line, d.col) in other_positions]
        if kept:
            confirmed[file] = kept
    return confirmed


def count_by_file(findings: dict[str, list[T]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "LuaLS `no-unknown` diagnostics per file, from before the rule "
                    "(tools/ci/no_unknown.py). Counts only go down: annotate unknown "
                    "expressions with concrete types, then run "
                    "python3 tools/ci/lua_check.py --update-no-unknown-baseline",
        "files": dict(sorted(counts.items())),
    }
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


@dataclass(frozen=True)
class RatchetResult:
    over: dict[str, tuple[int, int]]  # file -> (found, allowed): fails
    stale: dict[str, tuple[int, int]]  # file -> (found, allowed) with found < allowed: fails until lowered


def ratchet(counts: dict[str, int], baseline: dict[str, int], files: set[str] | None = None) -> RatchetResult:
    """Compare findings with the baseline, over `files` (None: every file either names)."""
    names = set(counts) | set(baseline) if files is None else files
    over, stale = {}, {}
    for f in sorted(names):
        found, allowed = counts.get(f, 0), baseline.get(f, 0)
        if found > allowed:
            over[f] = (found, allowed)
        elif found < allowed:
            stale[f] = (found, allowed)
    return RatchetResult(over, stale)
