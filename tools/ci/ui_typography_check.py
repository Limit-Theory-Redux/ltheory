#!/usr/bin/env python3
"""Enforces HmGui typography, font family, color, and scaling guardrails across script/UI/HmGui/.

1. No sub-12px design text sizes:
   - EdgeStyle.font / EdgeStyle.mono / EdgeStyle.label (and E.* aliases)
   - StationFrame.txt / figureTxt / cell / keycap (and local aliases)
   - Cache.Font with literal < 12 or effective floor clamp < 11
   - Local font(...) / mono(...) helpers
   - Font size constants (*_SIZE / FONT_SIZE) and text/button `size = <12`
2. No `faint` color token (`C.faint` / `EdgeStyle.color.faint`) on text
   widgets: `faint` (55% alpha mid-grey) is reserved strictly for non-text
   decorative bars (`E.bar` / `EdgeStyle.bar`). Text must use `C.dim`,
   `C.muted`, or `C.disabled`.
3. Approved font families only: `Roboto*` and `FiraMono*`.
4. No non-allowlisted `Color(...)` calls outside `script/UI/HmGui/Styles/`
   (and no static 4-number `Color(r, g, b, a)` literals even in allowlisted
   procedural/debug files). Use `EdgeStyle.color`, `EdgeStyle.alpha`, or
   `EdgeStyle.rgb`.
5. No duplicate `local function hudScale()` definitions (use `EdgeStyle.hudScale()`).

Exit status 1 with a list of violations, 0 when clean.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
HMGUI_DIR = REPO / "script" / "UI" / "HmGui"

MIN_DESIGN_PX = 12
MIN_EFFECTIVE_PX = 11

APPROVED_FONT_PREFIXES: tuple[str, ...] = ("Roboto", "FiraMono")
# Weight keys accepted by MenuLabel / MenuStyle.font(weight, size), which resolve to Roboto*.
MENU_WEIGHT_KEYS: frozenset[str] = frozenset({"regular", "medium", "bold", "light", "thin"})

# Relative paths (under script/UI/HmGui/) allowed to construct dynamic/procedural
# or debug-only Color(...) values (interpolation, luminance lift, random debug tint,
# copy-constructors, or full-screen alpha darken).
COLOR_ALLOWLIST: frozenset[str] = frozenset({
    "Components/Default/Container.lua",
    "Components/Default/ScrollArea.lua",
    "Components/Default/TextView.lua",
    "Components/Hud/RichText.lua",
    "Components/Hud/UIJuice.lua",
    "Components/Motion.lua",
    "Layouts/Grid.lua",
    "UICore/Darken.lua",
})

# Relative paths (under script/UI/HmGui/) allowed to call Cache.Font directly
# inside Views/Gameplay/ because they use StationFrame's screen-space px() scale.
GAMEPLAY_CACHE_FONT_ALLOWLIST: frozenset[str] = frozenset({
    "Views/Gameplay/StationFrame.lua",
    "Views/Gameplay/StationTabs/Nearby.lua",
})

# Patterns that extract a numeric design font size (must be >= 12).
_EDGE_FONT_RE = re.compile(r"\b(?:EdgeStyle|E)\.(?:font|mono)\s*\(\s*(\d+(?:\.\d+)?)\b")
_EDGE_LABEL_SIZE_RE = re.compile(r"\b(?:EdgeStyle|E)\.label\s*\([^,]+,[^,]+,\s*(\d+(?:\.\d+)?)\s*\)")
_STATION_TXT_RE = re.compile(
    r"(?<![.\w])(?:(?:StationFrame|SF|S)\.)?(?:txt|figureTxt)\s*\([^()]*,\s*[A-Za-z_][A-Za-z0-9_.]*\s*,\s*(\d+(?:\.\d+)?)\s*[,)]"
)
_STATION_CELL_RE = re.compile(
    r"(?<![.\w])(?:(?:StationFrame|SF|S)\.)?cell\s*\([^()]*,\s*[A-Za-z_][A-Za-z0-9_.]*\s*,\s*(\d+(?:\.\d+)?)\s*[,)]"
)
_OVERVIEW_CELL_RE = re.compile(
    r"(?<![.\w])cell\s*\([^()]+,\s*(\d+(?:\.\d+)?)\s*(?:,\s*AlignHorizontal\.\w+)?\s*\)"
)
_STATION_KEYCAP_RE = re.compile(r"\b(?:StationFrame|SF|S)\.keycap\s*\([^,]+,\s*(\d+(?:\.\d+)?)\s*\)")
_CACHE_FONT_LIT_RE = re.compile(r"\bCache\.Font\s*\([^,]+,\s*(\d+(?:\.\d+)?)\s*\)")
_LOCAL_FONT_RE = re.compile(r"(?<![.\w])(?:font|mono)\s*\(\s*(\d+(?:\.\d+)?)\s*[,)]")
_LOCAL_FONT_NAME_SIZE_RE = re.compile(r"""(?<![.\w])(?:font|mono)\s*\(\s*["'][^"']+["']\s*,\s*(\d+(?:\.\d+)?)\s*\)""")
_SIZE_FIELD_RE = re.compile(r"\bsize\s*=\s*(\d+(?:\.\d+)?)\b")
_FONT_CONST_RE = re.compile(
    r"\b(?:PILL|SMALL|ROW|NAME|VALUE|LABEL|TAG|FONT)_SIZE\s*=\s*(\d+(?:\.\d+)?)\b"
)
_FONT_CLAMP_RE = re.compile(
    r"(?:Cache\.Font|Font)\s*\([^)]*math\.max\s*\(\s*(\d+(?:\.\d+)?)\s*,"
)

_FAINT_USE_RE = re.compile(r"\b[A-Za-z_][A-Za-z0-9_.]*\.faint\b")
_BAR_CALL_RE = re.compile(r"\b(?:EdgeStyle|E)\.bar\s*\(")
_FAINT_DEF_RE = re.compile(r"^\s*faint\s*=\s*Color\s*\(")

_CACHE_FONT_NAME_RE = re.compile(r"""\bCache\.Font\s*\(\s*["']([^"']+)["']""")
_FONT_FIELD_NAME_RE = re.compile(
    r"""\b(?:font|fontName|titleFont|fontFamily)\s*=\s*["']([^"']+)["']"""
)
_LEGACY_FONT_LITERAL_RE = re.compile(
    r"""["']((?:Unageo|TitilliumWeb|Exo2|Ubuntu|Montserrat|OpenSans|Lato)[A-Za-z0-9_-]*)["']"""
)

_COLOR_CALL_RE = re.compile(r"\bColor\s*\(")
_STATIC_COLOR_RE = re.compile(
    r"\bColor\s*\(\s*\d+(?:\.\d+)?\s*,\s*\d+(?:\.\d+)?\s*,\s*\d+(?:\.\d+)?\s*,\s*\d+(?:\.\d+)?\s*\)"
)
_LOCAL_HUD_SCALE_RE = re.compile(r"\blocal\s+function\s+hudScale\s*\(")
_LOCAL_CLIP_RE = re.compile(r"\blocal\s+function\s+clip\s*\(")
_CACHE_FONT_CALL_RE = re.compile(r"\bCache\.Font\s*\(")


def _strip_comment(line: str) -> str:
    """Strip a Lua `--` line comment outside of string literals."""
    in_quote: str | None = None
    escaped = False
    i = 0
    n = len(line)
    while i < n:
        ch = line[i]
        if in_quote:
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == in_quote:
                in_quote = None
        else:
            if ch in ('"', "'"):
                in_quote = ch
            elif ch == "-" and i + 1 < n and line[i + 1] == "-":
                return line[:i]
        i += 1
    return line


def _hmgui_rel_path(rel_path: str) -> str:
    """Normalize `rel_path` to a POSIX path relative to `script/UI/HmGui/`."""
    norm = rel_path.replace("\\", "/")
    marker = "script/UI/HmGui/"
    if marker in norm:
        return norm.split(marker, 1)[1]
    return norm


def _is_approved_font(font_name: str) -> bool:
    return font_name.startswith(APPROVED_FONT_PREFIXES)


def check_source(rel_path: str, text: str) -> list[tuple[str, int, str]]:
    """Return a list of (rel_path, line_no, message) violations for one Lua file."""
    violations: list[tuple[str, int, str]] = []
    hmgui_rel = _hmgui_rel_path(rel_path)
    is_edge_style = hmgui_rel == "Styles/EdgeStyle.lua"
    is_style_file = hmgui_rel.startswith("Styles/")
    is_gameplay_view = hmgui_rel.startswith("Views/Gameplay/")
    is_color_allowlisted = hmgui_rel in COLOR_ALLOWLIST
    is_cache_font_allowlisted = hmgui_rel in GAMEPLAY_CACHE_FONT_ALLOWLIST

    for lineno, raw in enumerate(text.splitlines(), 1):
        code = _strip_comment(raw)
        if not code.strip():
            continue

        # 1. Sub-12px design font size checks
        for label, rx in (
            ("EdgeStyle font/mono", _EDGE_FONT_RE),
            ("EdgeStyle.label", _EDGE_LABEL_SIZE_RE),
            ("StationFrame txt/figureTxt", _STATION_TXT_RE),
            ("StationFrame cell", _STATION_CELL_RE),
            ("cell", _OVERVIEW_CELL_RE),
            ("StationFrame.keycap", _STATION_KEYCAP_RE),
            ("Cache.Font", _CACHE_FONT_LIT_RE),
            ("font/mono helper", _LOCAL_FONT_RE),
            ("font/mono helper", _LOCAL_FONT_NAME_SIZE_RE),
            ("size field", _SIZE_FIELD_RE),
            ("font size constant", _FONT_CONST_RE),
        ):
            for m in rx.finditer(code):
                val = float(m.group(1))
                if val < MIN_DESIGN_PX:
                    violations.append(
                        (rel_path, lineno, f"sub-{MIN_DESIGN_PX}px {label} ({m.group(1)}px): {code.strip()}")
                    )

        # 2. Effective pixel floor clamp on Cache.Font must be >= 11px
        for m in _FONT_CLAMP_RE.finditer(code):
            val = float(m.group(1))
            if val < MIN_EFFECTIVE_PX:
                violations.append(
                    (
                        rel_path,
                        lineno,
                        f"font floor clamp below {MIN_EFFECTIVE_PX}px ({m.group(1)}px): {code.strip()}",
                    )
                )

        # 3. Disallow C.faint / EdgeStyle.color.faint on text widgets
        if _FAINT_USE_RE.search(code):
            if not (is_edge_style and _FAINT_DEF_RE.match(code)) and not _BAR_CALL_RE.search(code):
                violations.append(
                    (
                        rel_path,
                        lineno,
                        f"faint color token used outside decorative E.bar (use C.muted or C.disabled for text): {code.strip()}",
                    )
                )

        # 4. Approved font families only (Roboto* / FiraMono*)
        flagged_fonts: set[str] = set()
        for allow_weights, rx in (
            (False, _CACHE_FONT_NAME_RE),
            (True, _FONT_FIELD_NAME_RE),
            (False, _LEGACY_FONT_LITERAL_RE),
        ):
            for m in rx.finditer(code):
                font_name = m.group(1)
                if allow_weights and font_name in MENU_WEIGHT_KEYS:
                    continue
                if not _is_approved_font(font_name) and font_name not in flagged_fonts:
                    flagged_fonts.add(font_name)
                    violations.append(
                        (
                            rel_path,
                            lineno,
                            f"unapproved font family '{font_name}' (only Roboto* and FiraMono* are permitted): {code.strip()}",
                        )
                    )

        # 5. Disallow non-allowlisted Color(...) outside script/UI/HmGui/Styles/
        if not is_style_file and _COLOR_CALL_RE.search(code):
            if not is_color_allowlisted:
                violations.append(
                    (
                        rel_path,
                        lineno,
                        f"hardcoded Color(...) outside script/UI/HmGui/Styles/ (use EdgeStyle.color / EdgeStyle.alpha / EdgeStyle.rgb): {code.strip()}",
                    )
                )
            elif _STATIC_COLOR_RE.search(code):
                violations.append(
                    (
                        rel_path,
                        lineno,
                        f"static Color(r, g, b, a) literal in allowlisted file (use EdgeStyle.color / EdgeStyle.alpha): {code.strip()}",
                    )
                )

        # 6. Disallow duplicate local function hudScale() definitions
        if _LOCAL_HUD_SCALE_RE.search(code):
            violations.append(
                (
                    rel_path,
                    lineno,
                    f"duplicate local function hudScale() (use EdgeStyle.hudScale()): {code.strip()}",
                )
            )

        # 7. Disallow local byte-slicing clip() helpers and direct Cache.Font calls in Gameplay views
        if is_gameplay_view and _LOCAL_CLIP_RE.search(code):
            violations.append(
                (
                    rel_path,
                    lineno,
                    f"local function clip() in Gameplay view (use EdgeStyle.truncate / EdgeStyle.cell / EdgeStyle.splitRow): {code.strip()}",
                )
            )
        if is_gameplay_view and not is_cache_font_allowlisted and _CACHE_FONT_CALL_RE.search(code):
            violations.append(
                (
                    rel_path,
                    lineno,
                    f"direct Cache.Font(...) in Gameplay view (use EdgeStyle.font / EdgeStyle.mono): {code.strip()}",
                )
            )

    return violations


def check_tree(root: Path = HMGUI_DIR) -> list[tuple[str, int, str]]:
    """Scan all Lua files under `root` and return all violations."""
    all_violations: list[tuple[str, int, str]] = []
    for path in sorted(root.rglob("*.lua")):
        rel = str(path.relative_to(REPO)) if path.is_relative_to(REPO) else str(path)
        all_violations.extend(check_source(rel, path.read_text(encoding="utf-8")))
    return all_violations


def main() -> int:
    violations = check_tree(HMGUI_DIR)
    if violations:
        print(f"ui typography check FAILED ({len(violations)} violation(s)):", file=sys.stderr)
        for rel, lineno, msg in violations:
            print(f"  {rel}:{lineno}: {msg}", file=sys.stderr)
        return 1
    print(
        "ui typography check PASSED (0 sub-12px calls, 0 faint text usages, "
        "approved fonts only, 0 unapproved Color() literals, 0 duplicate hudScale, "
        "0 Gameplay clip() helpers or direct Cache.Font bypasses)."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
