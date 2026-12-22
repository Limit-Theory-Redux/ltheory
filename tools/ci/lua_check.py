#!/usr/bin/env python3
"""Run luacheck and lua-language-server static/type analysis on Lua scripts.

Supports two modes:
  --mode changed : Fail only on diagnostics in added/modified script/**/*.lua files
                   relative to --base-ref (ideal for PRs and incremental adoption).
  --mode all     : Fail on diagnostics across all script/**/*.lua files.

Both tools run at Warning level and above. LuaLS always analyzes the whole
repository workspace (engine `ffi_ext` files contribute types the scripts use)
so cross-file `require(...)` types resolve, then filters reported diagnostics to
the target file set. luacheck and LuaLS run at the same time, and LuaLS splits
its files across one worker per CPU (`--jobs`).

The check fails closed: a LuaLS or luacheck run that crashed, was killed, or
ended without its completion report counts as a failure, never as "no issues".

lua-language-server is pinned to LUALS_VERSION. If it is not on PATH (and no
--luals-bin is given), the pinned release is downloaded once into a cache
directory, so local runs and CI see the same diagnostics.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import hmac
import json
import os
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Iterable, Sequence
from urllib.parse import unquote, urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import any_annotations  # noqa: E402
import bare_functions  # noqa: E402
import catchall_aliases  # noqa: E402
import exact_classes  # noqa: E402
import explicit_unknown  # noqa: E402
import libphx_stub  # noqa: E402
import loose_tables  # noqa: E402
import no_unknown  # noqa: E402
import runtime_casts  # noqa: E402
import untyped_params  # noqa: E402


REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT_DIR = "script"
TOOLS_DIR = "tools"
FFI_EXT_DIR = "engine/lib/phx/script/ffi_ext"
META_LUA_DIR = "engine/lib/phx/script/meta"
# Engine Lua checked by LuaLS: hand-written wrappers/stubs (ffi_ext,
# meta_manual) plus auto-generated FFI type stubs (meta). Vendored libraries
# (e.g. lfs_ffi.lua) are not checked.
ENGINE_LUA_DIRS = (
    FFI_EXT_DIR,
    "engine/lib/phx/script/meta_manual",
    META_LUA_DIR,
)
CHECKED_DIRS = (SCRIPT_DIR, TOOLS_DIR, *ENGINE_LUA_DIRS)
LUALS_VERSION = "3.19.2"
LUALS_RELEASE_URL = (
    "https://github.com/LuaLS/lua-language-server/releases/download/{v}/lua-language-server-{v}-{plat}.{ext}"
)
# Verified SHA-256 digests for the pinned LUALS_VERSION release archives.
# Update these whenever LUALS_VERSION is bumped.
LUALS_SHA256 = {
    "linux-x64": "93ad326b10f6c00911dd8c450fa098332dbd8f9f45d1052f5636a2d54479b947",
    "linux-arm64": "17b8e401a874440adeb649e5024c364f2bb9d15156c74a40e56d1ae9a1b2e4f2",
    "darwin-x64": "6f2174ece5ec63bcd9d5b22b2c902445c1cd9045fafe48c62602448ebf4c09cc",
    "darwin-arm64": "79149584320a23bd5fcd5bc31f47a1975acd8a4560a0e89036bb1016fa61687f",
    "win32-x64": "4a3dc851b3b31e7b75a23f645d1ba4a2137579a55f5fa4edbb17a3e2a6254044",
}
# LuaLS silently skips files bigger than this (Lua.workspace.preloadFileSize, KB)
# and stops loading after this many files (Lua.workspace.maxPreload).
LUALS_PRELOAD_FILE_KB = 500
LUALS_MAX_PRELOAD = 5000
LUACHECK_LINE_RE = re.compile(
    r"^(?P<file>.+?):(?P<line>\d+):(?P<col>\d+):\s+\((?P<code>[EW]\d+)\)\s+(?P<msg>.+)$"
)
SEVERITY_NAMES = {1: "error", 2: "warning", 3: "info", 4: "hint"}
CHECKLEVEL_MAX_SEVERITY = {"Error": 1, "Warning": 2, "Information": 3}
MAX_GH_ANNOTATIONS = 50


class CheckError(RuntimeError):
    """A checker did not run to completion; its silence proves nothing."""


@dataclass(frozen=True)
class Diagnostic:
    tool: str
    file: str
    line: int
    col: int
    severity: str  # "error", "warning" or "info"
    code: str
    message: str


def normalize_rel_path(path: Path) -> str:
    try:
        rel = path.resolve().relative_to(REPO_ROOT.resolve())
        return rel.as_posix()
    except ValueError:
        return path.as_posix()


def uri_to_rel_path(uri: str) -> str:
    parsed = urlparse(uri)
    raw_path = unquote(parsed.path)
    # Handle Windows file:///C:/... URIs
    if len(raw_path) >= 3 and raw_path[0] == "/" and raw_path[2] == ":":
        raw_path = raw_path[1:]
    return normalize_rel_path(Path(raw_path))


def is_zero_sha(ref: str) -> bool:
    return bool(ref) and set(ref) == {"0"}


def git_diff_names(*diff_args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "diff", "--name-only", "--diff-filter=ACMR", *diff_args, "--", *CHECKED_DIRS],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )


def get_changed_lua_files(base_ref: str | None) -> list[str]:
    attempts: list[list[str]] = []
    if base_ref and not is_zero_sha(base_ref):
        attempts.append([f"{base_ref}...HEAD"])
        # Two-dot diff in case the merge base isn't available in a shallow clone
        attempts.append([base_ref, "HEAD"])
    attempts.append(["HEAD~1", "HEAD"])

    proc = None
    for diff_args in attempts:
        proc = git_diff_names(*diff_args)
        if proc.returncode == 0:
            break
        print(f"Warning: git diff {' '.join(diff_args)} failed: {proc.stderr.strip()}", file=sys.stderr)
    if proc is None or proc.returncode != 0:
        # Unknowable change set: check everything rather than nothing.
        raise CheckError("could not work out which Lua files changed; use --mode all")

    files = {
        rel
        for rel in (line.strip().replace("\\", "/") for line in proc.stdout.splitlines())
        if rel.endswith(".lua") and (REPO_ROOT / rel).is_file()
    }
    return sorted(files)


def list_script_lua_files() -> list[Path]:
    vendored = REPO_ROOT / SCRIPT_DIR / "jit"  # in .luarc.json's workspace.ignoreDir
    return [p for p in (REPO_ROOT / SCRIPT_DIR).rglob("*.lua") if vendored not in p.parents]


def list_checked_lua_files() -> list[Path]:
    files = list_script_lua_files()
    files.extend((REPO_ROOT / TOOLS_DIR).rglob("*.lua"))
    for extra in ENGINE_LUA_DIRS:
        files.extend((REPO_ROOT / extra).rglob("*.lua"))
    return sorted(files)


def is_checked_path(rel_file: str) -> bool:
    return any(rel_file.startswith(f"{d}/") for d in CHECKED_DIRS)


def check_preload_limits() -> None:
    """LuaLS skips oversized files and stops past maxPreload without saying so."""
    files = list_checked_lua_files()
    too_big = [p for p in files if p.stat().st_size > LUALS_PRELOAD_FILE_KB * 1024]
    if too_big:
        names = ", ".join(normalize_rel_path(p) for p in too_big)
        raise CheckError(
            f"lua-language-server would silently skip files over {LUALS_PRELOAD_FILE_KB} KB: {names}. "
            "Split them, or raise Lua.workspace.preloadFileSize in .luarc.json and LUALS_PRELOAD_FILE_KB here."
        )
    if len(files) > LUALS_MAX_PRELOAD * 0.9:
        raise CheckError(
            f"{len(files)} Lua files is close to lua-language-server's maxPreload ({LUALS_MAX_PRELOAD}); "
            "raise Lua.workspace.maxPreload in .luarc.json and LUALS_MAX_PRELOAD here."
        )


# --------------------------------------------------------------------------- missing requires

# LuaLS does not error on an unresolved `require("...")` string: it silently
# types the result as `unknown`, which also hides invalid method calls on it.
# Check every literal `require` against the runtime search paths so typos and
# renamed modules fail statically instead of crashing on a lazy code path.
REQUIRE_SEARCH_PATTERNS = (
    "script/{m}.lua",
    "script/{m}/__init__.lua",
    "script/{m}.ext.lua",
    "script/{m}.ffi.lua",
    "engine/lib/phx/script/{m}.lua",
    "engine/lib/phx/script/ffi_ext/{m}.lua",
    "engine/lib/phx/script/ffi_gen/{m}.lua",
    "engine/lib/phx/script/ffi_common/{m}.lua",
    "tools/{m}.lua",
)
BUILTIN_LUA_MODULES = frozenset({
    "ffi", "jit", "bit", "string", "table", "math", "io", "os", "debug",
    "package", "coroutine", "lfs", "jit.opt", "jit.util", "jit.v", "jit.dump",
    "jit.p", "jit.zone", "jit.bc", "table.new", "table.clear",
})
REQUIRE_LITERAL_RE = re.compile(
    r"""(?<![.\w:])require\s*(?:\(\s*(["'])([^"']+)\1\s*\)|(["'])([^"']+)\3(?!\s*\.\.))"""
)
BLOCK_COMMENT_RE = re.compile(r"--\[(=*)\[.*?\]\1\]", re.DOTALL)


def module_exists(module_name: str, repo_root: Path = REPO_ROOT) -> bool:
    if module_name in BUILTIN_LUA_MODULES:
        return True
    rel = module_name.replace(".", "/")
    return any((repo_root / pat.format(m=rel)).is_file() for pat in REQUIRE_SEARCH_PATTERNS)


def find_missing_requires(rel_path: str, text: str, repo_root: Path = REPO_ROOT) -> list[Diagnostic]:
    """Every literal `require(...)` whose target module does not exist on disk."""
    stripped = BLOCK_COMMENT_RE.sub(lambda m: "\n" * m.group(0).count("\n"), text)
    found: list[Diagnostic] = []
    for number, line in enumerate(stripped.splitlines(), start=1):
        code = re.sub(r"--.*$", "", line)
        for match in REQUIRE_LITERAL_RE.finditer(code):
            module_name = match.group(2) if match.group(2) is not None else match.group(4)
            if not module_exists(module_name, repo_root):
                found.append(Diagnostic(
                    "require-check",
                    rel_path,
                    number,
                    match.start() + 1,
                    "error",
                    "missing-require",
                    f"module '{module_name}' not found on Lua search path",
                ))
    return found


def check_requires(target_set: set[str] | None) -> list[Diagnostic]:
    found: list[Diagnostic] = []
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        if target_set is not None and rel not in target_set:
            continue
        found.extend(find_missing_requires(rel, path.read_text(encoding="utf-8", errors="replace")))
    return found


# --------------------------------------------------------------------------- suppressions

# A finding is fixed, not hidden: no checker is told to look away, and no value is
# typed `any` to get past one. A cast to a real type (`--[[@as Engine]]` on an
# ffi.cast) states a fact the checker cannot see, and stays allowed.
SUPPRESSION_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"---@diagnostic\b"), "a `---@diagnostic` directive hides LuaLS findings: fix them"),
    (re.compile(r"--\[=*\[\s*@diagnostic\b"),
     "a `--[[@diagnostic]]` directive hides LuaLS findings: fix them"),
    (re.compile(r"@as\s+any\b"), "`@as any` turns type checking off for a value: give it its real type"),
    (re.compile(r"---@(?:type|cast\s+\w+)\s+any(?:\[\])?\s*$"),
     "a value typed `any` is not checked: give it its real type"),
    (re.compile(r"--\s*luacheck\s*:"), "an inline `luacheck:` directive hides luacheck findings: fix them"),
)


META_MANUAL_DIR = "engine/lib/phx/script/meta_manual"
META_MANUAL_SUPPRESSION_PATTERNS: tuple[tuple[re.Pattern[str], str], ...] = (
    (
        re.compile(r"table\s*<\s*string\s*,\s*any\s*>"),
        "`table<string, any>` in meta_manual/ disables LuaLS field and nil checks: "
        "use an explicit `---@class (exact)` or typed map",
    ),
)


def suppression_files() -> list[Path]:
    return list_checked_lua_files()


def find_suppressions(rel_path: str, text: str) -> list[Diagnostic]:
    """Every line of `text` that tells a checker to look away."""
    patterns = SUPPRESSION_PATTERNS
    if rel_path.startswith(f"{META_MANUAL_DIR}/"):
        patterns = (*SUPPRESSION_PATTERNS, *META_MANUAL_SUPPRESSION_PATTERNS)
    found: list[Diagnostic] = []
    for number, line in enumerate(text.splitlines(), start=1):
        matched = False
        for pattern, message in patterns:
            match = pattern.search(line)
            if match:
                found.append(Diagnostic("suppression", rel_path, number, match.start() + 1, "error",
                                        "suppression", message))
                matched = True
                break
        if not matched:
            as_col = any_annotations.find_inline_as_any(line)
            if as_col is not None:
                found.append(Diagnostic(
                    "suppression",
                    rel_path,
                    number,
                    as_col,
                    "error",
                    "suppression",
                    "`@as` with `any` turns type checking off for a value: give it its real type",
                ))
    return found


def check_suppressions(target_set: set[str] | None) -> list[Diagnostic]:
    found: list[Diagnostic] = []
    for path in suppression_files():
        rel = normalize_rel_path(path)
        if target_set is not None and rel not in target_set:
            continue
        found.extend(find_suppressions(rel, path.read_text(encoding="utf-8", errors="replace")))
    return found


# --------------------------------------------------------------------------- untyped parameters


def scan_untyped_params() -> dict[str, list[untyped_params.UntypedParam]]:
    """Every checked file's named functions with parameters of no declared type."""
    found = {}
    for path in list_checked_lua_files():
        hits = untyped_params.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[normalize_rel_path(path)] = hits
    return found


def check_untyped_params(target_set: set[str] | None) -> list[Diagnostic]:
    """The ratchet (untyped_params.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    found = scan_untyped_params()
    counts = untyped_params.count_by_file(found)
    result = untyped_params.ratchet(counts, untyped_params.load_baseline(), target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in found.get(rel, []):
            diags.append(Diagnostic(
                "untyped-params", rel, hit.line, hit.col, "error", "untyped-param",
                f"parameter `{hit.param}` has no `---@param {hit.param} Type`; "
                f"this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "untyped-params", rel, 1, 1, "error", "untyped-param-baseline",
            f"{n} untyped parameter(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-untyped-baseline`"))
    return diags


# --------------------------------------------------------------------------- loose tables


def scan_loose_tables() -> dict[str, list[loose_tables.LooseTable]]:
    """Every checked file's bare `table` annotations (excluding auto-generated meta/)."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        if rel.startswith(f"{META_LUA_DIR}/"):
            continue
        hits = loose_tables.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[rel] = hits
    return found


def check_loose_tables(target_set: set[str] | None) -> list[Diagnostic]:
    """The ratchet (loose_tables.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    found = scan_loose_tables()
    counts = loose_tables.count_by_file(found)
    result = loose_tables.ratchet(counts, loose_tables.load_baseline(), target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in found.get(rel, []):
            tag_label = "--[[@as ...]]" if hit.tag == "as" else f"---@{hit.tag}"
            diags.append(Diagnostic(
                "loose-tables", rel, hit.line, hit.col, "error", "loose-table",
                f"bare `table` in `{tag_label}` disables LuaLS field and shape checks: "
                f"use a `---@class`, inline record, or `table<K, V>`; this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "loose-tables", rel, 1, 1, "error", "loose-table-baseline",
            f"{n} bare `table` annotation(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-loose-table-baseline`"))
    return diags


# --------------------------------------------------------------------------- any annotations


def scan_any_annotations() -> dict[str, list[any_annotations.AnyAnnotation]]:
    """Every checked file's explicit `any` type annotations (excluding auto-generated meta/)."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        if rel.startswith(f"{META_LUA_DIR}/"):
            continue
        hits = any_annotations.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[rel] = hits
    return found


def check_any_annotations(
    target_set: set[str] | None,
    found: dict[str, list[any_annotations.AnyAnnotation]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (any_annotations.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    hits_by_file = scan_any_annotations() if found is None else found
    counts = any_annotations.count_by_file(hits_by_file)
    base = any_annotations.load_baseline() if baseline is None else baseline
    result = any_annotations.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in hits_by_file.get(rel, []):
            tag_label = "--[[@as ...]]" if hit.tag == "as" else f"---@{hit.tag}"
            diags.append(Diagnostic(
                "any-annotations", rel, hit.line, hit.col, "error", "any-annotation",
                f"explicit `any` in `{tag_label}` disables LuaLS field, nil, and shape checks: "
                f"use a concrete `---@class`, inline record, generic, or `unknown`; "
                f"this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "any-annotations", rel, 1, 1, "error", "any-annotation-baseline",
            f"{n} `any` annotation(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-any-baseline`"))
    return diags


def update_any_baseline(
    found: dict[str, list[any_annotations.AnyAnnotation]],
    baseline_path: Path = any_annotations.BASELINE_PATH,
) -> int:
    """Rewrite any_annotations.json from current findings, never raising an existing file's count."""
    counts = any_annotations.count_by_file(found)
    if baseline_path.exists():
        old = any_annotations.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} `any` annotation(s), allowed {allowed}", file=sys.stderr)
            print(
                "The allowance only goes down: replace `any` with a concrete `---@class`, "
                "inline record, generic, or `unknown`.",
                file=sys.stderr,
            )
            return 1
    any_annotations.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- catch-all aliases


def scan_catchall_aliases() -> dict[str, list[catchall_aliases.CatchallAlias]]:
    """Every checked file's catch-all alias (`TableVal`, `TableKey`, `TableValue`) annotations."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        hits = catchall_aliases.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[rel] = hits
    return found


def check_catchall_aliases(
    target_set: set[str] | None,
    found: dict[str, list[catchall_aliases.CatchallAlias]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (catchall_aliases.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    hits_by_file = scan_catchall_aliases() if found is None else found
    counts = catchall_aliases.count_by_file(hits_by_file)
    base = catchall_aliases.load_baseline() if baseline is None else baseline
    result = catchall_aliases.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in hits_by_file.get(rel, []):
            tag_label = "--[[@as ...]]" if hit.tag == "as" else f"---@{hit.tag}"
            diags.append(Diagnostic(
                "catchall-aliases", rel, hit.line, hit.col, "error", "catchall-alias",
                f"catch-all alias (`TableVal`/`TableKey`/`TableValue`) in `{tag_label}` disables LuaLS "
                f"field, nil, and argument checks: use a concrete `---@class`, union, or `---@generic`; "
                f"this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "catchall-aliases", rel, 1, 1, "error", "catchall-alias-baseline",
            f"{n} catch-all alias annotation(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-catchall-alias-baseline`"))
    return diags


def update_catchall_alias_baseline(
    found: dict[str, list[catchall_aliases.CatchallAlias]],
    baseline_path: Path = catchall_aliases.BASELINE_PATH,
) -> int:
    """Rewrite catchall_aliases.json from current findings, never raising an existing file's count."""
    counts = catchall_aliases.count_by_file(found)
    if baseline_path.exists():
        old = catchall_aliases.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} catch-all alias annotation(s), allowed {allowed}", file=sys.stderr)
            print(
                "The allowance only goes down: replace `TableVal`/`TableKey`/`TableValue` with "
                "concrete `---@class` records, unions, or `---@generic` parameters.",
                file=sys.stderr,
            )
            return 1
    catchall_aliases.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- explicit unknown


def scan_explicit_unknown() -> dict[str, list[explicit_unknown.ExplicitUnknown]]:
    """Every checked file's explicit `unknown` type annotations."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        hits = explicit_unknown.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[rel] = hits
    return found


def check_explicit_unknown(
    target_set: set[str] | None,
    found: dict[str, list[explicit_unknown.ExplicitUnknown]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (explicit_unknown.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    hits_by_file = scan_explicit_unknown() if found is None else found
    counts = explicit_unknown.count_by_file(hits_by_file)
    base = explicit_unknown.load_baseline() if baseline is None else baseline
    result = explicit_unknown.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in hits_by_file.get(rel, []):
            tag_label = "--[[@as ...]]" if hit.tag == "as" else f"---@{hit.tag}"
            diags.append(Diagnostic(
                "explicit-unknown", rel, hit.line, hit.col, "error", "explicit-unknown",
                f"explicit `unknown` in `{tag_label}` erases LuaLS field, nil, and argument checks: "
                f"use a concrete `---@class`, union, or `---@generic`; "
                f"this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "explicit-unknown", rel, 1, 1, "error", "explicit-unknown-baseline",
            f"{n} explicit `unknown` annotation(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-explicit-unknown-baseline`"))
    return diags


def update_explicit_unknown_baseline(
    found: dict[str, list[explicit_unknown.ExplicitUnknown]],
    baseline_path: Path = explicit_unknown.BASELINE_PATH,
) -> int:
    """Rewrite explicit_unknown.json from current findings, never raising an existing file's count."""
    counts = explicit_unknown.count_by_file(found)
    if baseline_path.exists():
        old = explicit_unknown.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} explicit `unknown` annotation(s), allowed {allowed}", file=sys.stderr)
            print(
                "The allowance only goes down: replace explicit `unknown` with "
                "concrete `---@class` records, unions, or `---@generic` parameters.",
                file=sys.stderr,
            )
            return 1
    explicit_unknown.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- bare functions


def scan_bare_functions() -> dict[str, list[bare_functions.BareFunction]]:
    """Every checked file's bare `function` type annotations (excluding auto-generated meta/)."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        if rel.startswith(f"{META_LUA_DIR}/"):
            continue
        hits = bare_functions.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[rel] = hits
    return found


def check_bare_functions(
    target_set: set[str] | None,
    found: dict[str, list[bare_functions.BareFunction]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (bare_functions.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    hits_by_file = scan_bare_functions() if found is None else found
    counts = bare_functions.count_by_file(hits_by_file)
    base = bare_functions.load_baseline() if baseline is None else baseline
    result = bare_functions.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in hits_by_file.get(rel, []):
            tag_label = "--[[@as ...]]" if hit.tag == "as" else f"---@{hit.tag}"
            diags.append(Diagnostic(
                "bare-functions", rel, hit.line, hit.col, "error", "bare-function",
                f"bare `function` in `{tag_label}` disables LuaLS signature checks: "
                f"use an explicit `fun(...)` signature or typed `---@class`; "
                f"this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "bare-functions", rel, 1, 1, "error", "bare-function-baseline",
            f"{n} bare `function` annotation(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-bare-function-baseline`"))
    return diags


def update_bare_function_baseline(
    found: dict[str, list[bare_functions.BareFunction]],
    baseline_path: Path = bare_functions.BASELINE_PATH,
) -> int:
    """Rewrite bare_functions.json from current findings, never raising an existing file's count."""
    counts = bare_functions.count_by_file(found)
    if baseline_path.exists():
        old = bare_functions.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} bare `function` annotation(s), allowed {allowed}", file=sys.stderr)
            print(
                "The allowance only goes down: replace bare `function` with an explicit "
                "`fun(...)` signature or typed `---@class`.",
                file=sys.stderr,
            )
            return 1
    bare_functions.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- exact classes


def scan_exact_classes() -> dict[str, list[exact_classes.NonExactClass]]:
    """Every checked file's non-exact `---@class` declarations (excluding auto-generated meta/)."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        if rel.startswith(f"{META_LUA_DIR}/"):
            continue
        hits = exact_classes.scan(path.read_text(encoding="utf-8", errors="replace"))
        if hits:
            found[rel] = hits
    return found


def check_exact_classes(
    target_set: set[str] | None,
    found: dict[str, list[exact_classes.NonExactClass]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (exact_classes.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    hits_by_file = scan_exact_classes() if found is None else found
    counts = exact_classes.count_by_file(hits_by_file)
    base = exact_classes.load_baseline() if baseline is None else baseline
    result = exact_classes.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in hits_by_file.get(rel, []):
            diags.append(Diagnostic(
                "exact-classes", rel, hit.line, hit.col, "error", "exact-class",
                f"`---@class {hit.name}` omits `(exact)`, disabling LuaLS `inject-field` checks: "
                f"mark closed classes `---@class (exact) {hit.name}` or declare a typed `[K]` dynamic indexer; "
                f"this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "exact-classes", rel, 1, 1, "error", "exact-class-baseline",
            f"{n} non-exact `---@class` declaration(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-exact-class-baseline`"))
    return diags


def update_exact_class_baseline(
    found: dict[str, list[exact_classes.NonExactClass]],
    baseline_path: Path = exact_classes.BASELINE_PATH,
) -> int:
    """Rewrite exact_classes.json from current findings, never raising an existing file's count."""
    counts = exact_classes.count_by_file(found)
    if baseline_path.exists():
        old = exact_classes.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} non-exact `---@class` declaration(s), allowed {allowed}", file=sys.stderr)
            print(
                "The allowance only goes down: mark closed classes `---@class (exact)` "
                "or declare a typed `[K]` dynamic indexer.",
                file=sys.stderr,
            )
            return 1
    exact_classes.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- runtime casts


def scan_runtime_casts() -> dict[str, list[runtime_casts.RuntimeCast]]:
    """Every checked file's ratcheted runtime casts (excluding auto-generated meta/)."""
    found = {}
    for path in list_checked_lua_files():
        rel = normalize_rel_path(path)
        if rel.startswith(f"{META_LUA_DIR}/"):
            continue
        hits = runtime_casts.scan(path.read_text(encoding="utf-8", errors="replace"), rel)
        if hits:
            found[rel] = hits
    return found


def check_runtime_casts(
    target_set: set[str] | None,
    found: dict[str, list[runtime_casts.RuntimeCast]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (runtime_casts.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    hits_by_file = scan_runtime_casts() if found is None else found
    counts = runtime_casts.count_by_file(hits_by_file)
    base = runtime_casts.load_baseline() if baseline is None else baseline
    result = runtime_casts.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in hits_by_file.get(rel, []):
            if hit.kind == "cast":
                desc = "full-override `---@cast` bypasses LuaLS inference (use narrowing like `---@cast x -nil` or fix upstream types)"
            elif hit.kind == "broad-as":
                desc = "broad lossy `--[[@as ...]]` cast (`TableVal`/`TableValue`/`unknown`) bypasses LuaLS type checks"
            else:
                desc = "unchecked `--[[@as ...]]` cast bypasses LuaLS type checks (fix upstream types instead)"
            diags.append(Diagnostic(
                "runtime-casts", rel, hit.line, hit.col, "error", "runtime-cast",
                f"{desc}; this file may have {allowed} such, it has {n}"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "runtime-casts", rel, 1, 1, "error", "runtime-cast-baseline",
            f"{n} ratcheted cast(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-cast-baseline`"))
    return diags


def update_cast_baseline(
    found: dict[str, list[runtime_casts.RuntimeCast]],
    baseline_path: Path = runtime_casts.BASELINE_PATH,
) -> int:
    """Rewrite runtime_casts.json from current findings, never raising an existing file's count."""
    counts = runtime_casts.count_by_file(found)
    if baseline_path.exists():
        old = runtime_casts.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} ratcheted cast(s), allowed {allowed}", file=sys.stderr)
            print(
                "The allowance only goes down: fix upstream types or use narrowing (`---@cast x -nil`).",
                file=sys.stderr,
            )
            return 1
    runtime_casts.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- no-unknown


def check_no_unknown(
    no_unknown_by_file: dict[str, list[Diagnostic]],
    target_set: set[str] | None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """The ratchet (no_unknown.py): a file over its allowance fails with
    its findings; a file under it fails until the allowance is lowered."""
    counts = no_unknown.count_by_file(no_unknown_by_file)
    base = no_unknown.load_baseline() if baseline is None else baseline
    result = no_unknown.ratchet(counts, base, target_set)
    diags: list[Diagnostic] = []
    for rel, (n, allowed) in result.over.items():
        for hit in no_unknown_by_file.get(rel, []):
            msg = hit.message.splitlines()[0] if hit.message else "Cannot infer type of expression."
            diags.append(Diagnostic(
                "no-unknown", rel, hit.line, hit.col, "error", "no-unknown",
                f"{msg} (this file may have {allowed} such, it has {n})"))
    for rel, (n, allowed) in result.stale.items():
        diags.append(Diagnostic(
            "no-unknown", rel, 1, 1, "error", "no-unknown-baseline",
            f"{n} `no-unknown` diagnostic(s), down from {allowed}: lower the allowance with "
            "`python3 tools/ci/lua_check.py --update-no-unknown-baseline`"))
    return diags


def confirm_no_unknown(
    no_unknown_by_file: dict[str, list[Diagnostic]],
    target_set: set[str] | None,
    rerun_luals: Callable[[], list[Diagnostic]] | None = None,
    baseline: dict[str, int] | None = None,
) -> list[Diagnostic]:
    """Run `check_no_unknown`, re-verifying once on failure to filter LuaLS hash-order flakes.

    A file is confirmed *over* its allowance only if the intersection of both
    passes exceeds the baseline; a file is confirmed *stale* only if both passes
    independently fall below the baseline (preventing a downward hash-order flake
    in either pass from producing a false stale-baseline error).
    """
    diags = check_no_unknown(no_unknown_by_file, target_set, baseline=baseline)
    if not diags or rerun_luals is None:
        return diags
    mismatched_files = sorted({d.file for d in diags})
    print(
        f"no-unknown baseline mismatch in {len(mismatched_files)} file(s): {', '.join(mismatched_files)}",
        flush=True,
    )
    for d in sorted(diags, key=lambda d: (d.file, d.line, d.col)):
        first_line = d.message.splitlines()[0] if d.message else ""
        print(f"  pass 1: {d.file}:{d.line}:{d.col}: ({d.code}) {first_line}", flush=True)
    print("Re-running lua-language-server once to confirm no-unknown findings...", flush=True)
    _, second_by_file = no_unknown.partition_diagnostics(rerun_luals())
    confirmed = no_unknown.intersect_findings(no_unknown_by_file, second_by_file)
    base = no_unknown.load_baseline() if baseline is None else baseline
    first_counts = no_unknown.count_by_file(no_unknown_by_file)
    second_counts = no_unknown.count_by_file(second_by_file)
    confirmed_diags = check_no_unknown(confirmed, target_set, baseline=base)
    result = [
        d for d in confirmed_diags
        if d.code != "no-unknown-baseline"
        or max(first_counts.get(d.file, 0), second_counts.get(d.file, 0)) < base.get(d.file, 0)
    ]
    if len(result) < len(diags):
        cleared = len(diags) - len(result)
        print(
            f"Confirmation pass cleared {cleared} of {len(diags)} pass-1 no-unknown diagnostic(s) "
            f"({len(result)} confirmed).",
            flush=True,
        )
    return result


def resolve_no_unknown_targets(
    mode: str,
    no_unknown_scope: str | None,
    target_set: set[str] | None,
    base_ref: str | None,
    get_changed_files: Callable[[str | None], list[str]] | None = None,
) -> tuple[str, set[str] | None]:
    """Resolve the effective `(scope, target_set)` for `confirm_no_unknown`."""
    effective_scope = no_unknown_scope or mode
    if mode == "changed":
        if effective_scope == "all":
            raise ValueError("--no-unknown-scope all cannot be combined with --mode changed")
        return "changed", target_set
    if effective_scope == "changed":
        finder = get_changed_lua_files if get_changed_files is None else get_changed_files
        return "changed", set(finder(base_ref))
    return "all", None


def update_no_unknown_baseline(
    no_unknown_by_file: dict[str, list[Diagnostic]],
    baseline_path: Path = no_unknown.BASELINE_PATH,
) -> int:
    """Rewrite no_unknown.json from current findings, never raising an existing file's count."""
    counts = no_unknown.count_by_file(no_unknown_by_file)
    if baseline_path.exists():
        old = no_unknown.load_baseline(baseline_path)
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} `no-unknown` diagnostic(s), allowed {allowed}", file=sys.stderr)
            print("The allowance only goes down: annotate unknown expressions with concrete types.", file=sys.stderr)
            return 1
    no_unknown.write_baseline(counts, baseline_path)
    print(f"Wrote {baseline_path.name}: {sum(counts.values())} in {len(counts)} file(s).")
    return 0


# --------------------------------------------------------------------------- .luarc.json globals

META_LUA_DIRS = (
    "engine/lib/phx/script/meta",
    "engine/lib/phx/script/meta_manual",
)
# Top-level global variable or function declaration in a ---@meta file.
# A bare `---@class Foo` without `Foo = ...` or `function Foo(...)` does not
# declare a global value in LuaLS.
META_GLOBAL_DECL_RE = re.compile(
    r"^(?:function\s+(?P<fn>[A-Za-z_]\w*)\s*\(|(?P<var>[A-Za-z_]\w*)\s*=)",
    re.MULTILINE,
)


def declared_meta_globals(meta_dirs: Iterable[Path] | None = None) -> set[str]:
    """Every global name declared as a value or function in meta/ or meta_manual/."""
    dirs = list(meta_dirs) if meta_dirs is not None else [REPO_ROOT / d for d in META_LUA_DIRS]
    declared: set[str] = set()
    for d in dirs:
        if not d.is_dir():
            continue
        for path in sorted(d.rglob("*.lua")):
            text = path.read_text(encoding="utf-8", errors="replace")
            for match in META_GLOBAL_DECL_RE.finditer(text):
                name = match.group("fn") or match.group("var")
                if name:
                    declared.add(name)
    return declared


def _luarc_global_lines(luarc_text: str) -> dict[str, int]:
    """Map each entry in `.luarc.json`'s `diagnostics.globals` to its 1-based line number."""
    lines: dict[str, int] = {}
    in_globals = False
    for number, line in enumerate(luarc_text.splitlines(), start=1):
        if not in_globals:
            if re.search(r'"diagnostics\.globals"\s*:\s*\[', line):
                in_globals = True
                after_open = line.split("[", 1)[1]
                if "]" in after_open:
                    for m in re.finditer(r'"([^"]+)"', after_open.split("]", 1)[0]):
                        lines.setdefault(m.group(1), number)
                    in_globals = False
            continue
        if "]" in line:
            for m in re.finditer(r'"([^"]+)"', line.split("]", 1)[0]):
                lines.setdefault(m.group(1), number)
            break
        for m in re.finditer(r'"([^"]+)"', line):
            lines.setdefault(m.group(1), number)
    return lines


def find_untyped_luarc_globals(
    luarc_path: Path = REPO_ROOT / ".luarc.json",
    meta_dirs: Iterable[Path] | None = None,
) -> list[Diagnostic]:
    """Every entry in `.luarc.json` `diagnostics.globals` that lacks a typed meta stub."""
    text = luarc_path.read_text(encoding="utf-8")
    data = json.loads(text)
    entries = data.get("diagnostics.globals") or []
    if not isinstance(entries, list):
        raise CheckError(f"{luarc_path}: 'diagnostics.globals' must be a list")
    declared = declared_meta_globals(meta_dirs)
    line_map = _luarc_global_lines(text)
    rel = normalize_rel_path(luarc_path)
    found: list[Diagnostic] = []
    for name in entries:
        if not isinstance(name, str):
            continue
        if name not in declared:
            found.append(Diagnostic(
                "luarc-globals",
                rel,
                line_map.get(name, 1),
                1,
                "error",
                "untyped-global",
                f"global '{name}' in .luarc.json has no typed declaration in "
                "engine/lib/phx/script/meta/ or meta_manual/: add a `---@meta` stub in "
                "meta_manual/ and remove it from diagnostics.globals",
            ))
    return found


def check_luarc_globals() -> list[Diagnostic]:
    return find_untyped_luarc_globals()


# --------------------------------------------------------------------------- global namespace sync

GLOBALS_META_REL = "engine/lib/phx/script/meta_manual/Globals.lua"
NAMESPACE_CLASSES = {
    "Enums": "EnumsNamespace",
    "Config": "ConfigNamespace",
    "GameState": "GameStateNamespace",
    "Render": "RenderNamespace",
    "UI": "UINamespace",
    "UICore": "UICoreNamespace",
    "UIComponent": "UIComponentNamespace",
}
META_CLASS_RE = re.compile(r"^---@class(?:\s*\([^)]*\))?\s+([A-Za-z_]\w*)\b")
META_FIELD_RE = re.compile(r"^---@field\s+(?:public\s+)?([A-Za-z_]\w*)\??\b")


def declared_namespace_keys(globals_path: Path) -> tuple[dict[str, set[str]], dict[str, int]]:
    """Return (namespace -> declared top-level field names, namespace -> 1-based class line)."""
    class_to_ns = {cls: ns for ns, cls in NAMESPACE_CLASSES.items()}
    declared: dict[str, set[str]] = {ns: set() for ns in NAMESPACE_CLASSES}
    class_lines: dict[str, int] = {}
    current_ns: str | None = None
    for lineno, line in enumerate(globals_path.read_text(encoding="utf-8", errors="replace").splitlines(), start=1):
        m_cls = META_CLASS_RE.match(line)
        if m_cls:
            current_ns = class_to_ns.get(m_cls.group(1))
            if current_ns is not None:
                class_lines[current_ns] = lineno
            continue
        if current_ns is not None:
            m_fld = META_FIELD_RE.match(line)
            if m_fld:
                declared[current_ns].add(m_fld.group(1))
            elif not line.startswith("---"):
                current_ns = None
    return declared, class_lines


def _scan_prefixed_keys(
    files: Iterable[Path],
    prefix: str,
    repo_root: Path,
    include_methods: bool = False,
) -> dict[str, str]:
    keys: dict[str, str] = {}
    assign_re = re.compile(rf"^{re.escape(prefix)}\.([A-Za-z_]\w*)(?:\s*=|\s*\.)")
    fn_re = re.compile(rf"^function\s+{re.escape(prefix)}[:.]([A-Za-z_]\w*)\s*\(") if include_methods else None
    for path in files:
        rel = path.relative_to(repo_root).as_posix()
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            m = assign_re.match(line)
            if m:
                keys.setdefault(m.group(1), rel)
            elif fn_re:
                m2 = fn_re.match(line)
                if m2:
                    keys.setdefault(m2.group(1), rel)
    return keys


def _scan_gamestate_keys(gamestate_path: Path, repo_root: Path) -> dict[str, str]:
    keys: dict[str, str] = {}
    if not gamestate_path.is_file():
        return keys
    rel = gamestate_path.relative_to(repo_root).as_posix()
    in_root_table = False
    for line in gamestate_path.read_text(encoding="utf-8", errors="replace").splitlines():
        if not in_root_table:
            if re.match(r"^GameState\s*=\s*\{", line):
                in_root_table = True
                continue
        else:
            if line.startswith("}"):
                in_root_table = False
                continue
            m_tbl = re.match(r"^\s+([A-Za-z_]\w*)\s*=", line)
            if m_tbl:
                keys.setdefault(m_tbl.group(1), rel)
            continue
        m_assign = re.match(r"^GameState\.([A-Za-z_]\w*)\s*=", line)
        if m_assign:
            keys.setdefault(m_assign.group(1), rel)
            continue
        m_fn = re.match(r"^function\s+GameState[:.]([A-Za-z_]\w*)\s*\(", line)
        if m_fn:
            keys.setdefault(m_fn.group(1), rel)
    return keys


def expected_namespace_keys(repo_root: Path = REPO_ROOT) -> dict[str, dict[str, str]]:
    """Collect expected top-level keys for each global namespace from script/."""
    expected: dict[str, dict[str, str]] = {ns: {} for ns in NAMESPACE_CLASSES}

    enums_dir = repo_root / "script" / "Enums"
    if enums_dir.is_dir():
        expected["Enums"] = _scan_prefixed_keys(sorted(enums_dir.glob("*.lua")), "Enums", repo_root)

    config_dir = repo_root / "script" / "Config"
    if config_dir.is_dir():
        config_files = [
            p for p in sorted(config_dir.rglob("*.lua"))
            if "Rulesets" not in p.parts and "Scenarios" not in p.parts and p.name != "__init__.lua"
        ]
        expected["Config"] = _scan_prefixed_keys(config_files, "Config", repo_root, include_methods=True)

    expected["GameState"] = _scan_gamestate_keys(repo_root / "script" / "Types" / "GameState.lua", repo_root)

    render_dir = repo_root / "script" / "Render"
    if render_dir.is_dir():
        for p in sorted(render_dir.iterdir()):
            if p.is_file() and p.suffix == ".lua":
                expected["Render"][p.stem] = p.relative_to(repo_root).as_posix()
            elif p.is_dir():
                expected["Render"][p.name] = p.relative_to(repo_root).as_posix()

    ui_dir = repo_root / "script" / "UI"
    if ui_dir.is_dir():
        for p in sorted(ui_dir.iterdir()):
            if p.is_file() and p.suffix == ".lua":
                expected["UI"][p.stem] = p.relative_to(repo_root).as_posix()
            elif p.is_dir():
                expected["UI"][p.name] = p.relative_to(repo_root).as_posix()

    hmgui_dir = ui_dir / "HmGui"
    if (hmgui_dir / "UICore").is_dir():
        expected["UICore"] = _scan_prefixed_keys(sorted((hmgui_dir / "UICore").glob("*.lua")), "UICore", repo_root)
    if (hmgui_dir / "Components").is_dir():
        expected["UIComponent"] = _scan_prefixed_keys(
            sorted((hmgui_dir / "Components").rglob("*.lua")), "UIComponent", repo_root
        )

    return expected


def find_namespace_drift(repo_root: Path = REPO_ROOT) -> list[Diagnostic]:
    """Every runtime top-level namespace key missing from meta_manual/Globals.lua."""
    globals_path = repo_root / GLOBALS_META_REL
    if not globals_path.is_file():
        raise CheckError(f"missing global type stub: {globals_path}")
    declared, class_lines = declared_namespace_keys(globals_path)
    expected = expected_namespace_keys(repo_root)
    found: list[Diagnostic] = []
    for ns, cls_name in NAMESPACE_CLASSES.items():
        if ns not in class_lines:
            found.append(Diagnostic(
                "namespace-sync",
                GLOBALS_META_REL,
                1,
                1,
                "error",
                "namespace-drift",
                f"missing `---@class (exact) {cls_name}` declaration for global namespace '{ns}'",
            ))
            continue
        line = class_lines[ns]
        for key in sorted(set(expected[ns]) - declared[ns]):
            source_rel = expected[ns][key]
            found.append(Diagnostic(
                "namespace-sync",
                GLOBALS_META_REL,
                line,
                1,
                "error",
                "namespace-drift",
                f"global namespace '{ns}' is missing key '{key}' (defined in {source_rel}): "
                f"add `---@field {key} ...` to `{cls_name}` in {GLOBALS_META_REL}",
            ))
    return found


def check_namespace_sync() -> list[Diagnostic]:
    return find_namespace_drift()


# --------------------------------------------------------------------------- libphx stub sync


def check_libphx_stub_sync(repo_root: Path = REPO_ROOT) -> list[Diagnostic]:
    """Verify `meta_manual/LibPhx.lua` matches `ffi.cdef` and `ffi_common/` symbols exist."""
    findings = libphx_stub.check_libphx_stub(repo_root) + libphx_stub.check_ffi_common_symbols(repo_root)
    return [
        Diagnostic("libphx-stub", f.file, f.line, f.col, "error", f.code, f.message)
        for f in findings
    ]


# --------------------------------------------------------------------------- luacheck


def parse_luacheck_output(stdout: str) -> list[Diagnostic]:
    diagnostics: list[Diagnostic] = []
    for line in stdout.splitlines():
        m = LUACHECK_LINE_RE.match(line.strip())
        if not m:
            continue
        code = m.group("code")
        rel_file = m.group("file").replace("\\", "/")
        if rel_file.startswith("./"):
            rel_file = rel_file[2:]
        diagnostics.append(
            Diagnostic(
                tool="luacheck",
                file=rel_file,
                line=int(m.group("line")),
                col=int(m.group("col")),
                severity="error" if code.startswith("E") else "warning",
                code=code,
                message=m.group("msg"),
            )
        )
    return diagnostics


def run_luacheck(target_files: list[str] | None) -> list[Diagnostic]:
    luacheck_bin = shutil.which("luacheck")
    if not luacheck_bin:
        raise CheckError("luacheck executable not found on PATH (or pass --skip-luacheck)")

    if target_files is not None:
        targets = [f for f in target_files if not f.startswith(f"{META_LUA_DIR}/")]
        if not targets:
            return []
    else:
        targets = [SCRIPT_DIR, TOOLS_DIR, FFI_EXT_DIR]
    cmd = [
        luacheck_bin,
        "--config",
        str(REPO_ROOT / ".luacheckrc"),
        "--no-color",
        "--codes",
        "--formatter",
        "plain",
        *targets,
    ]
    proc = subprocess.run(cmd, cwd=REPO_ROOT, capture_output=True, text=True, check=False)
    return interpret_luacheck(proc.returncode, proc.stdout, proc.stderr)


def interpret_luacheck(returncode: int, stdout: str, stderr: str) -> list[Diagnostic]:
    # Exit codes: 0 clean, 1 warnings, 2 errors, 3 fatal (I/O, bad config), 4+ crash.
    if returncode not in (0, 1, 2):
        raise CheckError(f"luacheck failed with exit code {returncode}:\n{stderr}\n{stdout}")
    diagnostics = parse_luacheck_output(stdout)
    if returncode != 0 and not diagnostics:
        raise CheckError(
            f"luacheck exited with {returncode} but no diagnostic could be parsed from its output:\n{stdout}\n{stderr}"
        )
    if returncode == 0 and diagnostics:
        raise CheckError("luacheck reported issues but exited 0; its output format may have changed")
    return diagnostics


# --------------------------------------------------------------------------- lua-language-server


def luals_platform() -> tuple[str, str, str]:
    """(release platform tag, archive extension, binary name) for this machine."""
    system = platform.system()
    machine = platform.machine().lower()
    arch = "arm64" if machine in ("arm64", "aarch64") else "x64"
    if system == "Windows":
        return "win32-x64", "zip", "lua-language-server.exe"
    if system == "Darwin":
        return f"darwin-{arch}", "tar.gz", "lua-language-server"
    return f"linux-{arch}", "tar.gz", "lua-language-server"


def default_luals_dir() -> Path:
    base = os.environ.get("XDG_CACHE_HOME") or (
        os.environ.get("LOCALAPPDATA") if platform.system() == "Windows" else None
    )
    return Path(base or Path.home() / ".cache") / "meridian" / f"lua-language-server-{LUALS_VERSION}"


def _extract_zip_safely(zf: zipfile.ZipFile, dest: Path) -> None:
    dest_root = dest.resolve()
    for info in zf.infolist():
        name = info.filename
        parts = re.split(r"[/\\]", name)
        member_path = Path(name)
        if (
            member_path.is_absolute()
            or name.startswith(("/", "\\"))
            or (len(name) >= 2 and name[1] == ":")
            or ".." in parts
        ):
            raise CheckError(f"unsafe path in lua-language-server zip archive: {name!r}")
        resolved = (dest_root / member_path).resolve()
        if not resolved.is_relative_to(dest_root):
            raise CheckError(f"zip archive member escapes extraction directory: {name!r}")
    zf.extractall(dest)


def install_luals(dest: Path) -> Path:
    plat, ext, exe = luals_platform()
    binary = dest / "bin" / exe
    if binary.is_file():
        return binary
    expected_sha256 = LUALS_SHA256.get(plat)
    if not expected_sha256:
        raise CheckError(
            f"no pinned SHA-256 digest in LUALS_SHA256 for lua-language-server {LUALS_VERSION} platform {plat!r}"
        )
    url = LUALS_RELEASE_URL.format(v=LUALS_VERSION, plat=plat, ext=ext)
    print(f"Downloading lua-language-server {LUALS_VERSION} ({plat}) into {dest} ...")
    staging = Path(tempfile.mkdtemp(prefix="luals_dl_", dir=dest.parent if dest.parent.exists() else None))
    try:
        archive = staging / f"luals.{ext}"
        hasher = hashlib.sha256()
        with urllib.request.urlopen(url, timeout=120) as resp, open(archive, "wb") as fh:
            while chunk := resp.read(65536):
                fh.write(chunk)
                hasher.update(chunk)
        actual_sha256 = hasher.hexdigest()
        if not hmac.compare_digest(actual_sha256, expected_sha256.lower()):
            raise CheckError(
                f"SHA-256 mismatch for lua-language-server {LUALS_VERSION} ({plat}) from {url}; "
                f"expected {expected_sha256.lower()} (from LUALS_SHA256), got {actual_sha256}"
            )
        unpacked = staging / "unpacked"
        if ext == "zip":
            with zipfile.ZipFile(archive) as zf:
                _extract_zip_safely(zf, unpacked)
        else:
            with tarfile.open(archive) as tf:
                if hasattr(tarfile, "data_filter"):
                    tf.extractall(unpacked, filter="data")
                else:
                    tf.extractall(unpacked)
        if not (unpacked / "bin" / exe).is_file():
            raise CheckError(f"downloaded lua-language-server archive has no bin/{exe}: {url}")
        dest.parent.mkdir(parents=True, exist_ok=True)
        if dest.exists():
            shutil.rmtree(dest)
        shutil.move(str(unpacked), dest)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    return binary


def resolve_luals(luals_bin: str | None, luals_dir: Path, allow_install: bool) -> str:
    if luals_bin:
        resolved = shutil.which(luals_bin) or (luals_bin if Path(luals_bin).is_file() else None)
        if not resolved:
            raise CheckError(f"lua-language-server executable not found: {luals_bin}")
        return resolved
    _, _, exe = luals_platform()
    cached = luals_dir / "bin" / exe
    if cached.is_file():
        return str(cached)
    on_path = shutil.which("lua-language-server")
    if on_path and luals_version(on_path) == LUALS_VERSION:
        return on_path
    if allow_install:
        return str(install_luals(luals_dir))
    if on_path:
        return on_path  # wrong version; main() warns
    raise CheckError("lua-language-server not found on PATH or in the cache, and --no-install was given")


def luals_version(binary: str) -> str:
    proc = subprocess.run([binary, "--version"], capture_output=True, text=True, check=False)
    return proc.stdout.strip() or proc.stderr.strip()


def run_luals(
    luals_bin: str,
    target_set: set[str] | None,
    checklevel: str,
    jobs: int,
) -> list[Diagnostic]:
    with tempfile.TemporaryDirectory(prefix="luals_check_") as tmpdir:
        out_path = Path(tmpdir) / "check.json"
        cmd = [
            luals_bin,
            "--check",
            str(REPO_ROOT),
            "--configpath",
            str(REPO_ROOT / ".luarc.json"),
            f"--checklevel={checklevel}",
            f"--check_out_path={out_path}",
            f"--logpath={tmpdir}",
            f"--num_threads={jobs}",
            # Completion is recognised by LuaLS's English summary line.
            "--locale=en-us",
            # JSON only: no pretty-printed source snippets in the output, so a
            # line of Lua can't be mistaken for LuaLS's own messages.
            "--check_format=json",
        ]
        proc = subprocess.run(cmd, cwd=REPO_ROOT, capture_output=True, text=True, check=False)
        partials_missing = [
            i for i in range(1, jobs + 1) if jobs > 1 and not (Path(tmpdir) / f"check-partial-{i}.json").is_file()
        ]
        report_file = out_path / "check.json" if out_path.is_dir() else out_path
        report = report_file.read_text(encoding="utf-8") if report_file.is_file() else None
        return interpret_luals(proc.returncode, proc.stdout + proc.stderr, report, partials_missing, target_set, checklevel)


def interpret_luals(
    returncode: int,
    output: str,
    report: str | None,
    partials_missing: list[int],
    target_set: set[str] | None,
    checklevel: str,
) -> list[Diagnostic]:
    # LuaLS catches a crash inside its check loop, prints the traceback, and then
    # reports whatever it had diagnosed so far as a complete, successful run.
    if re.search(r"^stack traceback:", output, re.MULTILINE):
        raise CheckError(f"lua-language-server crashed during the check:\n{output}")
    if partials_missing:
        raise CheckError(
            f"lua-language-server worker(s) {partials_missing} wrote no results (killed or crashed):\n{output}"
        )
    if "Diagnosis complete" not in output:
        raise CheckError(f"lua-language-server ended without its completion report (exit {returncode}):\n{output}")
    if returncode not in (0, 1):
        raise CheckError(f"lua-language-server exited with code {returncode}:\n{output}")
    if report is None:
        raise CheckError(f"lua-language-server wrote no report file:\n{output}")

    data = json.loads(report.strip() or "{}")
    if isinstance(data, list) and not data:
        data = {}  # LuaLS serialises an empty result table as []
    if not isinstance(data, dict):
        raise CheckError(f"unexpected lua-language-server report format: {type(data).__name__}")

    raw_count = sum(len(entries or []) for entries in data.values())
    if returncode == 1 and raw_count == 0:
        raise CheckError(f"lua-language-server exited 1 but reported no diagnostics (a worker failed?):\n{output}")

    max_severity = CHECKLEVEL_MAX_SEVERITY[checklevel]
    diagnostics: list[Diagnostic] = []
    for uri, entries in data.items():
        rel_file = uri_to_rel_path(uri)
        if not is_checked_path(rel_file):
            continue
        if target_set is not None and rel_file not in target_set:
            continue
        for item in entries or []:
            sev_num = int(item.get("severity", 2))
            if sev_num > max_severity:
                continue
            start = item.get("range", {}).get("start", {})
            diagnostics.append(
                Diagnostic(
                    tool="lua-language-server",
                    file=rel_file,
                    line=int(start.get("line", 0)) + 1,
                    col=int(start.get("character", 0)) + 1,
                    severity=SEVERITY_NAMES.get(sev_num, "warning"),
                    code=str(item.get("code", "luals")),
                    message=str(item.get("message", "")).replace("\r\n", "\n").strip(),
                )
            )
    return diagnostics


# --------------------------------------------------------------------------- reporting


def escape_gh_message(msg: str) -> str:
    return msg.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def escape_gh_property(value: str) -> str:
    return escape_gh_message(value).replace(":", "%3A").replace(",", "%2C")


def emit_annotations(diagnostics: Iterable[Diagnostic]) -> None:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        return
    for idx, d in enumerate(diagnostics):
        if idx >= MAX_GH_ANNOTATIONS:
            print(
                f"::notice::Additional diagnostics omitted from annotations (showing first {MAX_GH_ANNOTATIONS}). "
                "See job log for full output."
            )
            break
        level = "error" if d.severity == "error" else "warning"
        title = escape_gh_property(f"{d.tool} ({d.code})")
        print(f"::{level} file={escape_gh_property(d.file)},line={d.line},col={d.col},title={title}::{escape_gh_message(d.message)}")


def write_step_summary(
    mode: str,
    target_files: list[str] | None,
    luacheck_diags: list[Diagnostic],
    luals_diags: list[Diagnostic],
    failures: list[str],
    suppression_diags: Sequence[Diagnostic] = (),
    no_unknown_scope: str | None = None,
) -> None:
    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if not summary_path:
        return

    all_diags = luacheck_diags + luals_diags + list(suppression_diags)
    errors = sum(1 for d in all_diags if d.severity == "error")
    warnings = len(all_diags) - errors
    scope_desc = f"{len(target_files)} changed Lua file(s)" if target_files is not None else "all files in `script/` and `tools/`"
    scope_flags = f"`--mode {mode}`"
    if no_unknown_scope and no_unknown_scope != mode:
        scope_flags += f", `--no-unknown-scope {no_unknown_scope}`"

    lines = [
        "## Lua Static & Type Analysis",
        "",
        f"- **Scope:** {scope_desc} ({scope_flags})",
        f"- **luacheck:** {len(luacheck_diags)} issue(s)",
        f"- **lua-language-server:** {len(luals_diags)} issue(s)",
        f"- **suppressions, untyped parameters, loose tables, any annotations, bare functions, exact classes, runtime casts, and no-unknown:** {len(suppression_diags)}",
        f"- **Total:** {errors} error(s), {warnings} warning(s)",
        "",
    ]
    for failure in failures:
        lines.append(f"> **Check did not complete:** {failure.splitlines()[0]}")
    if all_diags:
        lines.extend([
            "| Tool | Severity | Location | Code | Message |",
            "|------|----------|----------|------|---------|",
        ])
        for d in all_diags[:100]:
            safe_msg = d.message.replace("\n", " ").replace("|", "\\|")
            lines.append(f"| `{d.tool}` | {d.severity} | `{d.file}:{d.line}:{d.col}` | `{d.code}` | {safe_msg} |")
        if len(all_diags) > 100:
            lines.append(f"\n_...and {len(all_diags) - 100} more issue(s) in the workflow log._")
    elif not failures:
        lines.append("All checks passed with no errors or warnings.")

    with open(summary_path, "a", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")


# --------------------------------------------------------------------------- main


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run luacheck and lua-language-server checks.")
    parser.add_argument("--mode", choices=["changed", "all"], default="changed")
    parser.add_argument(
        "--no-unknown-scope",
        choices=["changed", "all"],
        default=None,
        help="Scope for the no-unknown ratchet and confirmation pass (default: matches --mode)",
    )
    parser.add_argument(
        "--base-ref",
        default=None,
        help="Git base ref/SHA for --mode changed or --no-unknown-scope changed",
    )
    parser.add_argument("--checklevel", choices=list(CHECKLEVEL_MAX_SEVERITY), default="Warning")
    parser.add_argument(
        "--luals-bin",
        default=None,
        help="lua-language-server binary (default: the pinned version from the cache, else PATH, else download)",
    )
    parser.add_argument("--luals-dir", type=Path, default=None, help="Where the pinned lua-language-server lives")
    parser.add_argument("--no-install", action="store_true", help="Never download lua-language-server")
    parser.add_argument("--install-only", action="store_true", help="Download the pinned lua-language-server and exit")
    parser.add_argument("--print-luals-version", action="store_true", help="Print the pinned LuaLS version and exit")
    parser.add_argument(
        "--jobs",
        type=int,
        default=os.cpu_count() or 1,
        help="lua-language-server worker processes (default: CPU count)",
    )
    parser.add_argument(
        "--update-untyped-baseline",
        action="store_true",
        help="Rewrite tools/ci/untyped_params.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-loose-table-baseline",
        action="store_true",
        help="Rewrite tools/ci/loose_tables.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-any-baseline",
        action="store_true",
        help="Rewrite tools/ci/any_annotations.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-catchall-alias-baseline",
        action="store_true",
        help="Rewrite tools/ci/catchall_aliases.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-explicit-unknown-baseline",
        action="store_true",
        help="Rewrite tools/ci/explicit_unknown.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-bare-function-baseline",
        action="store_true",
        help="Rewrite tools/ci/bare_functions.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-exact-class-baseline",
        action="store_true",
        help="Rewrite tools/ci/exact_classes.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-cast-baseline",
        action="store_true",
        help="Rewrite tools/ci/runtime_casts.json from today's findings, never raising a file's count, and exit",
    )
    parser.add_argument(
        "--update-no-unknown-baseline",
        action="store_true",
        help="Rewrite tools/ci/no_unknown.json from today's LuaLS findings, never raising a file's count, and exit",
    )
    parser.add_argument("--skip-luacheck", action="store_true")
    parser.add_argument("--skip-luals", action="store_true")
    parser.add_argument(
        "--skip-python-checks",
        action="store_true",
        help="Skip the pure-Python checks (requires, suppressions, ratchets, and sync checks)",
    )
    args = parser.parse_args(argv)

    if args.print_luals_version:
        print(LUALS_VERSION)
        return 0
    if args.update_untyped_baseline:
        counts = untyped_params.count_by_file(scan_untyped_params())
        old = untyped_params.load_baseline()
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if old and n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} untyped parameter(s), allowed {allowed}", file=sys.stderr)
            print("The allowance only goes down: give those parameters their `---@param` types.", file=sys.stderr)
            return 1
        untyped_params.write_baseline(counts)
        print(f"Wrote {untyped_params.BASELINE_PATH.name}: {sum(counts.values())} in {len(counts)} file(s).")
        return 0
    if args.update_loose_table_baseline:
        counts = loose_tables.count_by_file(scan_loose_tables())
        old = loose_tables.load_baseline()
        raised = {f: (n, old.get(f, 0)) for f, n in counts.items() if old and n > old.get(f, 0)}
        if raised:
            for f, (n, allowed) in sorted(raised.items()):
                print(f"{f}: {n} bare `table` annotation(s), allowed {allowed}", file=sys.stderr)
            print("The allowance only goes down: replace bare `table` with a `---@class`, inline record, or `table<K, V>`.", file=sys.stderr)
            return 1
        loose_tables.write_baseline(counts)
        print(f"Wrote {loose_tables.BASELINE_PATH.name}: {sum(counts.values())} in {len(counts)} file(s).")
        return 0
    if args.update_any_baseline:
        return update_any_baseline(scan_any_annotations())
    if args.update_catchall_alias_baseline:
        return update_catchall_alias_baseline(scan_catchall_aliases())
    if args.update_explicit_unknown_baseline:
        return update_explicit_unknown_baseline(scan_explicit_unknown())
    if args.update_bare_function_baseline:
        return update_bare_function_baseline(scan_bare_functions())
    if args.update_exact_class_baseline:
        return update_exact_class_baseline(scan_exact_classes())
    if args.update_cast_baseline:
        return update_cast_baseline(scan_runtime_casts())
    luals_dir = args.luals_dir or default_luals_dir()
    if args.install_only:
        print(install_luals(luals_dir))
        return 0
    jobs = max(1, args.jobs)
    if args.update_no_unknown_baseline:
        check_preload_limits()
        baseline_luals_bin = resolve_luals(args.luals_bin, luals_dir, not args.no_install)
        version = luals_version(baseline_luals_bin)
        print(f"lua-language-server {version} ({baseline_luals_bin}), {jobs} worker(s)")
        raw_first = run_luals(baseline_luals_bin, None, args.checklevel, jobs)
        _, first_by_file = no_unknown.partition_diagnostics(raw_first)
        raw_second = run_luals(baseline_luals_bin, None, args.checklevel, jobs)
        _, second_by_file = no_unknown.partition_diagnostics(raw_second)
        confirmed_by_file = no_unknown.intersect_findings(first_by_file, second_by_file)
        return update_no_unknown_baseline(confirmed_by_file)

    target_files: list[str] | None = None
    target_set: set[str] | None = None
    if args.mode == "changed":
        target_files = get_changed_lua_files(args.base_ref)
        if not target_files:
            early_diags = [] if args.skip_python_checks else check_luarc_globals() + check_libphx_stub_sync()
            if early_diags:
                print("\n=== .luarc.json globals & libphx stub sync ===")
                for d in early_diags:
                    print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
                emit_annotations(early_diags)
                write_step_summary(args.mode, [], [], [], [], early_diags)
                print(f"\nLua static analysis FAILED with {len(early_diags)} issue(s).", file=sys.stderr)
                return 1
            print("No changed Lua files under " + ", ".join(CHECKED_DIRS) + "; skipping static analysis.")
            write_step_summary(args.mode, [], [], [], [])
            return 0
        target_set = set(target_files)
        print(f"Checking {len(target_files)} changed Lua file(s):")
        for f in target_files:
            print(f"  - {f}")
    else:
        print("Checking all Lua files under script/ and tools/...")

    try:
        no_unknown_scope, no_unknown_target_set = resolve_no_unknown_targets(
            args.mode, args.no_unknown_scope, target_set, args.base_ref
        )
    except ValueError as e:
        parser.error(str(e))
    if args.mode == "all" and no_unknown_scope == "changed":
        assert no_unknown_target_set is not None
        if no_unknown_target_set:
            print(f"Scoping no-unknown ratchet to {len(no_unknown_target_set)} changed Lua file(s):")
            for f in sorted(no_unknown_target_set):
                print(f"  - {f}")
        else:
            print("Scoping no-unknown ratchet to 0 changed Lua file(s).")

    luals_bin: str | None = None
    if not args.skip_luals:
        check_preload_limits()
        luals_bin = resolve_luals(args.luals_bin, luals_dir, not args.no_install)
        version = luals_version(luals_bin)
        print(f"lua-language-server {version} ({luals_bin}), {jobs} worker(s)")
        if version != LUALS_VERSION:
            print(
                f"Warning: lua-language-server {version} is not the pinned {LUALS_VERSION} that CI uses; "
                "diagnostics may differ. Drop --luals-bin to use the pinned build.",
                file=sys.stderr,
            )

    # luacheck (single-threaded, seconds) runs alongside LuaLS (minutes).
    failures: list[str] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        luacheck_future = None if args.skip_luacheck else pool.submit(run_luacheck, target_files)
        luals_future = (
            None if luals_bin is None else pool.submit(run_luals, luals_bin, target_set, args.checklevel, jobs)
        )

        luacheck_diags: list[Diagnostic] = []
        if luacheck_future is not None:
            print("\n=== luacheck ===")
            try:
                luacheck_diags = luacheck_future.result()
                for d in luacheck_diags:
                    print(f"{d.file}:{d.line}:{d.col}: [{d.severity.upper()}] ({d.code}) {d.message}")
                print(f"luacheck found {len(luacheck_diags)} issue(s).")
            except CheckError as e:
                failures.append(f"luacheck: {e}")
                print(f"luacheck did not complete: {e}", file=sys.stderr)

        luals_diags: list[Diagnostic] = []
        no_unknown_by_file: dict[str, list[Diagnostic]] | None = None
        if luals_future is not None:
            print("\n=== lua-language-server ===", flush=True)
            try:
                raw_luals_diags = luals_future.result()
                luals_diags, no_unknown_by_file = no_unknown.partition_diagnostics(raw_luals_diags)
                for d in luals_diags:
                    first_line = d.message.splitlines()[0] if d.message else ""
                    print(f"{d.file}:{d.line}:{d.col}: [{d.severity.upper()}] ({d.code}) {first_line}")
                print(f"lua-language-server found {len(luals_diags)} issue(s).")
            except CheckError as e:
                failures.append(f"lua-language-server: {e}")
                print(f"lua-language-server did not complete: {e}", file=sys.stderr)

    require_diags: list[Diagnostic] = []
    suppression_diags: list[Diagnostic] = []
    untyped_diags: list[Diagnostic] = []
    loose_table_diags: list[Diagnostic] = []
    any_annotation_diags: list[Diagnostic] = []
    catchall_alias_diags: list[Diagnostic] = []
    explicit_unknown_diags: list[Diagnostic] = []
    bare_function_diags: list[Diagnostic] = []
    exact_class_diags: list[Diagnostic] = []
    runtime_cast_diags: list[Diagnostic] = []
    if not args.skip_python_checks:
        print("\n=== missing requires ===")
        require_diags = check_requires(target_set)
        for d in require_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(require_diags)} missing require(s).")

        print("\n=== suppressions ===")
        suppression_diags = check_suppressions(target_set)
        for d in suppression_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(suppression_diags)} suppression(s).")

        print("\n=== untyped parameters ===")
        untyped_diags = check_untyped_params(target_set)
        for d in untyped_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(untyped_diags)} issue(s) over the allowance (tools/ci/untyped_params.json).")

        print("\n=== loose tables ===")
        loose_table_diags = check_loose_tables(target_set)
        for d in loose_table_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(loose_table_diags)} issue(s) over the allowance (tools/ci/loose_tables.json).")

        print("\n=== any annotations ===")
        any_annotation_diags = check_any_annotations(target_set)
        for d in any_annotation_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(any_annotation_diags)} issue(s) over the allowance (tools/ci/any_annotations.json).")

        print("\n=== catch-all aliases ===")
        catchall_alias_diags = check_catchall_aliases(target_set)
        for d in catchall_alias_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(catchall_alias_diags)} issue(s) over the allowance (tools/ci/catchall_aliases.json).")

        print("\n=== explicit unknown ===")
        explicit_unknown_diags = check_explicit_unknown(target_set)
        for d in explicit_unknown_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(explicit_unknown_diags)} issue(s) over the allowance (tools/ci/explicit_unknown.json).")

        print("\n=== bare functions ===")
        bare_function_diags = check_bare_functions(target_set)
        for d in bare_function_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(bare_function_diags)} issue(s) over the allowance (tools/ci/bare_functions.json).")

        print("\n=== exact classes ===")
        exact_class_diags = check_exact_classes(target_set)
        for d in exact_class_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(exact_class_diags)} issue(s) over the allowance (tools/ci/exact_classes.json).")

        print("\n=== runtime casts ===")
        runtime_cast_diags = check_runtime_casts(target_set)
        for d in runtime_cast_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(runtime_cast_diags)} issue(s) over the allowance (tools/ci/runtime_casts.json).")

    no_unknown_diags: list[Diagnostic] = []
    if no_unknown_by_file is not None:
        print("\n=== no-unknown ===")
        try:
            rerun: Callable[[], list[Diagnostic]] | None = None
            if luals_bin is not None:
                confirmed_luals_bin = luals_bin

                def _rerun_luals() -> list[Diagnostic]:
                    return run_luals(confirmed_luals_bin, no_unknown_target_set, args.checklevel, jobs)

                rerun = _rerun_luals
            no_unknown_diags = confirm_no_unknown(no_unknown_by_file, no_unknown_target_set, rerun_luals=rerun)
        except CheckError as e:
            failures.append(f"lua-language-server (no-unknown confirmation): {e}")
            print(f"lua-language-server confirmation pass did not complete: {e}", file=sys.stderr)
        for d in no_unknown_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(no_unknown_diags)} issue(s) over the allowance (tools/ci/no_unknown.json).")

    luarc_global_diags: list[Diagnostic] = []
    namespace_sync_diags: list[Diagnostic] = []
    libphx_stub_diags: list[Diagnostic] = []
    if not args.skip_python_checks:
        print("\n=== .luarc.json globals ===")
        luarc_global_diags = check_luarc_globals()
        for d in luarc_global_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(luarc_global_diags)} untyped global(s) in .luarc.json.")

        print("\n=== global namespace sync ===")
        namespace_sync_diags = check_namespace_sync()
        for d in namespace_sync_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(namespace_sync_diags)} global namespace drift issue(s).")

        print("\n=== libphx stub sync ===")
        libphx_stub_diags = check_libphx_stub_sync()
        for d in libphx_stub_diags:
            print(f"{d.file}:{d.line}:{d.col}: [ERROR] ({d.code}) {d.message}")
        print(f"found {len(libphx_stub_diags)} libphx stub sync issue(s).")

    suppression_diags = (
        require_diags
        + suppression_diags
        + untyped_diags
        + loose_table_diags
        + any_annotation_diags
        + catchall_alias_diags
        + explicit_unknown_diags
        + bare_function_diags
        + exact_class_diags
        + runtime_cast_diags
        + no_unknown_diags
        + luarc_global_diags
        + namespace_sync_diags
        + libphx_stub_diags
    )

    all_diags = sorted(luacheck_diags + luals_diags + suppression_diags,
                       key=lambda d: (d.file, d.line, d.col, d.tool))
    emit_annotations(all_diags)
    for failure in failures:
        if os.environ.get("GITHUB_ACTIONS") == "true":
            print(f"::error title=Lua check did not complete::{escape_gh_message(failure)}")
    write_step_summary(
        args.mode,
        target_files,
        luacheck_diags,
        luals_diags,
        failures,
        suppression_diags,
        no_unknown_scope=no_unknown_scope,
    )

    if failures:
        print(f"\nLua static analysis could NOT COMPLETE ({len(failures)} tool failure(s)).", file=sys.stderr)
        return 2
    if all_diags:
        print(f"\nLua static analysis FAILED with {len(all_diags)} issue(s).", file=sys.stderr)
        return 1
    print("\nLua static analysis PASSED.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except CheckError as e:
        print(f"Lua static analysis could NOT RUN: {e}", file=sys.stderr)
        sys.exit(2)
