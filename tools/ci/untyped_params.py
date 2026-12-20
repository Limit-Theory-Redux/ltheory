#!/usr/bin/env python3
"""Find functions that index a parameter whose type was never declared.

LuaLS checks a value against the type it was declared with. A parameter with
no `---@param` type takes whatever is passed in, so a function that reads
`def.id` from it is never checked: pass it an item's name instead of its
definition and the game finds out at runtime ("table index is nil"). With
`---@param def ItemDefinition|nil` the mistake fails the static check instead.

The rule: a named function (`function M.f(p)`, `function M:f(p)`,
`local function f(p)`, `f = function(p)`) that indexes a parameter in its
body (`p.x`, `p[k]`, `p:m()`) declares that parameter's type with
`---@param p Type` (or the whole signature with `---@type fun(...)`).
`self`, `_`-prefixed names and `...` are exempt, and so are anonymous
functions passed as arguments: LuaLS types those from the callee.

The findings of the code that predates the rule are counted per file in
`untyped_params.json`, a ratchet: a file may not gain any, a file not listed
may have none, and a file that has lost some must have its count lowered
(`python3 tools/ci/lua_check.py --update-untyped-baseline`), so the backlog
only ever shrinks.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Iterator

BASELINE_PATH = Path(__file__).resolve().parent / "untyped_params.json"

_TOKEN_RE = re.compile(
    r"""
    (?P<ws>\s+)
  | (?P<lcomment>--\[(?P<lceq>=*)\[)
  | (?P<comment>--[^\n]*)
  | (?P<lstring>\[(?P<lseq>=*)\[)
  | (?P<string>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*')
  | (?P<name>[A-Za-z_][A-Za-z0-9_]*)
  | (?P<number>0[xX][0-9a-fA-F.]+(?:[pP][+-]?\d+)?(?:ULL|LL|ull|ll)?
               |\d+\.?\d*(?:[eE][+-]?\d+)?(?:ULL|LL|ull|ll|i)?
               |\.\d+(?:[eE][+-]?\d+)?)
  | (?P<op>\.\.\.|\.\.|==|~=|<=|>=|::|[-+*/%^\#<>=(){}\[\];:,.])
    """,
    re.VERBOSE,
)
_PARAM_DOC_RE = re.compile(
    r"^---@param\s+([A-Za-z_][A-Za-z0-9_]*)\??\s+"
    r"(?!(?:nil\s*\|\s*)?table(?:\[\])?(?:\s*\|\s*nil)?\??(?:\s|$|#))\S"
)
_OPENERS = frozenset(("function", "if", "do", "repeat"))
_CLOSERS = frozenset(("end", "until"))


@dataclass(frozen=True)
class Token:
    kind: str  # "name", "string", "number", "op"
    value: str
    line: int


@dataclass(frozen=True)
class UntypedParam:
    line: int  # the function's
    col: int
    param: str
    used_line: int  # where it is first indexed


def tokenize(text: str) -> Iterator[Token]:
    """The code tokens of Lua source; whitespace and comments dropped."""
    pos, line, n = 0, 1, len(text)
    while pos < n:
        m = _TOKEN_RE.match(text, pos)
        if not m:  # a stray byte: step over it
            line += text[pos] == "\n"
            pos += 1
            continue
        kind = m.lastgroup or ""
        start_line = line
        if kind in ("lcomment", "lstring"):
            close = "]" + (m.group("lceq") if kind == "lcomment" else m.group("lseq")) + "]"
            end = text.find(close, m.end())
            end = n if end < 0 else end + len(close)
            value = text[pos:end]
            pos = end
            kind = "comment" if kind == "lcomment" else "string"
        else:
            value = m.group(0)
            pos = m.end()
        line += value.count("\n")
        if kind not in ("ws", "comment"):
            yield Token(kind, value, start_line)


def _doc_block(lines: list[str], def_line: int) -> list[str]:
    """The `---` lines straight above a line."""
    out = []
    ln = def_line - 1
    while ln >= 1 and lines[ln - 1].lstrip().startswith("---"):
        out.append(lines[ln - 1].strip())
        ln -= 1
    return out


def _col_of(lines: list[str], line: int) -> int:
    text = lines[line - 1] if 0 < line <= len(lines) else ""
    return len(text) - len(text.lstrip()) + 1


def scan(text: str) -> list[UntypedParam]:
    """Every named function's indexed parameter without a declared type."""
    code = list(tokenize(text))
    lines = text.splitlines()
    found: list[UntypedParam] = []
    for i, tok in enumerate(code):
        if tok.kind != "name" or tok.value != "function":
            continue
        j = i + 1
        if j < len(code) and code[j].kind == "name":
            named = True  # function f / M.f / M:f
            while j < len(code) and (code[j].kind == "name" or code[j].value in (".", ":")):
                j += 1
        else:  # `f = function(...)`, `M.f = function(...)`, `{ f = function(...) }`
            named = i >= 2 and code[i - 1].value == "=" and code[i - 2].kind == "name"
        if not named or j >= len(code) or code[j].value != "(":
            continue
        params = []
        j += 1
        while j < len(code) and code[j].value != ")":
            if code[j].kind == "name":
                params.append(code[j].value)
            j += 1
        body_start = j + 1
        depth, b = 1, body_start
        while b < len(code) and depth > 0:
            if code[b].kind == "name":
                if code[b].value in _OPENERS:
                    depth += 1
                elif code[b].value in _CLOSERS:
                    depth -= 1
            b += 1
        body_end = b - 1  # the closing `end`

        # (the doc sits above the line the function starts on)
        stmt_line = tok.line
        doc = _doc_block(lines, stmt_line)
        if any(d.startswith("---@type") and "fun(" in d for d in doc):
            continue  # the whole signature is typed
        typed = {m.group(1) for d in doc if (m := _PARAM_DOC_RE.match(d))}
        for p in params:
            if p == "self" or p.startswith("_") or p in typed:
                continue
            for t in range(body_start, body_end):
                c = code[t]
                if c.kind != "name" or c.value != p:
                    continue
                if t > 0 and code[t - 1].value in (".", ":"):
                    continue  # a field of the same name
                if t + 1 < len(code) and code[t + 1].value in (".", "[", ":"):
                    found.append(UntypedParam(stmt_line, _col_of(lines, stmt_line), p, c.line))
                    break
    return found


def count_by_file(findings: dict[str, list[UntypedParam]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "Functions that index an untyped parameter, per file, from before the rule "
                    "(tools/ci/untyped_params.py). Counts only go down: fix one, then run "
                    "python3 tools/ci/lua_check.py --update-untyped-baseline",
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
