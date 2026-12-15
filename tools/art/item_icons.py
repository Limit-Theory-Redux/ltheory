"""Placeholder item icons for the station lists (StationFrame.itemTwoLine).

One per kind of item: `module` (equipment), `ship` (hulls), `resource`
(ores, gases, refined materials) and `cargo` (anything else). Pale grey on
transparent, drawn big and scaled down. Run from the repo root:
python3 tools/art/item_icons.py
"""
import math
from PIL import Image, ImageDraw

N, OUT = 256, 64
W = (205, 212, 220, 255)
D = (205, 212, 220, 110)


def canvas():
    im = Image.new("RGBA", (N, N), (255, 255, 255, 0))
    return im, ImageDraw.Draw(im)


def module(d):
    # A chip: a square core with pins on each side
    d.rounded_rectangle([64, 64, 192, 192], radius=14, outline=W, width=14)
    d.rectangle([100, 100, 156, 156], fill=W)
    for i in range(3):
        o = 88 + i * 40
        d.rectangle([o - 7, 28, o + 7, 64], fill=W)
        d.rectangle([o - 7, 192, o + 7, 228], fill=W)
        d.rectangle([28, o - 7, 64, o + 7], fill=W)
        d.rectangle([192, o - 7, 228, o + 7], fill=W)


def ship(d):
    # A hull seen from above, nose up, with swept wings
    d.polygon([(128, 24), (156, 96), (160, 176), (128, 212), (96, 176), (100, 96)], fill=W)
    d.polygon([(100, 120), (36, 184), (40, 204), (98, 176)], fill=W)
    d.polygon([(156, 120), (220, 184), (216, 204), (158, 176)], fill=W)
    d.polygon([(112, 212), (144, 212), (136, 236), (120, 236)], fill=D)


def resource(d):
    # A faceted ore crystal cluster
    d.polygon([(72, 212), (60, 128), (100, 64), (140, 120), (128, 212)], fill=W)
    d.polygon([(128, 212), (140, 120), (188, 92), (212, 150), (196, 212)], fill=D)
    d.line([(100, 64), (96, 212)], fill=(0, 0, 0, 0), width=6)
    d.line([(36, 216), (220, 216)], fill=W, width=10)


def cargo(d):
    # A crate with its straps
    d.rectangle([48, 72, 208, 208], outline=W, width=14)
    d.line([(48, 120), (208, 120)], fill=W, width=10)
    d.line([(128, 72), (128, 208)], fill=W, width=10)
    d.polygon([(48, 72), (84, 40), (244, 40), (208, 72)], fill=D)


for name, fn in (("module", module), ("ship", ship), ("resource", resource), ("cargo", cargo)):
    im, d = canvas()
    fn(d)
    im.resize((OUT, OUT), Image.LANCZOS).save(f"res/tex2d/ui/item_{name}.png")
    print("wrote", name)
