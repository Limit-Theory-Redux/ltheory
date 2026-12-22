#!/usr/bin/env python3
"""Find explicit `unknown` type annotations in LuaLS doc comments.

While `tools/ci/no_unknown.py` ratchets LuaLS's inferred `no-unknown`
diagnostics, explicit `unknown` annotations in `---@param`, `---@return`,
`---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, and inline
`--[[@as ...]]` spans still erase static field, nil, and argument checking.
Replacing explicit `unknown` with concrete `---@class` records, unions, or
`---@generic` parameters restores static verification.

This module reuses the type-span and string-masking parser from
`tools/ci/any_annotations.py` so prose comments and quoted string literal types
are ignored.

Existing occurrences are tracked per file in `explicit_unknown.json` as a
downward-only ratchet: a file may not gain any, an unlisted file may have none,
and a file whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-explicit-unknown-baseline`.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

import any_annotations

BASELINE_PATH = Path(__file__).resolve().parent / "explicit_unknown.json"

_UNKNOWN_TOKEN_RE = re.compile(r"(?<![\w.])unknown(?![\w.])")


@dataclass(frozen=True)
class ExplicitUnknown:
    line: int
    col: int
    tag: str
    snippet: str


def scan(text: str) -> list[ExplicitUnknown]:
    """Every `---@param`, `---@return`, `---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, or `--[[@as ...]]` with an explicit `unknown` type."""
    return [
        ExplicitUnknown(line=line_no, col=col, tag=tag, snippet=snippet)
        for line_no, col, tag, snippet in any_annotations.scan_token(text, _UNKNOWN_TOKEN_RE)
    ]


def count_by_file(findings: dict[str, list[ExplicitUnknown]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "Explicit `unknown` type annotations per file, from before the rule "
                    "(tools/ci/explicit_unknown.py). Counts only go down: replace explicit "
                    "`unknown` with concrete `---@class` records, unions, or `---@generic` "
                    "parameters, then run python3 tools/ci/lua_check.py --update-explicit-unknown-baseline",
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
