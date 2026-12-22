#!/usr/bin/env python3
"""Find unchecked runtime type casts in LuaLS doc comments.

Unchecked inline `--[[@as ...]]` casts and full-override `---@cast` directives
bypass LuaLS type inference and hide real mismatches. Safe narrowing forms
(`---@cast x -nil`, `---@cast x -?`) remain allowed so nullable values can be
narrowed without workarounds.

This module scans hand-written checked Lua scopes (`script/`, `tools/`,
`engine/lib/phx/script/ffi_ext/`, and `engine/lib/phx/script/meta_manual/`,
excluding auto-generated `engine/lib/phx/script/meta/` and `script/jit/`):
  - Every inline `--[[@as ...]]` (and `--[=[@as ...]=]`) cast in `script/` and
    `engine/lib/phx/script/ffi_ext/`.
  - Every full-override `---@cast` directive across all scanned directories
    (allowing safe `-<type>` / `-?` narrowing forms).
  - Every broad lossy `--[[@as ...]]` cast mentioning `TableVal`, `TableValue`,
    or `unknown` in `tools/` (narrow mock casts in `tools/` stay allowed).

Existing casts are tracked per file in `runtime_casts.json` as a downward-only
ratchet: a file may not gain any, an unlisted file may have none, and a file
whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-cast-baseline`.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

from _lua_ratchet import (
    RatchetResult,
    count_by_file,
    load_baseline as _load_baseline,
    mask_string_literals,
    ratchet,
    scan_one_type,
    write_baseline as _write_baseline,
)

BASELINE_PATH = Path(__file__).resolve().parent / "runtime_casts.json"
_BASELINE_COMMENT = (
    "Unchecked runtime casts (`--[[@as ...]]` in script/ and ffi_ext/, "
    "full-override `---@cast` across checked files, and broad lossy casts in tools/), "
    "from before the rule (tools/ci/runtime_casts.py). Counts only go down: "
    "fix upstream types or use narrowing (`---@cast x -nil`), then run "
    "python3 tools/ci/lua_check.py --update-cast-baseline"
)

RUNTIME_AS_PREFIXES = ("script/", "engine/lib/phx/script/ffi_ext/")
BROAD_AS_PREFIXES = ("tools/",)

_CAST_TAG_RE = re.compile(r"---@cast\b(.*)$")
_CAST_VAR_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.\[\]]*\s+(.*)$")
_LONG_OPEN_RE = re.compile(r"\[(=*)\[")
_INLINE_AS_HEAD_RE = re.compile(r"^\s*(@as)\b")
_BROAD_TOKEN_RE = re.compile(r"(?<![\w.])(?:TableVal|TableValue|unknown)(?![\w.])")


@dataclass(frozen=True)
class RuntimeCast:
    line: int
    col: int
    kind: str  # "as", "cast", or "broad-as"
    snippet: str


def _scan_line(line: str) -> tuple[list[tuple[int, int, int]], tuple[int, str] | None]:
    """Scan a Lua line outside string literals and regular `--` comments.

    Returns:
      - inline `--[=[@as ...]=]` spans as `(at_offset, type_start, type_end)`
      - optional `(col_offset, rhs_after_tag)` for a standalone or trailing `---@cast`
    """
    as_spans: list[tuple[int, int, int]] = []
    cast_hit: tuple[int, str] | None = None
    n = len(line)
    i = 0
    while i < n:
        ch = line[i]
        if ch in "\"'":
            quote = ch
            i += 1
            while i < n and line[i] != quote:
                if line[i] == "\\" and i + 1 < n:
                    i += 2
                else:
                    i += 1
            if i < n:
                i += 1
        elif ch == "[":
            m_open = _LONG_OPEN_RE.match(line, i)
            if m_open:
                close_tok = "]" + m_open.group(1) + "]"
                close_pos = line.find(close_tok, m_open.end())
                if close_pos == -1:
                    break
                i = close_pos + len(close_tok)
            else:
                i += 1
        elif ch == "-" and i + 1 < n and line[i + 1] == "-":
            m_open = _LONG_OPEN_RE.match(line, i + 2)
            if m_open:
                close_tok = "]" + m_open.group(1) + "]"
                inner_start = m_open.end()
                close_pos = line.find(close_tok, inner_start)
                if close_pos == -1:
                    break
                inner = line[inner_start:close_pos]
                m_as = _INLINE_AS_HEAD_RE.match(inner)
                if m_as:
                    at_offset = inner_start + m_as.start(1)
                    t_start = m_as.end(1)
                    while t_start < len(inner) and inner[t_start].isspace():
                        t_start += 1
                    t_end = scan_one_type(inner, t_start)
                    if t_end > t_start:
                        as_spans.append((at_offset, inner_start + t_start, inner_start + t_end))
                i = close_pos + len(close_tok)
                continue
            m_cast = _CAST_TAG_RE.match(line, i)
            if m_cast:
                cast_hit = (i, m_cast.group(1).lstrip())
            break
        else:
            i += 1
    return as_spans, cast_hit


def _is_narrowing_cast(rhs: str) -> bool:
    """Return True if every comma-separated clause in a `---@cast` RHS is a `-` narrowing."""
    clauses: list[str] = []
    n = len(rhs)
    i = 0
    while i < n:
        while i < n and rhs[i].isspace():
            i += 1
        if i >= n or rhs[i] == "#":
            break
        start = i
        if rhs[i] in "+-":
            i += 1
            while i < n and rhs[i].isspace():
                i += 1
        if i < n and rhs[i] == "?":
            i += 1
        else:
            i = scan_one_type(rhs, i)
        clause = rhs[start:i].strip()
        if not clause:
            break
        clauses.append(clause)
        while i < n and rhs[i].isspace():
            i += 1
        if i < n and rhs[i] == ",":
            i += 1
            continue
        break
    return bool(clauses) and all(c.startswith("-") for c in clauses)


def scan(text: str, rel_path: str = "script/") -> list[RuntimeCast]:
    """Scan a Lua file for ratcheted inline `--[[@as ...]]` casts and full-override `---@cast` directives."""
    check_all_as = rel_path.startswith(RUNTIME_AS_PREFIXES)
    check_broad_as = rel_path.startswith(BROAD_AS_PREFIXES)
    found: list[RuntimeCast] = []
    for line_no, line in enumerate(text.splitlines(), start=1):
        as_spans, cast_hit = _scan_line(line)
        if check_all_as or check_broad_as:
            for at_offset, start, end in as_spans:
                if check_all_as:
                    found.append(RuntimeCast(
                        line=line_no,
                        col=at_offset + 1,
                        kind="as",
                        snippet=line.strip(),
                    ))
                elif check_broad_as:
                    segment = mask_string_literals(line[start:end])
                    if _BROAD_TOKEN_RE.search(segment):
                        found.append(RuntimeCast(
                            line=line_no,
                            col=at_offset + 1,
                            kind="broad-as",
                            snippet=line.strip(),
                        ))
        if cast_hit is not None:
            cast_offset, rest = cast_hit
            m_var = _CAST_VAR_RE.match(rest)
            if m_var and not _is_narrowing_cast(m_var.group(1)):
                found.append(RuntimeCast(
                    line=line_no,
                    col=cast_offset + 1,
                    kind="cast",
                    snippet=line.strip(),
                ))
    return found


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    return _load_baseline(path)


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    _write_baseline(counts, path, _BASELINE_COMMENT)


__all__ = [
    "BASELINE_PATH",
    "BROAD_AS_PREFIXES",
    "RUNTIME_AS_PREFIXES",
    "RatchetResult",
    "RuntimeCast",
    "count_by_file",
    "load_baseline",
    "ratchet",
    "scan",
    "write_baseline",
]
