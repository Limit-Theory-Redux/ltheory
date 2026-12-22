#!/usr/bin/env python3
"""Headless LuaJIT module coverage report for script/Modules/.

Scans all non-__init__ Lua modules under script/Modules/ and checks which ones
are directly required by headless test suites and simulation harnesses under
tools/ (excluding tools/lib/ bootstrap/stub shims).

Usage:
    python3 tools/headless-coverage.py
    python3 tools/headless-coverage.py --uncovered
    python3 tools/headless-coverage.py --domain Economy
    python3 tools/headless-coverage.py --json
    python3 tools/headless-coverage.py --min-coverage 40.0
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import TypedDict


class DomainRow(TypedDict):
    domain: str
    covered: int
    total: int
    uncovered: int
    pct: float
    covered_modules: dict[str, list[str]]
    uncovered_modules: list[str]

REQUIRE_RE = re.compile(
    r"""\brequire\s*(?:\(\s*|\s+)["'](Modules\.[A-Za-z0-9_.]+)["']\s*\)?"""
)


def find_repo_root() -> Path:
    return Path(__file__).resolve().parent.parent


def discover_modules(modules_dir: Path) -> dict[str, list[str]]:
    """Return {domain: [sorted module names]} for all script/Modules/**/*.lua."""
    by_domain: dict[str, list[str]] = defaultdict(list)
    for path in sorted(modules_dir.rglob("*.lua")):
        if path.name == "__init__.lua":
            continue
        rel = path.relative_to(modules_dir.parent)
        mod_name = ".".join(rel.with_suffix("").parts)
        domain = rel.parts[1] if len(rel.parts) > 2 else rel.stem
        by_domain[domain].append(mod_name)
    return dict(sorted(by_domain.items()))


def discover_covered_modules(tools_dir: Path) -> dict[str, list[str]]:
    """Return {module_name: [sorted relative tool paths]} for direct requires in tools/."""
    covered: dict[str, set[str]] = defaultdict(set)
    repo_root = tools_dir.parent
    lib_dir = tools_dir / "lib"

    for path in sorted(tools_dir.rglob("*.lua")):
        # Exclude shared bootstrap/stub libraries so no-op shims are not counted as tests.
        if lib_dir in path.parents:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        rel_path = path.relative_to(repo_root).as_posix()
        for match in REQUIRE_RE.finditer(text):
            mod_name = match.group(1)
            covered[mod_name].add(rel_path)

    return {mod: sorted(files) for mod, files in sorted(covered.items())}


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Report headless LuaJIT coverage of script/Modules/."
    )
    parser.add_argument(
        "--uncovered",
        action="store_true",
        help="List uncovered modules per domain.",
    )
    parser.add_argument(
        "--covered",
        action="store_true",
        help="List covered modules and the tools/ suites covering them.",
    )
    parser.add_argument(
        "--domain",
        type=str,
        default=None,
        help="Filter report to a single domain (e.g. Economy, Constructs).",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        dest="as_json",
        help="Emit machine-readable JSON summary.",
    )
    parser.add_argument(
        "--min-coverage",
        type=float,
        default=None,
        help="Fail with exit code 1 if overall coverage percentage is below this threshold.",
    )
    args = parser.parse_args()

    repo_root = find_repo_root()
    modules_dir = repo_root / "script" / "Modules"
    tools_dir = repo_root / "tools"

    if not modules_dir.is_dir():
        print(f"ERROR: {modules_dir} not found", file=sys.stderr)
        return 1

    by_domain = discover_modules(modules_dir)
    if args.domain:
        if args.domain not in by_domain:
            print(
                f"ERROR: Unknown domain '{args.domain}'. Available: {', '.join(by_domain)}",
                file=sys.stderr,
            )
            return 1
        by_domain = {args.domain: by_domain[args.domain]}

    covered_map = discover_covered_modules(tools_dir)

    domain_rows: list[DomainRow] = []
    total_modules = 0
    total_covered = 0

    for domain, modules in by_domain.items():
        cov = [m for m in modules if m in covered_map]
        uncov = [m for m in modules if m not in covered_map]
        total_modules += len(modules)
        total_covered += len(cov)
        domain_rows.append(
            {
                "domain": domain,
                "covered": len(cov),
                "total": len(modules),
                "uncovered": len(uncov),
                "pct": round((100.0 * len(cov) / len(modules)) if modules else 0.0, 1),
                "covered_modules": {m: covered_map[m] for m in cov},
                "uncovered_modules": uncov,
            }
        )

    overall_pct = round(
        (100.0 * total_covered / total_modules) if total_modules else 0.0, 1
    )

    below_threshold = (
        args.min_coverage is not None and overall_pct < args.min_coverage
    )

    if args.as_json:
        payload = {
            "total_covered": total_covered,
            "total_modules": total_modules,
            "total_uncovered": total_modules - total_covered,
            "coverage_pct": overall_pct,
            "domains": domain_rows,
        }
        if args.min_coverage is not None:
            payload["min_coverage"] = args.min_coverage
            payload["passed"] = not below_threshold
        print(json.dumps(payload, indent=2))
        if below_threshold:
            print(
                f"ERROR: Headless module coverage {overall_pct:.1f}% is below "
                f"minimum threshold {args.min_coverage:.1f}%.",
                file=sys.stderr,
            )
            return 1
        return 0

    print("Headless LuaJIT Module Coverage (script/Modules/ vs tools/)")
    print("=" * 64)
    print(f"{'Domain':<24} {'Covered':>8} {'Uncovered':>10} {'Total':>7} {'Pct':>8}")
    print("-" * 64)
    for row in domain_rows:
        print(
            f"{row['domain']:<24} {row['covered']:>8} {row['uncovered']:>10} "
            f"{row['total']:>7} {row['pct']:>7.1f}%"
        )
    print("-" * 64)
    print(
        f"{'TOTAL':<24} {total_covered:>8} {total_modules - total_covered:>10} "
        f"{total_modules:>7} {overall_pct:>7.1f}%"
    )

    if args.covered:
        print("\nCovered Modules:")
        for row in domain_rows:
            if not row["covered_modules"]:
                continue
            print(f"\n[{row['domain']}] ({row['covered']}/{row['total']})")
            for mod, files in row["covered_modules"].items():
                print(f"  + {mod}  ({', '.join(files)})")

    if args.uncovered:
        print("\nUncovered Modules:")
        for row in domain_rows:
            if not row["uncovered_modules"]:
                continue
            print(f"\n[{row['domain']}] ({row['uncovered']} uncovered)")
            for mod in row["uncovered_modules"]:
                print(f"  - {mod}")

    if below_threshold:
        print(
            f"\nERROR: Headless module coverage {overall_pct:.1f}% is below "
            f"minimum threshold {args.min_coverage:.1f}%.",
            file=sys.stderr,
        )
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
