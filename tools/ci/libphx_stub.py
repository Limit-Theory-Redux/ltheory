#!/usr/bin/env python3
"""Generate and validate the typed `LibPhx` LuaLS stub from production `ffi.cdef` blocks.

Parses every C function declaration inside `ffi.cdef` across:
  - engine/lib/phx/script/ffi_gen/
  - engine/lib/phx/script/ffi_ext/
  - engine/lib/phx/script/ffi_common/

Maps C parameter and return types conservatively to LuaLS types so that
`require('libphx').lib` is statically checked for undefined symbols, wrong
argument counts, and type mismatches without false positives on valid FFI calls.

Usage:
  python3 tools/ci/libphx_stub.py --write   # regenerate engine/lib/phx/script/meta_manual/LibPhx.lua
  python3 tools/ci/libphx_stub.py --check   # verify stub freshness and ffi_common/ symbols
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

REPO_ROOT = Path(__file__).resolve().parents[2]
STUB_REL_PATH = "engine/lib/phx/script/meta_manual/LibPhx.lua"
LIBPHX_LUA_REL_PATH = "engine/lib/phx/script/libphx.lua"

FFI_SOURCE_DIRS = (
    "engine/lib/phx/script/ffi_gen",
    "engine/lib/phx/script/ffi_ext",
    "engine/lib/phx/script/ffi_common",
)
FFI_COMMON_DIR = "engine/lib/phx/script/ffi_common"
META_DIRS = (
    "engine/lib/phx/script/meta",
    "engine/lib/phx/script/meta_manual",
)

# Match `ffi.cdef [[ ... ]]` or `ffi.cdef([[ ... ]])` (including `=`, `==`, etc. long brackets).
_CDEF_RE = re.compile(
    r"ffi\.cdef\s*(?:\(\s*)?\[(=*)\[(.*?)\]\1\](?:\s*\))?",
    re.DOTALL,
)
_LUA_BLOCK_COMMENT_RE = re.compile(r"--\[(=*)\[.*?\]\1\]", re.DOTALL)
_C_BLOCK_COMMENT_RE = re.compile(r"/\*.*?\*/", re.DOTALL)
_C_LINE_COMMENT_RE = re.compile(r"//[^\n]*")
_TYPEDEF_STRUCT_RE = re.compile(
    r"typedef\s+struct\s+\w*\s*\{[^}]*\}\s*\w+\s*;",
    re.DOTALL,
)
_TYPEDEF_SIMPLE_RE = re.compile(r"typedef\s+([^;{]+?)\s+(\w+)\s*;")
_FUNC_DECL_RE = re.compile(r"^(.+?)\s+([A-Za-z_]\w*)\s*\((.*)\)$")
_META_TYPE_RE = re.compile(r"^---@(?:class|alias)(?:\s*\([^)]*\))?\s+([A-Za-z_]\w*)\b")
_META_CDATA_CLASS_RE = re.compile(
    r"^---@class(?:\s*\([^)]*\))?\s+([A-Za-z_]\w*)\s*:\s*[^#\n]*\bffi\.cdata\*"
)
_LIBPHX_SYM_RE = re.compile(r"\blibphx\.([A-Za-z_]\w*)\b")
_STRING_LITERAL_RE = re.compile(r"""'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"(?<!\\)""")

LUA_KEYWORDS = frozenset({
    "and", "break", "do", "else", "elseif", "end", "false", "for",
    "function", "goto", "if", "in", "local", "nil", "not", "or",
    "repeat", "return", "then", "true", "until", "while",
})

_C_INT32_TYPES = frozenset({
    "int", "int8", "int16", "int32", "int8_t", "int16_t", "int32_t",
    "uint", "uint8", "uint16", "uint32", "uint8_t", "uint16_t", "uint32_t",
    "short", "long", "uchar", "char", "signed", "unsigned",
    "unsigned int", "unsigned short", "unsigned long", "unsigned char",
    "signed int", "signed short", "signed long", "signed char",
})
_C_UINT64_TYPES = frozenset({"uint64", "uint64_t", "size_t", "usize"})
_C_INT64_TYPES = frozenset({"int64", "int64_t", "isize", "long long", "intptr_t"})
_C_FLOAT_TYPES = frozenset({"float", "double"})
_C_TYPE_KEYWORDS = frozenset({
    "int", "char", "short", "long", "float", "double", "void",
    "bool", "const", "signed", "unsigned", "struct",
})


@dataclass(frozen=True)
class CParam:
    c_type: str
    name: str | None


@dataclass(frozen=True)
class CFuncDecl:
    name: str
    return_type: str
    params: tuple[CParam, ...]
    source_file: str


@dataclass(frozen=True)
class StubFinding:
    file: str
    line: int
    col: int
    code: str
    message: str


def _strip_lua_comments(text: str) -> str:
    """Remove Lua block comments and line comments outside `ffi.cdef` blocks."""
    # Preserve newlines so line numbers stay accurate for diagnostics.
    no_block = _LUA_BLOCK_COMMENT_RE.sub(lambda m: "\n" * m.group(0).count("\n"), text)
    return "\n".join(re.sub(r"--.*$", "", line) for line in no_block.splitlines())


def _extract_cdef_blocks(text: str) -> list[str]:
    """Extract all C source strings passed to `ffi.cdef` in a Lua file."""
    # Strip Lua block comments first so commented-out ffi.cdef blocks are ignored.
    cleaned = _LUA_BLOCK_COMMENT_RE.sub("", text)
    blocks: list[str] = []
    for match in _CDEF_RE.finditer(cleaned):
        # Skip if `ffi.cdef` sits on a Lua line-commented line.
        line_start = cleaned.rfind("\n", 0, match.start()) + 1
        prefix = cleaned[line_start:match.start()]
        if "--" in prefix:
            continue
        blocks.append(match.group(2))
    return blocks


def _split_c_params(params_str: str) -> list[str]:
    """Split a C parameter list on top-level commas, respecting nested parentheses."""
    s = params_str.strip()
    if not s or s == "void":
        return []
    parts: list[str] = []
    depth = 0
    start = 0
    for idx, ch in enumerate(s):
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif ch == "," and depth == 0:
            part = s[start:idx].strip()
            if part:
                parts.append(part)
            start = idx + 1
    tail = s[start:].strip()
    if tail:
        parts.append(tail)
    return parts


def _parse_c_param(raw: str) -> CParam:
    """Split a single C parameter declaration into (c_type, optional name)."""
    s = " ".join(raw.split())
    if "(*" in s:
        # Function pointer parameter, e.g. `void (*)(int*, uint64)` or `void (*cb)(int*)`.
        m_fp = re.search(r"\(\*\s*([A-Za-z_]\w*)?\s*\)", s)
        name = m_fp.group(1) if m_fp and m_fp.group(1) else None
        return CParam(c_type=s, name=name)
    if s.endswith("*") or s.endswith("const") or s in ("void", "..."):
        return CParam(c_type=s, name=None)
    tokens = s.split()
    if len(tokens) == 1:
        return CParam(c_type=s, name=None)
    last = tokens[-1]
    if last in _C_TYPE_KEYWORDS or tokens[-2] == "struct":
        return CParam(c_type=s, name=None)
    # Handle array suffix on parameter name like `float v[4]`.
    if "[" in last:
        ident, suffix = last.split("[", 1)
        return CParam(c_type=" ".join(tokens[:-1]) + "[" + suffix, name=ident or None)
    return CParam(c_type=" ".join(tokens[:-1]), name=last)


def collect_meta_types(repo_root: Path = REPO_ROOT) -> tuple[frozenset[str], frozenset[str]]:
    """Collect LuaLS class/alias names and `ffi.cdata*` subclasses from `meta/` and `meta_manual/`."""
    types: set[str] = set()
    cdata_subclasses: set[str] = set()
    stub_path = (repo_root / STUB_REL_PATH).resolve()
    for rel_dir in META_DIRS:
        meta_dir = repo_root / rel_dir
        if not meta_dir.is_dir():
            continue
        for path in sorted(meta_dir.rglob("*.lua")):
            if path.resolve() == stub_path:
                continue
            for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
                m = _META_TYPE_RE.match(line)
                if m:
                    types.add(m.group(1))
                m_cd = _META_CDATA_CLASS_RE.match(line)
                if m_cd:
                    cdata_subclasses.add(m_cd.group(1))
    return frozenset(types), frozenset(cdata_subclasses)


def collect_c_declarations(
    repo_root: Path = REPO_ROOT,
) -> tuple[dict[str, CFuncDecl], dict[str, str]]:
    """Parse all production `ffi.cdef` function declarations and scalar typedefs."""
    typedefs: dict[str, str] = {}
    decls: dict[str, CFuncDecl] = {}

    typedef_files: list[Path] = []
    libphx_path = repo_root / LIBPHX_LUA_REL_PATH
    if libphx_path.is_file():
        typedef_files.append(libphx_path)

    source_files: list[Path] = []
    for rel_dir in FFI_SOURCE_DIRS:
        src_dir = repo_root / rel_dir
        if src_dir.is_dir():
            source_files.extend(sorted(src_dir.rglob("*.lua")))

    for path in typedef_files + source_files:
        text = path.read_text(encoding="utf-8", errors="replace")
        for block in _extract_cdef_blocks(text):
            cleaned = _C_LINE_COMMENT_RE.sub("", _C_BLOCK_COMMENT_RE.sub("", block))
            for m in _TYPEDEF_SIMPLE_RE.finditer(cleaned):
                target = " ".join(m.group(1).split())
                alias = m.group(2).strip()
                typedefs[alias] = target

    for path in source_files:
        rel = path.relative_to(repo_root).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        for block in _extract_cdef_blocks(text):
            cleaned = _C_LINE_COMMENT_RE.sub("", _C_BLOCK_COMMENT_RE.sub("", block))
            cleaned = _TYPEDEF_STRUCT_RE.sub("", cleaned)
            cleaned = _TYPEDEF_SIMPLE_RE.sub("", cleaned)
            for stmt in cleaned.split(";"):
                s = " ".join(stmt.split()).strip()
                if not s:
                    continue
                m_decl = _FUNC_DECL_RE.match(s)
                if not m_decl:
                    continue
                ret_type = m_decl.group(1).strip()
                func_name = m_decl.group(2).strip()
                params_raw = _split_c_params(m_decl.group(3))
                params = tuple(_parse_c_param(p) for p in params_raw)
                decls[func_name] = CFuncDecl(
                    name=func_name,
                    return_type=ret_type,
                    params=params,
                    source_file=rel,
                )

    return decls, typedefs


def _resolve_typedef(base: str, typedefs: dict[str, str]) -> str:
    seen: set[str] = set()
    cur = base
    while cur in typedefs and cur not in seen:
        seen.add(cur)
        nxt = typedefs[cur]
        if nxt.startswith("struct "):
            return cur
        cur = nxt
    return cur


def _normalize_c_type(c_type: str) -> tuple[str, int]:
    """Return (base_type_name, pointer_depth)."""
    s = " ".join(c_type.split())
    ptr_depth = s.count("*") + s.count("[")
    no_ptr = re.sub(r"\[[^\]]*\]", "", s).replace("*", " ")
    tokens = [tok for tok in no_ptr.split() if tok not in ("const", "struct", "volatile")]
    return " ".join(tokens), ptr_depth


_FUNC_PTR_RE = re.compile(r"^(.+?)\s*\(\*\s*(?:[A-Za-z_]\w*)?\s*\)\s*\((.*)\)$")


def _map_func_ptr_type(
    c_type: str,
    meta_types: frozenset[str],
    cdata_subclasses: frozenset[str],
    typedefs: dict[str, str],
) -> str:
    """Map a C function pointer type `ret (*[name])(params)` to `ffi.cdata*|fun(...)`."""
    m = _FUNC_PTR_RE.match(c_type)
    if not m:
        return "ffi.cdata*|fun()"
    ret_c_type = m.group(1).strip()
    params_raw = _split_c_params(m.group(2))
    used_names: set[str] = set()
    formatted_params: list[str] = []
    for idx, raw_param in enumerate(params_raw, start=1):
        param = _parse_c_param(raw_param)
        lua_type = (
            map_c_type(param.c_type, meta_types, cdata_subclasses, typedefs, is_return=False)
            or "ffi.cdata*|nil"
        )
        pname = _sanitize_param_name(param.name, idx, used_names)
        formatted_params.append(f"{pname}: {lua_type}")
    ret_type = map_c_type(ret_c_type, meta_types, cdata_subclasses, typedefs, is_return=True)
    sig = f"fun({', '.join(formatted_params)})"
    if ret_type is not None:
        sig = f"{sig}: {ret_type}"
    return f"ffi.cdata*|{sig}"


def map_c_type(
    c_type: str,
    meta_types: frozenset[str],
    cdata_subclasses: frozenset[str],
    typedefs: dict[str, str],
    *,
    is_return: bool,
) -> str | None:
    """Map a C type string to a conservative LuaLS type string."""
    s = " ".join(c_type.split())
    if "(*" in s:
        return "ffi.cdata*" if is_return else _map_func_ptr_type(s, meta_types, cdata_subclasses, typedefs)
    if s == "...":
        return "unknown"

    base, ptr_depth = _normalize_c_type(s)

    if base == "void" and ptr_depth == 0:
        return None if is_return else "nil"
    if base == "cstr" or (base == "char" and ptr_depth == 1):
        return "ffi.cdata*" if is_return else "string|ffi.cdata*|nil"
    if ptr_depth == 1 and base in meta_types:
        if is_return:
            return base if base in cdata_subclasses else "ffi.cdata*"
        return f"{base}|ffi.cdata*|nil"
    if ptr_depth == 1 and is_return:
        resolved_ptr = _resolve_typedef(base, typedefs)
        if resolved_ptr in _C_UINT64_TYPES and "FfiUint64Array" in meta_types:
            return "FfiUint64Array"
    if ptr_depth >= 1:
        return "ffi.cdata*" if is_return else "ffi.cdata*|nil"

    resolved = _resolve_typedef(base, typedefs)
    if resolved == "bool":
        return "boolean"
    if resolved in _C_FLOAT_TYPES:
        return "number"
    if resolved in _C_UINT64_TYPES:
        return "integer" if is_return else "number|uint64"
    if resolved in _C_INT64_TYPES:
        return "integer" if is_return else "number|int64"
    if resolved in _C_INT32_TYPES:
        return "integer" if is_return else "number"
    if base in meta_types:
        return base
    return "ffi.cdata*"


def _sanitize_param_name(name: str | None, index: int, used: set[str]) -> str:
    candidate = name if name and re.fullmatch(r"[A-Za-z_]\w*", name) else f"p{index}"
    if candidate in LUA_KEYWORDS:
        candidate = f"{candidate}_"
    base = candidate
    suffix = 2
    while candidate in used:
        candidate = f"{base}{suffix}"
        suffix += 1
    used.add(candidate)
    return candidate


def format_function_signature(
    decl: CFuncDecl,
    meta_types: frozenset[str],
    cdata_subclasses: frozenset[str],
    typedefs: dict[str, str],
) -> str:
    used_names: set[str] = set()
    formatted_params: list[str] = []
    for idx, param in enumerate(decl.params, start=1):
        if param.c_type.strip() == "...":
            formatted_params.append("...: unknown")
            continue
        lua_type = (
            map_c_type(param.c_type, meta_types, cdata_subclasses, typedefs, is_return=False)
            or "ffi.cdata*|nil"
        )
        pname = _sanitize_param_name(param.name, idx, used_names)
        formatted_params.append(f"{pname}: {lua_type}")
    ret_type = map_c_type(decl.return_type, meta_types, cdata_subclasses, typedefs, is_return=True)
    sig = f"fun({', '.join(formatted_params)})"
    if ret_type is not None:
        sig = f"{sig}: {ret_type}"
    return sig


def generate_stub_content(repo_root: Path = REPO_ROOT) -> str:
    """Render the deterministic contents of `engine/lib/phx/script/meta_manual/LibPhx.lua`."""
    decls, typedefs = collect_c_declarations(repo_root)
    meta_types, cdata_subclasses = collect_meta_types(repo_root)

    lines = [
        "-- AUTO-GENERATED by tools/ci/libphx_stub.py from production ffi.cdef blocks.",
        "-- Do not edit manually; regenerate with:",
        "--   python3 tools/ci/libphx_stub.py --write",
        "",
        "---@meta",
        "",
        "---@class (exact) LibPhx",
    ]
    for name in sorted(decls):
        sig = format_function_signature(decls[name], meta_types, cdata_subclasses, typedefs)
        lines.append(f"---@field public {name} {sig}")
    lines.append("")
    return "\n".join(lines)


def check_libphx_stub(repo_root: Path = REPO_ROOT) -> list[StubFinding]:
    """Verify `engine/lib/phx/script/meta_manual/LibPhx.lua` matches all `ffi.cdef` blocks."""
    stub_path = repo_root / STUB_REL_PATH
    expected = generate_stub_content(repo_root)
    if not stub_path.is_file():
        return [
            StubFinding(
                file=STUB_REL_PATH,
                line=1,
                col=1,
                code="libphx-stub-missing",
                message=(
                    f"{STUB_REL_PATH} is missing; regenerate it with "
                    "`python3 tools/ci/libphx_stub.py --write`"
                ),
            )
        ]
    actual = stub_path.read_text(encoding="utf-8", errors="replace")
    if actual != expected:
        return [
            StubFinding(
                file=STUB_REL_PATH,
                line=1,
                col=1,
                code="libphx-stub-stale",
                message=(
                    f"{STUB_REL_PATH} is out of sync with ffi.cdef declarations; "
                    "regenerate it with `python3 tools/ci/libphx_stub.py --write`"
                ),
            )
        ]
    return []


def check_ffi_common_symbols(
    repo_root: Path = REPO_ROOT,
    declared_symbols: Iterable[str] | None = None,
) -> list[StubFinding]:
    """Verify every `libphx.<Symbol>` lookup in `ffi_common/` exists in `ffi.cdef`."""
    if declared_symbols is None:
        decls, _ = collect_c_declarations(repo_root)
        known = frozenset(decls)
    else:
        known = frozenset(declared_symbols)

    ffi_common = repo_root / FFI_COMMON_DIR
    if not ffi_common.is_dir():
        return []

    findings: list[StubFinding] = []
    for path in sorted(ffi_common.rglob("*.lua")):
        rel = path.relative_to(repo_root).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        stripped = _strip_lua_comments(text)
        for lineno, line in enumerate(stripped.splitlines(), start=1):
            code = _STRING_LITERAL_RE.sub(lambda m: " " * len(m.group(0)), line)
            for match in _LIBPHX_SYM_RE.finditer(code):
                sym = match.group(1)
                if sym not in known:
                    findings.append(
                        StubFinding(
                            file=rel,
                            line=lineno,
                            col=match.start() + 1,
                            code="undefined-libphx-symbol",
                            message=(
                                f"`libphx.{sym}` is not declared in any production ffi.cdef block"
                            ),
                        )
                    )
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate or verify the LibPhx LuaLS stub from production ffi.cdef blocks."
    )
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--write",
        action="store_true",
        help=f"Regenerate {STUB_REL_PATH}",
    )
    mode.add_argument(
        "--check",
        action="store_true",
        help="Verify stub freshness and ffi_common/ symbol lookups",
    )
    args = parser.parse_args(argv)

    if args.write:
        content = generate_stub_content(REPO_ROOT)
        out_path = REPO_ROOT / STUB_REL_PATH
        out_path.write_text(content, encoding="utf-8", newline="\n")
        size_kb = out_path.stat().st_size / 1024.0
        func_count = sum(1 for line in content.splitlines() if line.startswith("---@field public "))
        print(f"Wrote {STUB_REL_PATH}: {func_count} functions ({size_kb:.1f} KB).")
        return 0

    findings = check_libphx_stub(REPO_ROOT) + check_ffi_common_symbols(REPO_ROOT)
    for f in findings:
        print(f"{f.file}:{f.line}:{f.col}: [ERROR] ({f.code}) {f.message}", file=sys.stderr)
    if findings:
        return 1
    print("LibPhx stub and ffi_common/ symbols are in sync.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
