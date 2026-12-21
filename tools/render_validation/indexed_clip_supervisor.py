import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedClipProbe\].*outside=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"inside=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    outside, inside = values[0:3], values[3:6]
    print(f"indexed_clip_samples outside={tuple(outside)} inside={tuple(inside)}", flush=True)
    return (
        max(abs(value) for value in outside) < 0.05
        and abs(inside[0] - 1.0) < 0.05
        and abs(inside[1] - 0.125) < 0.05
        and inside[2] < 0.05
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedClip",
    log_prefix="indexed-clip",
    timeout_env="INDEXED_CLIP_TIMEOUT_SECONDS",
    probe_name="IndexedClipProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_clip_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
