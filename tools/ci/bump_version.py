#!/usr/bin/env python3
"""Bump the game's version: `[workspace.package] version` in Cargo.toml and
the workspace crates' entries in Cargo.lock.

    python3 tools/ci/bump_version.py patch   # 0.7.1 -> 0.7.2
    python3 tools/ci/bump_version.py minor   # 0.7.1 -> 0.8.0

Prints the new version. Run by `.github/workflows/_bump-version.yaml`.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VERSION_LINE = re.compile(r'^version = "(\d+)\.(\d+)\.(\d+)"$', re.MULTILINE)


def bumped(version: tuple[int, int, int], part: str) -> tuple[int, int, int]:
    """The version after a `part` ("patch" or "minor") bump."""
    major, minor, patch = version
    if part == "patch":
        return major, minor, patch + 1
    if part == "minor":
        return major, minor + 1, 0
    raise ValueError(f"unknown part {part!r} (expected 'patch' or 'minor')")


def bump_cargo_toml(text: str, part: str) -> tuple[str, str, str]:
    """(new text, old version, new version): the first `version = "x.y.z"`
    line is the workspace's (`[workspace.package]` holds the only one)."""
    match = VERSION_LINE.search(text)
    if not match:
        raise ValueError('Cargo.toml has no `version = "x.y.z"` line')
    old = tuple(int(n) for n in match.groups())
    new = bumped((old[0], old[1], old[2]), part)
    old_s, new_s = ".".join(map(str, old)), ".".join(map(str, new))
    text = text[: match.start()] + f'version = "{new_s}"' + text[match.end() :]
    return text, old_s, new_s


def bump_cargo_lock(text: str, old: str, new: str) -> tuple[str, int]:
    """Cargo.lock with the workspace crates (the packages with no `source`)
    at `old` moved to `new`; and how many there were. A crate from a registry
    that happens to share the version keeps it."""
    blocks = text.split("\n[[package]]\n")
    count = 0
    for i, block in enumerate(blocks):
        if f'\nversion = "{old}"\n' in f"\n{block}\n" and "\nsource = " not in f"\n{block}":
            blocks[i] = block.replace(f'version = "{old}"', f'version = "{new}"', 1)
            count += 1
    return "\n[[package]]\n".join(blocks), count


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Bump the game's version.")
    parser.add_argument("part", choices=["patch", "minor"])
    args = parser.parse_args(argv)

    toml_path, lock_path = ROOT / "Cargo.toml", ROOT / "Cargo.lock"
    try:
        toml, old, new = bump_cargo_toml(toml_path.read_text(encoding="utf-8"), args.part)
        lock, count = bump_cargo_lock(lock_path.read_text(encoding="utf-8"), old, new)
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1
    if count == 0:
        print(f"error: no workspace crate at {old} in Cargo.lock", file=sys.stderr)
        return 1
    toml_path.write_text(toml, encoding="utf-8")
    lock_path.write_text(lock, encoding="utf-8")
    print(new)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
