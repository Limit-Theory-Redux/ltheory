#!/usr/bin/env python3
"""Hold the save layout to SaveGame.SCHEMA.

A save of another schema is refused on load. A save of the same schema but a
different layout is not: it loads, and fails wherever the layout moved (a
field read as nil deep in a restore). Static analysis cannot see that, since
a save is data read at runtime. So this check fingerprints the code that
writes and reads the layout, and fails when it changes while SCHEMA does
not.

What is fingerprinted:
  - every top-level function of script/Shared/Save/SaveGame.lua (capture,
    restoreManagers and their helpers);
  - in every module SaveGame.lua requires, the top-level functions named
    snapshot, save, load or restore* (restoreState, restoreHolds...).
Comments and whitespace are left out, so rewording a comment needs nothing.

The fingerprints live in script/Shared/Save/schema.lock with the schema they
belong to.

  save_schema.py                  check (CI, pre-push)
  save_schema.py --update         after bumping SCHEMA: write the new lock
  save_schema.py --update --same-layout
                                  the code changed but the bytes a save holds
                                  did not (a rename, a refactor): rewrite the
                                  lock without a bump. Say so in the commit.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "script"
SAVEGAME = SCRIPT / "Shared" / "Save" / "SaveGame.lua"
LOCK = SCRIPT / "Shared" / "Save" / "schema.lock"

FUNC_START = re.compile(r"^(?:local\s+)?function\s+([A-Za-z_][\w.:]*)\s*\(")
LAYOUT_METHOD = re.compile(r"[:.](snapshot|save|load|restore\w*)$")
REQUIRE = re.compile(r'require\(\s*"([\w.]+)"\s*\)')
SCHEMA = re.compile(r"^SaveGame\.SCHEMA\s*=\s*(\d+)\s*$", re.M)


def strip_comments(line: str) -> str:
    """Drop a `--` comment, leaving `--` inside a string alone."""
    quote = None
    i = 0
    while i < len(line):
        c = line[i]
        if quote:
            if c == "\\":
                i += 2
                continue
            if c == quote:
                quote = None
        elif c in "\"'":
            quote = c
        elif line.startswith("--", i):
            return line[:i]
        i += 1
    return line


def functions(path: Path) -> dict[str, str]:
    """Top-level functions of a file: name -> normalized body."""
    out: dict[str, str] = {}
    lines = path.read_text(encoding="utf-8").splitlines()
    i = 0
    while i < len(lines):
        m = FUNC_START.match(lines[i])
        if not m:
            i += 1
            continue
        name, body, start = m.group(1), [], i
        while i < len(lines):
            code = " ".join(strip_comments(lines[i]).split())
            if code:
                body.append(code)
            # A body ends at an `end` in the first column, or on its own line
            # for a one-line function
            if lines[i].rstrip() == "end" or (i == start and code.endswith(" end")):
                break
            i += 1
        out[name] = "\n".join(body)
        i += 1
    return out


def fingerprints() -> dict[str, str]:
    prints: dict[str, str] = {}

    def add(path: Path, name: str, body: str) -> None:
        key = f"{path.relative_to(SCRIPT).as_posix()}:{name}"
        prints[key] = hashlib.sha256(body.encode()).hexdigest()[:16]

    text = SAVEGAME.read_text(encoding="utf-8")
    for name, body in functions(SAVEGAME).items():
        add(SAVEGAME, name, body)
    for module in sorted(set(REQUIRE.findall(text))):
        path = SCRIPT / (module.replace(".", "/") + ".lua")
        if not path.is_file() or path == SAVEGAME:
            continue
        for name, body in functions(path).items():
            if LAYOUT_METHOD.search(name):
                add(path, name, body)
    return dict(sorted(prints.items()))


def current_schema() -> int:
    m = SCHEMA.search(SAVEGAME.read_text(encoding="utf-8"))
    if not m:
        sys.exit(f"error: no `SaveGame.SCHEMA = <n>` line in {SAVEGAME}")
    return int(m.group(1))


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--update", action="store_true", help="write the lock (after bumping SCHEMA)")
    ap.add_argument("--same-layout", action="store_true", help="with --update: rewrite the lock without a bump")
    args = ap.parse_args()

    schema = current_schema()
    now = fingerprints()
    lock = json.loads(LOCK.read_text(encoding="utf-8")) if LOCK.is_file() else {"schema": None, "functions": {}}
    then = lock.get("functions", {})

    changed = sorted(k for k in set(now) | set(then) if now.get(k) != then.get(k))
    bumped = lock.get("schema") != schema

    if args.update:
        if changed and not bumped and not args.same_layout:
            print("error: the save layout code changed but SaveGame.SCHEMA did not:", file=sys.stderr)
            for k in changed:
                print(f"    {k}", file=sys.stderr)
            print("Bump SCHEMA, or pass --same-layout if a save's contents are unchanged.", file=sys.stderr)
            return 1
        LOCK.write_text(json.dumps({"schema": schema, "functions": now}, indent=2) + "\n", encoding="utf-8")
        print(f"save_schema: wrote {LOCK.relative_to(ROOT)} (schema {schema}, {len(now)} functions)")
        return 0

    if bumped:
        print(f"error: SaveGame.SCHEMA is {schema} but {LOCK.relative_to(ROOT)} is for schema {lock.get('schema')}.",
              file=sys.stderr)
        print("Run: python3 tools/ci/save_schema.py --update", file=sys.stderr)
        return 1
    if changed:
        print("error: code that writes or reads saves changed, and SaveGame.SCHEMA did not:", file=sys.stderr)
        for k in changed:
            print(f"    {k}", file=sys.stderr)
        print("A save of the old layout would load and break. Either:", file=sys.stderr)
        print("  - bump SaveGame.SCHEMA, then: python3 tools/ci/save_schema.py --update", file=sys.stderr)
        print("  - or, if a save's contents are unchanged (a refactor):", file=sys.stderr)
        print("        python3 tools/ci/save_schema.py --update --same-layout", file=sys.stderr)
        return 1
    print(f"save_schema: PASSED (schema {schema}, {len(now)} functions)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
