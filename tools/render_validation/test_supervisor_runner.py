"""Tests for supervisor_runner.py: run with python3 tools/render_validation/test_supervisor_runner.py"""
from __future__ import annotations

import contextlib
import io
import os
import stat
import sys
import tempfile
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import indexed_geometry_supervisor  # noqa: E402
import supervisor_runner  # noqa: E402


def _write_fake_meridian(tmp: Path, body: str) -> Path:
    script = tmp / "fake_meridian.py"
    script.write_text(f"#!{sys.executable}\n{body}\n", encoding="utf-8")
    script.chmod(script.stat().st_mode | stat.S_IXUSR)
    if os.name == "nt":
        # Windows runs no script by its shebang: a batch file starts it
        wrapper = tmp / "fake_meridian.cmd"
        wrapper.write_text(f'@"{sys.executable}" "{script}" %*\n', encoding="utf-8")
        return wrapper
    return script


def _sample_config(
    accept: bool = True,
    detail: str = "",
) -> supervisor_runner.ProbeConfig:
    def evaluate(values: list[float]) -> bool | tuple[bool, str]:
        assert values == [0.5, 0.0, 0.5]
        return (accept, detail) if detail else accept

    return supervisor_runner.ProbeConfig(
        scene="Rendering/TestScene",
        log_prefix="test-scene",
        timeout_env="TEST_SCENE_TIMEOUT_SECONDS",
        probe_name="TestSceneProbe",
        marker_pattern=r"\[TestSceneProbe\] center=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)",
        acceptance_name="test_scene_acceptance",
        evaluate=evaluate,
    )


def _run_with_fake_exe(
    tmp: Path,
    fake_body: str,
    config: supervisor_runner.ProbeConfig,
    argv: list[str] | None = None,
    extra_env: dict[str, str] | None = None,
) -> tuple[int, str, Path]:
    fake_exe = _write_fake_meridian(tmp, fake_body)
    artifact_dir = tmp / "artifacts"
    env_patch = {
        "MERIDIAN_EXE": str(fake_exe),
        "MERIDIAN_VALIDATION_ARTIFACT_DIR": str(artifact_dir),
    }
    if extra_env:
        env_patch.update(extra_env)
    stdout = io.StringIO()
    with (
        mock.patch.dict(os.environ, env_patch, clear=False),
        contextlib.redirect_stdout(stdout),
    ):
        code = supervisor_runner.run_probe_supervisor(config, argv=argv or ["wgpu"], workdir=tmp)
    return code, stdout.getvalue(), artifact_dir


def test_pass_writes_log_and_returns_zero() -> None:
    body = "\n".join([
        'print("Application name: Meridian")',
        'print("[TestSceneProbe] center=(0.5,0.0,0.5)")',
        'print("All Lua workers were stopped")',
    ])
    with tempfile.TemporaryDirectory() as td:
        code, out, artifact_dir = _run_with_fake_exe(Path(td), body, _sample_config(accept=True, detail="ok=True"))
        assert code == 0, out
        assert "test_scene_acceptance=True ok=True" in out
        assert "[TestSceneProbe] center=(0.5,0.0,0.5)" in out
        assert (artifact_dir / "test-scene-wgpu-latest.log").is_file()


def test_threshold_failure_returns_3() -> None:
    body = "\n".join([
        'print("[TestSceneProbe] center=(0.5,0.0,0.5)")',
        'print("All Lua workers were stopped")',
    ])
    with tempfile.TemporaryDirectory() as td:
        code, out, _ = _run_with_fake_exe(Path(td), body, _sample_config(accept=False))
        assert code == 3, out
        assert "test_scene_acceptance=False" in out


def test_missing_marker_returns_2() -> None:
    body = 'print("All Lua workers were stopped")'
    with tempfile.TemporaryDirectory() as td:
        code, out, _ = _run_with_fake_exe(Path(td), body, _sample_config())
        assert code == 2, out
        assert "test_scene_acceptance=false error=False" in out


def test_error_in_log_returns_2() -> None:
    body = "\n".join([
        'print("[TestSceneProbe] center=(0.5,0.0,0.5)")',
        'print("ERROR: shader validation failed")',
        'print("All Lua workers were stopped")',
    ])
    with tempfile.TemporaryDirectory() as td:
        code, out, _ = _run_with_fake_exe(Path(td), body, _sample_config())
        assert code == 2, out
        assert "test_scene_acceptance=false error=True" in out


def test_nonzero_exit_propagates_exit_code() -> None:
    body = "\n".join([
        "import sys",
        'print("[TestSceneProbe] center=(0.5,0.0,0.5)")',
        'print("All Lua workers were stopped")',
        "sys.exit(7)",
    ])
    with tempfile.TemporaryDirectory() as td:
        code, out, _ = _run_with_fake_exe(Path(td), body, _sample_config())
        assert code == 7, out
        assert "normal_exit=False" in out


def test_timeout_kills_process_and_returns_124() -> None:
    body = "import time\ntime.sleep(10)"
    with tempfile.TemporaryDirectory() as td:
        code, out, _ = _run_with_fake_exe(
            Path(td),
            body,
            _sample_config(),
            extra_env={"TEST_SCENE_TIMEOUT_SECONDS": "0.2"},
        )
        assert code == 124, out
        assert "timeout=true" in out
        assert "normal_exit=false" in out


def test_indexed_geometry_stage_env_and_log_name() -> None:
    body = "\n".join([
        "import os",
        'assert os.environ.get("INDEXED_GEOMETRY_STAGE") == "wireframe"',
        'assert os.environ.get("MERIDIAN_WGPU_FATAL") == "1"',
        'print("[IndexedGeometryProbe] samples tl=(0.0,0.0,0.0) center=(0.9,0.2,0.0) br=(0.0,0.0,0.0)")',
        'print("All Lua workers were stopped")',
    ])
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        config = indexed_geometry_supervisor.make_config("wireframe")
        code, out, artifact_dir = _run_with_fake_exe(tmp, body, config, argv=["wgpu", "wireframe"])
        assert code == 0, out
        assert "stage=wireframe backend=wgpu returncode=0 normal_exit=True" in out
        assert "indexed_geometry_acceptance=True stage=wireframe" in out
        assert (artifact_dir / "indexed-geometry-wireframe-wgpu-latest.log").is_file()


def test_run_all_supervisor_glob_count_preserved() -> None:
    supervisors = sorted(HERE.glob("*_supervisor.py"))
    assert len(supervisors) == 13, [p.name for p in supervisors]


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} supervisor runner tests passed.")
