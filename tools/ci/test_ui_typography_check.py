#!/usr/bin/env python3
"""Unit tests for tools/ci/ui_typography_check.py."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ui_typography_check as check  # noqa: E402


class TestUiTypographyCheck(unittest.TestCase):
    def test_repository_is_clean(self) -> None:
        violations = check.check_tree(check.HMGUI_DIR)
        self.assertEqual(violations, [], f"Unexpected typography violations: {violations}")

    def test_flags_sub_12px_edge_style_calls(self) -> None:
        src = (
            'Gui:text("hi", E.font(10, "medium"), C.dim)\n'
            'Gui:text("42", E.mono(11), C.sub)\n'
            'E.label("Locked", C.dim, 9)\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/TestPanel.lua", src)
        self.assertEqual(len(hits), 3)
        self.assertEqual([h[1] for h in hits], [1, 2, 3])

    def test_flags_sub_12px_station_and_cache_calls(self) -> None:
        src = (
            'txt("CRAFT", F.MONO, 10, C.ACCENT)\n'
            'if button("WAR", { height = 24, size = 10, pad = 8 }) then end\n'
            'Gui:text("x", Cache.Font("FiraMono", 11), C.dim)\n'
            'local f = Cache.Font("Roboto", math.max(8, px(12)))\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/StationFrame.lua", src)
        self.assertEqual(len(hits), 4)
        self.assertEqual([h[1] for h in hits], [1, 2, 3, 4])

    def test_allows_semantic_tokens_and_12px_plus(self) -> None:
        src = (
            'Gui:text("hi", E.font(E.type.caption, "medium"), C.dim)\n'
            'Gui:text("42", E.mono(12), C.muted)\n'
            'E.label("Locked", C.disabled)\n'
            'txt("CRAFT", F.MONO, StationFrame.type.mono, C.ACCENT)\n'
            '-- E.font(9) in a comment is ignored\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/CleanPanel.lua", src)
        self.assertEqual(hits, [])
        sf_hits = check.check_source(
            "script/UI/HmGui/Views/Gameplay/StationFrame.lua",
            'local f = Cache.Font("Roboto", math.max(11, px(12)))\n',
        )
        self.assertEqual(sf_hits, [])

    def test_flags_faint_on_text_but_allows_bar(self) -> None:
        src = (
            'E.bar(sh, BAR_W, dim and C.faint or C.teal)\n'
            'E.label("Log", over and C.sub or C.faint)\n'
            'Gui:text("Disabled", E.font(13), C.faint)\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/TargetsPanel.lua", src)
        self.assertEqual(len(hits), 2)
        self.assertEqual([h[1] for h in hits], [2, 3])

    def test_flags_unapproved_font_families(self) -> None:
        src = (
            'local f1 = Cache.Font("Unageo-Medium", 14)\n'
            'local f2 = { font = "Exo2Bold" }\n'
            'local f3 = { titleFont = "TitilliumWeb" }\n'
            'local f4 = "UbuntuBold"\n'
            'local f5 = Cache.Font("regular", 14)\n'
            'local ok1 = Cache.Font("RobotoMedium", 14)\n'
            'local ok2 = { font = "FiraMono" }\n'
            'local ok3 = { font = "regular" }\n'
        )
        hits = check.check_source("script/UI/HmGui/Components/Hud/FontTest.lua", src)
        self.assertEqual(len(hits), 5)
        self.assertEqual([h[1] for h in hits], [1, 2, 3, 4, 5])

    def test_flags_hardcoded_colors_outside_styles(self) -> None:
        src = (
            'local BAD = Color(0.1, 0.2, 0.3, 1.0)\n'
            'local OK = E.alpha(C.panel, 0.9)\n'
            '-- Color(1, 0, 0, 1) in a comment is ignored\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/SomePanel.lua", src)
        self.assertEqual(len(hits), 1)
        self.assertEqual(hits[0][1], 1)

        # Styles/ files are allowed to define palette colors
        style_hits = check.check_source("script/UI/HmGui/Styles/EdgeStyle.lua", src)
        self.assertEqual(style_hits, [])

        # Allowlisted procedural files allow dynamic Color(...) but still reject static 4-number literals
        proc_src = (
            'local dyn = Color(a.r + b.r, a.g + b.g, a.b + b.b, 1)\n'
            'local static_bad = Color(0.5, 0.5, 0.5, 1.0)\n'
        )
        proc_hits = check.check_source("script/UI/HmGui/Components/Hud/UIJuice.lua", proc_src)
        self.assertEqual(len(proc_hits), 1)
        self.assertEqual(proc_hits[0][1], 2)

    def test_flags_duplicate_local_hud_scale(self) -> None:
        src = (
            'local function hudScale()\n'
            '    return Window:height() / 1080\n'
            'end\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/ScaleTest.lua", src)
        self.assertEqual(len(hits), 1)
        self.assertEqual(hits[0][1], 1)

    def test_flags_gameplay_clip_helper_and_direct_cache_font(self) -> None:
        src = (
            'local function clip(name, max)\n'
            '    return name:sub(1, max)\n'
            'end\n'
            'local f = Cache.Font("Roboto", 12)\n'
            'Gui:text("x", font("RobotoMedium", 10), C.dim)\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/BadHudPanel.lua", src)
        self.assertEqual(len(hits), 3)
        self.assertEqual([h[1] for h in hits], [1, 4, 5])

        # StationFrame.lua is allowlisted for Cache.Font (uses px() screen scaling)
        sf_src = 'local f = Cache.Font("Roboto", math.max(11, px(12)))\n'
        self.assertEqual(check.check_source("script/UI/HmGui/Views/Gameplay/StationFrame.lua", sf_src), [])


if __name__ == "__main__":
    unittest.main()
