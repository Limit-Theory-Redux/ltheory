#!/usr/bin/env python3
"""Bakes the looks' colour LUTs into res/lut/<name>.png (PostFxConfig tonemap.lut, doc/script/post-fx.md).

A LUT is size^3 entries stored as a strip size wide and size^2 tall: slice b from the top, red across, green down.
Its input and output are display values (gamma-encoded, 0..1), as the tonemap pass has them after its curve.

Each grade below is a few named steps in Oklab, so a grade is a handful of numbers instead of an image. As a film's
own grade lies over the print's, most lie over a photographic film:
  film       the film it starts from, a name of films.json (film.py)
  tint_shadows, tint_mids, tint_highlights  an (a, b) Oklab offset, weighted toward that band
  sat_shadows, sat_mids, sat_highlights  how much colour (chroma) each band keeps, 1 = unchanged
  gamma      a power on lightness, above 1 sinks the mid-tones (a darker frame), 1 = none
  contrast   an S-curve on lightness round 0.5, 0 = none
  fade       lifts the black point (lightness), 0 = none; fade_tint colours what it lifts, an (a, b) offset
  mix        a 3x3 matrix on the linear colour, after the film and before the rest: what each output channel takes
             of red, green and blue (a process with two dyes)
A grade made in another tool on a capture can replace one of these files: run its LUT over identity.png and save the
result under the look's name.

  python3 tools/lut/make_lut.py            writes every grade below and identity.png
"""
import math
import os
import struct
import zlib
from functools import lru_cache
from multiprocessing import Pool

from film import film as load_film

SIZE = 32

GRADES = {
    "identity": {},
    # Dreamy violet dust: muted colour, blacks lifted into a violet-grey mist, soft contrast, pale cool light
    "violetdust": {
        "tint_shadows": (0.018, -0.030), "tint_highlights": (-0.004, -0.006),
        "sat_shadows": 0.8, "sat_mids": 0.65, "sat_highlights": 0.8, "contrast": -0.05,
        "fade": 0.05, "fade_tint": (0.012, -0.022),
    },
    # Deep space: low key and cold, mid-tones sunk, the blacks a blue-black void, light kept clean and white
    "deepspace": {
        "tint_shadows": (-0.006, -0.026), "tint_highlights": (-0.002, 0.002),
        "sat_shadows": 0.85, "sat_mids": 0.7, "sat_highlights": 0.9, "contrast": 0.18, "gamma": 1.35,
    },
    # Violet and gold: violet shadows against golden light (#899)
    "limittheory": {
        "film": "Kodak Portra 400 VC",
        "tint_shadows": (0.026, -0.056), "tint_mids": (0.014, -0.012), "tint_highlights": (0.01, 0.058),
        "sat_shadows": 1, "sat_mids": 0.9, "sat_highlights": 1.15, "contrast": 0.05,
    },
    # Teal haze: green-teal shadows and mid-tones, pale light, a little mist
    "tealhaze": {
        "film": "Fuji Pro 400H",
        "tint_shadows": (-0.05, -0.018), "tint_mids": (-0.052, -0.01), "tint_highlights": (-0.024, 0.002),
        "sat_shadows": 0.8, "sat_mids": 0.7, "sat_highlights": 0.8,
        "fade": 0.04, "fade_tint": (-0.02, -0.006),
    },
    # Ember: cinema film with cinema's split of teal shadows and orange light
    "ember": {
        "film": "CineStill 50D",
        "tint_shadows": (-0.04, -0.038), "tint_mids": (0.014, 0.026), "tint_highlights": (0.036, 0.074),
        "sat_shadows": 1, "sat_mids": 1.05, "sat_highlights": 1.3, "contrast": 0.28,
    },
    # Steel, a bleach bypass: gritty, most colour gone, hard contrast, cold
    "bleach": {
        "film": "Kodak Ektachrome 100 GX",
        "tint_shadows": (-0.008, -0.034), "tint_mids": (-0.012, -0.03), "tint_highlights": (-0.006, -0.012),
        "sat_shadows": 0.4, "sat_mids": 0.26, "sat_highlights": 0.32, "contrast": 0.32,
    },
    # Abyss: near black and near monochrome, steel blue, only the brightest light survives
    "abyss": {
        "film": "Kodak Elite Chrome 400",
        "tint_shadows": (-0.012, -0.034), "tint_mids": (-0.014, -0.036), "tint_highlights": (-0.008, -0.014),
        "sat_shadows": 0.4, "sat_mids": 0.25, "sat_highlights": 0.4, "contrast": 0.2, "gamma": 1.5,
    },
    # Grim: a dirty war, brown greys, hard contrast, sunk mid-tones
    "grim": {
        "film": "Kodak Kodachrome 64",
        "tint_shadows": (0.006, 0.016), "tint_mids": (0.012, 0.036), "tint_highlights": (0.01, 0.032),
        "sat_shadows": 0.4, "sat_mids": 0.34, "sat_highlights": 0.4, "contrast": 0.2, "gamma": 1.12,
    },
    # Void violet: violetdust gone dark: violet blacks crushed instead of lifted, violet-red mid-tones sunk
    "voidviolet": {
        "film": "Fuji Velvia 100",
        "tint_shadows": (0.038, -0.052), "tint_mids": (0.046, -0.04), "tint_highlights": (0.02, -0.012),
        "sat_shadows": 0.75, "sat_mids": 0.55, "sat_highlights": 0.7, "contrast": 0.08, "gamma": 1.18,
    },
    # Faded film: an old print gone yellow, its colour bleached, the blacks a dull green-grey
    "fadedfilm": {
        "film": "Agfa Vista 200",
        "tint_shadows": (-0.006, 0.01), "tint_mids": (-0.004, 0.036), "tint_highlights": (0.0, 0.04),
        "sat_shadows": 0.5, "sat_mids": 0.5, "sat_highlights": 0.55, "contrast": -0.15,
        "fade": 0.13, "fade_tint": (-0.008, 0.01),
    },
    # Soft portrait: open shadows, a rosy warmth, gently muted
    "softportrait": {
        "film": "Kodak Portra 400",
        "tint_shadows": (0.012, 0.0), "tint_mids": (0.03, 0.016), "tint_highlights": (0.02, 0.018),
        "sat_shadows": 0.75, "sat_mids": 0.75, "sat_highlights": 0.8, "contrast": -0.3, "gamma": 0.82,
        "fade": 0.03, "fade_tint": (0.008, 0.002),
    },
    # Vivid slide: the landscape film, its colour stronger still, violet in the dark
    "vividslide": {
        "film": "Fuji Velvia 50",
        "tint_shadows": (0.012, -0.018), "tint_mids": (0.006, -0.004), "tint_highlights": (0.004, 0.006),
        "sat_shadows": 1.1, "sat_mids": 1.25, "sat_highlights": 1.25, "contrast": 0.2,
    },
    # Blue slide: the cold slide film: blue shade far into the mid-tones, clean cool whites
    "blueslide": {
        "film": "Kodak Ektachrome 100 G",
        "tint_shadows": (-0.008, -0.062), "tint_mids": (-0.016, -0.052), "tint_highlights": (-0.01, -0.016),
        "sat_shadows": 0.9, "sat_mids": 0.8, "sat_highlights": 0.8, "contrast": 0.12,
    },
    # Silver: the reporters' black and white film, a trace of a warm print
    "silver": {
        "film": "Kodak Tri-X 400",
        "tint_shadows": (0.0, -0.002), "tint_mids": (0.0, 0.001), "tint_highlights": (0.001, 0.004),
        "sat_shadows": 1, "sat_mids": 1, "sat_highlights": 1,
    },
    # Two-colour: the early process of two dyes: everything between orange-red and blue-green, no true blue or yellow
    "twocolour": {
        "film": "Kodak Kodachrome 25",
        "mix": ((0.98, 0.02, 0.0), (0.04, 0.5, 0.46), (0.02, 0.5, 0.48)),
        "tint_shadows": (-0.014, -0.004), "tint_mids": (0.006, 0.01), "tint_highlights": (0.01, 0.02),
        "sat_shadows": 1.3, "sat_mids": 1.3, "sat_highlights": 1.3,
        "fade": 0.02,
    },
    # Sun gold: a ship close to its star: blinding gold light against cold, nearly colourless shade
    "sungold": {
        "film": "Kodak Gold 200",
        "tint_shadows": (0.0, -0.004), "tint_mids": (0.016, 0.066), "tint_highlights": (0.012, 0.11),
        "sat_shadows": 0.4, "sat_mids": 0.55, "sat_highlights": 0.75, "contrast": 0.12,
    },
    # White station: clean and clinical: bright, even, cool white, what colour there is faint
    "whitestation": {
        "film": "Fuji Astia 100F",
        "tint_shadows": (-0.006, -0.012), "tint_mids": (-0.01, -0.01), "tint_highlights": (-0.006, -0.006),
        "sat_shadows": 0.35, "sat_mids": 0.42, "sat_highlights": 0.4, "contrast": -0.05, "gamma": 0.62,
    },
    # Old freighter: cinema film for lamp light: green dark that stays readable, dull yellow-green lamps
    "oldfreighter": {
        "film": "CineStill 800T",
        "tint_shadows": (-0.03, 0.016), "tint_mids": (-0.04, 0.028), "tint_highlights": (-0.014, 0.04),
        "sat_shadows": 0.55, "sat_mids": 0.6, "sat_highlights": 0.75, "contrast": 0.3, "gamma": 1.12,
        "fade": 0.02, "fade_tint": (-0.014, 0.008),
    },
    # Cinema night: Kodak's cinema film for lamp light, as it is
    "cinemanight": {"film": "CineStill 800T"},
    # Old slide: the slide film of the magazines, as it is
    "oldslide": {"film": "Kodak Kodachrome 200"},
}


def to_linear(c):
    return max(c, 0.0) ** 2.2


def to_display(c):
    return min(max(c, 0.0), 1.0) ** (1.0 / 2.2)


# A film's channel this share of the brightest or less (linear) is eased toward 0 instead of cut off there
EASE = 0.03


def ease(rgb):
    """A film's linear colour with what lies past the screen's colours brought back in. A channel cut off at 0 falls
    ever faster toward it on the display's scale and then stands still: a line across a smooth sky. So a channel below
    EASE of the brightest goes on at the slope it has there and levels out above 0; the others stay as they are."""
    top = max(rgb)
    if top <= 0:
        return 0.0, 0.0, 0.0
    start = EASE ** (1 / 2.2)
    slope = start / (2.2 * EASE)
    return tuple(c if c >= EASE * top else top * (start * math.exp(slope / start * (c / top - EASE))) ** 2.2
                 for c in rgb)


def oklab(r, g, b):
    lms = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b,
           0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b,
           0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    l, m, s = (math.copysign(abs(v) ** (1 / 3), v) for v in lms)
    return (0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)


def from_oklab(L, a, b):
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)


def smoothstep(e0, e1, x):
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    return t * t * (3 - 2 * t)


film = lru_cache(maxsize=None)(load_film)


def grade(rgb, p):
    if not p:
        return rgb
    lin = tuple(to_linear(c) for c in rgb)
    if "film" in p:
        lin = ease(film(p["film"])(lin))
        if len(p) == 1:
            return tuple(to_display(c) for c in lin)
    if "mix" in p:
        lin = tuple(sum(k * c for k, c in zip(row, lin)) for row in p["mix"])
    L, a, b = oklab(*lin)
    shadow = 1.0 - smoothstep(0.1, 0.55, L)
    highlight = smoothstep(0.5, 0.95, L)
    mid = max(0.0, 1.0 - shadow - highlight)
    keep = shadow * p.get("sat_shadows", 1) + mid * p.get("sat_mids", 1) + highlight * p.get("sat_highlights", 1)
    a, b = a * keep, b * keep
    ts, tm, th = p.get("tint_shadows", (0, 0)), p.get("tint_mids", (0, 0)), p.get("tint_highlights", (0, 0))
    a += ts[0] * shadow + tm[0] * mid + th[0] * highlight
    b += ts[1] * shadow + tm[1] * mid + th[1] * highlight
    L = max(L, 0.0) ** p.get("gamma", 1.0)
    k = p.get("contrast", 0.0)
    L += k * (L - 0.5) * (1 - abs(2 * L - 1)) if 0 <= L <= 1 else 0
    fade, ft = p.get("fade", 0.0), p.get("fade_tint", (0, 0))
    L = fade + L * (1 - fade)
    a, b = a + ft[0] * (1 - L), b + ft[1] * (1 - L)
    lin = from_oklab(L, a, b)
    return tuple(to_display(c) for c in (ease(lin) if "film" in p else lin))


def png(path, w, h, rows):
    raw = b"".join(b"\x00" + bytes(r) for r in rows)
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def bake(params):
    rows = []
    for bi in range(SIZE):
        for gi in range(SIZE):
            row = []
            for ri in range(SIZE):
                rgb = grade((ri / (SIZE - 1), gi / (SIZE - 1), bi / (SIZE - 1)), params)
                row += [round(c * 255) for c in rgb] + [255]
            rows.append(row)
    return rows


OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "res", "lut")


def write(name):
    png(os.path.join(OUT, name + ".png"), SIZE, SIZE * SIZE, bake(GRADES[name]))
    return name


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    with Pool() as pool:
        for name in pool.imap(write, GRADES):
            print("res/lut/%s.png" % name)
