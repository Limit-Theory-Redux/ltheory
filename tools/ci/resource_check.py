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

5. Every tracked shader under res/shader/ is reachable from a Lua or Rust
   load site (directly or via transitive `#include` directives).

6. Every entry in `POST_FILTERS` in RenderCoreSystem.lua has at least one
   runtime call outside `warmPostShaders()`.

7. No banned zero-reference font files (`TitilliumWeb*`, `Ubuntu*`,
   `Montserrat*`, `OpenSans*`, `Lato*` `.ttf`/`.otf` files or `UFL.txt`)
   exist under res/font/.

8. Every weapon class in res/data/weapons.toml, and `gun` for a weapon with
   none, has its HUD icon, res/tex2d/ui/weapon_<class>.png
   (tools/art/weapon_icons.py draws them).

Files are the ones git tracks, so a file that exists only on your machine
does not satisfy a reference.

Exit status 1 with a list of problems, 0 when clean.
"""
from __future__ import annotations

import re
import subprocess
import sys
import tomllib
from collections.abc import Callable
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]

LUA_DIRS = ("script", "engine/lib/phx/script")
RUST_DIRS = ("engine/lib/phx/src",)
SHADER_DIR = "res/shader"
FONT_DIR = "res/font"
BANNED_FONT_FAMILIES = ("TitilliumWeb", "Ubuntu", "Montserrat", "OpenSans", "Lato")
BANNED_FONT_EXTS = (".ttf", ".otf")
BANNED_FONT_FILES = frozenset({"ufl.txt"})
WEAPONS = "res/data/weapons.toml"
RENDER_CORE_SYSTEM = "script/Modules/Rendering/Systems/RenderCoreSystem.lua"

# kind -> (folder under res/, the extensions the engine tries, in its order)
KINDS = {
    "shader": ("res/shader", ("glsl",)),
    "texture": ("res/tex2d", ("jpg", "png")),
    "font": ("res/font", ("ttf", "otf")),
}

STRING = r"""(?:"([^"\n]*)"|'([^'\n]*)')"""
STRING_LITERAL = re.compile(STRING)
# A whole-literal argument is followed by `,` or `)`: a literal followed by
# `..` is the start of a name put together at run time.
SHADER_VS = re.compile(r"Cache\.Shader\(\s*" + STRING + r"\s*,")
SHADER_FS = re.compile(r"Cache\.Shader\(\s*[^,()\n]+,\s*" + STRING + r"\s*\)")
SHADER_VS_VAR = re.compile(r"Cache\.Shader\(\s*([A-Za-z_]\w*)\s*,")
SHADER_FS_VAR = re.compile(r"Cache\.Shader\(\s*[^,()\n]+,\s*([A-Za-z_]\w*)\s*\)")
APPLY_FILTER = re.compile(r"[:.]applyFilter\(\s*" + STRING)
GEN_SHADER_3D = re.compile(r"GenUtil\.ShaderToTex3D\(\s*" + STRING)
GEN_SHADER_CUBE = re.compile(r"GenUtil\.ShaderToTexCube\(\s*[^,\n]+,\s*[^,\n]+,\s*" + STRING)
MATERIAL_SHADER = re.compile(r"\bshader\s*=\s*\{\s*" + STRING + r"\s*,\s*" + STRING + r"\s*\}")
TEXTURE = re.compile(r"(?:Cache\.Texture|Tex2D\.Load)\(\s*" + STRING + r"\s*[,)]")
FONT = re.compile(r"(?:Cache\.Font|Font\.Load)\(\s*" + STRING + r"\s*[,)]")
INCLUDE = re.compile(r"^#include (\S+)")

RUST_SHADER_LOAD = re.compile(
    r"Shader::load\(\s*[^,()]+\s*,\s*([^,()]+?)\s*,\s*([^,()]+?)\s*,?\s*\)",
    re.DOTALL,
)
RUST_STRING_ARG = re.compile(r'^\s*"([^"\n]+)"\s*$')
RUST_SHAPE_SHADER = re.compile(r'Shape::\w+\s*=>\s*\(\s*"((?:vertex|fragment)/[^"\n]+)"')

POST_FILTERS_TABLE = re.compile(r"\blocal\s+POST_FILTERS\s*=\s*\{([^}]*)\}", re.DOTALL)
WARM_POST_SHADERS = re.compile(
    r"^([ \t]*)function\s+RenderCoreSystem:warmPostShaders\s*\([^)]*\).*?^\1end\b",
    re.DOTALL | re.MULTILINE,
)


def _default_read(path: str) -> str:
    return (REPO / path).read_text(encoding="utf-8", errors="ignore")


def _string_value(match: re.Match[str], first: int = 1, second: int = 2) -> str:
    value = match.group(first)
    return value if value is not None else match.group(second)


def _strip_line_comments(text: str, prefix: str) -> str:
    return "\n".join(line.split(prefix, 1)[0] for line in text.split("\n"))


def _lua_var_shader_values(code: str, var_name: str) -> list[str]:
    """Extract literal shader names assigned to `var_name` (direct or `and/or` ternary)."""
    escaped = re.escape(var_name)
    ternary = re.compile(
        rf"\b(?:local\s+)?{escaped}\s*=\s*[^\n]*\band\s+{STRING}\s+or\s+{STRING}"
    )
    direct = re.compile(rf"\b(?:local\s+)?{escaped}\s*=\s*{STRING}\s*$", re.MULTILINE)
    values: list[str] = []
    for m in ternary.finditer(code):
        values.append(_string_value(m, 1, 2))
        values.append(_string_value(m, 3, 4))
    for m in direct.finditer(code):
        values.append(_string_value(m, 1, 2))
    return values


def lua_shader_references(text: str, *, exclude_warmup: bool = False) -> set[str]:
    """Shader repository paths referenced by a Lua source file."""
    code = _strip_line_comments(text, "--")
    if exclude_warmup:
        code = WARM_POST_SHADERS.sub("", code)

    refs: set[str] = set()
    for line in code.split("\n"):
        for m in SHADER_VS.finditer(line):
            refs.add(f"{SHADER_DIR}/vertex/{_string_value(m)}.glsl")
        for m in SHADER_FS.finditer(line):
            refs.add(f"{SHADER_DIR}/fragment/{_string_value(m)}.glsl")
        for m in APPLY_FILTER.finditer(line):
            refs.add(f"{SHADER_DIR}/vertex/fullscreen_ndc.glsl")
            refs.add(f"{SHADER_DIR}/fragment/filter/{_string_value(m)}.glsl")
        for m in GEN_SHADER_3D.finditer(line):
            refs.add(f"{SHADER_DIR}/vertex/fullscreen_ndc.glsl")
            refs.add(f"{SHADER_DIR}/fragment/{_string_value(m)}.glsl")
        for m in GEN_SHADER_CUBE.finditer(line):
            refs.add(f"{SHADER_DIR}/vertex/fullscreen_ndc.glsl")
            refs.add(f"{SHADER_DIR}/fragment/{_string_value(m)}.glsl")
        for m in MATERIAL_SHADER.finditer(line):
            refs.add(f"{SHADER_DIR}/vertex/{_string_value(m, 1, 2)}.glsl")
            refs.add(f"{SHADER_DIR}/fragment/{_string_value(m, 3, 4)}.glsl")

    for pattern, stage in ((SHADER_VS_VAR, "vertex"), (SHADER_FS_VAR, "fragment")):
        for m in pattern.finditer(code):
            for value in _lua_var_shader_values(code, m.group(1)):
                refs.add(f"{SHADER_DIR}/{stage}/{value}.glsl")
    return refs


def rust_shader_references(text: str) -> set[str]:
    """Shader repository paths referenced by a Rust source file."""
    code = _strip_line_comments(text, "//")
    refs: set[str] = set()
    for m in RUST_SHADER_LOAD.finditer(code):
        for arg in (m.group(1), m.group(2)):
            lit = RUST_STRING_ARG.match(arg)
            if lit:
                refs.add(f"{SHADER_DIR}/{lit.group(1)}.glsl")
    for m in RUST_SHAPE_SHADER.finditer(code):
        refs.add(f"{SHADER_DIR}/{m.group(1)}.glsl")
    return refs


def post_filters(text: str) -> list[str]:
    """Filter names listed in `local POST_FILTERS = { ... }`."""
    code = _strip_line_comments(text, "--")
    m = POST_FILTERS_TABLE.search(code)
    if not m:
        return []
    return [_string_value(lit) for lit in STRING_LITERAL.finditer(m.group(1))]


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


def shader_reachability_problems(
    paths: list[str],
    read: Callable[[str], str] = _default_read,
) -> list[str]:
    """Unreferenced shaders under res/shader/ and warmup-only POST_FILTERS entries."""
    files = set(paths)
    lua_prefixes = tuple(d + "/" for d in LUA_DIRS)
    rust_prefixes = tuple(d + "/" for d in RUST_DIRS)

    live: set[str] = set()
    for path in sorted(paths):
        if path.endswith(".lua") and path.startswith(lua_prefixes):
            live.update(
                lua_shader_references(
                    read(path),
                    exclude_warmup=(path == RENDER_CORE_SYSTEM),
                )
            )
        elif path.endswith(".rs") and path.startswith(rust_prefixes):
            live.update(rust_shader_references(read(path)))

    # Transitive `#include` reachability from live vertex and fragment shaders.
    queue = sorted(p for p in live if p in files)
    reachable = set(queue)
    while queue:
        current = queue.pop()
        for _, _, inc_name in includes(read(current)):
            inc_path = f"{SHADER_DIR}/{inc_name}.glsl"
            if inc_path in files and inc_path not in reachable:
                reachable.add(inc_path)
                queue.append(inc_path)

    out: list[str] = []
    shader_prefix = SHADER_DIR + "/"
    include_prefix = SHADER_DIR + "/include/"
    for path in sorted(paths):
        if not (path.endswith(".glsl") and path.startswith(shader_prefix)):
            continue
        if path not in reachable:
            if path.startswith(include_prefix):
                out.append(f"{path}: shader include is not reachable from any live shader")
            else:
                out.append(f"{path}: shader is not referenced by any Lua or Rust load site")

    if RENDER_CORE_SYSTEM in files:
        for name in post_filters(read(RENDER_CORE_SYSTEM)):
            target = f"{SHADER_DIR}/fragment/filter/{name}.glsl"
            if target not in live:
                out.append(
                    f"{RENDER_CORE_SYSTEM}: POST_FILTERS entry '{name}' "
                    "has no runtime call outside warmPostShaders()"
                )
    return out


def banned_font_problems(paths: list[str]) -> list[str]:
    """Banned zero-reference font binaries and license files under res/font/."""
    font_prefix = FONT_DIR + "/"
    out: list[str] = []
    for path in sorted(paths):
        if not path.startswith(font_prefix):
            continue
        filename = path.rsplit("/", 1)[-1]
        lower_name = filename.lower()
        if lower_name in BANNED_FONT_FILES:
            out.append(
                f"{path}: Ubuntu font license file belongs to a banned font family "
                f"and must be removed from {FONT_DIR}/"
            )
            continue
        if lower_name.endswith(BANNED_FONT_EXTS):
            for family in BANNED_FONT_FAMILIES:
                if lower_name.startswith(family.lower()):
                    out.append(
                        f"{path}: font family '{family}' is banned "
                        f"and must be removed from {FONT_DIR}/"
                    )
                    break
    return out


def problems(paths: list[str], read: Callable[[str], str] = _default_read) -> list[str]:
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


def weapon_icon_problems(paths: list[str], read: Callable[[str], str] = _default_read) -> list[str]:
    """Weapon classes with no icon for the HUD's weapon dials."""
    if WEAPONS not in paths:
        return []
    files, by_lower = set(paths), {path.lower(): path for path in paths}
    out = []
    for name in (*tomllib.loads(read(WEAPONS)).get("classes", {}), "gun"):
        wrong = resolve("texture", f"ui/weapon_{name}", files, by_lower)
        if wrong:
            out.append(f"{WEAPONS}: weapon class '{name}': texture 'ui/weapon_{name}' {wrong}")
    return out


def main() -> int:
    files = tracked_files()
    found = problems(files) + shader_reachability_problems(files) + banned_font_problems(files)
    found += weapon_icon_problems(files)
    for p in found:
        print(p)
    if found:
        print(f"resource check FAILED with {len(found)} problem(s).")
        return 1
    print("resource check PASSED.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
