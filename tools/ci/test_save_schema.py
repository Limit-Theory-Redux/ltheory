"""Tests for save_schema.py: run with python3 tools/ci/test_save_schema.py"""
from __future__ import annotations

import contextlib
import io
import json
import sys
import tempfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import save_schema  # noqa: E402


def _make_repo(
    tmp: Path,
    savegame_src: str,
    modules: dict[str, str] | None = None,
    lock_data: dict[str, object] | None = None,
) -> tuple[Path, Path, Path]:
    script_dir = tmp / "script"
    save_dir = script_dir / "Shared" / "Save"
    save_dir.mkdir(parents=True, exist_ok=True)
    savegame = save_dir / "SaveGame.lua"
    savegame.write_text(savegame_src, encoding="utf-8")
    for rel, content in (modules or {}).items():
        mod_path = script_dir / rel
        mod_path.parent.mkdir(parents=True, exist_ok=True)
        mod_path.write_text(content, encoding="utf-8")
    lock = save_dir / "schema.lock"
    if lock_data is not None:
        lock.write_text(json.dumps(lock_data, indent=2) + "\n", encoding="utf-8")
    return script_dir, savegame, lock


@contextlib.contextmanager
def _patched_paths(root: Path, script_dir: Path, savegame: Path, lock: Path):
    with (
        mock.patch.object(save_schema, "ROOT", root),
        mock.patch.object(save_schema, "SCRIPT", script_dir),
        mock.patch.object(save_schema, "SAVEGAME", savegame),
        mock.patch.object(save_schema, "LOCK", lock),
    ):
        yield


def _run_main(argv: list[str]) -> tuple[int, str, str]:
    stdout = io.StringIO()
    stderr = io.StringIO()
    with (
        mock.patch.object(sys, "argv", ["save_schema.py", *argv]),
        contextlib.redirect_stdout(stdout),
        contextlib.redirect_stderr(stderr),
    ):
        code = save_schema.main()
    return code, stdout.getvalue(), stderr.getvalue()


def test_strip_comments_basic() -> None:
    assert save_schema.strip_comments("local x = 1") == "local x = 1"
    assert save_schema.strip_comments("local x = 1 -- trailing comment") == "local x = 1 "
    assert save_schema.strip_comments("-- full line comment") == ""


def test_strip_comments_preserves_strings_and_escapes() -> None:
    line = 'local s = "keep -- inside" -- drop outside'
    assert save_schema.strip_comments(line) == 'local s = "keep -- inside" '

    single = "local s = 'keep -- inside' -- drop"
    assert save_schema.strip_comments(single) == "local s = 'keep -- inside' "

    escaped = r'local s = "quote \" -- still string" -- real comment'
    assert save_schema.strip_comments(escaped) == r'local s = "quote \" -- still string" '


def test_functions_extracts_and_normalizes_top_level() -> None:
    with tempfile.TemporaryDirectory() as td:
        lua_path = Path(td) / "sample.lua"
        lua_path.write_text(
            "\n".join([
                "local function oneLine(x) return x + 1 end -- inline",
                "",
                "function SaveGame.capture(state)",
                "    -- comment should be ignored",
                "    local   a  =  state.a  -- trailing",
                "    local function nested()",
                "        return a",
                "    end",
                "    return nested()",
                "end",
            ]) + "\n",
            encoding="utf-8",
        )
        found = save_schema.functions(lua_path)
        assert sorted(found) == ["SaveGame.capture", "oneLine"]
        assert found["oneLine"] == "local function oneLine(x) return x + 1 end"
        assert "comment" not in found["SaveGame.capture"]
        assert "local a = state.a" in found["SaveGame.capture"]


def test_fingerprints_tracks_savegame_and_required_layout_methods() -> None:
    savegame_src = "\n".join([
        'local Economy = require("Systems.Economy")',
        'local Missing = require("Systems.DoesNotExist")',
        'local SelfRef = require("Shared.Save.SaveGame")',
        "SaveGame.SCHEMA = 3",
        "local function helper()",
        "    return 1",
        "end",
        "function SaveGame.capture()",
        "    return helper()",
        "end",
    ]) + "\n"
    economy_src = "\n".join([
        "function Economy:snapshot()",
        "    return { credits = 10 }",
        "end",
        "function Economy.restoreHolds(data)",
        "    return data",
        "end",
        "function Economy:save()",
        "    return {}",
        "end",
        "function Economy.load(raw)",
        "    return raw",
        "end",
        "function Economy:tick(dt)",
        "    return dt",
        "end",
    ]) + "\n"
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        script_dir, savegame, lock = _make_repo(
            root, savegame_src, modules={"Systems/Economy.lua": economy_src}
        )
        with _patched_paths(root, script_dir, savegame, lock):
            prints = save_schema.fingerprints()

        expected_keys = [
            "Shared/Save/SaveGame.lua:SaveGame.capture",
            "Shared/Save/SaveGame.lua:helper",
            "Systems/Economy.lua:Economy.load",
            "Systems/Economy.lua:Economy.restoreHolds",
            "Systems/Economy.lua:Economy:save",
            "Systems/Economy.lua:Economy:snapshot",
        ]
        assert list(prints.keys()) == expected_keys
        assert all(len(digest) == 16 for digest in prints.values())


def test_current_schema_valid_and_missing() -> None:
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        script_dir, savegame, lock = _make_repo(root, "SaveGame.SCHEMA = 17\n")
        with _patched_paths(root, script_dir, savegame, lock):
            assert save_schema.current_schema() == 17

        savegame.write_text("local M = {}\n", encoding="utf-8")
        with _patched_paths(root, script_dir, savegame, lock):
            try:
                save_schema.current_schema()
            except SystemExit as exc:
                assert "SaveGame.SCHEMA" in str(exc)
            else:
                raise AssertionError("expected SystemExit when SaveGame.SCHEMA is missing")


def test_cli_check_update_and_same_layout() -> None:
    base_src = "\n".join([
        "SaveGame.SCHEMA = 5",
        "function SaveGame.capture()",
        "    return { version = 5 }",
        "end",
    ]) + "\n"
    changed_same_schema = "\n".join([
        "SaveGame.SCHEMA = 5",
        "function SaveGame.capture()",
        "    return { version = 5, extra = true }",
        "end",
    ]) + "\n"
    bumped_schema = "\n".join([
        "SaveGame.SCHEMA = 6",
        "function SaveGame.capture()",
        "    return { version = 6, extra = true }",
        "end",
    ]) + "\n"

    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        script_dir, savegame, lock = _make_repo(root, base_src)
        with _patched_paths(root, script_dir, savegame, lock):
            # Initial lock creation via --update (lock does not exist -> bumped=True)
            code, out, err = _run_main(["--update"])
            assert code == 0, err
            assert "wrote" in out
            assert lock.is_file()

            # Clean check passes
            code, out, err = _run_main([])
            assert code == 0, err
            assert "PASSED" in out

            # Layout drift without SCHEMA bump fails check and fails --update
            savegame.write_text(changed_same_schema, encoding="utf-8")
            code, _out, err = _run_main([])
            assert code == 1
            assert "Shared/Save/SaveGame.lua:SaveGame.capture" in err

            code, _out, err = _run_main(["--update"])
            assert code == 1
            assert "--same-layout" in err

            # --update --same-layout rewrites lock without bumping SCHEMA
            code, out, err = _run_main(["--update", "--same-layout"])
            assert code == 0, err
            assert "schema 5" in out
            code, _out, _err = _run_main([])
            assert code == 0

            # Bumping SCHEMA without updating lock fails check
            savegame.write_text(bumped_schema, encoding="utf-8")
            code, _out, err = _run_main([])
            assert code == 1
            assert "SaveGame.SCHEMA is 6" in err

            # --update after bump succeeds and subsequent check passes
            code, out, err = _run_main(["--update"])
            assert code == 0, err
            assert "schema 6" in out
            code, _out, _err = _run_main([])
            assert code == 0


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} save schema tests passed.")
