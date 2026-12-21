import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[DownsampleProbe\].*sourceCenter=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"linearCenter=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"nearestCenter=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"upscaledCenter=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> tuple[bool, str]:
    source, linear, nearest, upscaled = values[0:3], values[3:6], values[6:9], values[9:12]
    print(
        f"downsample_samples source={tuple(source)} linear={tuple(linear)} "
        f"nearest={tuple(nearest)} upscaled={tuple(upscaled)}",
        flush=True,
    )
    linear_blended = (
        0.10 < linear[0] < 0.90
        and 0.10 < linear[1] < 0.90
        and abs(linear[0] + linear[1] - 1.0) < 0.12
    )
    nearest_binary = (
        (nearest[0] < 0.10 or nearest[0] > 0.90)
        and (nearest[1] < 0.10 or nearest[1] > 0.90)
        and abs(nearest[0] + nearest[1] - 1.0) < 0.12
    )
    source_known = (
        ((source[0] < 0.10 and source[1] > 0.90)
         or (source[0] > 0.90 and source[1] < 0.10))
        and source[2] < 0.08
    )
    upscale_matches = (
        abs(upscaled[0] - linear[0]) < 0.12
        and abs(upscaled[1] - linear[1]) < 0.12
        and upscaled[2] < 0.08
    )
    accepted = source_known and linear_blended and nearest_binary and upscale_matches
    detail = (
        f"source_known={source_known} linear_blended={linear_blended} "
        f"nearest_binary={nearest_binary} upscale_matches={upscale_matches}"
    )
    return accepted, detail


CONFIG = ProbeConfig(
    scene="Rendering/Downsample",
    log_prefix="downsample",
    timeout_env="DOWNSAMPLE_TIMEOUT_SECONDS",
    probe_name="DownsampleProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="downsample_acceptance",
    evaluate=evaluate,
    extra_log_keys=("wgpu adapter", "surface configured"),
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
