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
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/StationTabs/TestTab.lua", src)
        self.assertEqual(len(hits), 4)
        self.assertEqual([h[1] for h in hits], [1, 2, 3, 4])

    def test_allows_semantic_tokens_and_12px_plus(self) -> None:
        src = (
            'Gui:text("hi", E.font(E.type.caption, "medium"), C.dim)\n'
            'Gui:text("42", E.mono(12), C.muted)\n'
            'E.label("Locked", C.disabled)\n'
            'txt("CRAFT", F.MONO, StationFrame.type.mono, C.ACCENT)\n'
            'local f = Cache.Font("Roboto", math.max(11, px(12)))\n'
            '-- E.font(9) in a comment is ignored\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/CleanPanel.lua", src)
        self.assertEqual(hits, [])

    def test_flags_faint_on_text_but_allows_bar(self) -> None:
        src = (
            'E.bar(sh, BAR_W, dim and C.faint or C.teal)\n'
            'E.label("Log", over and C.sub or C.faint)\n'
            'Gui:text("Disabled", E.font(13), C.faint)\n'
        )
        hits = check.check_source("script/UI/HmGui/Views/Gameplay/TargetsPanel.lua", src)
        self.assertEqual(len(hits), 2)
        self.assertEqual([h[1] for h in hits], [2, 3])


if __name__ == "__main__":
    unittest.main()
