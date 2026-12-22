#!/usr/bin/env python3
"""Find bare `table` type annotations in LuaLS doc comments.

LuaLS disables field and shape validation (`undefined-field`, `type.checkTableShape`)
whenever a value is typed as a bare `table`, `table|nil`, or `table[]`. Replacing
bare `table` with a `---@class`, inline record (`{ field: Type }`), or
parameterized map (`table<K, V>`) restores static checking.

This module scans `---@param`, `---@return`, `---@field`, `---@type`,
`---@cast`, `---@overload`, `---@alias`, and inline `--[[@as ...]]` annotations
for bare `table` inside type expressions while allowing parameterized maps
(`table<K, V>`) and ignoring prose descriptions and string literal types
(`"table"` / `'table'`).

Every finding is enforced strictly with zero allowance.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from _lua_ratchet import scan_token

_BARE_TABLE_RE = re.compile(r"(?<![\w.])table(?![\w.<])")


@dataclass(frozen=True)
class LooseTable:
    line: int
    col: int
    tag: str
    snippet: str


def scan(text: str) -> list[LooseTable]:
    """Every `---@param`, `---@return`, `---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, or `--[[@as ...]]` with a bare `table` type."""
    return [
        LooseTable(line=line_no, col=col, tag=tag, snippet=snippet)
        for line_no, col, tag, snippet in scan_token(text, _BARE_TABLE_RE)
    ]
