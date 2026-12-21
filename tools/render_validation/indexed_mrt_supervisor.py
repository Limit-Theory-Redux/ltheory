import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedMrtProbe\].*buffer0=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"buffer1=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"zBufferL=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    buffer0, buffer1, zbufferl = values[0:3], values[3:6], values[6:9]
    print(
        f"indexed_mrt_samples buffer0={tuple(buffer0)} buffer1={tuple(buffer1)} zBufferL={tuple(zbufferl)}",
        flush=True,
    )
    return (
        buffer0[0] > 0.9 and buffer0[1] < 0.05 and buffer0[2] < 0.05
        and buffer1[0] < 0.05 and buffer1[1] > 0.9 and buffer1[2] < 0.05
        and abs(zbufferl[0] - 0.75) < 0.08 and zbufferl[1] < 0.05 and zbufferl[2] < 0.05
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedMrt",
    log_prefix="indexed-mrt",
    timeout_env="INDEXED_MRT_TIMEOUT_SECONDS",
    probe_name="IndexedMrtProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_mrt_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
