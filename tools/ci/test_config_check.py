"""Tests for config_check.py: run with python3 -m pytest tools/ci/test_config_check.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import config_check  # noqa: E402


def test_bare_distance_is_rejected():
    assert config_check.unit_problems(["        asteroidClearance  = 50,"])


def test_units_call_passes():
    assert not config_check.unit_problems(["        asteroidClearance  = Units.m(500),"])


def test_tagged_ratio_passes():
    assert not config_check.unit_problems(["        planetDistance   = 4.0,  -- [radii] from the planet"])


def test_untagged_comment_is_not_enough():
    assert config_check.unit_problems(["        hailRange  = 6.0,  -- how far a pirate hails from"])


def test_other_names_are_left_alone():
    assert not config_check.unit_problems(["        hotTime         = 1800,"])


def test_dead_setting_is_found():
    problems = config_check.unused_problems(["    zzNoSuchSettingAnywhere = 3,"])
    assert len(problems) == 1 and "zzNoSuchSettingAnywhere" in problems[0]


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} config check tests passed.")
