import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = r"\[IndexedBlendProbe\].*center=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"


def evaluate(values: list[float]) -> bool:
    print(f"indexed_blend_center={tuple(values)}", flush=True)
    return (
        abs(values[0] - 0.5) < 0.08
        and values[1] < 0.05
        and abs(values[2] - 0.5) < 0.08
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedBlend",
    log_prefix="indexed-blend",
    timeout_env="INDEXED_BLEND_TIMEOUT_SECONDS",
    probe_name="IndexedBlendProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_blend_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
