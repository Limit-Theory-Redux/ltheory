import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedTextureProbe\].*samples tl=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"center=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"br=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    tl, center, br = values[0:3], values[3:6], values[6:9]
    print(
        f"indexed_texture_samples tl={tuple(tl)} center={tuple(center)} br={tuple(br)}",
        flush=True,
    )
    return (
        abs(center[0] - 0.251) < 0.05
        and abs(center[1] - 0.502) < 0.05
        and abs(center[2] - 0.753) < 0.05
    )


CONFIG = ProbeConfig(
    scene="Rendering/IndexedTexture",
    log_prefix="indexed-texture",
    timeout_env="INDEXED_TEXTURE_TIMEOUT_SECONDS",
    probe_name="IndexedTextureProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="indexed_texture_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
