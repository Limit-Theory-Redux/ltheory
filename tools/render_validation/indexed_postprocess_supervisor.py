import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedPostProcessProbe\].*source=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"post=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    source, post = values[0:3], values[3:6]
    print(f"indexed_postprocess_samples source={tuple(source)} post={tuple(post)}", flush=True)
    return (
        abs(source[0] - 0.125) < 0.06
        and abs(source[1] - 0.25) < 0.06
        and abs(source[2] - 0.75) < 0.06
        and abs(post[0] - 0.875) < 0.06
        and abs(post[1] - 0.75) < 0.06
        and abs(post[2] - 0.25) < 0.06
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedPostProcess",
    log_prefix="indexed-postprocess",
    timeout_env="INDEXED_POSTPROCESS_TIMEOUT_SECONDS",
    probe_name="IndexedPostProcessProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_postprocess_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
