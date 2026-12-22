#!/usr/bin/env python3
"""Find explicit `unknown` type annotations in LuaLS doc comments.

While `tools/ci/no_unknown.py` enforces LuaLS's inferred `no-unknown`
diagnostics, explicit `unknown` annotations in `---@param`, `---@return`,
`---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, and inline
`--[[@as ...]]` spans still erase static field, nil, and argument checking.
Replacing explicit `unknown` with concrete `---@class` records, unions, or
`---@generic` parameters restores static verification.

This module reuses the type-span and string-masking parser from
`tools/ci/_lua_ratchet.py` so prose comments and quoted string literal types
are ignored.

Existing occurrences are tracked per file in `explicit_unknown.json` as a
downward-only ratchet: a file may not gain any, an unlisted file may have none,
and a file whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-explicit-unknown-baseline`.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

from _lua_ratchet import (
    RatchetResult,
    count_by_file,
    load_baseline as _load_baseline,
    ratchet,
    scan_token,
    write_baseline as _write_baseline,
)

BASELINE_PATH = Path(__file__).resolve().parent / "explicit_unknown.json"
_BASELINE_COMMENT = (
    "Explicit `unknown` type annotations per file, from before the rule "
    "(tools/ci/explicit_unknown.py). Counts only go down: replace explicit "
    "`unknown` with concrete `---@class` records, unions, or `---@generic` "
    "parameters, then run python3 tools/ci/lua_check.py --update-explicit-unknown-baseline"
)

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
        for line_no, col, tag, snippet in scan_token(text, _UNKNOWN_TOKEN_RE)
    ]


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    return _load_baseline(path)


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    _write_baseline(counts, path, _BASELINE_COMMENT)


__all__ = [
    "BASELINE_PATH",
    "ExplicitUnknown",
    "RatchetResult",
    "count_by_file",
    "load_baseline",
    "ratchet",
    "scan",
    "write_baseline",
]
