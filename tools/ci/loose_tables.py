#!/usr/bin/env python3
"""Find bare `table` type annotations in LuaLS doc comments.

LuaLS disables field and shape validation (`undefined-field`, `type.checkTableShape`)
whenever a value is typed as a bare `table`, `table|nil`, or `table[]`. Replacing
bare `table` with a `---@class`, inline record (`{ field: Type }`), or
parameterized map (`table<K, V>`) restores static checking.

This module scans `---@param`, `---@return`, `---@field`, and `---@type` tags
for bare `table` inside type expressions while allowing parameterized maps
(`table<K, V>`) and ignoring prose descriptions that happen to mention "table".

Existing bare `table` annotations outside migrated domains are tracked per file
in `loose_tables.json` as a ratchet: a file may not gain any, an unlisted file
may have none, and a file whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-loose-table-baseline`.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

BASELINE_PATH = Path(__file__).resolve().parent / "loose_tables.json"

_TAG_RE = re.compile(r"^(\s*)---@(param|return|field|type)\b(.*)$")
_PARAM_HEAD_RE = re.compile(r"^(?:[A-Za-z_][A-Za-z0-9_]*|\.\.\.)\??\s+")
_FIELD_HEAD_RE = re.compile(
    r"^(?:(?:public|private|protected|package)\s+)?"
    r"(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)\??\s+"
)
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\??")
_BARE_TABLE_RE = re.compile(r"(?<![\w.])table(?![\w.<])")


@dataclass(frozen=True)
class LooseTable:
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
        if ch in "<({[":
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
        i += m.end()
        end = _scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag == "type":
        spans: list[tuple[int, int]] = []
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
        # Optional return value name before a comma (e.g. `---@return string key, table val`)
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


def scan(text: str) -> list[LooseTable]:
    """Every `---@param`, `---@return`, `---@field`, or `---@type` with a bare `table` type."""
    found: list[LooseTable] = []
    for line_no, line in enumerate(text.splitlines(), start=1):
        m = _TAG_RE.match(line)
        if not m:
            continue
        tag = m.group(2)
        rest = m.group(3)
        base_offset = m.start(3)
        for start, end in _type_spans(tag, rest, base_offset):
            segment = line[start:end]
            hit = _BARE_TABLE_RE.search(segment)
            if hit:
                found.append(LooseTable(
                    line=line_no,
                    col=start + hit.start() + 1,
                    tag=tag,
                    snippet=line.strip(),
                ))
                break
    return found


def count_by_file(findings: dict[str, list[LooseTable]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "Bare `table` annotations per file, from before the rule "
                    "(tools/ci/loose_tables.py). Counts only go down: replace bare `table` "
                    "with a `---@class`, inline record, or `table<K, V>`, then run "
                    "python3 tools/ci/lua_check.py --update-loose-table-baseline",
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
