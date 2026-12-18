"""Item icons, rendered: every item in res/data/items.toml as a small lit 3D object
(res/tex2d/item/<id>.png), for the station lists, badges and info panes.

Each item is a parametric model (tools/art/item_render/models.py) picked and
coloured by tools/art/item_render/catalogue.py from the item's name, group and,
for equipment, its entry in modules.toml (weapon or tool, main stat, gear line,
Mk II). A small ray marcher (item_render/rt.py) lights them in one studio rig,
with reflections, soft shadows and glow, on a transparent ground.

Needs numpy and Pillow. Run from the repo root:

    python3 tools/art/item_renders.py               every item (a few minutes)
    python3 tools/art/item_renders.py 6 243 Diamond  only these (ids or names)
    python3 tools/art/item_renders.py --sheet out.png   also a contact sheet
"""
import argparse
import os
import sys
import time
import tomllib
from multiprocessing import Pool

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'item_render'))
ROOT = os.path.dirname(os.path.dirname(HERE))
OUT = os.path.join(ROOT, 'res', 'tex2d', 'item')
SIZE, SS = 128, 2


def load():
    items = tomllib.load(open(os.path.join(ROOT, 'res/data/items.toml'), 'rb'))['item']
    mods = {m['item']: m for m in tomllib.load(open(os.path.join(ROOT, 'res/data/modules.toml'), 'rb'))['module']}
    return items, mods


def job(args):
    item, mod = args
    import catalogue
    import models
    from rt import render
    model, kw = catalogue.assign(item, mod)
    t0 = time.time()
    s = getattr(models, model)(catalogue.seed_of(item['name']), **kw)
    render(s, size=SIZE, ss=SS, name=os.path.join(OUT, f"{item['id']}.png"))
    return item['id'], item['name'], model, time.time() - t0


def sheet(items, path):
    from PIL import Image, ImageDraw
    cols = 16
    rows = (len(items) + cols - 1) // cols
    s = 96
    im = Image.new('RGBA', (cols * s, rows * (s + 12)), (18, 24, 33, 255))
    d = ImageDraw.Draw(im)
    for i, it in enumerate(items):
        x, y = (i % cols) * s, (i // cols) * (s + 12)
        p = os.path.join(OUT, f"{it['id']}.png")
        if os.path.exists(p):
            im.alpha_composite(Image.open(p).resize((s, s), Image.LANCZOS), (x, y))
        d.text((x + 3, y + s), it['name'][:16], fill=(150, 165, 180, 255))
    im.save(path)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('only', nargs='*', help='item ids or names')
    ap.add_argument('--sheet', help='write a contact sheet of every item here')
    ap.add_argument('--jobs', type=int, default=os.cpu_count())
    a = ap.parse_args()
    items, mods = load()
    pick = [it for it in items if not a.only or str(it['id']) in a.only or it['name'] in a.only]
    os.makedirs(OUT, exist_ok=True)
    with Pool(a.jobs) as pool:
        for iid, name, model, dt in pool.imap_unordered(job, [(it, mods.get(it['name'])) for it in pick]):
            print(f'{iid:4d} {name:34s} {model:12s} {dt:5.1f}s', flush=True)
    if a.sheet:
        sheet(items, a.sheet)


if __name__ == '__main__':
    main()
