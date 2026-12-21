import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedBatchProbe\].*samples left=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"center=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"right=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    left, center, right = values[0:3], values[3:6], values[6:9]
    print(
        f"indexed_batch_samples left={tuple(left)} center={tuple(center)} right={tuple(right)}",
        flush=True,
    )
    return all(
        sample[0] > 0.5 and 0.05 < sample[1] < 0.25 and sample[2] < 0.05
        for sample in (left, center, right)
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedBatch",
    log_prefix="indexed-batch",
    timeout_env="INDEXED_BATCH_TIMEOUT_SECONDS",
    probe_name="IndexedBatchProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_batch_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
