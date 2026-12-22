#!/usr/bin/env python3
"""Find `---@class` declarations lacking the `(exact)` attribute.

LuaLS disables `inject-field` checks on class methods and bound table literals
whenever a class omits `(exact)`, and pollutes the class with inferred fields so
subsequent `undefined-field` diagnostics disappear. Marking closed classes
`---@class (exact)` restores real static field checking.

This module scans hand-written checked Lua scopes (`script/`, `tools/`,
`engine/lib/phx/script/meta_manual/`, and `engine/lib/phx/script/ffi_ext/`,
excluding auto-generated `engine/lib/phx/script/meta/` and `script/jit/`),
flagging every `---@class` declaration that lacks the `exact` attribute unless
its consecutive `---@field` block declares a dynamic `[K]` indexer (such as
`---@field [string] V` or `---@field [integer] V`).

Existing non-exact classes are tracked per file in `exact_classes.json` as a
downward-only ratchet: a file may not gain any, an unlisted file may have none,
and a file whose count drops must have its baseline lowered with
`python3 tools/ci/lua_check.py --update-exact-class-baseline`.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path

BASELINE_PATH = Path(__file__).resolve().parent / "exact_classes.json"

_CLASS_RE = re.compile(r"^(\s*)---@class\b(.*)$")
_ATTR_RE = re.compile(r"^\s*\(([^)]*)\)\s*(.*)$")
_CLASS_NAME_RE = re.compile(r"^\s*([A-Za-z_][\w.]*)")
_FIELD_RE = re.compile(r"^\s*---@field\b(.*)$")
# Dynamic `[K]` indexer: bracketed key whose type does not start with a quote
# (literal string key like `["foo"]`) or digit (tuple index like `[1]`).
_DYNAMIC_INDEXER_RE = re.compile(
    r"^\s*(?:(?:public|private|protected|package)\s+)?\[\s*[^\]\s\"'\d][^\]]*\]"
)


@dataclass(frozen=True)
class NonExactClass:
    line: int
    col: int
    name: str
    snippet: str


def _has_exact_attr(attrs_text: str) -> bool:
    return any(part.strip() == "exact" for part in attrs_text.split(","))


def _block_has_dynamic_indexer(lines: list[str], class_idx: int) -> bool:
    """Return True if the consecutive doc block after `class_idx` declares a `[K]` indexer."""
    j = class_idx + 1
    n = len(lines)
    while j < n:
        stripped = lines[j].lstrip()
        if not stripped:
            break
        if stripped.startswith("---@class"):
            break
        if not stripped.startswith("--"):
            break
        fm = _FIELD_RE.match(lines[j])
        if fm and _DYNAMIC_INDEXER_RE.match(fm.group(1)):
            return True
        j += 1
    return False


def scan(text: str) -> list[NonExactClass]:
    """Every `---@class` lacking `exact` unless its consecutive `---@field` block has a dynamic `[K]` indexer."""
    lines = text.splitlines()
    found: list[NonExactClass] = []
    for idx, line in enumerate(lines):
        m = _CLASS_RE.match(line)
        if not m:
            continue
        rest = m.group(2)
        m_attr = _ATTR_RE.match(rest)
        if m_attr:
            if _has_exact_attr(m_attr.group(1)):
                continue
            name_rest = m_attr.group(2)
        else:
            name_rest = rest
        if _block_has_dynamic_indexer(lines, idx):
            continue
        m_name = _CLASS_NAME_RE.match(name_rest)
        name = m_name.group(1) if m_name else "<unnamed>"
        found.append(NonExactClass(
            line=idx + 1,
            col=len(m.group(1)) + 1,
            name=name,
            snippet=line.strip(),
        ))
    return found


def count_by_file(findings: dict[str, list[NonExactClass]]) -> dict[str, int]:
    return {f: len(v) for f, v in sorted(findings.items()) if v}


def load_baseline(path: Path = BASELINE_PATH) -> dict[str, int]:
    if not path.exists():
        return {}
    data = json.loads(path.read_text(encoding="utf-8"))
    return {str(k): int(v) for k, v in data.get("files", {}).items()}


def write_baseline(counts: dict[str, int], path: Path = BASELINE_PATH) -> None:
    data = {
        "_comment": "Non-exact `---@class` declarations per file, from before the rule "
                    "(tools/ci/exact_classes.py). Counts only go down: mark closed classes "
                    "`---@class (exact)` (or declare a typed `[K]` dynamic indexer for open maps), "
                    "then run python3 tools/ci/lua_check.py --update-exact-class-baseline",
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
