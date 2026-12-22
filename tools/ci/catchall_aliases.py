#!/usr/bin/env python3
"""Find catch-all table value/key aliases (`TableVal`, `TableKey`, `TableValue`) in LuaLS doc comments.

Catch-all aliases union every non-nil LuaJIT type and act as a drop-in substitute
for `any`, disabling field, nil, and argument checks across downstream callers.
Replacing them with concrete `---@class` records, unions, or `---@generic`
parameters restores static checking.

This module reuses the type-span and string-masking parser from
`tools/ci/any_annotations.py` so prose comments and quoted string literal types
are ignored.

Existing occurrences are tracked per file in `catchall_aliases.json` as a
downward-only ratchet: a file may not gain any, an unlisted file may have none,
and a file whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-catchall-alias-baseline`.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

import any_annotations

BASELINE_PATH = Path(__file__).resolve().parent / "catchall_aliases.json"

_CATCHALL_ALIAS_RE = re.compile(r"(?<![\w.])(?:TableVal|TableKey|TableValue)(?![\w.])")


@dataclass(frozen=True)
class CatchallAlias:
    line: int
    col: int
    tag: str
    snippet: str


def scan(text: str) -> list[CatchallAlias]:
    """Every `---@param`, `---@return`, `---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, or `--[[@as ...]]` using `TableVal`, `TableKey`, or `TableValue`."""
    return [
        CatchallAlias(line=line_no, col=col, tag=tag, snippet=snippet)
        for line_no, col, tag, snippet in any_annotations.scan_token(text, _CATCHALL_ALIAS_RE)
    ]


def count_by_file(findings: dict[str, list[CatchallAlias]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "Catch-all alias annotations (`TableVal`, `TableKey`, `TableValue`) per file, "
                    "from before the rule (tools/ci/catchall_aliases.py). Counts only go down: "
                    "replace them with concrete `---@class` records, unions, or `---@generic` "
                    "parameters, then run python3 tools/ci/lua_check.py --update-catchall-alias-baseline",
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
