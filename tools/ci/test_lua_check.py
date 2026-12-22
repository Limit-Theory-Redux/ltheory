#!/usr/bin/env python3
"""Unit tests for lua_check.py's handling of checker output.

They feed recorded (and deliberately broken) luacheck / lua-language-server
results through the interpreters, so they run in well under a second and need
neither tool installed: python3 tools/ci/test_lua_check.py
"""

from __future__ import annotations

import hashlib
import io
import json
import re
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))

import lua_check as lc  # noqa: E402

ROOT_URI = lc.REPO_ROOT.resolve().as_uri()
DONE_CLEAN = "Diagnosis completed, no problems found\n"
DONE_FOUND = "Diagnosis complete, 3 problems found, see /tmp/check.json\n"


def diag(line: int, severity: int, code: str = "need-check-nil") -> dict:
    return {
        "code": code,
        "message": "Need check nil.",
        "range": {"start": {"line": line - 1, "character": 4}, "end": {"line": line - 1, "character": 9}},
        "severity": severity,
    }


REPORT = json.dumps({
    f"{ROOT_URI}/script/UI/Window.lua": [diag(12, 1), diag(30, 2, "inject-field"), diag(40, 3, "unused-local")],
    # Vendored engine files are part of the workspace but outside the checked tree.
    f"{ROOT_URI}/engine/lib/phx/script/lfs_ffi.lua": [diag(18, 1, "redundant-parameter")],
})


class LuaLSInterpretation(unittest.TestCase):
    def interpret(self, returncode=1, output=DONE_FOUND, report=REPORT, missing=(), targets=None, level="Warning"):
        return lc.interpret_luals(returncode, output, report, list(missing), targets, level)

    def test_reports_script_diagnostics_at_or_above_level(self):
        diags = self.interpret()
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("script/UI/Window.lua", 12, "need-check-nil"),
            ("script/UI/Window.lua", 30, "inject-field"),
        ])
        self.assertEqual(diags[0].col, 5)
        self.assertEqual(diags[0].severity, "error")

    def test_reports_generated_meta_diagnostics(self):
        meta_report = json.dumps({
            f"{ROOT_URI}/engine/lib/phx/script/meta/Quat.lua": [diag(18, 1, "redundant-parameter")],
            f"{ROOT_URI}/engine/lib/phx/script/lfs_ffi.lua": [diag(10, 1, "undefined-global")],
        })
        diags = self.interpret(report=meta_report)
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("engine/lib/phx/script/meta/Quat.lua", 18, "redundant-parameter"),
        ])
        self.assertEqual(
            self.interpret(report=meta_report, targets={"engine/lib/phx/script/meta/Quat.lua"}),
            diags,
        )
        self.assertEqual(self.interpret(report=meta_report, targets={"script/Main.lua"}), [])

    def test_is_checked_path_includes_generated_meta(self):
        self.assertTrue(lc.is_checked_path("engine/lib/phx/script/meta/Quat.lua"))
        self.assertTrue(lc.is_checked_path("engine/lib/phx/script/meta_manual/FfiStructs.lua"))
        self.assertTrue(lc.is_checked_path("engine/lib/phx/script/ffi_ext/Mesh.lua"))
        self.assertTrue(lc.is_checked_path("tools/economy-sim.lua"))
        self.assertTrue(lc.is_checked_path("tools/lib/headless_env.lua"))
        self.assertFalse(lc.is_checked_path("engine/lib/phx/script/lfs_ffi.lua"))

    def test_reports_tools_diagnostics_and_changed_filtering(self):
        tools_report = json.dumps({
            f"{ROOT_URI}/tools/economy-sim.lua": [diag(368, 1, "need-check-nil")],
            f"{ROOT_URI}/tools/polity-sim.lua": [diag(60, 2, "assign-type-mismatch")],
        })
        all_diags = self.interpret(report=tools_report)
        self.assertEqual([(d.file, d.line, d.code) for d in all_diags], [
            ("tools/economy-sim.lua", 368, "need-check-nil"),
            ("tools/polity-sim.lua", 60, "assign-type-mismatch"),
        ])
        filtered = self.interpret(report=tools_report, targets={"tools/economy-sim.lua"})
        self.assertEqual([(d.file, d.line, d.code) for d in filtered], [
            ("tools/economy-sim.lua", 368, "need-check-nil"),
        ])
        self.assertEqual(self.interpret(report=tools_report, targets={"script/Main.lua"}), [])

    def test_list_checked_lua_files_includes_tools(self):
        rels = {lc.normalize_rel_path(p) for p in lc.list_checked_lua_files()}
        self.assertIn("tools/lib/headless_env.lua", rels)
        self.assertIn("tools/economy-sim.lua", rels)

    def test_checklevel_filters(self):
        self.assertEqual(len(self.interpret(level="Error")), 1)
        self.assertEqual(len(self.interpret(level="Information")), 3)

    def test_changed_mode_filters_to_targets(self):
        self.assertEqual(self.interpret(targets={"script/Main.lua"}), [])

    def test_clean_run(self):
        self.assertEqual(self.interpret(returncode=0, output=DONE_CLEAN, report="[]"), [])
        self.assertEqual(self.interpret(returncode=0, output=DONE_CLEAN, report="{}"), [])

    def test_crash_mid_run_is_a_failure_not_a_pass(self):
        output = "simulated crash\nstack traceback:\n\t[C]: in function 'error'\n" + DONE_CLEAN
        with self.assertRaises(lc.CheckError):
            self.interpret(returncode=0, output=output, report="[]")

    def test_lua_text_mentioning_tracebacks_is_not_a_crash(self):
        output = "    print('stack traceback: ' .. msg)\n" + DONE_FOUND
        self.assertEqual(len(self.interpret(output=output)), 2)

    def test_missing_worker_results(self):
        with self.assertRaises(lc.CheckError):
            self.interpret(missing=[3])

    def test_no_completion_report(self):
        with self.assertRaises(lc.CheckError):
            self.interpret(returncode=0, output="Initializing...\n", report="[]")

    def test_no_report_file(self):
        with self.assertRaises(lc.CheckError):
            self.interpret(report=None)

    def test_failure_exit_without_diagnostics(self):
        with self.assertRaises(lc.CheckError):
            self.interpret(returncode=1, output=DONE_CLEAN, report="[]")

    def test_unexpected_exit_code(self):
        with self.assertRaises(lc.CheckError):
            self.interpret(returncode=-9)


LUACHECK_OUT = """\
script/Main.lua:5:7: (W211) unused variable 'x'
./script/UI/Window.lua:9:1: (E011) expected expression near 'end'

Total: 1 warning / 1 error in 2 files
"""


class LuacheckInterpretation(unittest.TestCase):
    def test_parses_warnings_and_errors(self):
        diags = lc.interpret_luacheck(2, LUACHECK_OUT, "")
        self.assertEqual([(d.file, d.line, d.col, d.severity, d.code) for d in diags], [
            ("script/Main.lua", 5, 7, "warning", "W211"),
            ("script/UI/Window.lua", 9, 1, "error", "E011"),
        ])

    def test_clean(self):
        self.assertEqual(lc.interpret_luacheck(0, "Total: 0 warnings / 0 errors in 740 files\n", ""), [])

    def test_fatal_exit(self):
        with self.assertRaises(lc.CheckError):
            lc.interpret_luacheck(3, "", "Critical error: couldn't load config")

    def test_failure_exit_with_unparseable_output(self):
        with self.assertRaises(lc.CheckError):
            lc.interpret_luacheck(1, "something in a new format\n", "")

    def test_issues_with_success_exit(self):
        with self.assertRaises(lc.CheckError):
            lc.interpret_luacheck(0, LUACHECK_OUT, "")


class Helpers(unittest.TestCase):
    def test_uri_to_rel_path(self):
        self.assertEqual(lc.uri_to_rel_path(f"{ROOT_URI}/script/a%20b.lua"), "script/a b.lua")

    def test_annotation_properties_are_escaped(self):
        self.assertEqual(lc.escape_gh_property("luacheck (W211): a,b"), "luacheck (W211)%3A a%2Cb")

    def test_preload_limits_hold_for_this_tree(self):
        lc.check_preload_limits()


ENGINE_SCRIPT = lc.REPO_ROOT / "engine" / "lib" / "phx" / "script"
# Structs whose LuaLS class must list exactly the cdef's fields
FFI_STRUCTS = (
    "Vertex", "Collision", "ShapeCastResult", "InstanceData",
    "Time", "RayCastResult", "Box3d", "Box3f", "Box3i",
)


def cdef_fields() -> dict[str, set[str]]:
    text = (ENGINE_SCRIPT / "libphx.lua").read_text()
    structs = {}
    for name, body in re.findall(r"typedef struct (\w+) \{(.*?)\} \1;", text, re.S):
        structs[name] = set(re.findall(r"(\w+)\s*(?:\[\d+\])?\s*;", body))
    return structs


def meta_fields() -> dict[str, set[str]]:
    """Data fields (not methods) of each class in meta_manual, parents included."""
    fields: dict[str, set[str]] = {}
    parents: dict[str, str] = {}
    current: str | None = None
    for path in sorted((ENGINE_SCRIPT / "meta_manual").glob("*.lua")):
        for line in path.read_text().splitlines():
            m = re.match(r"---@class (?:\([^)]*\)\s+)?([\w.]+)(?:\s*:\s*(\w+))?", line)
            if m:
                current = m.group(1)
                fields.setdefault(current, set())
                if m.group(2):
                    parents[current] = m.group(2)
                continue
            m = re.match(r"---@field (?:public )?(\w+) (\S+)", line)
            if m and current and not m.group(2).startswith("fun("):
                fields[current].add(m.group(1))
            elif not line.startswith("---@field"):
                current = None
    resolved: dict[str, set[str]] = {}
    for name in fields:
        own: set[str] = set()
        cls: str | None = name
        while cls:
            own |= fields.get(cls, set())
            cls = parents.get(cls)
        resolved[name] = own
    return resolved


class FfiStructAnnotations(unittest.TestCase):
    def test_struct_fields_match_cdefs(self):
        cdefs, meta = cdef_fields(), meta_fields()
        for name in FFI_STRUCTS:
            with self.subTest(struct=name):
                self.assertIn(name, cdefs, "no cdef in libphx.lua")
                self.assertIn(name, meta, "no ---@class in meta_manual")
                self.assertEqual(meta[name], cdefs[name])



class Suppressions(unittest.TestCase):
    def found(self, text):
        return [(d.line, d.col) for d in lc.find_suppressions("script/X.lua", text)]

    def test_flags_each_way_of_looking_away(self):
        text = "\n".join([
            "---@diagnostic disable-next-line: need-check-nil",
            "local a = b ---@diagnostic disable-line: undefined-field",
            "local c = d --[[@as any]]",
            "---@type any",
            "---@type any[]",
            "---@cast e any",
            "local f = g -- luacheck: ignore",
            "local h = i --[[@as table<string, any>]]",
            "local j = k --[[@as { [string]: any }]]",
            "local l = m --[[@as fun(x: any): void]]",
            "local n = o --[=[@as any|nil]=]",
            "--[[@diagnostic disable-next-line: undefined-field]]",
            "--[=[@diagnostic disable: unused-local]=]",
            "--[[ @diagnostic disable-line: need-check-nil ]]",
        ])
        self.assertEqual([line for line, _ in self.found(text)], [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14])
        self.assertEqual(self.found("local c = d --[[@as any]]"), [(1, 17)])
        self.assertEqual(self.found("local h = i --[[@as table<string, any>]]"), [(1, 17)])

    def test_allows_real_types_and_prose(self):
        text = "\n".join([
            "Engine = ffi.cast('Engine*', engine) --[[@as Engine]]",
            "local x = y --[[@as any_thing]]",
            'local z = w --[[@as "any"]]',
            "local ok = v --[[@as Foo]] -- any comment after cast",
            "local ok2 = v --[[@as Foo # any comment inside cast]]",
            "---@type any_thing",
            "---@type table<string, any>",
            "---@param value any what to print",
            "-- this mentions a diagnostic and luacheck in passing",
        ])
        self.assertEqual(self.found(text), [])

    def test_tree_has_none(self):
        self.assertEqual(lc.check_suppressions(None), [])


class MissingRequires(unittest.TestCase):
    def found(self, text):
        return [(d.line, d.message) for d in lc.find_missing_requires("script/X.lua", text)]

    def test_flags_nonexistent_modules(self):
        text = "\n".join([
            'local R = require("Shared.Registries.Recipes")',
            "local B = require 'Does.Not.Exist'",
            'local OK = require("Shared.Registries.Productions")',
            'local ffi = require("ffi")',
        ])
        hits = self.found(text)
        self.assertEqual([line for line, _ in hits], [1, 2])
        self.assertIn("Shared.Registries.Recipes", hits[0][1])
        self.assertIn("Does.Not.Exist", hits[1][1])

    def test_ignores_comments_and_dynamic_prefixes(self):
        text = "\n".join([
            '-- local R = require("Shared.Registries.Recipes")',
            '--[[ local R = require("Shared.Registries.Recipes") ]]',
            'local m = require("States.App.Meridian." .. name)',
            'obj:require("Not.A.Module")',
        ])
        self.assertEqual(self.found(text), [])

    def test_resolves_tools_modules(self):
        self.assertTrue(lc.module_exists("lib.headless_env"))
        self.assertEqual(
            lc.find_missing_requires(
                "tools/economy-sim.lua",
                'local HeadlessEnv = require("lib.headless_env")\nlocal Bad = require("lib.does_not_exist")\n',
            ),
            [
                lc.Diagnostic(
                    "require-check",
                    "tools/economy-sim.lua",
                    2,
                    13,
                    "error",
                    "missing-require",
                    "module 'lib.does_not_exist' not found on Lua search path",
                )
            ],
        )

    def test_tree_has_none(self):
        self.assertEqual(lc.check_requires(None), [])


class VectorStubs(unittest.TestCase):
    """A `self` in a base class's field resolves to the base, so every vector
    type repeats its base's `self`-typed methods with its own type."""

    def test_each_vector_type_has_its_base_methods(self):
        text = (lc.REPO_ROOT / "engine/lib/phx/script/meta_manual/MathTypes.lua").read_text()
        blocks = re.split(r"\n(?=---@class )", text)
        bases, subs = {}, {}
        for block in blocks:
            head = re.match(r"---@class (?:\([^)]*\)\s+)?(\w+)(?:\s*:\s*(\w+))?", block)
            if not head:
                continue
            fields = set(re.findall(r"^---@field public (\w+) fun\([^\n]*\bself\b", block, re.M))
            if head.group(1).endswith("Base"):
                bases[head.group(1)] = fields
            elif head.group(2):
                subs[head.group(1)] = (head.group(2), set(re.findall(r"^---@field public (\w+)", block, re.M)))
        self.assertTrue(bases)
        for name, (base, fields) in subs.items():
            with self.subTest(type=name):
                self.assertEqual(bases.get(base, set()) - fields, set())

class UntypedParams(unittest.TestCase):
    def scan(self, src):
        return [(h.param, h.line) for h in lc.untyped_params.scan(src)]

    def test_untyped_param_is_found(self):
        src = "local function add(def, n)\n    return def.id, n + 1\nend\n"
        self.assertEqual(self.scan(src), [("def", 1), ("n", 1)])

    def test_declared_param_passes(self):
        src = "---@param def ItemDefinition|nil\nlocal function add(def)\n    return def.id\nend\n"
        self.assertEqual(self.scan(src), [])

    def test_named_declaration_forms(self):
        for decl in ("function f(p)", "function M.f(p)", "function M:f(p)", "local function f(p)"):
            with self.subTest(decl=decl):
                self.assertEqual(self.scan(f"{decl}\n    return p\nend\n"), [("p", 1)])

    def test_exempt_names_pass(self):
        src = "function M:f(self, _b, ...)\n    return _b, self.z\nend\n"
        self.assertEqual(self.scan(src), [])

    def test_anonymous_and_table_literal_callbacks_are_excluded(self):
        src = (
            "table.sort(xs, function(a, b) return a.n < b.n end)\n"
            "local t = {\n"
            "    onClick = function(ev) return ev end,\n"
            "    nested = { cb = function(x) return x + 1 end },\n"
            "}\n"
        )
        self.assertEqual(self.scan(src), [])

    def test_named_functions_inside_table_callbacks_are_checked(self):
        src = (
            "local t = {\n"
            "    cb = function(ev)\n"
            "        local function helper(x) return x + 1 end\n"
            "        M.g = function(y) return y + 1 end\n"
            "        return helper(ev)\n"
            "    end,\n"
            "}\n"
        )
        self.assertEqual(self.scan(src), [("x", 3), ("y", 4)])

    def test_assigned_function_and_typed_signature(self):
        self.assertEqual(self.scan("M.f = function(p) return p end\n"), [("p", 1)])
        self.assertEqual(self.scan("local f = function(p) return p end\n"), [("p", 1)])
        self.assertEqual(self.scan("---@type fun(p: Vec3f): number\nM.f = function(p) return p.x end\n"), [])

    def test_strings_and_comments_are_not_code(self):
        src = ('-- local function f(p) end\nlocal s = "function g(q) end" .. [[function h(r) end]]\n'
               '--[[ M.k = function(z) end ]]\n')
        self.assertEqual(self.scan(src), [])

    def test_ratchet(self):
        r = lc.untyped_params.ratchet({"a.lua": 3, "b.lua": 1, "new.lua": 1}, {"a.lua": 3, "b.lua": 2})
        self.assertEqual(r.over, {"new.lua": (1, 0)})
        self.assertEqual(r.stale, {"b.lua": (1, 2)})
        r = lc.untyped_params.ratchet({"a.lua": 4}, {"a.lua": 3}, files={"b.lua"})
        self.assertEqual((r.over, r.stale), ({}, {}))

    def test_bare_table_param_does_not_satisfy_untyped_check(self):
        for decl in ("table", "table|nil", "table[]", "table[]|nil", "table | nil", "table?"):
            with self.subTest(decl=decl):
                src = f"---@param cfg {decl}\nlocal function f(cfg)\n    return cfg.id\nend\n"
                self.assertEqual(self.scan(src), [("cfg", 2)])

    def test_parameterized_table_param_satisfies_untyped_check(self):
        for decl in ("table<string, number>", "table<integer, ItemStack>|nil"):
            with self.subTest(decl=decl):
                src = f"---@param m {decl}\nlocal function f(m)\n    return m.id\nend\n"
                self.assertEqual(self.scan(src), [])


class LooseTables(unittest.TestCase):
    def scan(self, src):
        return [(h.tag, h.line, h.col) for h in lc.loose_tables.scan(src)]

    def test_detects_bare_table_across_tags(self):
        src = "\n".join([
            "---@param game table",
            "---@param opt table|nil",
            "---@param items table[]",
            "---@param maybeItems table[]|nil",
            "---@return table",
            "---@return Entity, table|nil",
            "---@return string key, table archetype the config entry",
            "---@field data table",
            "---@field public nested table<string, table>",
            "---@field cb fun(): table its block",
            "---@type table",
            "---@overload fun(entity: Entity, config?: table): Foo",
            "---@overload fun(x: number): string, table|nil",
            "---@cast cfg table|nil",
            "---@cast cfg +table",
            "---@alias TomlValue number|string|boolean|table",
            "local a = setmetatable({}, Foo --[[@as table]])",
            "local b = package.loaded --[[@as table<string, table|nil>]]",
            "local c = obj --[=[@as { items: table[] }]=]",
        ])
        hits = self.scan(src)
        self.assertEqual([(tag, line) for tag, line, _ in hits], [
            ("param", 1),
            ("param", 2),
            ("param", 3),
            ("param", 4),
            ("return", 5),
            ("return", 6),
            ("return", 7),
            ("field", 8),
            ("field", 9),
            ("field", 10),
            ("type", 11),
            ("overload", 12),
            ("overload", 13),
            ("cast", 14),
            ("cast", 15),
            ("alias", 16),
            ("as", 17),
            ("as", 18),
            ("as", 19),
        ])

    def test_allows_parameterized_maps_and_prose(self):
        src = "\n".join([
            "---@param m table<string, number>",
            "---@param m2 table<string, table<integer, boolean>>|nil",
            "---@param strings { index: table<string, integer>, count: integer } the string table so far",
            "---@return MyTable",
            "---@field table_name string",
            "---@type table<integer, string>",
            "---@overload fun(cfg?: table<string, number>): Foo table note",
            "---@cast cfg table<string, unknown>|nil # table cast",
            "---@alias MapValue number|table<string, unknown> # table alias",
            '---@alias Kind "table"|"number"',
            "local a = x --[[@as table<string, unknown>]]",
            'local b = x --[[@as "table"]]',
            "local c = x --[[@as MyTable # a table note]]",
            'local s = "--[[@as table]]"',
            "-- comment mentioning --[[@as table]]",
            "-- plain comment mentioning table",
        ])
        self.assertEqual(self.scan(src), [])

    def test_scan_loose_tables_excludes_generated_meta_dir(self):
        findings = lc.scan_loose_tables()
        for rel in findings:
            self.assertFalse(
                rel.startswith("engine/lib/phx/script/meta/"),
                f"generated meta file should be excluded: {rel}",
            )

    def test_ratchet_failures_and_stale_baselines(self):
        r = lc.loose_tables.ratchet(
            {"same.lua": 3, "over.lua": 4, "under.lua": 1, "new.lua": 1},
            {"same.lua": 3, "over.lua": 2, "under.lua": 2, "cleared.lua": 1},
        )
        self.assertEqual(r.over, {"over.lua": (4, 2), "new.lua": (1, 0)})
        self.assertEqual(r.stale, {"under.lua": (1, 2), "cleared.lua": (0, 1)})
        r_scoped = lc.loose_tables.ratchet({"over.lua": 4}, {"over.lua": 2}, files={"other.lua"})
        self.assertEqual((r_scoped.over, r_scoped.stale), ({}, {}))


class AnyAnnotations(unittest.TestCase):
    def scan(self, src: str):
        return [(h.tag, h.line, h.col) for h in lc.any_annotations.scan(src)]

    def test_detects_any_across_tags_and_compound_types(self):
        src = "\n".join([
            "---@param x any",
            "---@param opt any?",
            "---@param items any[]",
            "---@param maybe any|nil",
            "---@param map table<string, any>",
            "---@param keys table<any, boolean>",
            "---@param rec { [string]: any }",
            "---@param cb fun(v: number): any",
            "---@param cb2 fun(v: any): void",
            "---@return any",
            "---@return string key, any value the payload",
            "---@field data any",
            "---@field public nested table<string, any>",
            "---@field [any] string",
            "---@type any",
            "---@type string, any[]",
            "---@cast foo any",
            "---@cast bar +any",
            "---@overload fun(v: string, ...: any): string",
            "---@overload fun(): any",
            "---@alias Payload any|nil",
            "---@alias Dict table<string, any>",
            "local a = x --[[@as any]]",
            "local b = y --[[@as table<string, any>]]",
            "local c = z --[=[@as { forItem?: fun(self: any, id: integer): any }|nil]=]",
        ])
        hits = self.scan(src)
        self.assertEqual([(tag, line) for tag, line, _ in hits], [
            ("param", 1),
            ("param", 2),
            ("param", 3),
            ("param", 4),
            ("param", 5),
            ("param", 6),
            ("param", 7),
            ("param", 8),
            ("param", 9),
            ("return", 10),
            ("return", 11),
            ("field", 12),
            ("field", 13),
            ("field", 14),
            ("type", 15),
            ("type", 16),
            ("cast", 17),
            ("cast", 18),
            ("overload", 19),
            ("overload", 20),
            ("alias", 21),
            ("alias", 22),
            ("as", 23),
            ("as", 24),
            ("as", 25),
        ])

    def test_ignores_prose_string_literals_and_identifier_substrings(self):
        src = "\n".join([
            '---@param mode "any"|"all" choose any mode',
            "---@param filter 'any'|'none' matches any item",
            "---@param company CompanyName any company record",
            "---@param any_thing string",
            "---@return Foo.any",
            "---@field any_count integer",
            "---@field label string # any description here",
            "---@type table<string, number> any comment text",
            "---@cast x Foo # cast to any concrete type",
            "---@overload fun(x: unknown): string any prose note",
            '---@alias Mode "any"|"none" any mode string',
            'local a = x --[[@as "any"]]',
            "local b = x --[[@as any_thing]]",
            "local c = x --[[@as table<string, unknown> # any note]]",
            'local s = "--[[@as any]]"',
            "-- comment mentioning --[[@as table<string, any>]]",
            "-- plain comment mentioning any and table<string, any>",
            "--- doc prose mentioning any without a tag",
        ])
        self.assertEqual(self.scan(src), [])

    def test_ratchet_failures_stale_baselines_and_scoping(self):
        r = lc.any_annotations.ratchet(
            {"same.lua": 3, "over.lua": 4, "under.lua": 1, "new.lua": 1},
            {"same.lua": 3, "over.lua": 2, "under.lua": 2, "cleared.lua": 1},
        )
        self.assertEqual(r.over, {"over.lua": (4, 2), "new.lua": (1, 0)})
        self.assertEqual(r.stale, {"under.lua": (1, 2), "cleared.lua": (0, 1)})
        r_scoped = lc.any_annotations.ratchet({"over.lua": 4}, {"over.lua": 2}, files={"other.lua"})
        self.assertEqual((r_scoped.over, r_scoped.stale), ({}, {}))

    def test_check_any_annotations_emits_over_and_stale_diagnostics(self):
        findings = {
            "script/Over.lua": [
                lc.any_annotations.AnyAnnotation(7, 15, "param", "---@param a any"),
                lc.any_annotations.AnyAnnotation(9, 15, "return", "---@return any"),
            ],
            "script/New.lua": [
                lc.any_annotations.AnyAnnotation(3, 15, "type", "---@type any"),
            ],
            "script/Under.lua": [
                lc.any_annotations.AnyAnnotation(4, 15, "field", "---@field x any"),
            ],
            "script/Same.lua": [
                lc.any_annotations.AnyAnnotation(2, 15, "param", "---@param x any"),
            ],
        }
        baseline = {
            "script/Over.lua": 1,
            "script/Under.lua": 3,
            "script/Same.lua": 1,
            "script/Cleared.lua": 2,
        }
        with (
            mock.patch.object(lc, "scan_any_annotations", return_value=findings),
            mock.patch.object(lc.any_annotations, "load_baseline", return_value=baseline),
        ):
            diags = lc.check_any_annotations(None)
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("script/New.lua", 3, "any-annotation"),
            ("script/Over.lua", 7, "any-annotation"),
            ("script/Over.lua", 9, "any-annotation"),
            ("script/Cleared.lua", 1, "any-annotation-baseline"),
            ("script/Under.lua", 1, "any-annotation-baseline"),
        ])
        self.assertIn("may have 0 such, it has 1", diags[0].message)
        self.assertIn("--update-any-baseline", diags[3].message)

    def test_update_any_baseline_allows_decrease_and_blocks_increase(self):
        hit = lc.any_annotations.AnyAnnotation(1, 15, "param", "---@param x any")
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "any_annotations.json"
            # Initial write when baseline does not exist yet
            rc = lc.update_any_baseline({"script/A.lua": [hit, hit]}, baseline_path=path)
            self.assertEqual(rc, 0)
            self.assertEqual(lc.any_annotations.load_baseline(path), {"script/A.lua": 2})

            # Refuses to raise an existing file or add an unlisted file
            rc_over = lc.update_any_baseline(
                {"script/A.lua": [hit, hit], "script/New.lua": [hit]},
                baseline_path=path,
            )
            self.assertEqual(rc_over, 1)
            self.assertEqual(lc.any_annotations.load_baseline(path), {"script/A.lua": 2})

            # Lowers baseline when count drops
            rc_lower = lc.update_any_baseline({"script/A.lua": [hit]}, baseline_path=path)
            self.assertEqual(rc_lower, 0)
            self.assertEqual(lc.any_annotations.load_baseline(path), {"script/A.lua": 1})

            # Reaches empty baseline and still refuses to raise from 0
            rc_zero = lc.update_any_baseline({}, baseline_path=path)
            self.assertEqual(rc_zero, 0)
            self.assertEqual(lc.any_annotations.load_baseline(path), {})
            rc_regress = lc.update_any_baseline({"script/A.lua": [hit]}, baseline_path=path)
            self.assertEqual(rc_regress, 1)

    def test_scan_any_annotations_excludes_generated_meta_dir(self):
        findings = lc.scan_any_annotations()
        for rel in findings:
            self.assertFalse(
                rel.startswith("engine/lib/phx/script/meta/"),
                f"generated meta file should be excluded: {rel}",
            )


class CatchallAliases(unittest.TestCase):
    def scan(self, src: str):
        return [(h.tag, h.line, h.col) for h in lc.catchall_aliases.scan(src)]

    def test_detects_catchall_aliases_across_tags_and_inline_as(self):
        src = "\n".join([
            "---@param x TableVal",
            "---@param k TableKey",
            "---@param v TableValue|nil",
            "---@return table<string, TableVal>",
            "---@field [TableKey] TableVal",
            "---@type table<string, TableValue>",
            "---@cast cfg table<string, TableVal>",
            "---@overload fun(v: TableVal): TableKey",
            "---@alias CustomVal TableVal|nil",
            "local a = x --[[@as TableVal]]",
            "local b = y --[=[@as table<TableKey, TableValue>]=]",
        ])
        hits = self.scan(src)
        self.assertEqual([(tag, line) for tag, line, _ in hits], [
            ("param", 1),
            ("param", 2),
            ("param", 3),
            ("return", 4),
            ("field", 5),
            ("type", 6),
            ("cast", 7),
            ("overload", 8),
            ("alias", 9),
            ("as", 10),
            ("as", 11),
        ])

    def test_ignores_prose_string_literals_and_identifier_substrings(self):
        src = "\n".join([
            '---@param kind "TableVal"|"TableKey"|"TableValue" choose TableVal mode',
            "---@param x string TableVal prose description",
            "---@param TableVal_extra string",
            "---@return Foo.TableVal",
            "---@field label string # TableKey description here",
            "---@alias TableKey string|number",
            'local a = x --[[@as "TableValue"]]',
            "local b = x --[[@as MyTableVal]]",
            'local s = "--[[@as TableVal]]"',
            "-- plain comment mentioning TableVal TableKey TableValue",
        ])
        self.assertEqual(self.scan(src), [])

    def test_check_and_update_catchall_alias_baseline(self):
        hit = lc.catchall_aliases.CatchallAlias(1, 15, "param", "---@param x TableVal")
        diags = lc.check_catchall_aliases(
            None,
            found={"script/Over.lua": [hit, hit], "script/New.lua": [hit], "script/Under.lua": [hit]},
            baseline={"script/Over.lua": 1, "script/Under.lua": 2, "script/Cleared.lua": 1},
        )
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("script/New.lua", 1, "catchall-alias"),
            ("script/Over.lua", 1, "catchall-alias"),
            ("script/Over.lua", 1, "catchall-alias"),
            ("script/Cleared.lua", 1, "catchall-alias-baseline"),
            ("script/Under.lua", 1, "catchall-alias-baseline"),
        ])
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "catchall_aliases.json"
            self.assertEqual(lc.update_catchall_alias_baseline({"script/A.lua": [hit, hit]}, baseline_path=path), 0)
            self.assertEqual(lc.catchall_aliases.load_baseline(path), {"script/A.lua": 2})
            self.assertEqual(
                lc.update_catchall_alias_baseline({"script/A.lua": [hit, hit], "script/New.lua": [hit]}, baseline_path=path),
                1,
            )
            self.assertEqual(lc.update_catchall_alias_baseline({"script/A.lua": [hit]}, baseline_path=path), 0)
            self.assertEqual(lc.catchall_aliases.load_baseline(path), {"script/A.lua": 1})


class ExplicitUnknown(unittest.TestCase):
    def scan(self, src: str):
        return [(h.tag, h.line, h.col) for h in lc.explicit_unknown.scan(src)]

    def test_detects_explicit_unknown_across_tags_and_inline_as(self):
        src = "\n".join([
            "---@param x unknown",
            "---@param map table<string, unknown>",
            "---@return unknown|nil",
            "---@field [unknown] string",
            "---@field data unknown",
            "---@type table<unknown, unknown>",
            "---@cast foo unknown",
            "---@overload fun(x: unknown): string",
            "---@alias AnyThing string|unknown",
            "local a = x --[[@as unknown]]",
            "local b = y --[=[@as table<string, unknown>]=]",
        ])
        hits = self.scan(src)
        self.assertEqual([(tag, line) for tag, line, _ in hits], [
            ("param", 1),
            ("param", 2),
            ("return", 3),
            ("field", 4),
            ("field", 5),
            ("type", 6),
            ("cast", 7),
            ("overload", 8),
            ("alias", 9),
            ("as", 10),
            ("as", 11),
        ])

    def test_ignores_prose_string_literals_and_identifier_substrings(self):
        src = "\n".join([
            '---@param state "unknown"|"known" unknown state',
            "---@param x string unknown description",
            "---@param unknown_id string",
            "---@return Foo.unknown",
            "---@field label string # unknown description here",
            'local a = x --[[@as "unknown"]]',
            "local b = x --[[@as unknown_type]]",
            'local s = "--[[@as unknown]]"',
            "-- plain comment mentioning unknown and table<unknown, unknown>",
        ])
        self.assertEqual(self.scan(src), [])

    def test_check_and_update_explicit_unknown_baseline(self):
        hit = lc.explicit_unknown.ExplicitUnknown(1, 15, "param", "---@param x unknown")
        diags = lc.check_explicit_unknown(
            None,
            found={"script/Over.lua": [hit, hit], "script/New.lua": [hit], "script/Under.lua": [hit]},
            baseline={"script/Over.lua": 1, "script/Under.lua": 2, "script/Cleared.lua": 1},
        )
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("script/New.lua", 1, "explicit-unknown"),
            ("script/Over.lua", 1, "explicit-unknown"),
            ("script/Over.lua", 1, "explicit-unknown"),
            ("script/Cleared.lua", 1, "explicit-unknown-baseline"),
            ("script/Under.lua", 1, "explicit-unknown-baseline"),
        ])
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "explicit_unknown.json"
            self.assertEqual(lc.update_explicit_unknown_baseline({"script/A.lua": [hit, hit]}, baseline_path=path), 0)
            self.assertEqual(lc.explicit_unknown.load_baseline(path), {"script/A.lua": 2})
            self.assertEqual(
                lc.update_explicit_unknown_baseline({"script/A.lua": [hit, hit], "script/New.lua": [hit]}, baseline_path=path),
                1,
            )
            self.assertEqual(lc.update_explicit_unknown_baseline({"script/A.lua": [hit]}, baseline_path=path), 0)
            self.assertEqual(lc.explicit_unknown.load_baseline(path), {"script/A.lua": 1})


class BareFunctions(unittest.TestCase):
    def scan(self, src: str):
        return [(h.tag, h.line, h.col) for h in lc.bare_functions.scan(src)]

    def test_detects_bare_function_across_tags_and_compound_types(self):
        src = "\n".join([
            "---@param cb function",
            "---@param opt? function",
            "---@param items function[]",
            "---@param maybe function|nil",
            "---@param map table<string, function>",
            "---@param keys table<function, boolean>",
            "---@param rec { [string]: function }",
            "---@param cb2 fun(v: number): function",
            "---@param cb3 fun(v: function): void",
            "---@return function",
            "---@return string key, function cb the handler",
            "---@field callback function",
            "---@field public nested table<string, function>",
            "---@field [function] string",
            "---@type function",
            "---@type string, function[]",
            "---@cast foo function",
            "---@cast bar +function",
            "---@overload fun(x: number|function): Foo subclass internal",
            "---@overload fun(x: number): string, function",
            "---@alias MenuArgs { cb: function }",
            "local a = x --[[@as function]]",
            "local b = y --[[@as table<string, function>]]",
            "local c = z --[=[@as { __tostring?: function }]=]",
        ])
        hits = self.scan(src)
        self.assertEqual([(tag, line) for tag, line, _ in hits], [
            ("param", 1),
            ("param", 2),
            ("param", 3),
            ("param", 4),
            ("param", 5),
            ("param", 6),
            ("param", 7),
            ("param", 8),
            ("param", 9),
            ("return", 10),
            ("return", 11),
            ("field", 12),
            ("field", 13),
            ("field", 14),
            ("type", 15),
            ("type", 16),
            ("cast", 17),
            ("cast", 18),
            ("overload", 19),
            ("overload", 20),
            ("alias", 21),
            ("as", 22),
            ("as", 23),
            ("as", 24),
        ])

    def test_ignores_prose_string_literals_identifiers_and_value_union_aliases(self):
        src = "\n".join([
            '---@param kind "function"|"table" choose function kind',
            "---@param kind2 'function'|'number' matches function kind",
            "---@param f fun(x: number): string Payload function",
            "---@return string? errorMessage set when the worker function raised an error",
            "---@param my_function string",
            "---@return Foo.function",
            "---@field function_count integer",
            "---@field label string # function description here",
            "---@type table<string, number> function comment text",
            "---@cast x Foo # cast to function wrapper",
            "---@overload fun(x: number): Foo function overload note",
            "---@alias RefValue table<unknown, unknown>|function|userdata|thread|string|number|boolean",
            "---@alias TableKey string|number|boolean|table<unknown, unknown>|function|userdata|thread",
            "---@alias TableVal string|number|boolean|table<unknown, unknown>|function|userdata|thread|ffi.cdata*",
            "---@alias InspectVal string|number|boolean|table<unknown, unknown>|function|userdata|thread|ffi.cdata*|nil",
            "---@alias TableValue boolean|number|string|function|userdata|LuaTableValue",
            "---@alias SaveValue nil|boolean|number|string|SaveTable|function",
            "local a = x --[[@as fun(...: unknown): unknown]]",
            'local b = x --[[@as "function"]]',
            "local c = x --[[@as Foo # a function note]]",
            'local s = "--[[@as function]]"',
            "-- comment mentioning --[[@as function]]",
            "-- plain comment mentioning function and table<string, function>",
            "--- doc prose mentioning function without a tag",
        ])
        self.assertEqual(self.scan(src), [])

    def test_ratchet_failures_stale_baselines_and_scoping(self):
        r = lc.bare_functions.ratchet(
            {"same.lua": 3, "over.lua": 4, "under.lua": 1, "new.lua": 1},
            {"same.lua": 3, "over.lua": 2, "under.lua": 2, "cleared.lua": 1},
        )
        self.assertEqual(r.over, {"over.lua": (4, 2), "new.lua": (1, 0)})
        self.assertEqual(r.stale, {"under.lua": (1, 2), "cleared.lua": (0, 1)})
        r_scoped = lc.bare_functions.ratchet({"over.lua": 4}, {"over.lua": 2}, files={"other.lua"})
        self.assertEqual((r_scoped.over, r_scoped.stale), ({}, {}))

    def test_check_bare_functions_emits_over_and_stale_diagnostics(self):
        findings = {
            "script/Over.lua": [
                lc.bare_functions.BareFunction(7, 15, "param", "---@param cb function"),
                lc.bare_functions.BareFunction(9, 15, "return", "---@return function"),
            ],
            "script/New.lua": [
                lc.bare_functions.BareFunction(3, 15, "as", "local x = y --[[@as function]]"),
            ],
            "script/Under.lua": [
                lc.bare_functions.BareFunction(4, 15, "field", "---@field cb function"),
            ],
            "script/Same.lua": [
                lc.bare_functions.BareFunction(2, 15, "param", "---@param cb function"),
            ],
        }
        baseline = {
            "script/Over.lua": 1,
            "script/Under.lua": 3,
            "script/Same.lua": 1,
            "script/Cleared.lua": 2,
        }
        with (
            mock.patch.object(lc, "scan_bare_functions", return_value=findings),
            mock.patch.object(lc.bare_functions, "load_baseline", return_value=baseline),
        ):
            diags = lc.check_bare_functions(None)
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("script/New.lua", 3, "bare-function"),
            ("script/Over.lua", 7, "bare-function"),
            ("script/Over.lua", 9, "bare-function"),
            ("script/Cleared.lua", 1, "bare-function-baseline"),
            ("script/Under.lua", 1, "bare-function-baseline"),
        ])
        self.assertIn("`--[[@as ...]]`", diags[0].message)
        self.assertIn("may have 0 such, it has 1", diags[0].message)
        self.assertIn("`---@param`", diags[1].message)
        self.assertIn("--update-bare-function-baseline", diags[3].message)

    def test_update_bare_function_baseline_allows_decrease_and_blocks_increase(self):
        hit = lc.bare_functions.BareFunction(1, 15, "param", "---@param cb function")
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "bare_functions.json"
            # Initial write when baseline does not exist yet
            rc = lc.update_bare_function_baseline({"script/A.lua": [hit, hit]}, baseline_path=path)
            self.assertEqual(rc, 0)
            self.assertEqual(lc.bare_functions.load_baseline(path), {"script/A.lua": 2})

            # Refuses to raise an existing file or add an unlisted file
            rc_over = lc.update_bare_function_baseline(
                {"script/A.lua": [hit, hit], "script/New.lua": [hit]},
                baseline_path=path,
            )
            self.assertEqual(rc_over, 1)
            self.assertEqual(lc.bare_functions.load_baseline(path), {"script/A.lua": 2})

            # Lowers baseline when count drops
            rc_lower = lc.update_bare_function_baseline({"script/A.lua": [hit]}, baseline_path=path)
            self.assertEqual(rc_lower, 0)
            self.assertEqual(lc.bare_functions.load_baseline(path), {"script/A.lua": 1})

            # Reaches empty baseline and still refuses to raise from 0
            rc_zero = lc.update_bare_function_baseline({}, baseline_path=path)
            self.assertEqual(rc_zero, 0)
            self.assertEqual(lc.bare_functions.load_baseline(path), {})
            rc_regress = lc.update_bare_function_baseline({"script/A.lua": [hit]}, baseline_path=path)
            self.assertEqual(rc_regress, 1)

    def test_scan_bare_functions_excludes_generated_meta_dir(self):
        findings = lc.scan_bare_functions()
        for rel in findings:
            self.assertFalse(
                rel.startswith("engine/lib/phx/script/meta/"),
                f"generated meta file should be excluded: {rel}",
            )


class NoUnknown(unittest.TestCase):
    @staticmethod
    def _diag(file: str, line: int, code: str = "no-unknown", message: str = "Cannot infer type of variable.") -> lc.Diagnostic:
        return lc.Diagnostic("lua-language-server", file, line, 5, "error", code, message)

    def test_partitions_no_unknown_from_other_luals_diagnostics(self):
        diags = [
            self._diag("script/A.lua", 10, "need-check-nil", "Need check nil."),
            self._diag("script/A.lua", 12, "no-unknown"),
            self._diag("script/B.lua", 20, "no-unknown"),
            self._diag("script/B.lua", 25, "undefined-field", "Undefined field."),
        ]
        other, by_file = lc.no_unknown.partition_diagnostics(diags)
        self.assertEqual([(d.file, d.line, d.code) for d in other], [
            ("script/A.lua", 10, "need-check-nil"),
            ("script/B.lua", 25, "undefined-field"),
        ])
        self.assertEqual(lc.no_unknown.count_by_file(by_file), {
            "script/A.lua": 1,
            "script/B.lua": 1,
        })

    def test_ratchet_failures_stale_baselines_and_unlisted_files(self):
        r = lc.no_unknown.ratchet(
            {"same.lua": 3, "over.lua": 4, "under.lua": 1, "new.lua": 1},
            {"same.lua": 3, "over.lua": 2, "under.lua": 2, "cleared.lua": 1},
        )
        self.assertEqual(r.over, {"over.lua": (4, 2), "new.lua": (1, 0)})
        self.assertEqual(r.stale, {"under.lua": (1, 2), "cleared.lua": (0, 1)})
        r_scoped = lc.no_unknown.ratchet({"over.lua": 4}, {"over.lua": 2}, files={"other.lua"})
        self.assertEqual((r_scoped.over, r_scoped.stale), ({}, {}))

    def test_check_no_unknown_emits_over_and_stale_diagnostics(self):
        by_file = {
            "script/Over.lua": [self._diag("script/Over.lua", 7), self._diag("script/Over.lua", 9)],
            "script/New.lua": [self._diag("script/New.lua", 3)],
            "script/Under.lua": [self._diag("script/Under.lua", 4)],
            "script/Same.lua": [self._diag("script/Same.lua", 2)],
        }
        baseline = {
            "script/Over.lua": 1,
            "script/Under.lua": 3,
            "script/Same.lua": 1,
            "script/Cleared.lua": 2,
        }
        diags = lc.check_no_unknown(by_file, None, baseline=baseline)
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [
            ("script/New.lua", 3, "no-unknown"),
            ("script/Over.lua", 7, "no-unknown"),
            ("script/Over.lua", 9, "no-unknown"),
            ("script/Cleared.lua", 1, "no-unknown-baseline"),
            ("script/Under.lua", 1, "no-unknown-baseline"),
        ])
        self.assertIn("may have 0 such, it has 1", diags[0].message)
        self.assertIn("--update-no-unknown-baseline", diags[3].message)

    def test_update_no_unknown_baseline_allows_decrease_and_blocks_increase(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "no_unknown.json"
            # Initial write when file does not exist yet
            rc = lc.update_no_unknown_baseline(
                {"script/A.lua": [self._diag("script/A.lua", 1), self._diag("script/A.lua", 2)]},
                baseline_path=path,
            )
            self.assertEqual(rc, 0)
            self.assertEqual(lc.no_unknown.load_baseline(path), {"script/A.lua": 2})

            # Refuses to raise an existing file or add an unlisted file
            rc_over = lc.update_no_unknown_baseline(
                {
                    "script/A.lua": [self._diag("script/A.lua", 1), self._diag("script/A.lua", 2)],
                    "script/New.lua": [self._diag("script/New.lua", 5)],
                },
                baseline_path=path,
            )
            self.assertEqual(rc_over, 1)
            self.assertEqual(lc.no_unknown.load_baseline(path), {"script/A.lua": 2})

            # Lowers baseline when count drops
            rc_lower = lc.update_no_unknown_baseline(
                {"script/A.lua": [self._diag("script/A.lua", 1)]},
                baseline_path=path,
            )
            self.assertEqual(rc_lower, 0)
            self.assertEqual(lc.no_unknown.load_baseline(path), {"script/A.lua": 1})

            # Reaches empty baseline and still refuses to raise from 0
            rc_zero = lc.update_no_unknown_baseline({}, baseline_path=path)
            self.assertEqual(rc_zero, 0)
            self.assertEqual(lc.no_unknown.load_baseline(path), {})
            rc_regress = lc.update_no_unknown_baseline(
                {"script/A.lua": [self._diag("script/A.lua", 1)]},
                baseline_path=path,
            )
            self.assertEqual(rc_regress, 1)

    def test_intersect_findings_filters_transient_sites(self):
        d1 = lc.Diagnostic("lua-language-server", "script/A.lua", 10, 5, "error", "no-unknown", "Cannot infer type.")
        d2 = lc.Diagnostic("lua-language-server", "script/A.lua", 20, 9, "error", "no-unknown", "Cannot infer type.")
        d3 = lc.Diagnostic("lua-language-server", "script/A.lua", 40, 2, "error", "no-unknown", "Cannot infer type.")
        first = {
            "script/A.lua": [d1, d2],
            "script/Flaky.lua": [self._diag("script/Flaky.lua", 30)],
        }
        second = {
            "script/A.lua": [d1, d3],
            "script/Other.lua": [self._diag("script/Other.lua", 50)],
        }
        confirmed = lc.no_unknown.intersect_findings(first, second)
        self.assertEqual(list(confirmed.keys()), ["script/A.lua"])
        self.assertEqual([(d.line, d.col) for d in confirmed["script/A.lua"]], [(10, 5)])

    def test_confirm_no_unknown_skips_rerun_when_clean(self):
        rerun = mock.Mock()
        diags = lc.confirm_no_unknown(
            {"script/A.lua": [self._diag("script/A.lua", 10)]},
            target_set=None,
            rerun_luals=rerun,
            baseline={"script/A.lua": 1},
        )
        self.assertEqual(diags, [])
        rerun.assert_not_called()

    def test_confirm_no_unknown_filters_transient_flake_and_keeps_real_regression(self):
        # Transient flake disappears on confirmation pass -> passes.
        flaky_first = {"script/Clean.lua": [self._diag("script/Clean.lua", 10)]}
        rerun_clean = mock.Mock(return_value=[])
        diags = lc.confirm_no_unknown(flaky_first, target_set=None, rerun_luals=rerun_clean, baseline={})
        self.assertEqual(diags, [])
        rerun_clean.assert_called_once()

        # Real regression reproduces on confirmation pass -> still fails.
        real_diag = self._diag("script/Clean.lua", 10)
        rerun_real = mock.Mock(return_value=[real_diag])
        diags = lc.confirm_no_unknown(
            {"script/Clean.lua": [real_diag]},
            target_set=None,
            rerun_luals=rerun_real,
            baseline={},
        )
        self.assertEqual(len(diags), 1)
        self.assertEqual(diags[0].code, "no-unknown")
        rerun_real.assert_called_once()

    def test_confirm_no_unknown_filters_downward_flake_and_keeps_real_stale(self):
        d1 = self._diag("script/A.lua", 10)
        d2 = self._diag("script/A.lua", 20)
        baseline = {"script/A.lua": 2}

        # Downward flake on Pass 1 (1 instead of 2), Pass 2 sees 2 -> passes.
        rerun_full = mock.Mock(return_value=[d1, d2])
        diags = lc.confirm_no_unknown(
            {"script/A.lua": [d1]},
            target_set=None,
            rerun_luals=rerun_full,
            baseline=baseline,
        )
        self.assertEqual(diags, [])
        rerun_full.assert_called_once()

        # Pass 1 clean for A.lua (2) while B.lua flakes up; Pass 2 flakes down on A.lua (1) -> passes.
        rerun_flake_down = mock.Mock(return_value=[d1])
        diags = lc.confirm_no_unknown(
            {"script/A.lua": [d1, d2], "script/B.lua": [self._diag("script/B.lua", 5)]},
            target_set=None,
            rerun_luals=rerun_flake_down,
            baseline=baseline,
        )
        self.assertEqual(diags, [])
        rerun_flake_down.assert_called_once()

        # Real drop reproduces in both passes (1 in both) -> still reports stale baseline.
        rerun_stale = mock.Mock(return_value=[d1])
        diags = lc.confirm_no_unknown(
            {"script/A.lua": [d1]},
            target_set=None,
            rerun_luals=rerun_stale,
            baseline=baseline,
        )
        self.assertEqual([(d.file, d.code) for d in diags], [("script/A.lua", "no-unknown-baseline")])
        rerun_stale.assert_called_once()

    def test_confirm_no_unknown_logs_mismatched_files_before_rerun(self) -> None:
        logged_before_rerun: list[str] = []
        buf = io.StringIO()

        def fake_rerun() -> list[lc.Diagnostic]:
            logged_before_rerun.append(buf.getvalue())
            return []

        with mock.patch("sys.stdout", buf):
            diags = lc.confirm_no_unknown(
                {
                    "tools/test-camera-impulse.lua": [self._diag("tools/test-camera-impulse.lua", 40)],
                    "script/A.lua": [self._diag("script/A.lua", 10)],
                },
                target_set=None,
                rerun_luals=fake_rerun,
                baseline={},
            )

        self.assertEqual(diags, [])
        self.assertEqual(len(logged_before_rerun), 1)
        self.assertIn("script/A.lua, tools/test-camera-impulse.lua", logged_before_rerun[0])
        self.assertIn("Re-running lua-language-server once to confirm no-unknown findings...", logged_before_rerun[0])

    def test_confirm_no_unknown_scoped_ignores_untouched_flakes_without_rerun(self):
        # Untouched file exceeds baseline (or drops below baseline) while touched file matches:
        # must pass without triggering rerun_luals.
        untouched = "tools/test-camera-impulse.lua"
        touched = "script/Touched.lua"
        by_file = {
            untouched: [self._diag(untouched, i) for i in range(1, 7)],
            touched: [self._diag(touched, 10)],
        }
        baseline = {untouched: 5, touched: 1, "script/UntouchedStale.lua": 3}
        rerun = mock.Mock()
        diags = lc.confirm_no_unknown(
            by_file,
            target_set={touched},
            rerun_luals=rerun,
            baseline=baseline,
        )
        self.assertEqual(diags, [])
        rerun.assert_not_called()

        # Empty changed set (e.g., PR only touched non-Lua files) skips rerun too.
        diags_empty = lc.confirm_no_unknown(
            by_file,
            target_set=set(),
            rerun_luals=rerun,
            baseline=baseline,
        )
        self.assertEqual(diags_empty, [])
        rerun.assert_not_called()

    def test_confirm_no_unknown_scoped_catches_touched_regression(self):
        untouched = "tools/test-camera-impulse.lua"
        touched = "script/Touched.lua"
        touched_diag = self._diag(touched, 12)
        by_file = {
            untouched: [self._diag(untouched, 1)],
            touched: [touched_diag],
        }
        rerun = mock.Mock(return_value=[touched_diag])
        diags = lc.confirm_no_unknown(
            by_file,
            target_set={touched},
            rerun_luals=rerun,
            baseline={},
        )
        self.assertEqual([(d.file, d.line, d.code) for d in diags], [(touched, 12, "no-unknown")])
        rerun.assert_called_once()

    def test_resolve_no_unknown_targets(self):
        changed_fn = mock.Mock(return_value=["script/A.lua", "tools/B.lua"])
        # Default scope matches --mode.
        self.assertEqual(lc.resolve_no_unknown_targets("all", None, None, "abc", changed_fn), ("all", None))
        changed_fn.assert_not_called()
        self.assertEqual(
            lc.resolve_no_unknown_targets("changed", None, {"script/A.lua"}, "abc", changed_fn),
            ("changed", {"script/A.lua"}),
        )
        # --mode all --no-unknown-scope changed resolves changed files via base_ref.
        self.assertEqual(
            lc.resolve_no_unknown_targets("all", "changed", None, "abc", changed_fn),
            ("changed", {"script/A.lua", "tools/B.lua"}),
        )
        changed_fn.assert_called_once_with("abc")
        # Empty changed list produces empty set (not None).
        self.assertEqual(
            lc.resolve_no_unknown_targets("all", "changed", None, "abc", lambda _: []),
            ("changed", set()),
        )
        # Widening --mode changed with --no-unknown-scope all is rejected.
        with self.assertRaises(ValueError):
            lc.resolve_no_unknown_targets("changed", "all", {"script/A.lua"}, "abc", changed_fn)

    def test_main_mode_all_with_changed_no_unknown_scope_skips_rerun_on_untouched_flake(self):
        untouched = "tools/test-camera-impulse.lua"
        touched = "script/Touched.lua"
        luals_call_targets: list[set[str] | None] = []

        def fake_run_luals(_bin, target_set, _level, _jobs):
            luals_call_targets.append(target_set)
            return [self._diag(untouched, 42, "no-unknown")]

        with (
            mock.patch.object(lc, "check_preload_limits"),
            mock.patch.object(lc, "resolve_luals", return_value="/fake/luals"),
            mock.patch.object(lc, "luals_version", return_value=lc.LUALS_VERSION),
            mock.patch.object(lc, "run_luacheck", return_value=[]) as mock_luacheck,
            mock.patch.object(lc, "run_luals", side_effect=fake_run_luals),
            mock.patch.object(lc, "get_changed_lua_files", return_value=[touched]) as mock_changed,
            mock.patch.object(lc, "check_requires", return_value=[]),
            mock.patch.object(lc, "check_suppressions", return_value=[]),
            mock.patch.object(lc, "check_untyped_params", return_value=[]),
            mock.patch.object(lc, "check_loose_tables", return_value=[]),
            mock.patch.object(lc, "check_any_annotations", return_value=[]),
            mock.patch.object(lc, "check_bare_functions", return_value=[]),
            mock.patch.object(lc, "check_exact_classes", return_value=[]),
            mock.patch.object(lc, "check_runtime_casts", return_value=[]),
            mock.patch.object(lc, "check_luarc_globals", return_value=[]),
            mock.patch.object(lc, "check_namespace_sync", return_value=[]),
            mock.patch.object(lc.no_unknown, "load_baseline", return_value={}),
            mock.patch.object(lc, "emit_annotations"),
            mock.patch.object(lc, "write_step_summary"),
        ):
            rc = lc.main(["--mode", "all", "--no-unknown-scope", "changed", "--base-ref", "main"])

        self.assertEqual(rc, 0)
        mock_changed.assert_called_once_with("main")
        mock_luacheck.assert_called_once_with(None)
        # Only a single full-repo LuaLS pass ran; no confirmation rerun was triggered.
        self.assertEqual(luals_call_targets, [None])

    def test_main_mode_all_with_changed_no_unknown_scope_still_fails_repo_wide_non_no_unknown(self):
        untouched = "script/Untouched.lua"
        touched = "script/Touched.lua"
        non_no_unknown = self._diag(untouched, 15, "need-check-nil", "Need check nil.")

        with (
            mock.patch.object(lc, "check_preload_limits"),
            mock.patch.object(lc, "resolve_luals", return_value="/fake/luals"),
            mock.patch.object(lc, "luals_version", return_value=lc.LUALS_VERSION),
            mock.patch.object(lc, "run_luacheck", return_value=[]),
            mock.patch.object(lc, "run_luals", return_value=[non_no_unknown]) as mock_luals,
            mock.patch.object(lc, "get_changed_lua_files", return_value=[touched]),
            mock.patch.object(lc, "check_requires", return_value=[]),
            mock.patch.object(lc, "check_suppressions", return_value=[]),
            mock.patch.object(lc, "check_untyped_params", return_value=[]),
            mock.patch.object(lc, "check_loose_tables", return_value=[]),
            mock.patch.object(lc, "check_any_annotations", return_value=[]),
            mock.patch.object(lc, "check_bare_functions", return_value=[]),
            mock.patch.object(lc, "check_exact_classes", return_value=[]),
            mock.patch.object(lc, "check_runtime_casts", return_value=[]),
            mock.patch.object(lc, "check_luarc_globals", return_value=[]),
            mock.patch.object(lc, "check_namespace_sync", return_value=[]),
            mock.patch.object(lc.no_unknown, "load_baseline", return_value={}),
            mock.patch.object(lc, "emit_annotations"),
            mock.patch.object(lc, "write_step_summary"),
        ):
            rc = lc.main(["--mode", "all", "--no-unknown-scope", "changed", "--base-ref", "main"])

        self.assertEqual(rc, 1)
        mock_luals.assert_called_once()

    def test_main_skip_python_checks_skips_runtime_casts(self):
        with (
            mock.patch.object(lc, "check_preload_limits"),
            mock.patch.object(lc, "resolve_luals", return_value="/fake/luals"),
            mock.patch.object(lc, "luals_version", return_value=lc.LUALS_VERSION),
            mock.patch.object(lc, "run_luals", return_value=[]),
            mock.patch.object(lc, "check_requires", return_value=[]) as mock_requires,
            mock.patch.object(lc, "check_suppressions", return_value=[]) as mock_suppressions,
            mock.patch.object(lc, "check_untyped_params", return_value=[]) as mock_untyped,
            mock.patch.object(lc, "check_loose_tables", return_value=[]) as mock_loose,
            mock.patch.object(lc, "check_any_annotations", return_value=[]) as mock_any,
            mock.patch.object(lc, "check_bare_functions", return_value=[]) as mock_bare,
            mock.patch.object(lc, "check_exact_classes", return_value=[]) as mock_exact,
            mock.patch.object(lc, "check_runtime_casts", return_value=[]) as mock_casts,
            mock.patch.object(lc, "check_luarc_globals", return_value=[]) as mock_luarc,
            mock.patch.object(lc, "check_namespace_sync", return_value=[]) as mock_ns,
            mock.patch.object(lc, "check_libphx_stub_sync", return_value=[]) as mock_libphx,
            mock.patch.object(lc.no_unknown, "load_baseline", return_value={}),
            mock.patch.object(lc, "emit_annotations"),
            mock.patch.object(lc, "write_step_summary"),
        ):
            rc = lc.main(["--mode", "all", "--skip-luacheck", "--skip-python-checks"])

        self.assertEqual(rc, 0)
        for skipped in (
            mock_requires,
            mock_suppressions,
            mock_untyped,
            mock_loose,
            mock_any,
            mock_bare,
            mock_exact,
            mock_casts,
            mock_luarc,
            mock_ns,
            mock_libphx,
        ):
            skipped.assert_not_called()


class InstallLuaLS(unittest.TestCase):
    @staticmethod
    def _make_tar_gz(entries: dict[str, bytes]) -> bytes:
        buf = io.BytesIO()
        with tarfile.open(fileobj=buf, mode="w:gz") as tf:
            for name, data in entries.items():
                info = tarfile.TarInfo(name=name)
                info.size = len(data)
                tf.addfile(info, io.BytesIO(data))
        return buf.getvalue()

    @staticmethod
    def _make_zip(entries: dict[str, bytes]) -> bytes:
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, mode="w") as zf:
            for name, data in entries.items():
                zf.writestr(name, data)
        return buf.getvalue()

    @staticmethod
    def _mock_urlopen(payload: bytes):
        class _Resp(io.BytesIO):
            def __enter__(self):
                return self

            def __exit__(self, exc_type, exc, tb):
                self.close()
                return False

        return mock.patch("urllib.request.urlopen", return_value=_Resp(payload))

    def test_pinned_digests_cover_all_platforms(self):
        expected_platforms = {"linux-x64", "linux-arm64", "darwin-x64", "darwin-arm64", "win32-x64"}
        self.assertEqual(set(lc.LUALS_SHA256), expected_platforms)
        for plat, digest in lc.LUALS_SHA256.items():
            with self.subTest(platform=plat):
                self.assertRegex(digest, r"^[0-9a-f]{64}$")

    def test_matching_digest_installs_tar_gz(self):
        archive = self._make_tar_gz({"bin/lua-language-server": b"#!/bin/sh\n"})
        digest = hashlib.sha256(archive).hexdigest()
        with tempfile.TemporaryDirectory() as tmpdir:
            dest = Path(tmpdir) / "luals"
            with (
                mock.patch.object(lc, "luals_platform", return_value=("linux-x64", "tar.gz", "lua-language-server")),
                mock.patch.dict(lc.LUALS_SHA256, {"linux-x64": digest}),
                self._mock_urlopen(archive),
            ):
                binary = lc.install_luals(dest)
            self.assertEqual(binary, dest / "bin" / "lua-language-server")
            self.assertTrue(binary.is_file())
            self.assertEqual(binary.read_bytes(), b"#!/bin/sh\n")

    def test_matching_digest_installs_zip(self):
        archive = self._make_zip({"bin/lua-language-server.exe": b"MZ"})
        digest = hashlib.sha256(archive).hexdigest()
        with tempfile.TemporaryDirectory() as tmpdir:
            dest = Path(tmpdir) / "luals"
            with (
                mock.patch.object(lc, "luals_platform", return_value=("win32-x64", "zip", "lua-language-server.exe")),
                mock.patch.dict(lc.LUALS_SHA256, {"win32-x64": digest}),
                self._mock_urlopen(archive),
            ):
                binary = lc.install_luals(dest)
            self.assertEqual(binary, dest / "bin" / "lua-language-server.exe")
            self.assertTrue(binary.is_file())
            self.assertEqual(binary.read_bytes(), b"MZ")

    def test_mismatched_digest_fails_before_extraction(self):
        archive = self._make_tar_gz({"bin/lua-language-server": b"tampered"})
        actual = hashlib.sha256(archive).hexdigest()
        expected = "0" * 64
        with tempfile.TemporaryDirectory() as tmpdir:
            dest = Path(tmpdir) / "luals"
            with (
                mock.patch.object(lc, "luals_platform", return_value=("linux-x64", "tar.gz", "lua-language-server")),
                mock.patch.dict(lc.LUALS_SHA256, {"linux-x64": expected}),
                self._mock_urlopen(archive),
                mock.patch("tarfile.open") as tar_open,
            ):
                with self.assertRaises(lc.CheckError) as ctx:
                    lc.install_luals(dest)
                tar_open.assert_not_called()
            msg = str(ctx.exception)
            self.assertIn("LUALS_SHA256", msg)
            self.assertIn(expected, msg)
            self.assertIn(actual, msg)
            self.assertFalse(dest.exists())
            self.assertEqual(list(Path(tmpdir).iterdir()), [])

    def test_unmapped_platform_fails_closed_without_downloading(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            dest = Path(tmpdir) / "luals"
            with (
                mock.patch.object(lc, "luals_platform", return_value=("freebsd-x64", "tar.gz", "lua-language-server")),
                mock.patch("urllib.request.urlopen") as urlopen,
            ):
                with self.assertRaises(lc.CheckError) as ctx:
                    lc.install_luals(dest)
                urlopen.assert_not_called()
            self.assertIn("LUALS_SHA256", str(ctx.exception))
            self.assertIn("freebsd-x64", str(ctx.exception))
            self.assertFalse(dest.exists())

    def test_zip_rejects_traversal_and_absolute_paths(self):
        for bad_name in ("../escape.txt", "/abs/escape.txt", r"foo\..\..\escape.txt", "C:/escape.txt"):
            with self.subTest(member=bad_name):
                archive = self._make_zip({
                    "bin/lua-language-server.exe": b"MZ",
                    bad_name: b"evil",
                })
                digest = hashlib.sha256(archive).hexdigest()
                with tempfile.TemporaryDirectory() as tmpdir:
                    dest = Path(tmpdir) / "luals"
                    with (
                        mock.patch.object(
                            lc, "luals_platform", return_value=("win32-x64", "zip", "lua-language-server.exe")
                        ),
                        mock.patch.dict(lc.LUALS_SHA256, {"win32-x64": digest}),
                        self._mock_urlopen(archive),
                    ):
                        with self.assertRaises(lc.CheckError):
                            lc.install_luals(dest)
                    self.assertFalse(dest.exists())
                    self.assertFalse((Path(tmpdir) / "escape.txt").exists())


class LuarcGlobals(unittest.TestCase):
    def test_flags_untyped_global_with_line_number(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            meta = root / "meta"
            meta_manual = root / "meta_manual"
            meta.mkdir()
            meta_manual.mkdir()
            (meta / "Engine.lua").write_text("---@meta\n---@class Engine\nEngine = {}\n", encoding="utf-8")
            (meta_manual / "Globals.lua").write_text(
                "---@meta\n---@param x number\nfunction myHelper(x) end\n---@class OnlyClass\n",
                encoding="utf-8",
            )
            luarc = root / ".luarc.json"
            luarc.write_text(
                json.dumps(
                    {
                        "diagnostics.globals": [
                            "Engine",
                            "myHelper",
                            "UndeclaredGlobal",
                            "OnlyClass",
                        ]
                    },
                    indent=4,
                ),
                encoding="utf-8",
            )
            diags = lc.find_untyped_luarc_globals(luarc, [meta, meta_manual])
            self.assertEqual([(d.code, d.line) for d in diags], [
                ("untyped-global", 5),
                ("untyped-global", 6),
            ])
            self.assertIn("UndeclaredGlobal", diags[0].message)
            self.assertIn("meta_manual/", diags[0].message)
            self.assertIn("OnlyClass", diags[1].message)

    def test_allows_empty_or_fully_typed_globals(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            meta_manual = root / "meta_manual"
            meta_manual.mkdir()
            (meta_manual / "Globals.lua").write_text("---@meta\nCache = {}\n", encoding="utf-8")
            luarc = root / ".luarc.json"
            luarc.write_text('{"diagnostics.globals": ["Cache"]}\n', encoding="utf-8")
            self.assertEqual(lc.find_untyped_luarc_globals(luarc, [meta_manual]), [])
            luarc.write_text('{"diagnostics.globals": []}\n', encoding="utf-8")
            self.assertEqual(lc.find_untyped_luarc_globals(luarc, [meta_manual]), [])

    def test_repo_luarc_has_no_untyped_globals(self):
        self.assertEqual(lc.check_luarc_globals(), [])


class MetaManualTableAnyGuard(unittest.TestCase):
    def test_rejects_table_string_any_in_meta_manual(self):
        text = "---@meta\n---@type table<string, any>\nFoo = {}\n"
        diags = lc.find_suppressions("engine/lib/phx/script/meta_manual/Globals.lua", text)
        self.assertEqual([(d.line, d.code) for d in diags], [(2, "suppression")])
        self.assertIn("table<string, any>", diags[0].message)

    def test_allows_table_string_any_in_script_loaders(self):
        text = "---@type table<string, any>\nlocal parsed = {}\n"
        self.assertEqual(lc.find_suppressions("script/Shared/Toml.lua", text), [])


class GlobalNamespaceSync(unittest.TestCase):
    @staticmethod
    def _make_stub_repo(root: Path) -> None:
        meta_dir = root / "engine/lib/phx/script/meta_manual"
        meta_dir.mkdir(parents=True)
        (meta_dir / "Globals.lua").write_text(
            "\n".join([
                "---@meta",
                "---@class (exact) EnumsNamespace",
                "---@field GameStates table<string, integer>",
                "Enums = {}",
                "---@class (exact) ConfigNamespace",
                "---@field app string",
                "Config = {}",
                "---@class (exact) GameStateNamespace",
                "---@field paused boolean",
                "---@field SetState fun(self: GameStateNamespace, s: integer)",
                "GameState = {}",
                "---@class (exact) RenderNamespace",
                "---@field Backdrop unknown",
                "Render = {}",
                "---@class (exact) UINamespace",
                "---@field DrawEx unknown",
                "---@field HmGui unknown",
                "UI = {}",
                "---@class (exact) UICoreNamespace",
                "---@field View unknown",
                "UICore = {}",
                "---@class (exact) UIComponentNamespace",
                "---@field Button unknown",
                "UIComponent = {}",
            ]) + "\n",
            encoding="utf-8",
        )
        (root / "script/Enums").mkdir(parents=True)
        (root / "script/Enums/GameStates.lua").write_text("Enums.GameStates = { InGame = 1 }\n", encoding="utf-8")
        (root / "script/Config").mkdir(parents=True)
        (root / "script/Config/App.lua").write_text("Config.app = 'Meridian'\n", encoding="utf-8")
        (root / "script/Types").mkdir(parents=True)
        (root / "script/Types/GameState.lua").write_text(
            "GameState = {\n    paused = false,\n}\nfunction GameState:SetState(s) end\n",
            encoding="utf-8",
        )
        (root / "script/Render").mkdir(parents=True)
        (root / "script/Render/Backdrop.lua").write_text("return {}\n", encoding="utf-8")
        (root / "script/UI/HmGui/UICore").mkdir(parents=True)
        (root / "script/UI/HmGui/Components/Default").mkdir(parents=True)
        (root / "script/UI/DrawEx.lua").write_text("return {}\n", encoding="utf-8")
        (root / "script/UI/HmGui/UICore/View.lua").write_text("UICore.View = {}\n", encoding="utf-8")
        (root / "script/UI/HmGui/Components/Default/Button.lua").write_text("UIComponent.Button = {}\n", encoding="utf-8")

    def test_clean_when_namespaces_in_sync(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            self._make_stub_repo(root)
            self.assertEqual(lc.find_namespace_drift(root), [])

    def test_flags_missing_enum_and_render_keys(self):
        with tempfile.TemporaryDirectory() as tmpdir:
            root = Path(tmpdir)
            self._make_stub_repo(root)
            (root / "script/Enums/NewEnum.lua").write_text("Enums.NewEnum = { A = 1 }\n", encoding="utf-8")
            (root / "script/Render/NewPass.lua").write_text("return {}\n", encoding="utf-8")
            diags = lc.find_namespace_drift(root)
            self.assertEqual(len(diags), 2)
            self.assertEqual([d.code for d in diags], ["namespace-drift", "namespace-drift"])
            messages = "\n".join(d.message for d in diags)
            self.assertIn("NewEnum", messages)
            self.assertIn("NewPass", messages)

    def test_repo_namespaces_are_in_sync(self):
        self.assertEqual(lc.check_namespace_sync(), [])


class RuntimeCasts(unittest.TestCase):
    def test_scans_runtime_as_full_cast_and_tools_broad_as(self):
        src = "\n".join([
            "local a = x --[[@as Foo]]",
            "---@cast a Bar",
            "---@cast a -nil",
            "---@cast a -?",
            "---@cast a -nil, -false",
            'local s = "--[[@as Foo]] ---@cast a Bar"',
            "-- comment --[[@as Foo]] ---@cast a Bar",
            "local b = y ---@cast b Bar",
            "local c = z ---@cast c -nil",
        ])
        self.assertEqual(
            [(h.kind, h.line) for h in lc.runtime_casts.scan(src, "script/Foo.lua")],
            [("as", 1), ("cast", 2), ("cast", 8)],
        )
        tools_src = "\n".join([
            "local mock = {} --[[@as Entity]]",
            "local bag = t --[[@as table<string, TableVal>]]",
            "local bag2 = t --[[@as table<string, unknown>?]]",
            "---@cast mock Entity",
            "---@cast mock -nil",
        ])
        self.assertEqual(
            [(h.kind, h.line) for h in lc.runtime_casts.scan(tools_src, "tools/test-foo.lua")],
            [("broad-as", 2), ("broad-as", 3), ("cast", 4)],
        )

    def test_update_cast_baseline_allows_decrease_and_blocks_increase(self):
        hit = lc.runtime_casts.RuntimeCast(1, 15, "as", "local a = x --[[@as Foo]]")
        with tempfile.TemporaryDirectory() as tmpdir:
            path = Path(tmpdir) / "runtime_casts.json"
            self.assertEqual(lc.update_cast_baseline({"script/A.lua": [hit, hit]}, baseline_path=path), 0)
            self.assertEqual(lc.runtime_casts.load_baseline(path), {"script/A.lua": 2})
            self.assertEqual(
                lc.update_cast_baseline({"script/A.lua": [hit, hit], "script/B.lua": [hit]}, baseline_path=path),
                1,
            )
            self.assertEqual(lc.update_cast_baseline({"script/A.lua": [hit]}, baseline_path=path), 0)
            self.assertEqual(lc.runtime_casts.load_baseline(path), {"script/A.lua": 1})


if __name__ == "__main__":
    unittest.main(verbosity=1)
