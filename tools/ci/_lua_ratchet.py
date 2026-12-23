#!/usr/bin/env python3
"""Shared LuaLS doc-comment parser and per-file baseline ratchet helpers."""

from __future__ import annotations

import json
import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path

_TAG_RE = re.compile(r"---@(param|return|field|type|cast|overload|alias|generic)\b(.*)$")
_PARAM_HEAD_RE = re.compile(r"^(?:[A-Za-z_][A-Za-z0-9_]*|\.\.\.)\??\s+")
_FIELD_HEAD_RE = re.compile(
    r"^(?:(?:public|private|protected|package)\s+)?"
    r"(?:(?P<bracket>\[[^\]]+\])|[A-Za-z_][A-Za-z0-9_]*)\??\s+"
)
_CAST_HEAD_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_.\[\]]*\s+(?:[+-]\s*)?")
_ALIAS_HEAD_RE = re.compile(r"^(?P<name>[A-Za-z_][A-Za-z0-9_]*)\s+")
_GENERIC_NAME_RE = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_IDENT_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*\??")
_LONG_OPEN_RE = re.compile(r"\[(=*)\[")
_INLINE_AS_HEAD_RE = re.compile(r"^\s*(@as)\b")
_STRING_LIT_RE = re.compile(r'"[^"]*"|\'[^\']*\'')


def scan_one_type(s: str, start: int) -> int:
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


def type_spans(
    tag: str,
    rest: str,
    base_offset: int,
    excluded_aliases: frozenset[str] | set[str] | None = None,
) -> list[tuple[int, int]]:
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
        end = scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag == "field":
        m = _FIELD_HEAD_RE.match(rest[i:])
        if not m:
            return []
        spans: list[tuple[int, int]] = []
        if m.group("bracket"):
            # Include bracketed index key type (e.g. `---@field [any] string`)
            b_start = i + m.start("bracket") + 1
            b_end = i + m.end("bracket") - 1
            if b_end > b_start:
                spans.append((base_offset + b_start, base_offset + b_end))
        i += m.end()
        end = scan_one_type(rest, i)
        if end > i:
            spans.append((base_offset + i, base_offset + end))
        return spans

    if tag == "cast":
        m = _CAST_HEAD_RE.match(rest[i:])
        if not m:
            return []
        i += m.end()
        end = scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag == "alias":
        m = _ALIAS_HEAD_RE.match(rest[i:])
        if not m:
            return []
        if excluded_aliases and m.group("name") in excluded_aliases:
            return []
        i += m.end()
        end = scan_one_type(rest, i)
        return [(base_offset + i, base_offset + end)] if end > i else []

    if tag == "generic":
        spans = []
        while i < n:
            while i < n and rest[i].isspace():
                i += 1
            if i >= n or rest[i] == "#":
                break
            m = _GENERIC_NAME_RE.match(rest, i)
            if not m:
                break
            i = m.end()
            while i < n and rest[i].isspace():
                i += 1
            if i < n and rest[i] == ":":
                i += 1
                while i < n and rest[i].isspace():
                    i += 1
                end = scan_one_type(rest, i)
                if end > i:
                    spans.append((base_offset + i, base_offset + end))
                    i = end
                while i < n and rest[i].isspace():
                    i += 1
            if i < n and rest[i] == ",":
                i += 1
                continue
            break
        return spans

    if tag in ("type", "overload"):
        spans = []
        while i < n:
            while i < n and rest[i].isspace():
                i += 1
            if i >= n or rest[i] == "#":
                break
            end = scan_one_type(rest, i)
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
        end = scan_one_type(rest, i)
        if end == i:
            break
        spans.append((base_offset + i, base_offset + end))
        i = end
        while i < n and rest[i].isspace():
            i += 1
        if i < n and rest[i] == ",":
            i += 1
            continue
        # Optional return value name before a comma (e.g. `---@return string key, any val`)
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


def inline_as_spans(line: str) -> list[tuple[int, int, int]]:
    """Return (at_offset, start, end) offsets of type expressions inside inline `--[[@as ...]]` casts."""
    spans: list[tuple[int, int, int]] = []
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
                at_offset = inner_start + m_as.start(1)
                t_start = m_as.end(1)
                while t_start < len(inner) and inner[t_start].isspace():
                    t_start += 1
                t_end = scan_one_type(inner, t_start)
                if t_end > t_start:
                    spans.append((at_offset, inner_start + t_start, inner_start + t_end))
            i = close_pos + len(close_tok)
        else:
            i += 1
    return spans


def _find_doc_tag(line: str) -> tuple[str, str, int] | None:
    """Find a standalone or trailing `---@<tag>` comment outside Lua string literals.

    Returns `(tag, rest, base_offset)` if found, or `None`.
    """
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
                close_pos = line.find(close_tok, m_open.end())
                if close_pos == -1:
                    break
                i = close_pos + len(close_tok)
                continue
            m = _TAG_RE.match(line, i)
            if m:
                return (m.group(1), m.group(2), m.start(2))
            break
        else:
            i += 1
    return None


def mask_string_literals(segment: str) -> str:
    """Replace quoted string literal types with spaces of equal length."""
    return _STRING_LIT_RE.sub(lambda m: " " * len(m.group(0)), segment)


def scan_token(
    text: str,
    token_re: re.Pattern[str],
    excluded_aliases: frozenset[str] | set[str] | None = None,
) -> list[tuple[int, int, str, str]]:
    """Find every LuaLS type annotation line matching `token_re` inside a type expression.

    Returns `(line_no, col_1based, tag, stripped_line)` tuples, ignoring prose
    descriptions and quoted string literal types.
    """
    found: list[tuple[int, int, str, str]] = []
    for line_no, line in enumerate(text.splitlines(), start=1):
        matched = False
        doc_tag = _find_doc_tag(line)
        if doc_tag is not None:
            tag, rest, base_offset = doc_tag
            for start, end in type_spans(tag, rest, base_offset, excluded_aliases=excluded_aliases):
                segment = mask_string_literals(line[start:end])
                hit = token_re.search(segment)
                if hit:
                    found.append((line_no, start + hit.start() + 1, tag, line.strip()))
                    matched = True
                    break
        if not matched:
            for _at_offset, start, end in inline_as_spans(line):
                segment = mask_string_literals(line[start:end])
                hit = token_re.search(segment)
                if hit:
                    found.append((line_no, start + hit.start() + 1, "as", line.strip()))
                    break
    return found


@dataclass(frozen=True)
class RatchetResult:
    over: dict[str, tuple[int, int]]  # file -> (found, allowed): fails
    stale: dict[str, tuple[int, int]]  # file -> (found, allowed) with found < allowed: fails until lowered


def count_by_file(findings: Mapping[str, Sequence[object]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path, comment: str) -> None:
    data = {
        "_comment": comment,
        "files": dict(sorted(counts.items())),
    }
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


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
