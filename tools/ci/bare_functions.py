#!/usr/bin/env python3
"""Find bare `function` type annotations in LuaLS doc comments.

LuaLS disables parameter and return type validation whenever a callback or
handler is typed as a bare `function`, `function?`, `function|nil`, or
`table<string, function>`. Replacing bare `function` with an explicit
`fun(...)` signature (or a typed `---@class` / record for method tables)
restores static checking at call sites and implementations.

This module scans `---@param`, `---@return`, `---@field`, `---@type`,
`---@cast`, `---@overload`, `---@alias`, and inline `--[[@as ...]]` annotations
for standalone `function` tokens inside type expressions while ignoring prose
descriptions, string literal types (`"function"` / `'function'`), and the 6
generic runtime value-union aliases (`RefValue`, `TableKey`, `TableVal`,
`InspectVal`, `TableValue`, `SaveValue`) where arbitrary Lua functions are
valid values.

Every finding is enforced strictly with zero allowance.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from _lua_ratchet import scan_token

EXCLUDED_VALUE_UNION_ALIASES: frozenset[str] = frozenset({
    "RefValue",
    "TableKey",
    "TableVal",
    "InspectVal",
    "TableValue",
    "SaveValue",
})

_BARE_FUNCTION_RE = re.compile(r"(?<![\w.])function(?![\w.])")


@dataclass(frozen=True)
class BareFunction:
    line: int
    col: int
    tag: str
    snippet: str


def scan(text: str) -> list[BareFunction]:
    """Every `---@param`, `---@return`, `---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, or `--[[@as ...]]` with a bare `function` type."""
    return [
        BareFunction(line=line_no, col=col, tag=tag, snippet=snippet)
        for line_no, col, tag, snippet in scan_token(
            text,
            _BARE_FUNCTION_RE,
            excluded_aliases=EXCLUDED_VALUE_UNION_ALIASES,
        )
    ]
