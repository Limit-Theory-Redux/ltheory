"""Materials for the item models: functions (points, normals, view) -> surface properties,
as rt.shade reads them (albedo, metal, rough, emit; glass for a dielectric)."""
import numpy as np
from rt import fbm, vnoise, dot


def c(*v):
    return np.array(v, float)


def hexcol(h):
    h = h.lstrip('#')
    return c(*(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))) ** 2.2


def metal(col, rough=0.25, grain=0.12, brush=None):
    """A bare metal; `brush` (a direction scale such as (4, 200, 200)) streaks it."""
    col = c(*col)

    def m(p, n, v):
        t = vnoise(p * c(*brush)) if brush else fbm(p * 14, 3)
        return dict(albedo=col * (1 - grain / 2 + grain * t)[:, None], metal=1.0, rough=rough + 0.1 * t)
    return m


def paint(col, rough=0.4, grain=0.1, metal_=0.0):
    col = c(*col)

    def m(p, n, v):
        t = fbm(p * 16, 3)
        return dict(albedo=col * (1 - grain / 2 + grain * t)[:, None], metal=metal_, rough=rough + 0.08 * t)
    return m


def glow(col, strength=1.0, flicker=0.4, scale=8.0):
    col = c(*col)

    def m(p, n, v):
        t = fbm(p * scale + 3.1, 3)
        rim = 1 - np.clip(dot(n, v), 0, 1)
        e = col * strength * (1 - flicker / 2 + flicker * t)[:, None] * (0.85 + 0.4 * rim)[:, None]
        return dict(albedo=c(0, 0, 0), rough=0.4, emit=e)
    return m


def rock(col, rough=0.75, spots=None, scale=12.0):
    col = c(*col)

    def m(p, n, v):
        t = fbm(p * scale, 4)
        alb = col * (0.55 + 0.9 * t)[:, None]
        if spots is not None:
            alb = np.where((t > 0.63)[:, None], c(*spots), alb)
        return dict(albedo=alb, metal=0.0, rough=rough)
    return m


def crystal(col, metal_=0.2, rough=0.12, emit=None):
    """A glossy mineral: coloured, a touch metallic, glinting."""
    col = c(*col)

    def m(p, n, v):
        t = fbm(p * 9, 3)
        out = dict(albedo=col * (0.7 + 0.5 * t)[:, None], metal=metal_, rough=rough + 0.1 * t)
        if emit is not None:
            rim = (1 - np.clip(dot(n, v), 0, 1)) ** 2
            out['emit'] = c(*emit) * (0.3 + 0.9 * rim + 0.4 * t)[:, None]
        return out
    return m


def clear(tint=(1, 1, 1), ior=1.5, trans=1.0, spots=False, facets=None, dispersion=0.0, sharp=1.0):
    return dict(glass=True, tint=tint, ior=ior, trans=trans, spots=spots, facets=facets, dispersion=dispersion, sharp=sharp)
