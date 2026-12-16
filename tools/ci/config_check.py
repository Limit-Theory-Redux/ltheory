#!/usr/bin/env python3
"""Checks on the gameplay config (script/Config/General/GameConfig.lua) that
the Lua checkers cannot make, because a config setting is a field of the
global Config.game table, not a local:

1. Distances say their unit. One game unit is 10 km (UniverseScaleConfig
   globalScale 0.0001), and settings written as bare numbers have been read
   as metres more than once (a 50 m clearance that was really 500 km). A
   setting whose name says it is a distance (radius, range, distance,
   clearance, reach, standoff, spacing, offset) must be written with
   Shared/Units.lua -- Units.km(450), Units.m(500), Units.au(0.2) -- or, when
   it is not a distance, carry one of these tags in its comment:
       [radii]  a multiple of something's radius
       [ratio]  a fraction, factor or multiple of another value
       [jumps]  a count of gate jumps
       [screen] a share of the screen

2. Every setting is read somewhere. A key whose name appears nowhere in
   script/, res/data/ or tools/ outside this file is dead: delete it. (A name
   used anywhere counts as used, so this finds dead settings, not all of
   them.)

Exit status 1 with a list of problems, 0 when clean.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CONFIG = REPO / "script" / "Config" / "General" / "GameConfig.lua"

DISTANCE_NAME = re.compile(r"(radius|range|distance|clearance|reach|standoff|spacing|offset)", re.IGNORECASE)
TAGS = ("[radii]", "[ratio]", "[jumps]", "[screen]")
ASSIGN = re.compile(r"^\s*([A-Za-z_]\w*)\s*=\s*(.*)$")
NUMBER = re.compile(r"^-?(\d+(\.\d*)?|\.\d+)([eE][-+]?\d+)?\s*,")


def unit_problems(lines: list[str]) -> list[str]:
    out = []
    for no, line in enumerate(lines, 1):
        m = ASSIGN.match(line)
        if not m or line.lstrip().startswith("local"):
            continue
        name, value = m.group(1), m.group(2)
        if not DISTANCE_NAME.search(name) or not NUMBER.match(value):
            continue
        comment = line.split("--", 1)[1] if "--" in line else ""
        if not any(tag in comment for tag in TAGS):
            out.append(
                f"{CONFIG.relative_to(REPO)}:{no}: '{name}' is a bare number: write the distance as "
                f"Units.km(...) / Units.m(...) (1 game unit = 10 km), or tag it {' '.join(TAGS)}"
            )
    return out


def unused_problems(lines: list[str]) -> list[str]:
    keys: dict[str, int] = {}
    for no, line in enumerate(lines, 1):
        m = ASSIGN.match(line)
        if m and not line.lstrip().startswith("local"):
            keys.setdefault(m.group(1), no)
    words: set[str] = set()
    sources = list((REPO / "script").rglob("*.lua")) + list((REPO / "res" / "data").rglob("*.toml"))
    sources += list((REPO / "tools").rglob("*.lua"))
    for path in sources:
        if path.resolve() == CONFIG.resolve():
            continue
        words.update(re.findall(r"[A-Za-z_]\w*", path.read_text(encoding="utf-8", errors="ignore")))
    return [
        f"{CONFIG.relative_to(REPO)}:{no}: '{name}' is read nowhere: delete it"
        for name, no in sorted(keys.items(), key=lambda kv: kv[1])
        if name not in words
    ]


def main() -> int:
    lines = CONFIG.read_text(encoding="utf-8").split("\n")
    problems = unit_problems(lines) + unused_problems(lines)
    for p in problems:
        print(p)
    if problems:
        print(f"config check FAILED with {len(problems)} problem(s).")
        return 1
    print("config check PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
