"""Renders the HUD mode icons from mode-icons.svg into textures the HUD tints.

Each icon is a group whose id is its name, drawn on a 48 x 48 grid: the group's <name>-box rect. The
grid, not the drawing, is fitted to the texture, so every icon keeps its size and place on the grid.
Written to res/tex2d/mode-icon/, white with the shape in the alpha channel:
  <name>.png       128 x 128, the grid 120 pixels (ICON_FILL), centred
  <name>-glow.png  64 x 64, the grid 48 pixels (GLOW_FILL), blurred: a soft glow to draw under the icon

Run from the repository root: python -I tools/ui-icons/make_mode_icons.py   (needs numpy and Pillow)
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_map_icons as icons  # noqa: E402  (the renderer the map icons use)
import svgshapes  # noqa: E402

SVG = os.path.join(HERE, 'mode-icons.svg')
OUT = os.path.join(HERE, '..', '..', 'res', 'tex2d', 'mode-icon')

ICON_SIZE, ICON_FILL = 128, 120
GLOW_SIZE, GLOW_FILL, GLOW_BLUR = 64, 48, 3

# The icons, in the order of the drawing: the modes' (HudModeIcons.NAMES), then the quick switcher's Auto
NAMES = ['roaming', 'travel', 'scanning', 'combat', 'docking', 'damaged', 'clean', 'full', 'off', 'star',
         'mining', 'trade', 'eye', 'flag', 'auto']


def render(shapes, box, size, fill):
    """The icon's alpha, size x size, its grid `box` (x0, y0, x1, y1) `fill` pixels wide, centred."""
    x0, y0, x1, y1 = box
    n = size * icons.SS
    scale = fill * icons.SS / max(x1 - x0, y1 - y0)
    ox, oy = (n - (x1 - x0) * scale) / 2 - x0 * scale, (n - (y1 - y0) * scale) / 2 - y0 * scale
    alpha = np.zeros((n, n), dtype=np.float32)
    for s in shapes:
        subs = [([(x * scale + ox, y * scale + oy) for x, y in p], c) for p, c in s['subpaths']]
        cover = np.zeros((n, n), dtype=np.float32)
        if s['fill'] != 'none':
            cover = icons.fill_coverage(subs, s['fill_rule'], n) * s['fill_opacity']
        if s['stroke'] != 'none':
            cover = np.maximum(cover, icons.stroke_coverage(subs, s['stroke_width'] * scale, n))
        cover *= s['opacity']
        alpha = alpha + cover * (1 - alpha)
    return alpha.reshape(size, icons.SS, size, icons.SS).mean(axis=(1, 3))


def main():
    _, shapes = svgshapes.read(SVG)
    os.makedirs(OUT, exist_ok=True)
    for name in NAMES:
        boxes = [s for s in shapes if s['id'] == name + '-box']
        if not boxes:
            sys.exit(f'not in the SVG: {name}-box')
        pts = boxes[0]['subpaths'][0][0]
        box = (min(p[0] for p in pts), min(p[1] for p in pts), max(p[0] for p in pts), max(p[1] for p in pts))
        drawn = [s for s in shapes if name in s['ancestors'] and s['id'] != name + '-box']
        icons.save(render(drawn, box, ICON_SIZE, ICON_FILL), os.path.join(OUT, f'{name}.png'))
        icons.save(render(drawn, box, GLOW_SIZE, GLOW_FILL), os.path.join(OUT, f'{name}-glow.png'), GLOW_BLUR)
        print(name)


if __name__ == '__main__':
    main()
