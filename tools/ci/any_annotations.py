#!/usr/bin/env python3
"""Find explicit `any` type annotations in LuaLS doc comments.

LuaLS disables field, nil, and table-shape validation whenever a value is typed
as `any`, `any?`, `any[]`, `table<..., any>`, `{ [string]: any }`, or
`fun(...): any`. Replacing `any` with a concrete `---@class`, inline record,
generic (`---@generic T`), or `unknown` restores static checking.

This module scans `---@param`, `---@return`, `---@field`, `---@type`,
`---@cast`, `---@overload`, `---@alias`, and inline `--[[@as ...]]` annotations
for standalone `any` tokens inside type expressions while ignoring prose
descriptions and string literal types (`"any"` / `'any'`).

Every finding is enforced strictly with zero allowance.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from _lua_ratchet import inline_as_spans, mask_string_literals, scan_token

_ANY_TOKEN_RE = re.compile(r"(?<![\w.])any(?![\w.])")


@dataclass(frozen=True)
class AnyAnnotation:
    line: int
    col: int
    tag: str
    snippet: str


def find_inline_as_any(line: str) -> int | None:
    """Return 1-based column of `@as` if `line` has an inline `--[[@as ...]]` containing `any`."""
    for at_offset, start, end in inline_as_spans(line):
        segment = mask_string_literals(line[start:end])
        if _ANY_TOKEN_RE.search(segment):
            return at_offset + 1
    return None


def scan(text: str) -> list[AnyAnnotation]:
    """Every `---@param`, `---@return`, `---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, or `--[[@as ...]]` with an `any` type."""
    return [
        AnyAnnotation(line=line_no, col=col, tag=tag, snippet=snippet)
        for line_no, col, tag, snippet in scan_token(text, _ANY_TOKEN_RE)
    ]
