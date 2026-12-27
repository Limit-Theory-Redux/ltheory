#!/usr/bin/env python3
"""What changed between two cost captures (`script/Shared/Tools/CostCapture.lua`), row by row.

    tools/costs/compare.py before.json after.json [--least MS]

Each file is a capture (costs/*.json in the game's files folder) or a benchmark tour's digest
(LTHEORY_TOUR_DIGEST), whose legs are compared by name. The largest changes come first; rows that
changed by less than --least (0.2 ms, or MB of textures) are left out.
"""

import argparse
import json
from pathlib import Path

# A table's key, what it is called and its amount.
TABLES = [
    ("main", "Main thread", "ms"),
    ("parts", "Marked parts", "ms"),
    ("passes", "GPU passes", "ms"),
    ("materials", "GPU materials", "ms"),
    ("textures", "Textures, MB", "mb"),
]


def captures(path: Path) -> dict[str, dict]:
    """The captures in a file, by leg name ("" for a lone capture)."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if "legs" in data:
        return {leg["name"]: leg["costs"] for leg in data["legs"] if leg.get("costs")}
    return {"": data}


def changes(before: dict, after: dict, table: str, amount: str, least: float) -> list[tuple[float, float, float, str]]:
    old = {row["name"]: row[amount] for row in before.get(table) or []}
    new = {row["name"]: row[amount] for row in after.get(table) or []}
    rows = [(new.get(n, 0.0) - old.get(n, 0.0), old.get(n, 0.0), new.get(n, 0.0), n) for n in old.keys() | new.keys()]
    return sorted((r for r in rows if abs(r[0]) >= least), key=lambda r: (-abs(r[0]), r[3]))


def report(name: str, before: dict, after: dict, least: float) -> None:
    print(f"## {name}\n" if name else "")
    for key, label in [("frame_ms", "Frame"), ("gpu_ms", "GPU"), ("render_thread_ms", "Render thread")]:
        print(f"- {label}: {before[key]:.1f} -> {after[key]:.1f} ms ({after[key] - before[key]:+.1f})")
    for table, label, amount in TABLES:
        rows = changes(before, after, table, amount, least)
        if rows:
            print(f"\n{label}:\n\n| change | before | after | what |\n|---|---|---|---|")
            for delta, old, new, what in rows:
                print(f"| {delta:+.2f} | {old:.2f} | {new:.2f} | {what} |")
    print()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--least", type=float, default=0.2, help="smallest change shown (0.2)")
    args = parser.parse_args()
    before, after = captures(args.before), captures(args.after)
    for name in before:
        if name in after:
            report(name, before[name], after[name], args.least)
    for name in sorted(before.keys() ^ after.keys()):
        print(f"{name or 'A capture'} is only in {'the first' if name in before else 'the second'} file")


if __name__ == "__main__":
    main()
