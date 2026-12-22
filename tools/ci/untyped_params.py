#!/usr/bin/env python3
"""Find named functions with parameters whose types were never declared.

LuaLS checks a value against the type it was declared with. Because
`.luarc.json` disables `type.inferParamType`, any parameter without a
`---@param` type is implicitly `any`, so call sites can pass wrong argument
types without any static analysis error. With `---@param p Type` the mistake
fails the static check instead.

The rule: every named function declaration (`function f(p)`, `function M.f(p)`,
`function M:f(p)`, `local function f(p)`) and non-table-literal statement
assignment (`M.f = function(p)`, `local f = function(p)`, `f = function(p)`)
declares each parameter's type with `---@param p Type` (or the whole signature
with `---@type fun(...)`). `self`, `_`-prefixed names, and `...` are exempt,
and so are anonymous callbacks and table-literal field callbacks
(`{ field = function(p) ... }`): LuaLS types those from the callee or table.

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


def _is_meta_file(lines: list[str]) -> bool:
    """True when the file header declares a LuaLS `---@meta` stub."""
    for line in lines:
        stripped = line.strip()
        if not stripped:
            continue
        if stripped.startswith("---@meta") and (len(stripped) == 8 or stripped[8].isspace()):
            return True
        if not stripped.startswith("--"):
            return False
    return False


def scan(text: str) -> list[UntypedParam]:
    """Every checkable parameter without a declared type on named functions and statement assignments."""
    code = list(tokenize(text))
    lines = text.splitlines()
    is_meta = _is_meta_file(lines)
    found: list[UntypedParam] = []
    stack: list[str] = []
    for i, tok in enumerate(code):
        in_table = bool(stack) and stack[-1] == "{"
        if tok.kind == "op" and tok.value in ("{", "("):
            stack.append(tok.value)
        elif tok.kind == "op" and tok.value == "}":
            if stack and stack[-1] == "{":
                stack.pop()
        elif tok.kind == "op" and tok.value == ")":
            if stack and stack[-1] == "(":
                stack.pop()
        elif tok.kind == "name" and tok.value in _OPENERS:
            stack.append(tok.value)
        elif tok.kind == "name" and tok.value in _CLOSERS:
            if stack and stack[-1] in _OPENERS:
                stack.pop()

        if tok.kind != "name" or tok.value != "function":
            continue
        j = i + 1
        if j < len(code) and code[j].kind == "name":
            named = True  # function f / M.f / M:f / local function f
            while j < len(code) and (code[j].kind == "name" or code[j].value in (".", ":")):
                j += 1
        else:  # statement assignment `f = function(...)`, `M.f = function(...)` (excluding table literals)
            named = (
                not in_table
                and i >= 2
                and code[i - 1].value == "="
                and code[i - 2].kind == "name"
            )
        if not named or j >= len(code) or code[j].value != "(":
            continue
        params = []
        j += 1
        while j < len(code) and code[j].value != ")":
            if code[j].kind == "name":
                params.append(code[j].value)
            j += 1

        # (the doc sits above the line the function starts on)
        stmt_line = tok.line
        doc = _doc_block(lines, stmt_line)
        if any(d.startswith("---@type") and "fun(" in d for d in doc):
            continue  # the whole signature is typed
        if is_meta and any(d.startswith("---@overload") and "fun(" in d for d in doc):
            continue  # meta stub signature is typed via overload
        typed = {m.group(1) for d in doc if (m := _PARAM_DOC_RE.match(d))}
        for p in params:
            if p == "self" or p.startswith("_") or p in typed:
                continue
            found.append(UntypedParam(stmt_line, _col_of(lines, stmt_line), p))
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
        "_comment": "Undocumented function parameters, per file, from before the rule "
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
