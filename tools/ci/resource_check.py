#!/usr/bin/env python3
"""Checks that the resources the game asks for by name are in the repository,
under the exact name, before the engine finds out at run time: a missing
resource is a panic the first time the code that names it runs (a shader that
was never added took down every new game and every load).

1. Names written out in Lua resolve. For calls whose name is a whole string
   literal (a name built with `..` or held in a variable is skipped):
       Cache.Shader(vs, fs)             res/shader/vertex/<vs>.glsl, res/shader/fragment/<fs>.glsl
       Cache.Texture(name), Tex2D.Load  res/tex2d/<name>.jpg|png
       Cache.Font(name), Font.Load      res/font/<name>.ttf|otf
   A name that is itself a path to a file (./res/ui/dropdown.png) counts, as
   it does in the engine (engine/lib/phx/src/system/resource.rs).

2. `#include <name>` in a shader resolves to res/shader/include/<name>.glsl.

3. The name's case matches the file's. Windows and macOS find `Planet.png`
   when asked for `planet.png`; Linux does not.

4. No two paths in the repository differ only by case: they are one file on
   Windows and macOS, so a checkout there loses one of them.

Files are the ones git tracks, so a file that exists only on your machine
does not satisfy a reference.

Exit status 1 with a list of problems, 0 when clean.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

LUA_DIRS = ("script", "engine/lib/phx/script")
SHADER_DIR = "res/shader"

# kind -> (folder under res/, the extensions the engine tries, in its order)
KINDS = {
    "shader": ("res/shader", ("glsl",)),
    "texture": ("res/tex2d", ("jpg", "png")),
    "font": ("res/font", ("ttf", "otf")),
}

STRING = r"""(?:"([^"\n]*)"|'([^'\n]*)')"""
# A whole-literal argument is followed by `,` or `)`: a literal followed by
# `..` is the start of a name put together at run time.
SHADER_VS = re.compile(r"Cache\.Shader\(\s*" + STRING + r"\s*,")
SHADER_FS = re.compile(r"Cache\.Shader\(\s*[^,()\n]+,\s*" + STRING + r"\s*\)")
TEXTURE = re.compile(r"(?:Cache\.Texture|Tex2D\.Load)\(\s*" + STRING + r"\s*[,)]")
FONT = re.compile(r"(?:Cache\.Font|Font\.Load)\(\s*" + STRING + r"\s*[,)]")
INCLUDE = re.compile(r"^#include (\S+)")


def references(text: str) -> list[tuple[int, str, str]]:
    """(line, kind, name) for every resource a Lua source names outright."""
    out = []
    for no, line in enumerate(text.split("\n"), 1):
        code = line.split("--", 1)[0]  # a commented-out call asks for nothing
        for pattern, kind, prefix in (
            (SHADER_VS, "shader", "vertex/"),
            (SHADER_FS, "shader", "fragment/"),
            (TEXTURE, "texture", ""),
            (FONT, "font", ""),
        ):
            for m in pattern.finditer(code):
                name = m.group(1) if m.group(1) is not None else m.group(2)
                out.append((no, kind, prefix + name))
    return out


def includes(text: str) -> list[tuple[int, str, str]]:
    """(line, kind, name) for every `#include` of a shader source."""
    out = []
    for no, line in enumerate(text.split("\n"), 1):
        m = INCLUDE.match(line)
        if m:
            out.append((no, "shader", "include/" + m.group(1)))
    return out


def candidates(kind: str, name: str) -> list[str]:
    """Where the engine looks for `name`, as repository paths, in its order."""
    folder, extensions = KINDS[kind]
    plain = name[2:] if name.startswith("./") else name
    return [plain] + [f"{folder}/{name}.{ext}" for ext in extensions]


def resolve(kind: str, name: str, files: set[str], by_lower: dict[str, str]) -> str | None:
    """None when `name` resolves; else what is wrong with it."""
    tried = candidates(kind, name)
    if any(path in files for path in tried):
        return None
    for path in tried:
        actual = by_lower.get(path.lower())
        if actual:
            return f"is written '{name}' but the file is {actual}: the case differs, so Linux does not find it"
    return f"is not in the repository (looked for {', '.join(tried[1:])})"


def case_collisions(paths: list[str]) -> list[str]:
    """Problems for paths (files or their folders) that differ only by case."""
    spellings: dict[str, set[str]] = {}
    for path in paths:
        parts = path.split("/")
        for depth in range(1, len(parts) + 1):
            prefix = "/".join(parts[:depth])
            spellings.setdefault(prefix.lower(), set()).add(prefix)
    out = []
    for lower in sorted(spellings):
        names = spellings[lower]
        # A folder spelled two ways is reported once, not for every file in it
        parent = lower.rsplit("/", 1)[0] if "/" in lower else ""
        if len(names) > 1 and len(spellings.get(parent, ())) <= 1:
            out.append(
                f"{' and '.join(sorted(names))} differ only by case: "
                "one of them is lost on Windows and macOS. Rename one."
            )
    return out


def tracked_files() -> list[str]:
    """The files git tracks; without git, the files on disk."""
    try:
        listing = subprocess.run(
            ["git", "-c", "core.quotepath=off", "ls-files"],
            cwd=REPO, capture_output=True, text=True, encoding="utf-8", check=True,
        ).stdout
        # A file deleted but not yet committed is still listed: it is gone
        return [line for line in listing.split("\n") if line and (REPO / line).is_file()]
    except (OSError, subprocess.CalledProcessError):
        skip = {".git", "target", "bin", "log", "crash"}
        return [
            p.relative_to(REPO).as_posix()
            for p in REPO.rglob("*")
            if p.is_file() and not skip & set(p.relative_to(REPO).parts[:1])
        ]


def problems(paths: list[str], read=lambda path: (REPO / path).read_text(encoding="utf-8", errors="ignore")) -> list[str]:
    files = set(paths)
    by_lower = {path.lower(): path for path in paths}
    out = []
    for path in sorted(paths):
        if path.endswith(".lua") and path.startswith(tuple(d + "/" for d in LUA_DIRS)):
            found = references(read(path))
        elif path.endswith(".glsl") and path.startswith(SHADER_DIR + "/"):
            found = includes(read(path))
        else:
            continue
        for no, kind, name in found:
            wrong = resolve(kind, name, files, by_lower)
            if wrong:
                out.append(f"{path}:{no}: {kind} '{name}' {wrong}")
    return out + case_collisions(paths)


def main() -> int:
    found = problems(tracked_files())
    for p in found:
        print(p)
    if found:
        print(f"resource check FAILED with {len(found)} problem(s).")
        return 1
    print("resource check PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
