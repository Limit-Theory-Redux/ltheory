import sys

from supervisor_runner import ProbeConfig, run_probe_supervisor

MARKER_PATTERN = (
    r"\[UiCompositeProbe\].*outside=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)\s+"
    r"inside=\(([-+0-9.eE]+),([-+0-9.eE]+),([-+0-9.eE]+)\)"
)


def evaluate(values: list[float]) -> bool:
    outside, inside = values[0:3], values[3:6]
    print(f"ui_composite_samples outside={tuple(outside)} inside={tuple(inside)}", flush=True)
    return (
        max(abs(outside[0]), abs(outside[1]), abs(outside[2] - 1.0)) < 0.06
        and abs(inside[0] - 0.5) < 0.08
        and inside[1] < 0.06
        and abs(inside[2] - 0.5) < 0.08
    )


CONFIG = ProbeConfig(
    scene="Rendering/UiComposite",
    log_prefix="ui-composite",
    timeout_env="UI_COMPOSITE_TIMEOUT_SECONDS",
    probe_name="UiCompositeProbe",
    marker_pattern=MARKER_PATTERN,
    acceptance_name="ui_composite_acceptance",
    evaluate=evaluate,
)


if __name__ == "__main__":
    sys.exit(run_probe_supervisor(CONFIG))
