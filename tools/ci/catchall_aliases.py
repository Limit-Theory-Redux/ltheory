#!/usr/bin/env python3
"""Find catch-all table value/key aliases (`TableVal`, `TableKey`, `TableValue`) in LuaLS doc comments.

Catch-all aliases union every non-nil LuaJIT type and act as a drop-in substitute
for `any`, disabling field, nil, and argument checks across downstream callers.
Replacing them with concrete `---@class` records, unions, or `---@generic`
parameters restores static checking.

This module reuses the type-span and string-masking parser from
`tools/ci/_lua_ratchet.py` so prose comments and quoted string literal types
are ignored.

Existing occurrences are tracked per file in `catchall_aliases.json` as a
downward-only ratchet: a file may not gain any, an unlisted file may have none,
and a file whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-catchall-alias-baseline`.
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

BASELINE_PATH = Path(__file__).resolve().parent / "catchall_aliases.json"
_BASELINE_COMMENT = (
    "Catch-all alias annotations (`TableVal`, `TableKey`, `TableValue`) per file, "
    "from before the rule (tools/ci/catchall_aliases.py). Counts only go down: "
    "replace them with concrete `---@class` records, unions, or `---@generic` "
    "parameters, then run python3 tools/ci/lua_check.py --update-catchall-alias-baseline"
)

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
        for line_no, col, tag, snippet in scan_token(text, _CATCHALL_ALIAS_RE)
    ]


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    return _load_baseline(path)


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    _write_baseline(counts, path, _BASELINE_COMMENT)


__all__ = [
    "BASELINE_PATH",
    "CatchallAlias",
    "RatchetResult",
    "count_by_file",
    "load_baseline",
    "ratchet",
    "scan",
    "write_baseline",
]
