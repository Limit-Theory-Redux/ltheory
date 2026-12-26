#!/usr/bin/env python3
"""Bakes the looks' colour LUTs into res/lut/<name>.png (PostFxConfig tonemap.lut, doc/script/post-fx.md).

A LUT is size^3 entries stored as a strip size wide and size^2 tall: slice b from the top, red across, green down.
Its input and output are display values (gamma-encoded, 0..1), as the tonemap pass has them after its curve.

Each grade below is a few named steps in Oklab, so a grade is a handful of numbers instead of an image:
  tint_shadows, tint_mids, tint_highlights  an (a, b) Oklab offset, weighted toward that band
  sat_shadows, sat_mids, sat_highlights  how much colour (chroma) each band keeps, 1 = unchanged
  gamma      a power on lightness, above 1 sinks the mid-tones (a darker frame), 1 = none
  contrast   an S-curve on lightness round 0.5, 0 = none
  fade       lifts the black point (lightness), 0 = none; fade_tint colours what it lifts, an (a, b) offset
  mix        a 3x3 matrix on the linear colour before all of these: what each output channel takes of red, green
             and blue (a black-and-white film's response, a process with two dyes)
A grade made in another tool on a capture can replace one of these files: run its LUT over identity.png and save the
result under the look's name.

  python3 tools/lut/make_lut.py            writes every grade below and identity.png
"""
import math
import os
import struct
import zlib

SIZE = 32

GRADES = {
    "identity": {},
    # The Limit Theory look's colour (LookConfig): violet-blue shadows and warm light, colour kept in the highlights
    # (the original's highlight chroma is twice ours) and a little taken from the mid-tones, which its curve already
    # saturates, a gentle S-curve. Fitted by eye and by measure to the original's shots (#899).
    "limittheory": {
        "tint_shadows": (0.006, -0.022), "tint_highlights": (0.004, 0.016),
        "sat_shadows": 1.0, "sat_mids": 0.9, "sat_highlights": 1.25, "contrast": 0.12,
    },
    # Dreamy violet dust: muted colour, blacks lifted into a violet-grey mist, soft contrast, pale cool light
    "violetdust": {
        "tint_shadows": (0.018, -0.030), "tint_highlights": (-0.004, -0.006),
        "sat_shadows": 0.8, "sat_mids": 0.65, "sat_highlights": 0.8, "contrast": -0.05,
        "fade": 0.05, "fade_tint": (0.012, -0.022),
    },
    # Teal haze: green-teal shadows and mid-tones, warm white light, a little contrast
    "tealhaze": {
        "tint_shadows": (-0.028, -0.010), "tint_mids": (-0.014, 0.002), "tint_highlights": (0.006, 0.012),
        "sat_shadows": 0.95, "sat_mids": 0.85, "sat_highlights": 1.0, "contrast": 0.1,
        "fade": 0.02, "fade_tint": (-0.015, -0.004),
    },
    # Ember: the cinematic split of teal shadows and orange light, more contrast
    "ember": {
        "tint_shadows": (-0.020, -0.024), "tint_highlights": (0.016, 0.034),
        "sat_shadows": 1.0, "sat_mids": 0.95, "sat_highlights": 1.2, "contrast": 0.2,
    },
    # Bleach bypass: gritty, most colour gone, hard contrast, cold steel
    "bleach": {
        "tint_shadows": (-0.004, -0.010), "tint_highlights": (0.0, 0.004),
        "sat_shadows": 0.55, "sat_mids": 0.45, "sat_highlights": 0.5, "contrast": 0.35,
    },
    # Deep space: low key and cold, mid-tones sunk, the blacks a blue-black void, light kept clean and white
    "deepspace": {
        "tint_shadows": (-0.006, -0.026), "tint_highlights": (-0.002, 0.002),
        "sat_shadows": 0.85, "sat_mids": 0.7, "sat_highlights": 0.9, "contrast": 0.18, "gamma": 1.35,
    },
    # Abyss: near black and near monochrome, steel blue, only the brightest light survives
    "abyss": {
        "tint_shadows": (-0.008, -0.018), "tint_mids": (-0.004, -0.010),
        "sat_shadows": 0.45, "sat_mids": 0.35, "sat_highlights": 0.5, "contrast": 0.3, "gamma": 1.6,
    },
    # Grim: a dirty war, olive-brown greys, hard contrast, sunk mid-tones
    "grim": {
        "tint_shadows": (-0.004, 0.010), "tint_mids": (0.002, 0.014), "tint_highlights": (0.004, 0.012),
        "sat_shadows": 0.5, "sat_mids": 0.45, "sat_highlights": 0.55, "contrast": 0.3, "gamma": 1.3,
    },
    # Void violet: violetdust gone dark, violet blacks crushed instead of lifted, the mid-tones sunk
    "voidviolet": {
        "tint_shadows": (0.016, -0.030), "tint_highlights": (-0.004, -0.006),
        "sat_shadows": 0.85, "sat_mids": 0.65, "sat_highlights": 0.8, "contrast": 0.15, "gamma": 1.4,
    },
    # Faded film: an old print, warm and soft, the blacks never quite black
    "fadedfilm": {
        "tint_shadows": (0.004, -0.008), "tint_mids": (0.004, 0.010), "tint_highlights": (0.002, 0.018),
        "sat_shadows": 0.8, "sat_mids": 0.8, "sat_highlights": 0.85, "contrast": 0.08,
        "fade": 0.07, "fade_tint": (0.004, 0.006),
    },
    # The three below are photo mode's plain grades: a white balance either way, and more colour
    "warm": {
        "mix": ((1.12, 0.0, 0.0), (0.0, 1.02, 0.0), (0.0, 0.0, 0.82)),
        "tint_highlights": (0.004, 0.010), "sat_shadows": 1.05, "sat_mids": 1.1, "sat_highlights": 1.1,
    },
    "cool": {
        "mix": ((0.86, 0.0, 0.0), (0.0, 0.97, 0.0), (0.0, 0.0, 1.14)),
        "tint_shadows": (-0.002, -0.008), "sat_shadows": 1.05, "sat_mids": 1.05, "sat_highlights": 1.0,
    },
    "vibrant": {
        "sat_shadows": 1.2, "sat_mids": 1.4, "sat_highlights": 1.3, "contrast": 0.1, "gamma": 0.95,
    },
    # After film stocks. Their makers publish curves and dye sensitivities, not a look: these follow what the data
    # sheets say of each (contrast, saturation, grey balance), set by eye.
    # Soft portrait: a colour negative for faces: low contrast, open shadows, warm and gently muted
    "softportrait": {
        "tint_shadows": (-0.003, 0.004), "tint_mids": (0.005, 0.010), "tint_highlights": (0.004, 0.012),
        "sat_shadows": 0.8, "sat_mids": 0.88, "sat_highlights": 0.9, "contrast": -0.12, "gamma": 0.9,
        "fade": 0.025, "fade_tint": (0.002, 0.003),
    },
    # Vivid slide: a landscape reversal film: deep blacks, hard contrast, the strongest colour, violet in the dark
    "vividslide": {
        "tint_shadows": (0.010, -0.012), "tint_highlights": (0.004, 0.004),
        "sat_shadows": 1.25, "sat_mids": 1.5, "sat_highlights": 1.35, "contrast": 0.32, "gamma": 1.12,
    },
    # Blue slide: a neutral reversal film: clean whites, blue shade, clear contrast
    "blueslide": {
        "tint_shadows": (-0.004, -0.024), "tint_mids": (-0.003, -0.012), "tint_highlights": (-0.001, -0.002),
        "sat_shadows": 1.05, "sat_mids": 1.1, "sat_highlights": 1.0, "contrast": 0.2, "gamma": 1.02,
    },
    # Silver: black and white, panchromatic film behind a yellow filter: blue skies dark, warm light bright
    "silver": {
        "mix": ((0.38, 0.52, 0.10), (0.38, 0.52, 0.10), (0.38, 0.52, 0.10)),
        "tint_shadows": (0.0, -0.002), "tint_highlights": (0.001, 0.004), "contrast": 0.28, "gamma": 1.05,
    },
    # Two-colour: the early process of two dyes: everything between orange-red and blue-green, no true blue or yellow
    "twocolour": {
        "mix": ((0.94, 0.06, 0.0), (0.06, 0.52, 0.42), (0.04, 0.50, 0.46)),
        "tint_mids": (0.006, 0.010), "tint_highlights": (0.004, 0.016),
        "sat_shadows": 1.0, "sat_mids": 1.15, "sat_highlights": 1.0, "contrast": 0.12, "fade": 0.02,
    },
    # After space films, by what their makers tell of them
    # Sun gold: a ship close to its star: blinding gold light against cold, nearly colourless shade
    "sungold": {
        "tint_shadows": (-0.006, -0.012), "tint_mids": (0.012, 0.034), "tint_highlights": (0.012, 0.075),
        "sat_shadows": 0.45, "sat_mids": 0.7, "sat_highlights": 0.9, "contrast": 0.24, "gamma": 1.05,
    },
    # White station: clean and clinical: even, cool white, the colours few and pure
    "whitestation": {
        "tint_shadows": (-0.003, -0.008), "tint_mids": (-0.003, -0.004), "tint_highlights": (-0.002, -0.003),
        "sat_shadows": 0.6, "sat_mids": 0.8, "sat_highlights": 0.75, "contrast": 0.08, "gamma": 0.82,
    },
    # Old freighter: a worn working ship: green-brown dark, dull lamps, low light
    "oldfreighter": {
        "tint_shadows": (-0.016, 0.008), "tint_mids": (-0.010, 0.016), "tint_highlights": (0.002, 0.022),
        "sat_shadows": 0.6, "sat_mids": 0.65, "sat_highlights": 0.8, "contrast": 0.22, "gamma": 1.28,
    },
}


def to_linear(c):
    return max(c, 0.0) ** 2.2


def to_display(c):
    return min(max(c, 0.0), 1.0) ** (1.0 / 2.2)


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


def grade(rgb, p):
    if not p:
        return rgb
    lin = tuple(to_linear(c) for c in rgb)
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
    return tuple(to_display(c) for c in from_oklab(L, a, b))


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


if __name__ == "__main__":
    out = os.path.join(os.path.dirname(__file__), "..", "..", "res", "lut")
    os.makedirs(out, exist_ok=True)
    for name, params in GRADES.items():
        png(os.path.join(out, name + ".png"), SIZE, SIZE * SIZE, bake(params))
        print("res/lut/%s.png" % name)
