import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedCullProbe\].*samples back=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"front=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"none=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    back_cull, front_cull, no_cull = values[0:3], values[3:6], values[6:9]
    print(
        f"indexed_cull_samples back={tuple(back_cull)} front={tuple(front_cull)} none={tuple(no_cull)}",
        flush=True,
    )
    # CullFace.Back and CullFace.Front must select opposite windings. With culling
    # disabled, the reverse-wound red triangle is submitted last and must win.
    return (
        abs(back_cull[0] - front_cull[0]) > 0.5
        and no_cull[0] > 0.5
        and no_cull[1] > 0.05
        and no_cull[2] < 0.05
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedCull",
    log_prefix="indexed-cull",
    timeout_env="INDEXED_CULL_TIMEOUT_SECONDS",
    probe_name="IndexedCullProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_cull_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
