import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedDepthProbe\].*samples tl=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"center=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"br=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    tl, center, br = values[0:3], values[3:6], values[6:9]
    print(f"indexed_depth_samples tl={tuple(tl)} center={tuple(center)} br={tuple(br)}", flush=True)
    return (
        center[0] > 0.5
        and 0.05 < center[1] < 0.25
        and center[2] < 0.05
        and tl[0] < 0.05
        and br[0] < 0.05
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedDepth",
    log_prefix="indexed-depth",
    timeout_env="INDEXED_DEPTH_TIMEOUT_SECONDS",
    probe_name="IndexedDepthProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_depth_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
