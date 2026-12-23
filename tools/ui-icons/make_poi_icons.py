"""Renders the place icons from poi-icons.svg into textures PoiIcons tints.

Each icon is a group on a 24 x 24 grid, one every 32 units along the row, in the order of ICONS. Unlike the
map icons they are not cropped to their shapes: the whole grid square is drawn, so every icon keeps its size
and centre. Written to res/tex2d/poi-icon/<name>.png, 128 x 128 with the grid's 24 units over 120 pixels,
white with the shape in the alpha channel.

The planet icons (planet-icons.svg, PLANET_ICONS) are rendered the same way.

Run from the repository root: python -I tools/ui-icons/make_poi_icons.py   (needs numpy and Pillow)
"""
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import svgshapes  # noqa: E402
from make_map_icons import fill_coverage, stroke_coverage, save, shapes_for, SS  # noqa: E402

SVG = os.path.join(HERE, 'poi-icons.svg')
PLANET_SVG = os.path.join(HERE, 'planet-icons.svg')
OUT = os.path.join(HERE, '..', '..', 'res', 'tex2d', 'poi-icon')

SIZE, GRID, STEP, FILL = 128, 24, 32, 120

ICONS = ['star', 'planet', 'moon', 'station', 'gate', 'belt', 'asteroid', 'ship-small', 'anomaly', 'gas',
         'radiation', 'salvage', 'cache', 'signal', 'ship-medium', 'ship-large', 'ship-capital', 'rift']

# The planet icons in planet-icons.svg, laid out the same way: each family's frame alone, then each type's
# frame with its glyph (PoiIcons.planetKind)
PLANET_ICONS = ['planet-family-rocky', 'planet-family-giant', 'planet-family-exotic'] + ['planet-' + t for t in (
    'Rocky', 'GasGiant', 'Icy', 'Desert', 'Lava', 'Ocean', 'Barren', 'Toxic', 'IceGiant', 'HotJupiter', 'SuperPuff',
    'Eyeball', 'Iron', 'Methane', 'Carbon', 'Hycean', 'Shattered', 'Crystal', 'Living', 'Ecumenopolis')]

# Icons that also get a soft glow (<name>-glow.png, as the map icons have): the
# ship markers, drawn over the world and at the screen's edge by the HUD
GLOWS = {'ship-small', 'ship-medium', 'ship-large', 'ship-capital'}
GLOW_SIZE, GLOW_FILL, GLOW_BLUR = 64, 32, 5


def render(shapes, index):
    n = SIZE * SS
    scale = FILL * SS / GRID
    ox, oy = (n - FILL * SS) / 2 - index * STEP * scale, (n - FILL * SS) / 2
    alpha = np.zeros((n, n), dtype=np.float32)
    for s in shapes:
        subs = [([(x * scale + ox, y * scale + oy) for x, y in p], c) for p, c in s['subpaths']]
        cover = np.zeros((n, n), dtype=np.float32)
        if s['fill'] != 'none':
            cover = fill_coverage(subs, s['fill_rule'], n) * s['fill_opacity']
        if s['stroke'] != 'none':
            cover = np.maximum(cover, stroke_coverage(subs, s['stroke_width'] * scale, n))
        alpha = alpha + cover * s['opacity'] * (1 - alpha)
    return alpha.reshape(SIZE, SS, SIZE, SS).mean(axis=(1, 3))


def glow(alpha):
    """The icon shrunk to GLOW_FILL pixels in a GLOW_SIZE square (the grid as the icon's texture has it)"""
    small = Image.fromarray(np.clip(alpha * 255 + 0.5, 0, 255).astype(np.uint8), 'L').resize(
        (GLOW_FILL, GLOW_FILL), Image.LANCZOS)
    canvas = Image.new('L', (GLOW_SIZE, GLOW_SIZE), 0)
    canvas.paste(small, ((GLOW_SIZE - GLOW_FILL) // 2, (GLOW_SIZE - GLOW_FILL) // 2))
    return np.asarray(canvas, dtype=np.float32) / 255


def main():
    _, shapes = svgshapes.read(SVG)
    os.makedirs(OUT, exist_ok=True)
    for i, name in enumerate(ICONS):
        alpha = render(shapes_for(shapes, [name]), i)
        save(alpha, os.path.join(OUT, f'{name}.png'))
        if name in GLOWS:
            save(glow(alpha), os.path.join(OUT, f'{name}-glow.png'), GLOW_BLUR)
        print(name)
    _, planet_shapes = svgshapes.read(PLANET_SVG)
    for i, name in enumerate(PLANET_ICONS):
        save(render(shapes_for(planet_shapes, [name]), i), os.path.join(OUT, f'{name}.png'))
        print(name)


if __name__ == '__main__':
    main()
