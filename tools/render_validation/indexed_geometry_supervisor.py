import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[IndexedGeometryProbe\].*samples tl=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"center=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"br=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    tl, center, br = values[0:3], values[3:6], values[6:9]
    print(
        f"indexed_geometry_samples tl={tuple(tl)} center={tuple(center)} br={tuple(br)}",
        flush=True,
    )
    return center[0] > 0.5 and center[1] > 0.05 and tl[0] < 0.05 and br[0] < 0.05


def make_config(stage: str = "baseline") -> ProbeConfig:
    return ProbeConfig(
        scene="Rendering/IndexedGeometry",
        log_prefix=f"indexed-geometry-{stage}",
        timeout_env="INDEXED_GEOMETRY_TIMEOUT_SECONDS",
        probe_name="IndexedGeometryProbe",
        marker_pattern=MARKER_PATTERN,
        acceptance_name="indexed_geometry_acceptance",
        evaluate=evaluate,
        extra_env={"INDEXED_GEOMETRY_STAGE": stage},
        status_prefix=f"stage={stage} ",
        acceptance_suffix=f" stage={stage}",
    )


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    stage = args[1] if len(args) > 1 else "baseline"
    return run_probe_supervisor(make_config(stage), argv=args)


if __name__ == "__main__":
    sys.exit(main())
