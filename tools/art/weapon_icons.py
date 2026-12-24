"""Placeholder weapon-class icons for the HUD's weapon dials.

White on transparent (the HUD tints them by status), one per class in
res/data/weapons.toml, plus `gun` for anything unmapped. Run from the repo
root: python3 tools/art/weapon_icons.py
"""
import math
from PIL import Image, ImageDraw

N, OUT = 256, 64
W = (255, 255, 255, 255)


def canvas():
    im = Image.new("RGBA", (N, N), (255, 255, 255, 0))
    return im, ImageDraw.Draw(im)


def laser(d):
    # A beam from an emitter, flaring where it lands
    d.polygon([(40, 150), (80, 120), (96, 136), (56, 166)], fill=W)
    d.line([(88, 128), (200, 56)], fill=W, width=14)
    for a in range(0, 360, 45):
        r = 26 if a % 90 == 0 else 16
        x, y = 204 + r * math.cos(math.radians(a)), 52 + r * math.sin(math.radians(a))
        d.line([(204, 52), (x, y)], fill=W, width=8)
    d.ellipse([190, 38, 218, 66], fill=W)


def pulse(d):
    # Three bolts in a row, growing
    for i, r in enumerate((16, 22, 30)):
        cx = 56 + i * 64
        d.ellipse([cx - r, 128 - r, cx + r, 128 + r], fill=W)
    d.line([(24, 128), (40, 128)], fill=W, width=8)


def railgun(d):
    # Two rails and the slug between them
    d.rectangle([32, 82, 224, 98], fill=W)
    d.rectangle([32, 158, 224, 174], fill=W)
    d.polygon([(64, 116), (176, 116), (208, 128), (176, 140), (64, 140)], fill=W)


def rocket(d):
    # A rocket, nose up-right
    body = [(60, 196), (164, 92), (192, 64), (220, 36), (204, 100), (176, 120), (80, 216)]
    d.polygon(body, fill=W)
    d.polygon([(84, 150), (40, 150), (24, 182), (66, 172)], fill=W)
    d.polygon([(106, 172), (106, 216), (74, 232), (84, 190)], fill=W)
    d.polygon([(56, 200), (28, 228), (44, 212), (72, 216)], fill=W)


def laser_bolt(d):
    # Two short streaks, one behind the other
    for x0, y0, x1, y1, w in ((40, 216, 104, 152, 26), (128, 128, 216, 40, 34)):
        d.line([(x0, y0), (x1, y1)], fill=W, width=w)
        for x, y in ((x0, y0), (x1, y1)):
            d.ellipse([x - w / 2, y - w / 2, x + w / 2, y + w / 2], fill=W)


def torpedo(d):
    # One fat shell lying level: blunt nose, banded warhead, square tail
    d.ellipse([152, 80, 240, 176], fill=W)
    d.rectangle([148, 80, 196, 176], fill=W)
    d.rectangle([56, 80, 132, 176], fill=W)
    d.polygon([(56, 104), (16, 64), (16, 192), (56, 152)], fill=W)


def capital_beam(d):
    # A beam as wide as its emitter, straight across
    d.rectangle([24, 56, 64, 200], fill=W)
    d.rectangle([80, 104, 232, 152], fill=W)
    d.rectangle([80, 72, 200, 84], fill=W)
    d.rectangle([80, 172, 200, 184], fill=W)


def flak(d):
    # A burst: a shell and its shards
    d.ellipse([104, 104, 152, 152], fill=W)
    for i in range(10):
        a = math.radians(i * 36 + 8)
        r0, r1 = 46, 96 if i % 2 == 0 else 78
        d.line([(128 + r0 * math.cos(a), 128 + r0 * math.sin(a)),
                (128 + r1 * math.cos(a), 128 + r1 * math.sin(a))], fill=W, width=14)


def gun(d):
    # A plain sight
    d.ellipse([56, 56, 200, 200], outline=W, width=14)
    for (x0, y0, x1, y1) in ((128, 24, 128, 96), (128, 160, 128, 232), (24, 128, 96, 128), (160, 128, 232, 128)):
        d.line([(x0, y0), (x1, y1)], fill=W, width=14)


for name, fn in (("laser", laser), ("pulse_rifle", pulse), ("railgun", railgun),
                 ("laser_bolt", laser_bolt), ("rocket", rocket), ("torpedo", torpedo),
                 ("flak", flak), ("capital_beam", capital_beam), ("gun", gun)):
    im, d = canvas()
    fn(d)
    im.resize((OUT, OUT), Image.Resampling.LANCZOS).save(f"res/tex2d/ui/weapon_{name}.png")
    print("wrote", name)
