"""Tests for bump_version.py: run with python3 tools/ci/test_bump_version.py"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import bump_version  # noqa: E402

TOML = """[workspace]
members = ["engine/bin/*"]

[workspace.package]
version = "0.7.1"
edition = "2024"

[workspace.dependencies]
rav1e = { version = "0.7.1" }
"""

LOCK = """version = 4

[[package]]
name = "meridian"
version = "0.7.1"
dependencies = [
 "phx",
]

[[package]]
name = "phx"
version = "0.7.1"

[[package]]
name = "rav1e"
version = "0.7.1"
source = "registry+https://github.com/rust-lang/crates.io-index"
checksum = "cd87"
"""


def test_patch_and_minor():
    assert bump_version.bumped((0, 7, 1), "patch") == (0, 7, 2)
    assert bump_version.bumped((0, 7, 1), "minor") == (0, 8, 0)


def test_toml_bumps_only_the_workspace_version():
    text, old, new = bump_version.bump_cargo_toml(TOML, "minor")
    assert (old, new) == ("0.7.1", "0.8.0")
    assert 'version = "0.8.0"\nedition' in text
    assert 'rav1e = { version = "0.7.1" }' in text


def test_lock_bumps_workspace_crates_not_registry_ones():
    text, count = bump_version.bump_cargo_lock(LOCK, "0.7.1", "0.7.2")
    assert count == 2
    assert 'name = "meridian"\nversion = "0.7.2"' in text
    assert 'name = "phx"\nversion = "0.7.2"' in text
    assert 'name = "rav1e"\nversion = "0.7.1"' in text
    assert text.startswith("version = 4\n")


def test_the_real_files_bump():
    root = Path(__file__).resolve().parents[2]
    toml = (root / "Cargo.toml").read_text(encoding="utf-8")
    lock = (root / "Cargo.lock").read_text(encoding="utf-8")
    _, old, new = bump_version.bump_cargo_toml(toml, "patch")
    _, count = bump_version.bump_cargo_lock(lock, old, new)
    assert count >= 4, count


if __name__ == "__main__":
    for name, fn in sorted(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
    print("bump_version tests passed")
