"""Photographic films as colour curves: films.json's presets (Lab curves, and for black and white a mix of XYZ)."""
import json
import math
import os

with open(os.path.join(os.path.dirname(__file__), "films.json"), encoding="utf-8") as f:
    FILMS = json.load(f)["films"]

# Linear sRGB to XYZ under D50 (Bradford), and back
TO_XYZ = ((0.4360747, 0.3850649, 0.1430804), (0.2225045, 0.7168786, 0.0606169), (0.0139322, 0.0971045, 0.7141733))
TO_RGB = ((3.1338561, -1.6168667, -0.4906146), (-0.9787684, 1.9161415, 0.0334540), (0.0719453, -0.2289914, 1.4052427))
WHITE = (0.96422, 1.0, 0.82521)


def mul(m, v):
    return tuple(sum(k * c for k, c in zip(row, v)) for row in m)


def curve(points, smooth):
    """A curve through `points`: monotone cubic, or with `smooth` a natural cubic spline. Flat outside them."""
    xs, ys = [p[0] for p in points], [p[1] for p in points]
    n = len(xs)
    h = [xs[i + 1] - xs[i] for i in range(n - 1)]
    s = [(ys[i + 1] - ys[i]) / h[i] for i in range(n - 1)]
    if smooth:
        # Second derivatives (a tridiagonal system, 0 at both ends), then the slopes at the points
        c, d = [0.0] * n, [0.0] * n
        for i in range(1, n - 1):
            k = 2 * (h[i - 1] + h[i]) - h[i - 1] * c[i - 1]
            c[i], d[i] = h[i] / k, (6 * (s[i] - s[i - 1]) - h[i - 1] * d[i - 1]) / k
        m2 = [0.0] * n
        for i in range(n - 2, 0, -1):
            m2[i] = d[i] - c[i] * m2[i + 1]
        t = [s[i] - h[i] * (2 * m2[i] + m2[i + 1]) / 6 for i in range(n - 1)]
        t.append(s[-1] + h[-1] * (2 * m2[-1] + m2[-2]) / 6)
    else:
        t = [s[0]] + [0.0 if s[i - 1] * s[i] <= 0 else (s[i - 1] + s[i]) / 2 for i in range(1, n - 1)] + [s[-1]]
        for i in range(n - 1):
            if s[i] == 0:
                t[i] = t[i + 1] = 0.0
                continue
            a, b = t[i] / s[i], t[i + 1] / s[i]
            r = math.hypot(a, b)
            if r > 3:
                t[i], t[i + 1] = 3 * a / r * s[i], 3 * b / r * s[i]

    def at(x):
        x = min(max(x, xs[0]), xs[-1])
        i = 0
        while i < n - 2 and x > xs[i + 1]:
            i += 1
        u = (x - xs[i]) / h[i]
        return ((1 + 2 * u) * (1 - u) ** 2 * ys[i] + u * (1 - u) ** 2 * h[i] * t[i]
                + u * u * (3 - 2 * u) * ys[i + 1] + u * u * (u - 1) * h[i] * t[i + 1])
    return at


def film(name):
    """The film `name` (films.json): linear colour in, linear colour out."""
    data = FILMS[name]
    curves = [curve(p, data.get("smooth", False)) for p in data["curves"]]
    grey = data.get("grey")  # black and white: how much of X, Y and Z it sees

    def apply(rgb):
        x, y, z = (c / w for c, w in zip(mul(TO_XYZ, rgb), WHITE))
        if grey:
            x = y = z = (x * grey[0] + y * grey[1] + z * grey[2]) / sum(grey)
        f = [c ** (1 / 3) if c > 216 / 24389 else (24389 / 27 * c + 16) / 116 for c in (x, y, z)]
        L, a, b = 1.16 * f[1] - 0.16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])
        L = curves[0](L)
        if not grey:
            a, b = curves[1]((a + 128) / 256) * 256 - 128, curves[2]((b + 128) / 256) * 256 - 128
        fy = (L * 100 + 16) / 116
        back = [v ** 3 if v ** 3 > 216 / 24389 else (116 * v - 16) * 27 / 24389 for v in (fy + a / 500, fy, fy - b / 200)]
        return mul(TO_RGB, tuple(c * w for c, w in zip(back, WHITE)))
    return apply
