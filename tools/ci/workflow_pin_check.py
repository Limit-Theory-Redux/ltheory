#!/usr/bin/env python3
"""Checks that every GitHub Action in `.github/workflows/` and `.github/actions/`
is pinned to a full 40-character lowercase commit SHA rather than a mutable tag
or branch name.

Local actions/workflows starting with `./` live in this repository and are
exempt. Any other `uses:` reference must end with `@<40-hex-sha>` (or, for
`docker://` references, `@sha256:<64-hex-digest>`).

Exit status 1 with a list of problems, 0 when clean.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
WORKFLOWS_DIR = REPO / ".github" / "workflows"
ACTIONS_DIR = REPO / ".github" / "actions"

USES_LINE = re.compile(r"^\s*(?:-\s*)?uses:\s*(.+)$")
PINNED_SHA = re.compile(r"^[^@\s]+@[0-9a-f]{40}$")
PINNED_DOCKER = re.compile(r"^docker://[^@\s]+@sha256:[0-9a-f]{64}$")


def parse_uses_ref(raw: str) -> str:
    """Strip inline YAML comments and surrounding quotes from a `uses:` value."""
    value = raw.split("#", 1)[0].strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
        value = value[1:-1].strip()
    return value


def is_pinned(ref: str) -> bool:
    """True when `ref` is a local `./` path or pinned to an immutable digest."""
    if ref.startswith("./"):
        return True
    if ref.startswith("docker://"):
        return bool(PINNED_DOCKER.match(ref))
    return bool(PINNED_SHA.match(ref))


def check_text(path: str, text: str) -> list[str]:
    """Return a list of unpinned `uses:` problems for a single workflow file."""
    out = []
    for no, line in enumerate(text.splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        m = USES_LINE.match(line)
        if not m:
            continue
        ref = parse_uses_ref(m.group(1))
        if not is_pinned(ref):
            out.append(
                f"{path}:{no}: unpinned GitHub Action '{ref}' "
                "(pin to a full 40-character lowercase commit SHA)"
            )
    return out


def problems(
    workflows_dir: Path = WORKFLOWS_DIR,
    repo_root: Path = REPO,
    actions_dir: Path | None = ACTIONS_DIR,
) -> list[str]:
    """Check all `.yaml` and `.yml` files under `workflows_dir` and recursively under `actions_dir`."""
    files: list[Path] = []
    if workflows_dir.is_dir():
        files.extend(
            p for p in workflows_dir.iterdir()
            if p.is_file() and p.suffix in (".yaml", ".yml")
        )
    if actions_dir is not None and actions_dir.is_dir():
        files.extend(
            p for p in actions_dir.rglob("*")
            if p.is_file() and p.suffix in (".yaml", ".yml")
        )
    out = []
    for path in sorted(files):
        rel = path.relative_to(repo_root).as_posix()
        out.extend(check_text(rel, path.read_text(encoding="utf-8")))
    return out


def main() -> int:
    found = problems()
    for p in found:
        print(p)
    if found:
        print(f"workflow pin check FAILED with {len(found)} problem(s).")
        return 1
    print("workflow pin check PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
