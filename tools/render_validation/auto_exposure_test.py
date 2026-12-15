"""Auto-exposure test (ExposureManager, include/exposure.glsl).

    python tools/render_validation/auto_exposure_test.py [backend]

Runs the `AutoExposure` scene: uniform scenes through the GPU meter at a fixed time step, its adapted state read
back every frame. The scene checks the exposure each asks for (0 EV at the key, the clamps, 0 EV for the backdrop
alone), how fast it adapts each way, and the scene compensation, and prints PASS or FAIL. Prints the GPU time of the
meter's passes. Exit code 0 means pass.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

import launch

backend = launch.check_backend(sys.argv[1] if len(sys.argv) > 1 else "wgpu")
workdir = Path(__file__).resolve().parents[2]
artifact_dir = Path(
    os.environ.get("LTHEORY_VALIDATION_ARTIFACT_DIR", workdir / "target" / "render_validation")
)
artifact_dir.mkdir(parents=True, exist_ok=True)
target_dir = Path(os.environ.get("CARGO_TARGET_DIR", workdir / "target"))
exe = launch.exe(target_dir)
log_path = artifact_dir / f"auto-exposure-{backend}.log"

env = os.environ.copy()
launch.prepare_env(env, backend)
with log_path.open("w", encoding="utf-8", newline="") as log:
    proc = subprocess.Popen(
        [str(exe), "-e", "./script/Main.lua", "AutoExposure"],
        cwd=workdir, env=env, stdout=log, stderr=subprocess.STDOUT,
        **launch.POPEN_GROUP,
    )
    try:
        proc.wait(timeout=float(os.environ.get("AUTO_EXPOSURE_TIMEOUT_SECONDS", "90")))
    except subprocess.TimeoutExpired:
        launch.kill_tree(proc)
        print("timeout")
        sys.exit(124)

text = re.sub(r"\x1b\[[0-9;]*m", "", log_path.read_text(encoding="utf-8", errors="replace"))
for line in text.splitlines():
    if "[AutoExposure]" in line and ("ok" in line.split()[-1:] or "FAIL" in line.split()[-1:] or "RESULT" in line):
        print(line.split("[AutoExposure]", 1)[1].strip())
cost = re.search(r"meter_gpu_ms=([\d.]+)", text)
if cost:
    print(f"meter GPU cost: {float(cost.group(1)):.3f} ms/frame")
ok = "[AutoExposure] PASS" in text
print("PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
