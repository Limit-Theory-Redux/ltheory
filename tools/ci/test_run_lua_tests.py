"""Tests for run_lua_tests.py: run with python3 tools/ci/test_run_lua_tests.py"""
from __future__ import annotations

import io
import subprocess
import sys
import tempfile
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_lua_tests  # noqa: E402


EXPECTED_REPO_SUITES = [
    "tools/ci/test_save_file.lua",
    "tools/save-worker-test.lua",
    "tools/test-asteroid-update-positions.lua",
    "tools/test-beam-source-ship.lua",
    "tools/test-bilateral-diplomacy.lua",
    "tools/test-camera-impulse.lua",
    "tools/test-feedback-cue.lua",
    "tools/test-fleet-economy-and-capitals.lua",
    "tools/test-hull-sockets-and-fleet-load.lua",
    "tools/test-orbit-flak-brace.lua",
    "tools/test-orbit-pd-npc-abilities.lua",
    "tools/test-order-book-expiry.lua",
    "tools/test-outpost-and-equity-economy.lua",
    "tools/test-registry-iter.lua",
    "tools/test-render-core-fade.lua",
    "tools/test-station-weapon-battery.lua",
    "tools/test-weapon-combat-allocations.lua",
    "tools/test-weapon-combat-flat-buffers.lua",
    "tools/test-weapon-light-and-debris-glare.lua",
    "tools/test-weapon-los-gating.lua",
    "tools/test_market_events.lua",
    "tools/test_market_intel.lua",
    "tools/test_tiered_contracts_and_cartographics.lua",
]

EXCLUDED_REPO_SCRIPTS = [
    "tools/bench-market-update.lua",
    "tools/bench-registry-iter.lua",
    "tools/bench-weapon-combat.lua",
    "tools/code-check.lua",
    "tools/data-check.lua",
    "tools/data-rename.lua",
    "tools/economy-sim.lua",
    "tools/lib/headless_env.lua",
    "tools/polity-sim.lua",
    "tools/weapon-duel-sim.lua",
]


def test_repo_discovery_includes_all_nine_suites_and_excludes_non_tests():
    discovered = [
        path.relative_to(run_lua_tests.REPO).as_posix()
        for path in run_lua_tests.discover_lua_tests()
    ]
    assert discovered == EXPECTED_REPO_SUITES, (
        f"Expected {EXPECTED_REPO_SUITES}, got {discovered}"
    )
    for excluded in EXCLUDED_REPO_SCRIPTS:
        assert excluded not in discovered, f"Non-test script was matched: {excluded}"


def test_pattern_matching_in_temp_tree():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tools_dir = root / "tools"
        (tools_dir / "ci").mkdir(parents=True)
        (tools_dir / "lib").mkdir(parents=True)

        files = [
            "tools/test_alpha.lua",
            "tools/test-beta.lua",
            "tools/gamma-test.lua",
            "tools/ci/test_delta.lua",
            "tools/bench-speed.lua",
            "tools/code-check.lua",
            "tools/data-check.lua",
            "tools/data-rename.lua",
            "tools/economy-sim.lua",
            "tools/lib/helper.lua",
            "tools/test_not_lua.py",
        ]
        for rel in files:
            (root / rel).write_text("-- stub\n", encoding="utf-8")

        discovered = [
            p.relative_to(root).as_posix()
            for p in run_lua_tests.discover_lua_tests(tools_dir=tools_dir, repo_root=root)
        ]
        assert discovered == [
            "tools/ci/test_delta.lua",
            "tools/gamma-test.lua",
            "tools/test-beta.lua",
            "tools/test_alpha.lua",
        ], f"Unexpected discovery result: {discovered}"


def test_zero_matching_suites_fails():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tools_dir = root / "tools"
        tools_dir.mkdir(parents=True)
        (tools_dir / "code-check.lua").write_text("-- not a test\n", encoding="utf-8")

        err_buf = io.StringIO()
        with redirect_stderr(err_buf):
            rc = run_lua_tests.run_lua_tests(tools_dir=tools_dir, repo_root=root, env={})
        assert rc == 1
        assert "no Lua test suites" in err_buf.getvalue()


def test_passing_and_failing_exit_codes_and_cwd():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tools_dir = root / "tools"
        tools_dir.mkdir(parents=True)
        (tools_dir / "test_a.lua").write_text("", encoding="utf-8")
        (tools_dir / "test_b.lua").write_text("", encoding="utf-8")

        calls: list[tuple[list[str], str]] = []

        def ok_runner(cmd, cwd=None, check=False):
            calls.append((cmd, cwd))
            return subprocess.CompletedProcess(cmd, 0)

        out_buf = io.StringIO()
        with redirect_stdout(out_buf):
            rc = run_lua_tests.run_lua_tests(
                tools_dir=tools_dir,
                repo_root=root,
                luajit_bin="luajit",
                env={},
                runner=ok_runner,
            )
        assert rc == 0
        assert calls == [
            (["luajit", "tools/test_a.lua"], str(root)),
            (["luajit", "tools/test_b.lua"], str(root)),
        ]
        assert "::group::" not in out_buf.getvalue()

        def failing_runner(cmd, cwd=None, check=False):
            code = 1 if cmd[1] == "tools/test_a.lua" else 0
            return subprocess.CompletedProcess(cmd, code)

        out_buf = io.StringIO()
        err_buf = io.StringIO()
        with redirect_stdout(out_buf), redirect_stderr(err_buf):
            rc = run_lua_tests.run_lua_tests(
                tools_dir=tools_dir,
                repo_root=root,
                luajit_bin="luajit",
                env={},
                runner=failing_runner,
            )
        assert rc == 1
        assert "tools/test_a.lua" in err_buf.getvalue()


def test_github_actions_log_groups():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tools_dir = root / "tools"
        tools_dir.mkdir(parents=True)
        (tools_dir / "test_one.lua").write_text("", encoding="utf-8")

        def ok_runner(cmd, cwd=None, check=False):
            print("suite output")
            return subprocess.CompletedProcess(cmd, 0)

        out_buf = io.StringIO()
        with redirect_stdout(out_buf):
            rc = run_lua_tests.run_lua_tests(
                tools_dir=tools_dir,
                repo_root=root,
                env={"GITHUB_ACTIONS": "true"},
                runner=ok_runner,
            )
        assert rc == 0
        lines = out_buf.getvalue().splitlines()
        assert "::group::tools/test_one.lua" in lines
        assert "::endgroup::" in lines
        assert lines.index("::group::tools/test_one.lua") < lines.index("::endgroup::")


def test_missing_luajit_returns_nonzero():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        tools_dir = root / "tools"
        tools_dir.mkdir(parents=True)
        (tools_dir / "test_one.lua").write_text("", encoding="utf-8")

        def missing_runner(cmd, cwd=None, check=False):
            raise FileNotFoundError(cmd[0])

        out_buf = io.StringIO()
        err_buf = io.StringIO()
        with redirect_stdout(out_buf), redirect_stderr(err_buf):
            rc = run_lua_tests.run_lua_tests(
                tools_dir=tools_dir,
                repo_root=root,
                luajit_bin="nonexistent-luajit",
                env={"GITHUB_ACTIONS": "true"},
                runner=missing_runner,
            )
        assert rc == 1
        assert "not found" in err_buf.getvalue()
        assert "::endgroup::" in out_buf.getvalue()


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} run_lua_tests tests passed.")
