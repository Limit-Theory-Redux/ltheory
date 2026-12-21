"""Shared runner for render validation probe supervisors.

Handles process launch, timeout termination, log marker printing, error
scanning, float probe extraction, and exit codes (0, 2, 3, 124) so individual
`*_supervisor.py` scripts only declare their scene, probe regex, and acceptance
criteria.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path

import launch

DEFAULT_LOG_KEYS: tuple[str, ...] = (
    "Application name:",
    "Render thread stopped",
    "All Lua workers",
    "GL context",
    "WARN",
    "ERROR",
    "panic",
    "validation",
)
ERROR_PATTERN = re.compile(r"\b(?:ERROR|panic)\b")
REQUIRED_SHUTDOWN_MARKER = "All Lua workers were stopped"


@dataclass(frozen=True)
class ProbeConfig:
    scene: str
    log_prefix: str
    timeout_env: str
    probe_name: str
    marker_pattern: str
    acceptance_name: str
    evaluate: Callable[[list[float]], bool | tuple[bool, str]]
    default_timeout: float = 20.0
    extra_env: dict[str, str] | None = None
    extra_log_keys: tuple[str, ...] = ()
    status_prefix: str = ""
    acceptance_suffix: str = ""


def _resolve_paths(workdir: Path | None = None) -> tuple[Path, Path, Path]:
    root = Path(__file__).resolve().parents[2] if workdir is None else workdir
    artifact_dir = Path(
        os.environ.get("MERIDIAN_VALIDATION_ARTIFACT_DIR", root / "target" / "render_validation")
    )
    artifact_dir.mkdir(parents=True, exist_ok=True)
    target_dir = Path(os.environ.get("CARGO_TARGET_DIR", root / "target"))
    return root, artifact_dir, target_dir


def run_probe_supervisor(
    config: ProbeConfig,
    argv: Sequence[str] | None = None,
    workdir: Path | None = None,
) -> int:
    args_list = sys.argv[1:] if argv is None else list(argv)
    backend = args_list[0]
    root, artifact_dir, target_dir = _resolve_paths(workdir)
    exe = launch.exe(target_dir)
    log_path = artifact_dir / f"{config.log_prefix}-{backend}-latest.log"

    env = os.environ.copy()
    if config.extra_env:
        env.update(config.extra_env)
    launch.prepare_env(env, backend)

    cmd = [str(exe), "-e", "./script/Main.lua", config.scene]
    timeout_seconds = float(os.environ.get(config.timeout_env, str(config.default_timeout)))

    with log_path.open("w", encoding="utf-8", newline="") as log:
        proc = subprocess.Popen(
            cmd,
            cwd=root,
            env=env,
            stdout=log,
            stderr=subprocess.STDOUT,
            **launch.POPEN_GROUP,
        )
        print(f"backend={backend} pid={proc.pid} log={log_path}", flush=True)
        try:
            code = proc.wait(timeout=timeout_seconds)
        except subprocess.TimeoutExpired:
            print(f"backend={backend} timeout=true; terminating process tree", flush=True)
            launch.kill_tree(proc)
            code = proc.returncode
            print(f"backend={backend} returncode={code} normal_exit=false", flush=True)
            return 124

    text = log_path.read_text(encoding="utf-8", errors="replace")
    marker = re.search(config.marker_pattern, text)
    print(f"{config.status_prefix}backend={backend} returncode={code} normal_exit={code == 0}", flush=True)
    print("--- probe/log markers ---")
    log_keys = (*DEFAULT_LOG_KEYS, config.probe_name, *config.extra_log_keys)
    for line in text.splitlines():
        if any(key in line for key in log_keys):
            print(line)

    required = (f"[{config.probe_name}]", REQUIRED_SHUTDOWN_MARKER)
    has_error = ERROR_PATTERN.search(text) is not None
    if code != 0 or marker is None or has_error or not all(item in text for item in required):
        print(f"{config.acceptance_name}=false error={has_error}{config.acceptance_suffix}", flush=True)
        return code if code else 2

    values = [float(item) for item in marker.groups()]
    result = config.evaluate(values)
    if isinstance(result, tuple):
        accepted, detail = result
    else:
        accepted, detail = result, ""

    detail_part = f" {detail}" if detail else ""
    print(f"{config.acceptance_name}={accepted}{detail_part}{config.acceptance_suffix}", flush=True)
    return 0 if accepted else 3
