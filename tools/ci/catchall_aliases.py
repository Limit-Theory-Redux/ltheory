#!/usr/bin/env python3
"""Find catch-all table value/key aliases (`TableVal`, `TableKey`, `TableValue`) in LuaLS doc comments.

Catch-all aliases union every non-nil LuaJIT type and act as a drop-in substitute
for `any`, disabling field, nil, and argument checks across downstream callers.
Replacing them with concrete `---@class` records, unions, or `---@generic`
parameters restores static checking.

This module reuses the type-span and string-masking parser from
`tools/ci/_lua_ratchet.py` so prose comments and quoted string literal types
are ignored.

Every finding is enforced strictly with zero allowance.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from _lua_ratchet import scan_token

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
