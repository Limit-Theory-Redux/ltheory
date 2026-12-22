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

Existing bare `function` annotations are tracked per file in
`bare_functions.json` as a zero-tolerance ratchet: a file may not gain any,
an unlisted file may have none, and a file whose count drops must have its
baseline lowered with
`python3 tools/ci/lua_check.py --update-bare-function-baseline`.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

BASELINE_PATH = Path(__file__).resolve().parent / "bare_functions.json"

EXCLUDED_VALUE_UNION_ALIASES: frozenset[str] = frozenset({
    "RefValue",
    "TableKey",
    "TableVal",
    "InspectVal",
    "TableValue",
    "SaveValue",
})

_TAG_RE = re.compile(r"^(\s*)---@(param|return|field|type|cast|overload|alias)\b(.*)$")
_PARAM_HEAD_RE = re.compile(r"^(?:[A-Za-z_][A-Za-z0-9_]*|\.\.\.)\??\s+")
_FIELD_HEAD_RE = re.compile(
    r"^(?:(?:public|private|protected|package)\s+)?"
    r"(?:(?P<bracket>\[[^\]]+\])|[A-Za-z_][A-Za-z0-9_]*)\??\s+"
)
_CAST_HEAD_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.\[\]]*\s+(?:[+-]\s*)?")
_ALIAS_HEAD_RE = re.compile(r"^(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s+")
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\??")
_LONG_OPEN_RE = re.compile(r"\[(=*)\[")
_INLINE_AS_HEAD_RE = re.compile(r"^\s*(@as)\b")
_STRING_LIT_RE = re.compile(r'"[^"]*"|\'[^\']*\'')
_BARE_FUNCTION_RE = re.compile(r"(?<![\w.])function(?![\w.])")


@dataclass(frozen=True)
class BareFunction:
    line: int
    col: int
    tag: str
    snippet: str


def _scan_one_type(s: str, start: int) -> int:
    """Return end index of a single LuaLS type expression starting at `start`."""
    n = len(s)
    i = start
    depth = 0
    while i < n:
        ch = s[i]
        if ch in "\"'":
            quote = ch
            i += 1
            while i < n and s[i] != quote:
                if s[i] == "\\" and i + 1 < n:
                    i += 2
                else:
                    i += 1
            if i < n:
                i += 1
        elif ch in "<({[":
            depth += 1
            i += 1
        elif ch in ">)}]":
            if depth > 0:
                depth -= 1
            i += 1
            # `fun(...): ReturnType` continues after `):`
            if ch == ")" and depth == 0:
                j = i
                while j < n and s[j].isspace():
                    j += 1
                if j < n and s[j] == ":":
                    i = j + 1
                    while i < n and s[i].isspace():
                        i += 1
        elif ch == "," and depth == 0:
            break
        elif ch == "#" and depth == 0:
            break
        elif ch.isspace() and depth == 0:
            j = i
            while j < n and s[j].isspace():
                j += 1
            if j < n and s[j] == "|":
                i = j + 1
                while i < n and s[i].isspace():
                    i += 1
                continue
            break
        else:
            i += 1
    return i


def _type_spans(tag: str, rest: str, base_offset: int) -> list[tuple[int, int]]:
    """Return (start, end) character offsets in the line for type expressions."""
    n = len(rest)
    i = 0
    while i < n and rest[i].isspace():
        i += 1

    if tag == "param":
        m = _PARAM_HEAD_RE.match(rest[i:])
        if not m:
            return []
        i += m.end()
        end = _scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag == "field":
        m = _FIELD_HEAD_RE.match(rest[i:])
        if not m:
            return []
        spans: list[tuple[int, int]] = []
        if m.group("bracket"):
            # Include bracketed index key type (e.g. `---@field [function] string`)
            b_start = i + m.start("bracket") + 1
            b_end = i + m.end("bracket") - 1
            if b_end > b_start:
                spans.append((base_offset + b_start, base_offset + b_end))
        i += m.end()
        end = _scan_one_type(rest, i)
        if end > i:
            spans.append((base_offset + i, base_offset + end))
        return spans

    if tag == "cast":
        m = _CAST_HEAD_RE.match(rest[i:])
        if not m:
            return []
        i += m.end()
        end = _scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag == "alias":
        m = _ALIAS_HEAD_RE.match(rest[i:])
        if not m:
            return []
        if m.group("name") in EXCLUDED_VALUE_UNION_ALIASES:
            return []
        i += m.end()
        end = _scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag in ("type", "overload"):
        spans = []
        while i < n:
            while i < n and rest[i].isspace():
                i += 1
            if i >= n or rest[i] == "#":
                break
            end = _scan_one_type(rest, i)
            if end == i:
                break
            spans.append((base_offset + i, base_offset + end))
            i = end
            while i < n and rest[i].isspace():
                i += 1
            if i < n and rest[i] == ",":
                i += 1
                continue
            break
        return spans

    # tag == "return": comma-separated `<type> [optional_name]` entries.
    # Also handles `fun(...): T1, T2` where comma separates return types.
    spans = []
    while i < n:
        while i < n and rest[i].isspace():
            i += 1
        if i >= n or rest[i] == "#":
            break
        end = _scan_one_type(rest, i)
        if end == i:
            break
        spans.append((base_offset + i, base_offset + end))
        i = end
        while i < n and rest[i].isspace():
            i += 1
        if i < n and rest[i] == ",":
            i += 1
            continue
        # Optional return value name before a comma (e.g. `---@return string key, function cb`)
        m = _IDENT_RE.match(rest[i:])
        if m:
            j = i + m.end()
            while j < n and rest[j].isspace():
                j += 1
            if j < n and rest[j] == ",":
                i = j + 1
                continue
        break
    return spans


def _inline_as_spans(line: str) -> list[tuple[int, int]]:
    """Return (start, end) offsets of type expressions inside inline `--[[@as ...]]` casts."""
    spans: list[tuple[int, int]] = []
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
        elif ch == "-" and i + 1 < n and line[i + 1] == "-":
            m_open = _LONG_OPEN_RE.match(line, i + 2)
            if not m_open:
                break
            close_tok = "]" + m_open.group(1) + "]"
            inner_start = m_open.end()
            close_pos = line.find(close_tok, inner_start)
            if close_pos == -1:
                break
            inner = line[inner_start:close_pos]
            m_as = _INLINE_AS_HEAD_RE.match(inner)
            if m_as:
                t_start = m_as.end(1)
                while t_start < len(inner) and inner[t_start].isspace():
                    t_start += 1
                t_end = _scan_one_type(inner, t_start)
                if t_end > t_start:
                    spans.append((inner_start + t_start, inner_start + t_end))
            i = close_pos + len(close_tok)
        else:
            i += 1
    return spans


def _mask_string_literals(segment: str) -> str:
    """Replace quoted string literal types with spaces of equal length."""
    return _STRING_LIT_RE.sub(lambda m: " " * len(m.group(0)), segment)


def scan(text: str) -> list[BareFunction]:
    """Every `---@param`, `---@return`, `---@field`, `---@type`, `---@cast`, `---@overload`, `---@alias`, or `--[[@as ...]]` with a bare `function` type."""
    found: list[BareFunction] = []
    for line_no, line in enumerate(text.splitlines(), start=1):
        m = _TAG_RE.match(line)
        if m:
            tag = m.group(2)
            rest = m.group(3)
            base_offset = m.start(3)
            for start, end in _type_spans(tag, rest, base_offset):
                segment = _mask_string_literals(line[start:end])
                hit = _BARE_FUNCTION_RE.search(segment)
                if hit:
                    found.append(BareFunction(
                        line=line_no,
                        col=start + hit.start() + 1,
                        tag=tag,
                        snippet=line.strip(),
                    ))
                    break
            continue
        for start, end in _inline_as_spans(line):
            segment = _mask_string_literals(line[start:end])
            hit = _BARE_FUNCTION_RE.search(segment)
            if hit:
                found.append(BareFunction(
                    line=line_no,
                    col=start + hit.start() + 1,
                    tag="as",
                    snippet=line.strip(),
                ))
                break
    return found


def count_by_file(findings: dict[str, list[BareFunction]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "Bare `function` annotations per file, from before the rule "
                    "(tools/ci/bare_functions.py). Counts only go down: replace bare `function` "
                    "with an explicit `fun(...)` signature or typed `---@class`, then run "
                    "python3 tools/ci/lua_check.py --update-bare-function-baseline",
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
