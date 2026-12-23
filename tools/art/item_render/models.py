"""Parametric item models: each builds a Scene (signed distance parts and their
materials) from a few parameters, so one model serves many items (every ore, every
ingot, every turret) and a seed varies the details."""
import numpy as np
from rt import (Scene, box, cyl, fbm, norm, planes, rot, smin, sphere, torus, vnoise, xf)
from materials import c, clear, crystal, glow, metal, paint, rock

STEEL = (0.62, 0.64, 0.68)
GUNMETAL = (0.2, 0.21, 0.23)
BRASS = (0.95, 0.72, 0.38)
GOLD = (1.0, 0.78, 0.36)
COPPER = (0.95, 0.55, 0.36)


def scene(parts, cam=(0, 0.9, 3.4), glow_=1.0, overlay=None):
    """parts: [(sdf, material)]; parts sharing one material object share an id."""
    mats, ids, out = {}, {}, []
    for fn, m in parts:
        k = id(m)
        if k not in ids:
            ids[k] = len(ids)
            mats[ids[k]] = m
        out.append((fn, ids[k]))
    s = Scene(out, mats, cam=cam, target=(0, 0, 0), fov=32, glow=glow_)
    if overlay is not None:
        s.overlay = overlay
    return s


def union(*fs):
    def f(P):
        d = fs[0](P)
        for g in fs[1:]:
            d = np.minimum(d, g(P))
        return d
    return f


def along_x(Q):
    """Points turned so a y-axis primitive lies along x."""
    return Q @ rot('z', 90)


def along_z(Q):
    return Q @ rot('x', 90)


def rng(seed):
    return np.random.default_rng(seed)

# ======================================================================== raw materials


def ore(seed, matrix=(0.05, 0.045, 0.04), crystal_col=(0.36, 0.2, 0.08), habit='rhomb', metal_=0.6,
        emit=None, spots=(0.1, 0.04, 0.015), n=5):
    """A lump of host rock with crystals growing from its top."""
    R = rng(seed)
    Rm = rot('y', R.uniform(0, 360)) @ rot('x', R.uniform(-10, 10))
    base_n = [(0, 1, 0.15), (0.9, 0.5, 0.2), (-0.8, 0.6, 0.4), (0.3, 0.4, -1), (-0.2, 0.5, 1), (0.6, -1, 0.3),
              (-0.5, -1, -0.4), (1, 0, -0.6), (-1, 0, -0.3)]
    mn = [tuple(np.array(n) + R.normal(scale=0.15, size=3)) for n in base_n]
    md = [0.24] + list(R.uniform(0.5, 0.62, 8))

    def matrix_f(P):
        Q = xf(P, Rm, (0, -0.5, 0))
        return planes(Q * c(1, 1.3, 1), mn, md) / 1.3 - 0.03 * fbm(Q * 6, 2)

    def shape(Q):
        if habit == 'cube':
            return box(Q, (0.5, 0.5, 0.5), 0.02)
        if habit == 'prism':
            ns = [(np.cos(a), 0, np.sin(a)) for a in np.radians(np.arange(6) * 60)]
            ns += [(np.cos(a), 0.9, np.sin(a)) for a in np.radians(np.arange(6) * 60 + 30)]
            return planes(Q * c(1, 0.45, 1), ns + [(0, -1, 0)], [0.35] * 6 + [0.75] * 6 + [1.0]) * 0.8
        if habit == 'nugget':
            return sphere(Q * c(1, 1.3, 1), 0.5) / 1.3 - 0.08 * fbm(Q * 3 + 7, 3)
        ns = [(1, 0.35, 0), (-1, 0.35, 0), (0.5, 0.35, 0.87), (-0.5, 0.35, -0.87), (0.5, -0.35, -0.87), (-0.5, -0.35, 0.87)]
        return planes(Q * c(1, 1.25, 1), ns, [0.55] * 6) * 0.8

    spots_ = [((0.0, -0.1, 0.05), 0.5)]
    for _ in range(n - 1):
        a = R.uniform(0, 2 * np.pi)
        r = R.uniform(0.22, 0.42)
        spots_.append(((r * np.cos(a), R.uniform(-0.3, -0.2), r * np.sin(a)), R.uniform(0.24, 0.36)))
    Ms = [rot('x', R.uniform(-40, 40)) @ rot('y', R.uniform(0, 90)) @ rot('z', R.uniform(-40, 40)) for _ in spots_]

    def crys(P):
        d = None
        for (pos, s), M in zip(spots_, Ms):
            v = shape(xf(P, M, pos) / s) * s
            d = v if d is None else np.minimum(d, v)
        return d

    cm = crystal(crystal_col, metal_=metal_, rough=0.14, emit=emit)
    return scene([(matrix_f, rock(matrix, rough=0.6, spots=spots)), (crys, cm)], cam=(0, 1.4, 4.0), glow_=0.8)


def gem(seed, tint=(1.0, 1.0, 1.04)):
    M = rot('x', -24) @ rot('y', 12)
    ns, ds = [(0, 1, 0)], [0.296]

    def facet(theta, az, r=1.0, y=0.0, up=True):
        t = np.radians(theta)
        a = np.radians(az)
        n = np.array([np.sin(t) * np.cos(a), np.cos(t) if up else -np.cos(t), np.sin(t) * np.sin(a)])
        ns.append(tuple(n))
        ds.append(float(n @ np.array([r * np.cos(a), y, r * np.sin(a)])))
    for i in range(8):
        facet(34.5, i * 45, 1.0, 0.0)
        facet(22, i * 45 + 22.5, 0.78, 0.2)
        facet(40.8, i * 45, 1.0, -0.02, up=False)
    for i in range(16):
        facet(44, i * 22.5 + 11.25, 1.0, 0.02)
        facet(43, i * 22.5 + 11.25, 1.0, -0.03, up=False)
        facet(90, i * 22.5 + 11.25, 1.0, 0.0)
    nsn = [norm(np.array(n, float)) for n in ns]

    def g(P):
        return planes(xf(P, M) / 0.66, ns, ds) * 0.66

    def facets(p):
        Q = xf(p, M) / 0.66
        idx = np.argmax(np.stack([Q @ n - d for n, d in zip(nsn, ds)], -1), -1)
        h = np.stack([np.sin(idx * 12.9898 + k * 78.233) for k in range(3)], -1)
        return norm(h * 1.3 + 0.9 * np.sin(Q[:, [2, 0, 1]] * 9))
    return scene([(g, clear(tint, ior=2.42, dispersion=0.07, facets=facets, trans=1.5, spots=True))], cam=(0, 1.15, 3.1), glow_=0.6)


def cluster(seed, tint=(1.0, 0.85, 0.95), base=(0.08, 0.07, 0.07), n=6):
    """Clear prisms with pointed tips, splayed from a small rock."""
    R = rng(seed)
    ns = [(np.cos(a), 0, np.sin(a)) for a in np.radians(np.arange(6) * 60)]
    ns += [(np.cos(a), 0.7, np.sin(a)) for a in np.radians(np.arange(6) * 60)]
    Ms, ts, ss = [], [], []
    for i in range(n):
        Ms.append(rot('z', R.uniform(-35, 35) if i else 0) @ rot('x', R.uniform(-35, 35) if i else 0))
        ts.append((R.uniform(-0.25, 0.25) if i else 0, -0.35, R.uniform(-0.25, 0.25) if i else 0))
        ss.append(R.uniform(0.6, 0.9) if i else 1.15)

    def prisms(P):
        d = None
        for M, t, s in zip(Ms, ts, ss):
            Q = xf(P, M.T @ np.eye(3), t)
            Q = Q - c(0, 0.45 * s, 0)
            v = planes(Q / s, ns + [(0, -1, 0)], [0.12] * 6 + [0.42] * 6 + [0.5]) * s
            d = v if d is None else np.minimum(d, v)
        return d

    def base_f(P):
        return sphere((P - c(0, -0.45, 0)) * c(1, 2.2, 1), 0.42) / 2.2 - 0.04 * fbm(P * 6, 2)
    return scene([(prisms, dict(clear(tint, ior=1.45, spots=True, trans=1.1), fire=False)),
                  (base_f, rock(base, rough=0.7))], cam=(0, 0.9, 3.6), glow_=0.6)


def spore(seed, col=(0.25, 1.0, 0.65)):
    R = rng(seed)
    pods = [tuple(R.uniform(-0.85, 0.85, 3) * c(1, 0.9, 0.6)) for _ in range(6)]
    pods = [(p, R.uniform(0.05, 0.1)) for p in pods if np.linalg.norm(p) > 0.7] or [((0.72, 0.38, 0.35), 0.1)]
    colv = c(*col)

    def body(P):
        return sphere(P, 0.62) - 0.05 * fbm(P * 5, 3) - 0.025 * np.sin(P[:, 0] * 22) * np.sin(P[:, 1] * 21) * np.sin(P[:, 2] * 23)

    def small(P):
        return union(*[(lambda Q, p=p, r=r: sphere(Q - c(*p), r)) for p, r in pods])(P)

    def stalk(P):
        Q = P - c(0, -0.75, 0)
        return cyl(Q, 0.09 - 0.05 * np.clip(Q[:, 1] + 0.3, 0, 1), 0.3, 0.03)

    def mbody(p, n, v):
        t = fbm(p * 6 + 3, 4)
        veins = np.abs(np.sin(fbm(p * 3, 3) * 18)) < 0.25
        rim = (1 - np.clip(np.sum(n * v, -1), 0, 1)) ** 2.5
        sss = colv * (0.35 + 0.9 * t)[:, None] * 1.4 + (colv * 0.5 + 0.5) * veins[:, None] * 0.9
        return dict(albedo=colv * 0.12, metal=0, rough=0.3, emit=sss * (0.22 + 0.8 * rim)[:, None])
    return scene([(body, mbody), (small, glow(colv * 1.1, 1.0)), (stalk, rock((0.15, 0.13, 0.09)))], glow_=0.7)


def organic(seed, col=(0.32, 0.45, 0.12)):
    """Biomass: glossy lumps."""
    R = rng(seed)
    blobs = [(tuple(R.uniform(-0.45, 0.45, 3) * c(1, 0.5, 1)), R.uniform(0.25, 0.4)) for _ in range(6)]

    def f(P):
        d = None
        for p, r in blobs:
            v = sphere(P - c(*p), r)
            d = v if d is None else smin(d, v, 0.15)
        return d - 0.03 * fbm(P * 7, 3)
    m = crystal(col, metal_=0.0, rough=0.25, emit=tuple(c(*col) * 0.25))
    return scene([(f, m)])


def containment(seed, core=(0.4, 0.8, 2.0), dark=False, swirl=6.0):
    """A sealed capsule: steel end caps, rails, a glass sleeve and an energetic core."""
    M = rot('z', -14) @ rot('x', 8)

    def caps(P):
        Q = xf(P, M)
        a = cyl(Q - c(0, 0.55, 0), 0.36, 0.1, 0.03)
        b = cyl(Q + c(0, 0.55, 0), 0.36, 0.1, 0.03)
        ring = cyl(Q - c(0, 0.68, 0), 0.16, 0.05, 0.02)
        rails = None
        for i in range(4):
            ang = np.radians(i * 90 + 45)
            v = cyl(Q - c(0.33 * np.cos(ang), 0, 0.33 * np.sin(ang)), 0.03, 0.5, 0.01)
            rails = v if rails is None else np.minimum(rails, v)
        return np.minimum.reduce([a, b, ring, rails])

    def core_f(P):
        Q = xf(P, M)
        return sphere(Q * c(1, 0.6, 1), 0.2) / 0.6 + 0.03 * fbm(Q * 5, 2)
    corev = c(*core)

    def mcore(p, n, v):
        t = fbm(xf(p, M) * swirl + 1.5, 4)
        rim = 1 - np.clip(np.sum(n * v, -1), 0, 1)
        if dark:
            e = corev * (rim ** 2 * 1.6 + 0.1 * t)[:, None]
        else:
            e = corev * (0.5 + 1.2 * t)[:, None] + c(1, 1, 1) * np.clip((t - 0.55) * 3, 0, 1)[:, None] ** 2
        return dict(albedo=c(0.01, 0.01, 0.01), metal=0, rough=0.2, emit=e * 0.7)
    return scene([(caps, metal(STEEL, 0.28)), (core_f, mcore)], cam=(0, 0.7, 3.5), glow_=1.3,
                 overlay=(lambda P: cyl(xf(P, M), 0.3, 0.46, 0.02), dict(tint=tuple(0.75 + 0.25 * c(*core) / max(core)))))

# ======================================================================== refined materials


def ingots(seed, col=(0.56, 0.57, 0.6), rough=0.22, metal_=1.0, shape='trapezoid', count=3, grain=0.12):
    R = rng(seed)

    def ingot(Q):
        if shape == 'block':
            return box(Q, (0.5, 0.16, 0.26), 0.03)
        if shape == 'bar':
            return cyl(along_x(Q), 0.12, 0.6, 0.03)
        w = 0.62 - 0.08 * (Q[:, 1] + 0.14) / 0.28
        q = Q.copy()
        q[:, 0] = Q[:, 0] / np.maximum(w, 0.3) * 0.62
        return box(q, (0.62, 0.14, 0.24), 0.035) * 0.9

    poses = [((0.0, -0.36, 0.22), rot('y', 8)), ((-0.08, -0.36, -0.32), rot('y', -4)), ((0.05, -0.06, -0.05), rot('y', -22))]
    if shape == 'bar':
        poses = [((0, -0.3, z), rot('y', R.uniform(-6, 6))) for z in (-0.3, 0, 0.3)] + [((0, -0.08, -0.15), rot('y', 4)), ((0, -0.08, 0.15), rot('y', -4))]
    poses = poses[:max(count, 1) + (2 if shape == 'bar' else 0)]

    def f(P):
        return union(*[(lambda Q, t=t, M=M: ingot(xf(Q, M, t))) for t, M in poses])(P)
    if metal_ > 0.5:
        m = metal(col, rough, grain=grain, brush=(4, 220, 220))
    else:
        m = paint(col, rough, grain=grain, metal_=metal_)
    return scene([(f, m)], cam=(0.3, 1.3, 3.0))


def sheets(seed, col=(0.85, 0.85, 0.8), edge=(0.3, 0.6, 0.9), rough=0.35, n=5):
    R = rng(seed)
    offs = [(R.uniform(-0.05, 0.05), i * 0.09, R.uniform(-0.05, 0.05), R.uniform(-8, 8)) for i in range(n)]

    def f(P):
        return union(*[(lambda Q, o=o: box(xf(Q, rot('y', o[3]), (o[0], o[1] - 0.25, o[2])), (0.62, 0.035, 0.45), 0.012)) for o in offs])(P)
    ec = c(*edge)
    cc = c(*col)

    def m(p, n, v):
        side = np.abs(n[:, 1]) < 0.5
        t = fbm(p * 20, 2)
        weave = (np.sin(p[:, 0] * 70) * np.sin(p[:, 2] * 70) > 0) * 0.08
        return dict(albedo=np.where(side[:, None], ec, cc * (0.92 + 0.1 * t - weave)[:, None]), metal=0.0, rough=rough)
    return scene([(f, m)], cam=(0.3, 1.5, 3.0))


def wafer(seed, col=(0.12, 0.14, 0.2)):
    def disc(P):
        return cyl(xf(P, rot('x', -12), (0, -0.2, 0)), 0.75, 0.02, 0.01)

    def stand(P):
        return box(P - c(0, -0.33, 0.2), (0.5, 0.08, 0.12), 0.03)

    def m(p, n, v):
        Q = xf(p, rot('x', -12), (0, -0.2, 0))
        g = (np.abs(np.sin(Q[:, 0] * 30)) < 0.12) | (np.abs(np.sin(Q[:, 2] * 30)) < 0.12)
        irid = 0.5 + 0.5 * np.sin(np.stack([Q[:, 0] * 4 + k * 2.1 for k in range(3)], -1) + Q[:, 2:3] * 3)
        alb = c(*col) * 0.6 + irid * 0.18
        return dict(albedo=np.where(g[:, None], c(0.5, 0.5, 0.55), alb), metal=0.9, rough=0.08)
    return scene([(disc, m), (stand, paint((0.1, 0.1, 0.11), 0.5))], cam=(0, 1.4, 3.2))


def chunks(seed, col=(0.3, 0.3, 0.32), metal_=0.3, rough=0.4, n=7):
    R = rng(seed)
    pieces = []
    for i in range(n):
        a = R.uniform(0, 2 * np.pi)
        r = 0 if i == 0 else R.uniform(0.25, 0.55)
        pieces.append(((r * np.cos(a), -0.3 + (0.15 if i == 0 else 0), r * np.sin(a)), R.uniform(0.18, 0.3) * (1.5 if i == 0 else 1),
                       rot('x', R.uniform(0, 90)) @ rot('y', R.uniform(0, 90))))
    nsr = [tuple(np.array(a) + R.normal(scale=0.35, size=3)) for a in
           ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1), (1, 1, 1), (-1, 1, -1), (1, -1, -1), (-1, -1, 1))]

    def f(P):
        return union(*[(lambda Q, p=p, s=s, M=M: planes(xf(Q, M, p) / s, nsr, [0.7] * 10) * s) for p, s, M in pieces])(P)
    return scene([(f, crystal(col, metal_=metal_, rough=rough))], cam=(0, 1.3, 3.4))


def roll(seed, col=(0.12, 0.12, 0.13), sheen=(0.4, 0.45, 0.5)):
    M = rot('y', 30)

    def f(P):
        Q = along_z(xf(P, M, (0, -0.1, 0)))
        r = cyl(Q, 0.42, 0.62, 0.03)
        tail = box(xf(P, M, (0.0, -0.48, 0.0)) - c(0.0, 0, 0.55), (0.55, 0.015, 0.3), 0.01)
        return np.minimum(r, tail)

    def core(P):
        Q = along_z(xf(P, M, (0, -0.1, 0)))
        return cyl(Q, 0.12, 0.68, 0.02)

    def m(p, n, v):
        Q = xf(p, M)
        w = (np.sin(Q[:, 0] * 90) * np.sin(Q[:, 1] * 90 + Q[:, 2] * 90) > 0)
        return dict(albedo=np.where(w[:, None], c(*col), c(*sheen) * 0.6), metal=0.6, rough=np.where(w, 0.3, 0.18))
    return scene([(f, m), (core, metal(STEEL, 0.3))], cam=(0, 1.1, 3.3))


def lattice(seed, col=(0.6, 0.62, 0.7), node=(0.6, 1.2, 2.4)):
    M = rot('y', 35) @ rot('x', 25)

    def rods(P):
        Q = xf(P, M)
        q = Q - 0.3 * np.clip(np.round(Q / 0.3), -1, 1)
        inside = box(Q, (0.42, 0.42, 0.42))
        a = np.hypot(q[:, 1], q[:, 2]) - 0.025
        b = np.hypot(q[:, 0], q[:, 2]) - 0.025
        cc = np.hypot(q[:, 0], q[:, 1]) - 0.025
        return np.maximum(np.minimum.reduce([a, b, cc]), inside)

    def nodes(P):
        Q = xf(P, M)
        q = Q - 0.3 * np.clip(np.round(Q / 0.3), -1, 1)
        return np.maximum(np.linalg.norm(q, axis=-1) - 0.06, box(Q, (0.4, 0.4, 0.4)))
    return scene([(rods, metal(col, 0.2)), (nodes, glow(node, 1.2))], glow_=1.2)


def barrel(seed, col=(0.6, 0.15, 0.1), band=(0.85, 0.75, 0.2), drip=None):
    R = rng(seed)
    M = rot('z', R.uniform(-6, 6))

    def f(P):
        Q = xf(P, M)
        b = cyl(Q, 0.42, 0.6, 0.04)
        ribs = np.minimum(cyl(Q - c(0, 0.22, 0), 0.435, 0.025), cyl(Q + c(0, 0.22, 0), 0.435, 0.025))
        rim = torus(Q - c(0, 0.6, 0), 0.38, 0.025)
        bung = cyl(Q - c(0.2, 0.6, 0.1), 0.06, 0.03)
        return np.minimum.reduce([b, ribs, rim, bung])
    cc, bb = c(*col), c(*band)

    def m(p, n, v):
        Q = xf(p, M)
        t = fbm(p * 10, 3)
        lab = (np.abs(Q[:, 1]) < 0.1)
        alb = np.where(lab[:, None], bb, cc) * (0.8 + 0.3 * t)[:, None]
        rust = fbm(p * 5 + 4, 3) > 0.62
        alb = np.where(rust[:, None], c(0.25, 0.1, 0.04), alb)
        out = dict(albedo=alb, metal=0.3, rough=np.where(rust, 0.8, 0.35))
        if drip is not None:
            gl = (fbm(c(1, 0.2, 1) * p * 8, 2) > 0.6) & (Q[:, 1] > 0.3)
            out['emit'] = gl[:, None] * c(*drip)
        return out
    return scene([(f, m)], cam=(0, 1.0, 3.4))


def tank(seed, band=(0.05, 0.25, 0.75), body=(0.82, 0.83, 0.85), frost=False, valve=BRASS):
    def tank_f(P):
        Q = P - c(0, -0.15, 0)
        shoulder = sphere((Q - c(0, 0.22, 0)) * c(1, 1.35, 1), 0.46) / 1.35
        base = sphere((Q + c(0, 0.22, 0)) * c(1, 1.8, 1), 0.46) / 1.8
        d = smin(smin(cyl(Q, 0.46, 0.25), shoulder, 0.05), base, 0.05)
        return np.maximum(d, cyl(Q, 0.5, 0.74))

    def band_f(P):
        return cyl(P - c(0, 0.03, 0), 0.465, 0.09, 0.005)

    def neck(P):
        Q = P - c(0, 0.62, 0)
        return np.minimum(cyl(Q, 0.11, 0.1, 0.02), cyl(Q + c(0, 0.08, 0), 0.16, 0.025, 0.01))

    def valve_f(P):
        Q = P - c(0, 0.8, 0)
        b = box(Q, (0.1, 0.1, 0.1), 0.02)
        out = cyl(along_x(Q - c(0.14, -0.02, 0)), 0.04, 0.08, 0.01)
        wheel = torus(Q - c(0, 0.16, 0), 0.13, 0.022)
        spokes = np.minimum(box(Q - c(0, 0.16, 0), (0.13, 0.012, 0.016)), box(Q - c(0, 0.16, 0), (0.016, 0.012, 0.13)))
        stem = cyl(Q - c(0, 0.1, 0), 0.025, 0.07)
        return np.minimum.reduce([b, out, wheel, spokes, stem])
    bodyv = c(*body)

    def mtank(p, n, v):
        t = vnoise(p * c(3, 70, 3))
        f = fbm(p * 9, 4)
        alb = bodyv * (0.9 + 0.1 * t)[:, None]
        if frost:
            fr = f > 0.55
            return dict(albedo=np.where(fr[:, None], c(0.85, 0.92, 1.0), alb), metal=0.0, rough=np.where(fr, 0.75, 0.2))
        return dict(albedo=alb, metal=0.0, rough=0.18 + 0.25 * (f > 0.6))
    return scene([(tank_f, mtank), (band_f, paint(band, 0.25)), (neck, metal(STEEL, 0.3)), (valve_f, metal(valve, 0.25))],
                 cam=(0, 0.75, 3.5))


def crate(seed, col=(0.75, 0.45, 0.1), stripe=(0.1, 0.1, 0.1), size=(0.7, 0.42, 0.45), light=None, extra=None):
    """A cargo container: ribbed walls, corner castings, a coloured band; `light` a glowing
    status strip, `extra` another part [(sdf, material)]."""
    R = rng(seed)
    M = rot('y', 25 + R.uniform(-10, 10))
    sx, sy, sz = size

    def body(P):
        Q = xf(P, M)
        b = box(Q, (sx, sy, sz), 0.02)
        rib = np.abs(np.sin(Q[:, 0] * 40)) * 0.008
        return b + np.where(np.abs(Q[:, 2]) > sz - 0.03, rib, 0)

    def corners(P):
        Q = np.abs(xf(P, M)) - c(sx, sy, sz)
        return box(Q, (0.06, 0.06, 0.06), 0.01)
    cc, ss = c(*col), c(*stripe)

    def m(p, n, v):
        Q = xf(p, M)
        t = fbm(p * 12, 3)
        st = np.abs(Q[:, 1] - sy * 0.45) < sy * 0.12
        alb = np.where(st[:, None], ss, cc) * (0.8 + 0.3 * t)[:, None]
        scuff = fbm(p * 7 + 2, 3) > 0.66
        alb = np.where(scuff[:, None], c(0.3, 0.3, 0.3), alb)
        out = dict(albedo=alb, metal=np.where(scuff, 1.0, 0.1), rough=np.where(scuff, 0.35, 0.5))
        if light is not None:
            lt = (np.abs(Q[:, 1] + sy * 0.4) < 0.025) & (np.abs(Q[:, 0]) < sx * 0.6) & (Q[:, 2] > sz - 0.01)
            out['emit'] = lt[:, None] * c(*light)
        return out
    parts = [(body, m), (corners, metal(GUNMETAL, 0.35))]
    if extra:
        parts += [(lambda P, f=f: f(xf(P, M)), mm) for f, mm in extra]
    return scene(parts, cam=(0, 1.2, 3.4))


def scrap(seed, col=(0.4, 0.42, 0.45), rust=(0.35, 0.15, 0.06)):
    R = rng(seed)
    plates = [((R.uniform(-0.35, 0.35), -0.35 + i * 0.08, R.uniform(-0.3, 0.3)),
               rot('x', R.uniform(-30, 30)) @ rot('y', R.uniform(0, 180)) @ rot('z', R.uniform(-30, 30)),
               (R.uniform(0.25, 0.45), 0.025, R.uniform(0.15, 0.3)), R.uniform(2, 5)) for i in range(7)]

    def f(P):
        def plate(Q, t, M, s, k):
            q = xf(Q, M, t)
            q[:, 1] = q[:, 1] - 0.08 * np.sin(q[:, 0] * k)
            return box(q, s, 0.01) * 0.8
        return union(*[(lambda Q, a=a: plate(Q, *a)) for a in plates])(P)
    cc, rr = c(*col), c(*rust)

    def m(p, n, v):
        t = fbm(p * 8, 4)
        ru = t > 0.55
        return dict(albedo=np.where(ru[:, None], rr * (0.6 + 0.6 * t)[:, None], cc), metal=np.where(ru, 0.0, 1.0), rough=np.where(ru, 0.85, 0.3))
    return scene([(f, m)], cam=(0, 1.3, 3.4))

# ======================================================================== components & data


def board(seed, pcb=(0.14, 0.05, 0.22), die=(1.3, 0.4, 2.4), chip=(0.035, 0.035, 0.04), broken=False):
    M = rot('y', 30) @ rot('z', 6 if broken else 0)

    def board_f(P):
        Q = xf(P, M, (0, -0.32, 0))
        d = box(Q, (0.68, 0.035, 0.68), 0.01)
        if broken:
            d = np.maximum(d, -(Q @ norm(c(1, 0, 0.6)) - 0.45))
        return d

    def chip_f(P):
        return box(xf(P, M, (0, -0.32, 0)) - c(0, 0.09, 0), (0.36, 0.055, 0.36), 0.015)

    def pins(P):
        Q = xf(P, M, (0, -0.32, 0))
        q = Q.copy()
        q[:, 0] = Q[:, 0] - 0.09 * np.clip(np.round(Q[:, 0] / 0.09), -3, 3)
        q[:, 2] = Q[:, 2] - 0.09 * np.clip(np.round(Q[:, 2] / 0.09), -3, 3)
        a = box(np.stack([q[:, 0], Q[:, 1] - 0.05, np.abs(Q[:, 2]) - 0.42], -1), (0.018, 0.012, 0.07), 0.004)
        b = box(np.stack([np.abs(Q[:, 0]) - 0.42, Q[:, 1] - 0.05, q[:, 2]], -1), (0.07, 0.012, 0.018), 0.004)
        return np.minimum(a, b)

    def die_f(P):
        return box(xf(P, M, (0, -0.32, 0)) - c(0, 0.15, 0), (0.15, 0.012, 0.15), 0.005)
    pc = c(*pcb)

    def mboard(p, n, v):
        Q = xf(p, M, (0, -0.32, 0))
        tx = (np.abs(np.sin(Q[:, 0] * 40)) < 0.12) & (np.sin(Q[:, 2] * 7 + np.floor(Q[:, 0] * 6)) > 0.2)
        tz = (np.abs(np.sin(Q[:, 2] * 40)) < 0.12) & (np.sin(Q[:, 0] * 7 + np.floor(Q[:, 2] * 6)) > 0.4)
        tr = (tx | tz) & (n[:, 1] > 0.5)
        return dict(albedo=np.where(tr[:, None], c(*GOLD) * 0.95, pc), metal=np.where(tr, 1.0, 0.0), rough=np.where(tr, 0.25, 0.3))
    dv = c(*die)

    def mdie(p, n, v):
        Q = xf(p, M, (0, -0.32, 0))
        grid = (np.abs(np.sin(Q[:, 0] * 120)) > 0.85) | (np.abs(np.sin(Q[:, 2] * 120)) > 0.85)
        k = 0.15 if broken else 1.0
        return dict(albedo=dv * 0.05, metal=0, rough=0.1, emit=dv * (0.6 + 0.8 * grid)[:, None] * k)
    return scene([(board_f, mboard), (chip_f, paint(chip, 0.45)), (pins, metal(GOLD, 0.2)), (die_f, mdie)], cam=(0, 1.55, 2.7), glow_=1.3)


def cell(seed, core=(1.3, 0.75, 0.08), caps=(0.5, 0.52, 0.56), sleeve=(1.0, 0.92, 0.7), slim=1.0):
    M = rot('z', -18) @ rot('x', 10)

    def caps_f(P):
        Q = xf(P, M) / c(slim, 1, slim)
        top = cyl(Q - c(0, 0.5, 0), 0.3, 0.12, 0.04)
        bot = cyl(Q + c(0, 0.5, 0), 0.3, 0.12, 0.04)
        term = cyl(Q - c(0, 0.66, 0), 0.11, 0.06, 0.02)
        ribs = np.maximum(cyl(Q - c(0, 0.5, 0), 0.315, 0.1), np.abs(np.sin(Q[:, 1] * 70)) - 0.4)
        rails = None
        for i in range(3):
            ang = np.radians(i * 120 + 30)
            v = cyl(Q - c(0.27 * np.cos(ang), 0, 0.27 * np.sin(ang)), 0.03, 0.42, 0.01)
            rails = v if rails is None else np.minimum(rails, v)
        return np.minimum.reduce([top, bot, term, rails, np.maximum(ribs, top - 0.02)]) * slim

    def core_f(P):
        return cyl(xf(P, M) / c(slim, 1, slim), 0.15, 0.4, 0.02) * slim
    cv = c(*core)

    def mcore(p, n, v):
        t = fbm(xf(p, M) * 9 + 2, 3)
        rim = 1 - np.clip(np.sum(n * v, -1), 0, 1)
        e = cv * (0.5 + 0.9 * t)[:, None] + (cv * 0.5 + 0.4) * ((1 - rim) ** 4)[:, None] * 0.5
        return dict(albedo=c(0, 0, 0), emit=e)
    return scene([(caps_f, metal(caps, 0.3, brush=(60, 3, 60))), (core_f, mcore)], cam=(0, 0.6, 3.3), glow_=1.3,
                 overlay=(lambda P: cyl(xf(P, M) / c(slim, 1, slim), 0.25, 0.4, 0.01) * slim, dict(tint=sleeve)))


def vials(seed, liquid=(1.6, 0.15, 0.2)):
    def rack(P):
        Q = P - c(0, -0.35, 0)
        base = box(Q, (0.62, 0.08, 0.22), 0.03)
        holes = None
        for x in (-0.38, 0, 0.38):
            v = cyl(Q - c(x, 0.05, 0), 0.13, 0.12)
            holes = v if holes is None else np.minimum(holes, v)
        return np.maximum(base, -holes)

    def caps(P):
        return union(*[(lambda Q, x=x: cyl(Q - c(x, 0.42, 0), 0.115, 0.06, 0.02)) for x in (-0.38, 0, 0.38)])(P)

    def liq(P):
        return union(*[(lambda Q, x=x: cyl(Q - c(x, -0.02, 0), 0.085, 0.3, 0.06)) for x in (-0.38, 0, 0.38)])(P)

    def tubes(P):
        return union(*[(lambda Q, x=x: cyl(Q - c(x, 0.02, 0), 0.105, 0.38, 0.08)) for x in (-0.38, 0, 0.38)])(P)
    return scene([(rack, paint((0.15, 0.15, 0.17), 0.4)), (caps, metal(STEEL, 0.25)), (liq, glow(liquid, 0.8))],
                 cam=(0, 0.9, 3.4), glow_=1.0, overlay=(tubes, dict(tint=(0.95, 0.95, 1.0))))


def coil(seed, wire=COPPER, flange=STEEL):
    Mi = rot('x', -15) @ rot('y', 30) @ rot('z', 90)

    def winding(P):
        Q = xf(P, Mi)
        r = np.hypot(Q[:, 0], Q[:, 2])
        ripple = 0.018 * np.abs(np.sin(Q[:, 1] * 62))
        return np.maximum(np.abs(r - 0.42) - 0.13, np.abs(Q[:, 1]) - 0.55) - ripple * 0.5 + 0.009

    def flange_f(P):
        Q = xf(P, Mi)
        a = cyl(Q - c(0, 0.6, 0), 0.62, 0.05, 0.015)
        b = cyl(Q + c(0, 0.6, 0), 0.62, 0.05, 0.015)
        bore = cyl(Q, 0.26, 0.8)
        core = cyl(Q, 0.3, 0.66, 0.01)
        bolts = None
        for i in range(6):
            ang = np.radians(i * 60)
            for s in (0.66, -0.66):
                v = cyl(Q - c(0.52 * np.cos(ang), s, 0.52 * np.sin(ang)), 0.035, 0.02, 0.008)
                bolts = v if bolts is None else np.minimum(bolts, v)
        return np.minimum(np.maximum(np.minimum.reduce([a, b, core]), -bore), bolts)
    wv = c(*wire)

    def mw(p, n, v):
        t = vnoise(xf(p, Mi) * c(2, 120, 2))
        fr = fbm(p * 9, 4) > 0.74
        alb = np.where(fr[:, None], c(0.8, 0.88, 0.95), wv * (0.85 + 0.2 * t)[:, None])
        return dict(albedo=alb, metal=np.where(fr, 0.0, 1.0), rough=np.where(fr, 0.7, 0.18))
    return scene([(winding, mw), (flange_f, metal(flange, 0.32))], cam=(0, 0.9, 4.1))


def reactor(seed, core=(0.25, 0.55, 1.6), cage=STEEL, ring=True):
    def plasma(P):
        return sphere(P, 0.28 + 0.04 * fbm(P * 6, 3))

    def cage_f(P):
        a = torus(P @ rot('x', 90).T, 0.5, 0.035)
        b = torus(P @ (rot('y', 90) @ rot('x', 90)).T, 0.5, 0.035)
        parts = [a, b]
        if ring:
            Qr = P @ rot('x', 18).T @ rot('z', -12).T
            parts.append(torus(Qr, 0.82, 0.08))
            for i in range(4):
                Q = (P @ rot('x', 18).T) @ rot('y', -i * 90 - 45).T
                parts.append(box(Q - c(0.66, 0, 0), (0.17, 0.025, 0.04), 0.01))
        return np.minimum.reduce(parts)
    cv = c(*core)

    def mplasma(p, n, v):
        t = fbm(p * 7 + 1.5, 4)
        e = cv * (0.6 + 1.5 * t)[:, None] + (cv * 0.4 + 1.0) * np.clip((t - 0.35) * 3, 0, 1)[:, None] ** 2
        return dict(albedo=c(0, 0, 0), rough=0.5, emit=e * 0.65)
    return scene([(plasma, mplasma), (cage_f, metal(cage, 0.28))], cam=(0, 0.7, 3.4), glow_=1.5,
                 overlay=(lambda P: sphere(P, 0.48), dict(tint=(0.7, 0.85, 1.0))))


def drive(seed, core=(0.4, 0.9, 2.2), housing=GUNMETAL, accent=STEEL, spokes=6):
    """A drive core: a heavy ring housing round a glowing inner ring, on a block."""
    M = rot('x', 62) @ rot('z', 20)

    def housing_f(P):
        Q = xf(P, M)
        r = np.hypot(Q[:, 0], Q[:, 2])
        ring = np.maximum(np.abs(r - 0.6) - 0.14, np.abs(Q[:, 1]) - 0.16)
        ring = smin(ring, box(Q, (0.06, 0.12, 0.6), 0.02), 0.02) if spokes else ring
        hub = cyl(Q, 0.16, 0.2, 0.04)
        return np.minimum(ring - 0.01, hub)

    def accent_f(P):
        Q = xf(P, M)
        a = np.arctan2(Q[:, 2], Q[:, 0])
        k = 2 * np.pi / max(spokes, 1)
        aa = a - k * np.round(a / k)
        r = np.hypot(Q[:, 0], Q[:, 2])
        q = np.stack([r * np.cos(aa) - 0.6, Q[:, 1], r * np.sin(aa)], -1)
        return box(q, (0.16, 0.19, 0.04), 0.01)

    def inner(P):
        Q = xf(P, M)
        return torus(Q, 0.42, 0.05)
    return scene([(housing_f, metal(housing, 0.32)), (accent_f, metal(accent, 0.25)), (inner, glow(core, 1.3))],
                 cam=(0, 0.9, 3.5), glow_=1.4)


def shard(seed, col=(0.03, 0.025, 0.04), glyph=(2.2, 0.35, 1.4), tall=1.0):
    R = rng(seed)
    M = rot('y', 28 + R.uniform(-15, 15)) @ rot('z', 8)
    ns = [(1, 0.1, 0.2), (-1, 0.15, 0.1), (0.3, 0.05, 1), (-0.2, 0.1, -1), (0.4, 1, 0.1), (-0.5, 0.9, -0.3), (0.2, -1, 0), (0.8, 0.2, -0.7), (-0.7, 0.2, 0.8)]
    ds = [0.25, 0.27, 0.2, 0.21, 0.72 * tall, 0.68 * tall, 0.7, 0.3, 0.29]

    def f(P):
        return planes(xf(P, M), ns, ds) - 0.006
    gv = c(*glyph)

    def m(p, n, v):
        Q = xf(p, M)
        u = Q[:, 1] * 9
        w = (Q[:, 0] + Q[:, 2]) * 9
        r = np.modf(np.abs(np.sin((np.floor(u) * 7.1 + np.floor(w) * 3.3 + seed) * 91.3) * 43758.5))[0]
        fu, fw = u - np.floor(u), w - np.floor(w)
        stroke = ((np.abs(fu - 0.5) < 0.07) & (r > 0.3)) | ((np.abs(fw - 0.5) < 0.07) & (r > 0.6)) | ((np.abs(fu - fw) < 0.08) & (r < 0.25))
        g = stroke & (np.abs(fu - 0.5) < 0.38) & (np.abs(fw - 0.5) < 0.38) & (np.abs(Q[:, 1]) < 0.5)
        t = fbm(p * 7, 4)
        return dict(albedo=c(*col) * (0.7 + 0.6 * t)[:, None], metal=0.0, rough=0.07 + 0.1 * t,
                    emit=g[:, None] * gv * (0.7 + 0.6 * t)[:, None])
    return scene([(f, m)], glow_=1.2)


def entangler(seed, a=(0.5, 1.0, 2.4), b=(2.0, 0.6, 2.2)):
    def ra(P):
        return torus((P - c(-0.25, 0, 0)) @ rot('x', 70).T, 0.42, 0.04)

    def rb(P):
        return torus((P - c(0.25, 0, 0)) @ rot('z', 70).T @ rot('x', 10).T, 0.42, 0.04)

    def sa(P):
        return sphere(P - c(-0.25, 0, 0), 0.16)

    def sb(P):
        return sphere(P - c(0.25, 0, 0), 0.16)
    return scene([(union(ra, rb), metal(STEEL, 0.2)), (sa, glow(a, 1.1)), (sb, glow(b, 1.1))], glow_=1.4)


def blackbox(seed, col=(0.95, 0.42, 0.05)):
    M = rot('y', 30)

    def f(P):
        Q = xf(P, M)
        b = box(Q, (0.5, 0.32, 0.32), 0.05)
        handle = np.maximum(torus(along_z(Q - c(0, 0.36, 0)), 0.16, 0.03), -(Q[:, 1] - 0.36))
        return np.minimum(b, handle)

    def ribs(P):
        Q = xf(P, M)
        return np.minimum(box(Q - c(0.3, 0, 0), (0.035, 0.34, 0.34), 0.01), box(Q + c(0.3, 0, 0), (0.035, 0.34, 0.34), 0.01))
    cv = c(*col)

    def m(p, n, v):
        Q = xf(p, M)
        st = (np.sin((Q[:, 0] + Q[:, 1]) * 22) > 0.4) & (np.abs(Q[:, 1]) < 0.1)
        t = fbm(p * 10, 3)
        return dict(albedo=np.where(st[:, None], c(0.95, 0.95, 0.9), cv) * (0.8 + 0.3 * t)[:, None], metal=0.0, rough=0.45)
    return scene([(f, m), (ribs, metal(GUNMETAL, 0.35))])


def fragment(seed, core=(2.0, 0.9, 0.3)):
    R = rng(seed)
    cuts = [norm(R.normal(size=3)) for _ in range(6)]

    def f(P):
        d = sphere(P, 0.55) - 0.03 * fbm(P * 6, 2)
        for k, n in enumerate(cuts[:4]):
            d = np.maximum(d, P @ n - (0.3 + 0.1 * k))
        return d

    def m(p, n, v):
        crack = np.abs(np.sin(fbm(p * 4, 3) * 20)) < 0.12
        t = fbm(p * 8, 3)
        flat = np.max(np.stack([np.abs(n @ cc) for cc in cuts[:4]], -1), -1) > 0.97
        e = c(*core) * ((crack * 1.0 + flat * 0.9) * (0.6 + 0.6 * t))[:, None]
        return dict(albedo=c(0.08, 0.07, 0.07), metal=0.6, rough=0.35, emit=e)
    return scene([(f, m)], glow_=1.3)


def truss(seed, col=STEEL, accent=(0.85, 0.5, 0.1), length=0.75):
    M = rot('y', 32) @ rot('x', 12)

    def f(P):
        Q = xf(P, M)
        q = Q.copy()
        q[:, 0] = Q[:, 0] - 0.25 * np.clip(np.round(Q[:, 0] / 0.25), -3, 3)
        chord = None
        for y in (-0.18, 0.18):
            for z in (-0.18, 0.18):
                v = cyl(along_x(Q - c(0, y, z)), 0.035, length + 0.04, 0.01)
                chord = v if chord is None else np.minimum(chord, v)
        diag = box(np.stack([q[:, 0] - q[:, 1] * 0.7, q[:, 1], np.abs(q[:, 2]) - 0.18], -1), (0.018, 0.2, 0.018))
        diag2 = box(np.stack([q[:, 0] - q[:, 2] * 0.7, np.abs(q[:, 1]) - 0.18, q[:, 2]], -1), (0.018, 0.018, 0.2))
        ring = np.maximum(box(q, (0.02, 0.21, 0.21)), -box(q, (0.03, 0.16, 0.16)))
        return np.maximum(np.minimum.reduce([chord, diag, diag2, ring]), np.abs(Q[:, 0]) - length - 0.04)

    def ends(P):
        Q = np.abs(xf(P, M)) - c(length, 0, 0)
        return box(Q, (0.04, 0.24, 0.24), 0.02)
    return scene([(f, metal(col, 0.3)), (ends, paint(accent, 0.4))], cam=(0, 1.1, 3.6))


def plates(seed, col=(0.35, 0.37, 0.4), accent=None, hexes=True, n=3):
    R = rng(seed)
    offs = [(R.uniform(-0.12, 0.12), -0.3 + i * 0.13, R.uniform(-0.12, 0.12), R.uniform(-15, 15)) for i in range(n)]

    def plate(Q):
        if hexes:
            ns = [(np.cos(a), 0, np.sin(a)) for a in np.radians(np.arange(6) * 60)]
            return np.maximum(planes(Q, ns + [(0, 1, 0), (0, -1, 0)], [0.55] * 6 + [0.05, 0.05]), -0.0) - 0.012
        return box(Q, (0.62, 0.05, 0.44), 0.02)

    def f(P):
        return union(*[(lambda Q, o=o: plate(xf(Q, rot('y', o[3]), o[:3]))) for o in offs])(P)

    def bolts(P):
        o = offs[-1]
        Q = xf(P, rot('y', o[3]), o[:3])
        r = 0.4 if hexes else 0.5
        bs = [cyl(Q - c(r * np.cos(a), 0.055, r * np.sin(a) * (1 if hexes else 0.7)), 0.035, 0.02, 0.008) for a in np.radians(np.arange(6) * 60 + 30)]
        return np.minimum.reduce(bs)
    cv = c(*col)
    av = c(*accent) if accent is not None else None

    def m(p, n, v):
        t = fbm(p * 10, 4)
        alb = cv * (0.75 + 0.4 * t)[:, None]
        if av is not None:
            o = offs[-1]
            Q = xf(p, rot('y', o[3]), o[:3])
            stripe = (np.abs(Q[:, 0] + Q[:, 2] * 0.3) < 0.08) & (n[:, 1] > 0.6) & (Q[:, 1] > 0.02)
            alb = np.where(stripe[:, None], av, alb)
        scratch = vnoise(p * c(60, 3, 6)) > 0.8
        return dict(albedo=np.where(scratch[:, None], c(0.7, 0.7, 0.72), alb), metal=np.where(scratch, 1.0, 0.45), rough=np.where(scratch, 0.2, 0.42))
    return scene([(f, m), (bolts, metal(STEEL, 0.25))], cam=(0, 1.6, 3.2))


def keel(seed, col=(0.33, 0.35, 0.38), accent=(0.85, 0.3, 0.05)):
    M = rot('y', 30)

    def f(P):
        Q = xf(P, M)
        w = 0.25 - 0.08 * np.clip(Q[:, 1], -1, 1)
        beam = box(Q / c(1, 1, 1), (0.85, 0.2, 0.2), 0.03)
        beam = np.maximum(beam, np.abs(Q[:, 2]) - w)
        ridge = box(Q - c(0, 0.24, 0), (0.8, 0.05, 0.06), 0.02)
        fins = np.maximum(box(Q + c(0, 0.05, 0), (0.86, 0.17, 0.28), 0.02), np.abs(Q[:, 0] - 0.2 * np.round(Q[:, 0] / 0.2)) - 0.025)
        return np.minimum.reduce([beam, ridge, fins])
    cv, av = c(*col), c(*accent)

    def m(p, n, v):
        Q = xf(p, M)
        t = fbm(p * 12, 3)
        st = (np.abs(Q[:, 0] + 0.6) < 0.05)
        return dict(albedo=np.where(st[:, None], av, cv * (0.8 + 0.3 * t)[:, None]), metal=0.85, rough=0.35)
    return scene([(f, m)], cam=(0, 1.2, 3.4))

# ======================================================================== equipment


LINE_SCHEMES = {
    # body, trim, glow
    None: ((0.09, 0.095, 0.105), STEEL, (0.4, 1.2, 2.2)),
    'bulwark': ((0.05, 0.1, 0.22), (0.75, 0.78, 0.85), (0.5, 1.2, 2.6)),
    'lance': ((0.7, 0.7, 0.68), (0.75, 0.1, 0.08), (2.4, 0.5, 0.3)),
    'vanguard': ((0.6, 0.24, 0.04), GUNMETAL, (2.4, 1.2, 0.3)),
    'reaver': ((0.25, 0.035, 0.025), (0.25, 0.22, 0.2), (2.4, 0.6, 0.2)),
    'shade': ((0.035, 0.035, 0.045), (0.2, 0.18, 0.25), (1.5, 0.4, 2.6)),
    'corsair': ((0.04, 0.16, 0.14), BRASS, (0.4, 2.2, 1.4)),
    'sovereign': ((0.75, 0.72, 0.64), GOLD, (2.2, 1.7, 0.7)),
    'blackmarket': ((0.08, 0.08, 0.09), (0.55, 0.12, 0.1), (2.4, 0.3, 0.2)),
}


def housing_mats(line, mk2):
    body, trim, gl = LINE_SCHEMES.get(line, LINE_SCHEMES[None])
    if mk2:
        trim = GOLD
    bm = paint(body, 0.35, metal_=0.4)
    tm = metal(trim, 0.24)
    return bm, tm, gl


def turret(seed, line=None, mk2=False, barrels=1, length=0.75, bore=0.07, beam=(2.4, 0.5, 0.3), heavy=False, flak=False):
    """A turret: a ring base, a rounded head, and one or more barrels ending in an emitter."""
    bm, tm, _ = housing_mats(line, mk2)
    M = rot('y', 30)
    sp = 0.12 if barrels > 1 else 0
    offs = [((i - (barrels - 1) / 2) * sp * 1.6, 0) for i in range(barrels)] if barrels <= 3 else \
        [((i % 2 - 0.5) * sp * 1.6, (i // 2 - 0.5) * sp * 1.6) for i in range(barrels)]
    hs = 1.25 if heavy else 1.0

    def base(P):
        Q = xf(P, M, (0, -0.42, 0))
        return np.minimum(cyl(Q, 0.42 * hs, 0.06, 0.02), cyl(Q - c(0, 0.08, 0), 0.32 * hs, 0.04, 0.02))

    def head(P):
        Q = xf(P, M, (-0.15, -0.12, 0))
        h = box(Q, (0.3 * hs, 0.2 * hs, 0.26 * hs), 0.09)
        h = smin(h, cyl(Q + c(0, 0.18, 0), 0.22 * hs, 0.1, 0.03), 0.05)
        return h

    def barrels_f(P):
        Q = xf(P, M, (-0.15, -0.12, 0))
        d = None
        for oy, oz in offs:
            q = Q - c(0.3 * hs + length / 2, oz, oy)
            v = cyl(along_x(q), bore * (1.6 if flak else 1), length / 2, 0.01)
            sleeve = cyl(along_x(q + c(length * 0.25, 0, 0)), bore * 1.5, length * 0.15, 0.015)
            v = np.minimum(v, sleeve)
            if not flak:
                fx = q[:, 0] - 0.06 * np.round(q[:, 0] / 0.06)
                fins = np.maximum(cyl(along_x(q - c(length * 0.1, 0, 0)), bore * 1.7, length * 0.16), np.abs(fx) - 0.012)
                v = np.minimum(v, fins)
            d = v if d is None else np.minimum(d, v)
        return d

    def tips(P):
        Q = xf(P, M, (-0.15, -0.12, 0))
        d = None
        for oy, oz in offs:
            q = Q - c(0.3 * hs + length + 0.01, oz, oy)
            v = sphere(q * c(2.2, 1, 1), bore * (1.4 if flak else 1.05)) / 2.2
            d = v if d is None else np.minimum(d, v)
        return d

    def trim_f(P):
        Q = xf(P, M, (-0.15, -0.12, 0))
        return box(Q - c(0, 0, 0.27 * hs), (0.22, 0.05, 0.02), 0.01)
    return scene([(base, metal(GUNMETAL, 0.35)), (head, bm), (barrels_f, metal(STEEL if not mk2 else (0.7, 0.68, 0.62), 0.25)),
                  (tips, glow(beam, 1.4)), (trim_f, tm)], cam=(0, 1.0, 3.6), glow_=1.4)


def rail(seed, line=None, mk2=False, beam=(0.5, 1.4, 2.6), length=0.9):
    bm, tm, _ = housing_mats(line, mk2)
    M = rot('y', 32) @ rot('z', 8)

    def body(P):
        Q = xf(P, M, (-0.3, -0.15, 0))
        return box(Q, (0.32, 0.2, 0.24), 0.06)

    def rails(P):
        Q = xf(P, M, (-0.3, -0.15, 0))
        a = box(Q - c(length / 2 + 0.2, 0.09, 0), (length / 2, 0.04, 0.08), 0.015)
        b = box(Q - c(length / 2 + 0.2, -0.09, 0), (length / 2, 0.04, 0.08), 0.015)
        return np.minimum(a, b)

    def coils(P):
        Q = xf(P, M, (-0.3, -0.15, 0))
        q = Q - c(0.35, 0, 0)
        fx = q[:, 0] - 0.16 * np.clip(np.round(q[:, 0] / 0.16), 0, int(length / 0.16) - 1)
        return box(np.stack([fx, Q[:, 1], Q[:, 2]], -1), (0.025, 0.17, 0.11), 0.01)

    def slot(P):
        Q = xf(P, M, (-0.3, -0.15, 0))
        return box(Q - c(length / 2 + 0.2, 0, 0), (length / 2, 0.02, 0.03), 0.005)
    return scene([(body, bm), (rails, metal(STEEL, 0.22)), (coils, tm), (slot, glow(beam, 1.4))], cam=(0, 1.0, 3.6), glow_=1.3)


def pod(seed, line=None, mk2=False, rows=2, cols=3, tip=(0.85, 0.12, 0.08), big=False):
    bm, tm, gl = housing_mats(line, mk2)
    M = rot('y', 58) @ rot('x', -10)
    pitch = 0.3 if big else 0.2
    sx, sy = cols * pitch / 2 + 0.06, rows * pitch / 2 + 0.06

    def body(P):
        Q = xf(P, M)
        b = box(Q, (0.42, sy, sx), 0.04)
        q = Q.copy()
        q[:, 1] = Q[:, 1] - pitch * (np.clip(np.round(Q[:, 1] / pitch - (rows - 1) / 2), -(rows - 1), 0) + (rows - 1) / 2)
        q[:, 2] = Q[:, 2] - pitch * (np.clip(np.round(Q[:, 2] / pitch - (cols - 1) / 2), -(cols - 1), 0) + (cols - 1) / 2)
        holes = cyl(along_x(q - c(0.42, 0, 0)), pitch * 0.38, 0.1)
        return np.maximum(b, -holes)

    def tips(P):
        Q = xf(P, M)
        q = Q.copy()
        q[:, 1] = Q[:, 1] - pitch * (np.clip(np.round(Q[:, 1] / pitch - (rows - 1) / 2), -(rows - 1), 0) + (rows - 1) / 2)
        q[:, 2] = Q[:, 2] - pitch * (np.clip(np.round(Q[:, 2] / pitch - (cols - 1) / 2), -(cols - 1), 0) + (cols - 1) / 2)
        return sphere((q - c(0.36, 0, 0)) * c(0.8, 1, 1), pitch * 0.3) / 1.0

    def trim_f(P):
        Q = xf(P, M)
        return box(Q + c(0.3, 0, 0), (0.04, sy + 0.02, sx + 0.02), 0.015)
    return scene([(body, bm), (tips, paint(tip, 0.3)), (trim_f, tm)], cam=(0, 1.0, 3.5))


def lance(seed, beam=(2.2, 1.0, 2.6), coils=STEEL, body=(0.035, 0.04, 0.05), stripe=(0.85, 0.3, 0.05), scale=1.0):
    M = rot('y', -18) @ rot('z', 22)

    def f(P):
        Q = xf(P, M, (0.0, -0.05, 0)) / scale
        base = box(Q + c(0.55, 0.0, 0), (0.25, 0.19, 0.22), 0.04)
        barrel = cyl(along_x(Q - c(0.35, 0, 0)), 0.075, 0.55, 0.01)
        sleeve = cyl(along_x(Q - c(0.05, 0, 0)), 0.12, 0.35, 0.02)
        muzzle = cyl(along_x(Q - c(0.86, 0, 0)), 0.12, 0.06, 0.02)
        return np.minimum.reduce([base, barrel, sleeve, muzzle]) * scale

    def fins(P):
        Q = xf(P, M, (0.0, -0.05, 0)) / scale
        fx = Q[:, 0] - 0.05
        fx = fx - 0.1 * np.round(fx / 0.1)
        d = np.maximum(cyl(along_x(Q), 0.2, 0.34), np.abs(fx) - 0.012)
        return np.maximum(d, np.abs(Q[:, 0] - 0.05) - 0.33) * scale

    def lens(P):
        Q = xf(P, M, (0.0, -0.05, 0)) / scale
        return sphere((Q - c(0.93, 0, 0)) * c(2.0, 1, 1), 0.09) / 2.0 * scale
    bv, sv = c(*body), c(*stripe)

    def mb(p, n, v):
        Q = xf(p, M, (0.0, -0.05, 0)) / scale
        paint_ = Q[:, 0] < -0.3
        alb = np.where(paint_[:, None], bv, c(0.55, 0.56, 0.6))
        alb = np.where((paint_ & (np.abs(Q[:, 2]) < 0.03))[:, None], sv, alb)
        return dict(albedo=alb, metal=np.where(paint_, 0.0, 1.0), rough=np.where(paint_, 0.35, 0.22))
    return scene([(f, mb), (fins, metal(coils, 0.22)), (lens, glow(beam, 1.2))], cam=(0, 1.0, 3.4), glow_=1.4)


def tractor(seed, line=None, mk2=False, beam=(0.4, 1.4, 2.6)):
    bm, tm, _ = housing_mats(line, mk2)
    M = rot('y', -30) @ rot('z', 20)

    def body(P):
        Q = xf(P, M)
        return smin(cyl(along_x(Q + c(0.25, 0, 0)), 0.22, 0.3, 0.05), box(Q + c(0.55, 0, 0), (0.1, 0.25, 0.25), 0.04), 0.05)

    def prongs(P):
        Q = xf(P, M)
        d = None
        for k in range(3):
            q = (Q - c(0.25, 0, 0)) @ rot('x', k * 120).T
            v = box((q - c(0.18, 0.24, 0)) @ rot('z', -25).T, (0.22, 0.035, 0.05), 0.015)
            d = v if d is None else np.minimum(d, v)
        return d

    def ring(P):
        Q = xf(P, M)
        return torus(along_x(Q - c(0.1, 0, 0)), 0.2, 0.03)

    def orb(P):
        return sphere(xf(P, M) - c(0.42, 0, 0), 0.07)
    return scene([(body, bm), (prongs, tm), (ring, glow(beam, 1.0)), (orb, glow(beam, 1.4))], glow_=1.4)


def scoop(seed, line=None, mk2=False, glow_col=(0.5, 1.6, 2.2)):
    bm, tm, _ = housing_mats(line, mk2)
    M = rot('y', -30) @ rot('z', -70)

    def funnel(P):
        Q = xf(P, M)
        r = np.hypot(Q[:, 0], Q[:, 2])
        prof = 0.12 + 0.35 * np.clip((Q[:, 1] + 0.1) / 0.6, 0, 1) ** 1.5
        shell = np.abs(r - prof) - 0.02
        return np.maximum(shell * 0.7, np.abs(Q[:, 1] - 0.2) - 0.32)

    def body(P):
        Q = xf(P, M)
        return cyl(Q + c(0, 0.3, 0), 0.16, 0.22, 0.04)

    def ribs(P):
        Q = xf(P, M)
        a = np.arctan2(Q[:, 2], Q[:, 0])
        aa = a - (np.pi / 4) * np.round(a / (np.pi / 4))
        r = np.hypot(Q[:, 0], Q[:, 2])
        q = np.stack([r * np.cos(aa), Q[:, 1], r * np.sin(aa)], -1)
        prof = 0.12 + 0.35 * np.clip((Q[:, 1] + 0.1) / 0.6, 0, 1) ** 1.5
        return np.maximum(np.maximum(np.abs(q[:, 2]) - 0.015, np.abs(q[:, 0] - prof) - 0.035), np.abs(Q[:, 1] - 0.2) - 0.32)

    def inner(P):
        Q = xf(P, M)
        return cyl(Q + c(0, 0.05, 0), 0.1, 0.03)
    return scene([(funnel, bm), (body, metal(GUNMETAL, 0.3)), (ribs, tm), (inner, glow(glow_col, 1.2))], glow_=1.2)


def collector(seed, line=None, mk2=False):
    bm, tm, _ = housing_mats(line, mk2)

    def panels(P):
        d = None
        for k in range(5):
            Q = (P - c(0, -0.2, 0)) @ rot('y', -60 + k * 30).T @ rot('x', -30).T
            v = box(Q - c(0, 0.0, 0.45), (0.13, 0.012, 0.32), 0.01)
            d = v if d is None else np.minimum(d, v)
        return d

    def hub(P):
        Q = P - c(0, -0.2, 0)
        return np.minimum(cyl(Q, 0.2, 0.12, 0.04), sphere(Q - c(0, 0.15, 0), 0.12))

    def m(p, n, v):
        cells = (np.abs(np.sin(p[:, 0] * 40)) < 0.92) & (np.abs(np.sin(p[:, 2] * 40)) < 0.92)
        top = n[:, 1] > 0.3
        alb = np.where((cells & top)[:, None], c(0.05, 0.08, 0.25), c(*GOLD) * 0.9)
        return dict(albedo=alb, metal=np.where(cells & top, 0.3, 1.0), rough=np.where(cells & top, 0.08, 0.25))
    return scene([(panels, m), (hub, bm)], cam=(0, 1.5, 3.2))


def rod(P, a, b, r):
    """A round bar from a to b."""
    ab = b - a
    t = np.clip(((P - a) @ ab) / (ab @ ab), 0, 1)[:, None]
    return sphere(P - a - t * ab, r)


def harrow(seed, line=None, mk2=False, rows=1):
    """Long hooked tines on a yoke; `rows` 2 for the pair of them."""
    bm, tm, _ = housing_mats(line, mk2)
    M = rot('y', -38) @ rot('z', 14)
    at = [0.0] if rows == 1 else [-0.17, 0.17]
    xs = [-0.42, -0.21, 0.0, 0.21, 0.42]

    def body(P):
        Q = xf(P, M)
        return smin(cyl(along_z(Q + c(0, 0, 0.62)), 0.17, 0.2, 0.05), box(Q + c(0, 0, 0.36), (0.13, 0.12, 0.14), 0.04), 0.05)

    def yoke(P):
        Q = xf(P, M)
        return np.minimum.reduce([box(Q - c(0, y, -0.2), (0.52, 0.055, 0.06), 0.03) for y in at])

    def tines(P):
        Q = xf(P, M)
        return np.minimum.reduce([f for y in at for x in xs for f in (
            rod(Q, c(x, y, -0.18), c(x, y + 0.05, 0.52), 0.026),
            rod(Q, c(x, y + 0.05, 0.52), c(x, y - 0.12, 0.70), 0.018))])

    def tips(P):
        Q = xf(P, M)
        return np.minimum.reduce([sphere(Q - c(x, y + 0.05, 0.52), 0.036) for y in at for x in xs])
    return scene([(body, bm), (yoke, metal(GUNMETAL, 0.3)), (tines, tm), (tips, glow((1.5, 0.9, 2.8), 1.2))], glow_=1.2)


def thruster(seed, line=None, mk2=False, flame=(2.4, 1.1, 0.35), nozzles=1, big=False):
    """A bell nozzle (or a cluster) on a housing, its throat glowing."""
    bm, tm, gl = housing_mats(line, mk2)
    M = rot('x', 112) @ rot('y', 25)
    offs = [(0, 0)] if nozzles == 1 else [(np.cos(a) * 0.28, np.sin(a) * 0.28) for a in np.radians(np.arange(nozzles) * 360 / nozzles + 45)]
    s = 0.6 if nozzles > 1 else 1.0

    def bells(P):
        Q = xf(P, M)
        d = None
        for ox, oz in offs:
            q = (Q - c(ox, 0, oz)) / s
            r = np.hypot(q[:, 0], q[:, 2])
            prof = 0.16 + 0.22 * np.clip((-q[:, 1]) / 0.55, 0, 1) ** 1.6
            shell = np.maximum(np.abs(r - prof) - 0.025, np.abs(q[:, 1] + 0.27) - 0.28)
            v = shell * 0.7 * s
            d = v if d is None else np.minimum(d, v)
        return d

    def housing(P):
        Q = xf(P, M)
        h = cyl(Q - c(0, 0.22, 0), 0.38 if nozzles == 1 else 0.5, 0.2, 0.06)
        ring = cyl(Q - c(0, 0.48, 0), 0.25, 0.07, 0.03)
        return np.minimum(h, ring)

    def trim_f(P):
        Q = xf(P, M)
        return torus(Q - c(0, 0.08, 0), 0.38 if nozzles == 1 else 0.5, 0.03)

    def throat(P):
        Q = xf(P, M)
        return union(*[(lambda q, o=o: cyl((q - c(o[0], -0.05 * s, o[1])), 0.15 * s, 0.03 * s)) for o in offs])(Q)
    return scene([(bells, metal((0.4, 0.38, 0.36), 0.3)), (housing, bm), (trim_f, tm), (throat, glow(flame, 1.6))],
                 cam=(0, 1.0, 3.5), glow_=1.4)


def shield(seed, line=None, mk2=False, field=(0.4, 1.2, 2.6), projector=False):
    bm, tm, gl = housing_mats(line, mk2)

    def base(P):
        Q = P - c(0, -0.4, 0)
        return np.minimum(cyl(Q, 0.55, 0.08, 0.03), cyl(Q - c(0, 0.1, 0), 0.45, 0.04, 0.02))

    def emitters(P):
        Q = P - c(0, -0.3, 0)
        a = np.arctan2(Q[:, 2], Q[:, 0])
        aa = a - (np.pi / 3) * np.round(a / (np.pi / 3))
        r = np.hypot(Q[:, 0], Q[:, 2])
        q = np.stack([r * np.cos(aa) - 0.48, Q[:, 1], r * np.sin(aa)], -1)
        return box(q @ rot('z', 25).T - c(0, 0.12, 0), (0.05, 0.16, 0.05), 0.02)

    def dome(P):
        Q = P - c(0, -0.3, 0)
        if projector:
            return np.minimum(cyl(Q - c(0, 0.25, 0), 0.08, 0.25, 0.03), sphere(Q - c(0, 0.55, 0), 0.16))
        return np.maximum(sphere(Q, 0.4), -Q[:, 1])
    gv = c(*field)

    def mdome(p, n, v):
        Q = p - c(0, -0.3, 0)
        u = np.arctan2(Q[:, 2], Q[:, 0]) * 3
        w = Q[:, 1] * 9
        hexg = (np.abs(np.sin(u * 2 + np.floor(w) * 1.5)) < 0.15) | (np.abs(np.sin(w * np.pi)) < 0.12)
        rim = (1 - np.clip(np.sum(n * v, -1), 0, 1)) ** 2
        return dict(albedo=c(0.02, 0.03, 0.05), metal=0.2, rough=0.08,
                    emit=gv * (0.12 + 0.9 * hexg + 0.6 * rim)[:, None] * 0.6)
    return scene([(base, bm), (emitters, tm), (dome, mdome)], cam=(0, 1.1, 3.4), glow_=1.3)


def dish(seed, line=None, mk2=False, lamp=(0.4, 2.2, 1.2), array=False):
    bm, tm, gl = housing_mats(line, mk2)
    M = rot('x', -35) @ rot('y', -25)

    def bowl(P):
        Q = xf(P, M, (0, 0.05, 0))
        r = np.hypot(Q[:, 0], Q[:, 2])
        prof = 0.6 * (r / 0.55) ** 2 * 0.35 - 0.1
        shell = np.maximum(np.abs(Q[:, 1] - prof) - 0.025, r - 0.55)
        return shell * 0.8

    def mast(P):
        Q = xf(P, M, (0, 0.05, 0))
        feed = cyl(Q - c(0, 0.17, 0), 0.015, 0.2)
        legs = None
        for k in range(3):
            q = Q @ rot('y', k * 120).T
            v = cyl((q - c(0.25, 0.08, 0)) @ rot('z', 52).T, 0.012, 0.3)
            legs = v if legs is None else np.minimum(legs, v)
        yoke = cyl(P - c(0, -0.45, 0), 0.08, 0.3, 0.02)
        base = cyl(P - c(0, -0.72, 0), 0.32, 0.05, 0.02)
        return np.minimum.reduce([feed, legs, yoke, base])

    def lamp_f(P):
        Q = xf(P, M, (0, 0.05, 0))
        return sphere(Q - c(0, 0.38, 0), 0.05)
    parts = [(bowl, bm), (mast, tm), (lamp_f, glow(lamp, 1.4))]
    if array:
        def fins(P):
            Q = P - c(0, -0.55, 0)
            return np.minimum(box(Q - c(0.4, 0.1, 0), (0.02, 0.22, 0.12), 0.01), box(Q + c(0.4, -0.1, 0), (0.02, 0.22, 0.12), 0.01))
        parts.append((fins, tm))
    return scene(parts, cam=(0, 0.9, 3.6), glow_=1.2)


def computer(seed, line=None, mk2=False, lamp=(0.4, 1.4, 2.4), lens=False):
    """A sealed electronics module: a box with a heat sink, a lit status strip and a port."""
    bm, tm, gl = housing_mats(line, mk2)
    M = rot('y', 30)

    def body(P):
        Q = xf(P, M)
        return box(Q, (0.55, 0.22, 0.4), 0.05)

    def sink(P):
        Q = xf(P, M) - c(0, 0.28, 0)
        fx = Q[:, 0] - 0.07 * np.clip(np.round(Q[:, 0] / 0.07), -6, 6)
        return box(np.stack([fx, Q[:, 1], Q[:, 2]], -1), (0.012, 0.07, 0.32), 0.005)

    def strip(P):
        Q = xf(P, M)
        if lens:
            return sphere((Q - c(0, 0, 0.41)) * c(1, 1, 2.5), 0.14) / 2.5
        return box(Q - c(-0.1, -0.05, 0.4), (0.3, 0.025, 0.02), 0.01)

    def port(P):
        Q = xf(P, M)
        bezel = cyl(along_z(Q - c(0, 0, 0.4)), 0.17, 0.04, 0.02) if lens else box(Q - c(0.38, 0.06, 0.4), (0.08, 0.06, 0.03), 0.01)
        return bezel
    return scene([(body, bm), (sink, metal(STEEL, 0.3)), (strip, glow(lamp, 1.3)), (port, tm)], cam=(0, 1.2, 3.4), glow_=1.2)


def antenna(seed, line=None, mk2=False, lamp=(2.2, 1.4, 0.4)):
    bm, tm, gl = housing_mats(line, mk2)

    def base(P):
        return box(xf(P, rot('y', 30), (0, -0.55, 0)), (0.35, 0.12, 0.3), 0.04)

    def mast(P):
        Q = P - c(0, -0.1, 0)
        m = cyl(Q, 0.035, 0.45, 0.01)
        bars = None
        for y, w in ((0.05, 0.35), (0.2, 0.26), (0.33, 0.18)):
            v = cyl(along_x(Q - c(0, y, 0)) @ rot('x', 30).T, 0.015, w)
            bars = v if bars is None else np.minimum(bars, v)
        dsh = np.maximum(np.abs(sphere(Q - c(0.18, -0.12, 0.1), 0.22)) - 0.012, (Q - c(0.18, -0.12, 0.1)) @ norm(c(-1, 0, -0.5)) + 0.05)
        return np.minimum.reduce([m, bars, dsh])

    def lamp_f(P):
        return sphere(P - c(0, 0.38, 0), 0.05)
    return scene([(base, bm), (mast, tm), (lamp_f, glow(lamp, 1.6))], glow_=1.3)

# ======================================================================== constructs


def hull(seed, col=(0.42, 0.44, 0.47), accent=(0.75, 0.25, 0.08), length=1.0, width=1.0, engines=2, wings=0.0, engine=(0.6, 1.4, 2.6)):
    R = rng(seed)
    M = rot('y', 35) @ rot('x', -6)
    nose = R.uniform(0.35, 0.55)

    def body(P):
        Q = xf(P, M) / c(length, 1, 1)
        e = sphere(Q * c(0.45, 2.1 / width, 1.05 / width), 0.42) / 2.1
        e = smin(e, sphere((Q - c(nose, 0, 0)) * c(0.38, 2.6, 1.6), 0.3) / 2.6, 0.05)
        fin = np.maximum(box((Q - c(-0.2, 0.25, 0)) @ rot('z', -18), (0.32, 0.12, 0.015), 0.01), -(Q[:, 1] - 0.18))
        d = np.minimum(e, fin)
        if wings > 0:
            wg = box((Q - c(-0.25, -0.02, 0)) @ rot('y', 0).T, (0.25, 0.018, 0.45 * wings), 0.01)
            wg = np.maximum(wg, (Q[:, 0] + 0.25) + np.abs(Q[:, 2]) * 0.5 - 0.3)
            d = np.minimum(d, wg)
        zs = [0] if engines == 1 else list(np.linspace(-0.27, 0.27, engines) * width)
        nac = None
        for z in zs:
            v = cyl(along_x(Q - c(-0.62, -0.02, z)), 0.08, 0.28, 0.03)
            nac = v if nac is None else np.minimum(nac, v)
        return smin(d, nac, 0.06) * min(length, 1)

    def eng(P):
        Q = xf(P, M) / c(length, 1, 1)
        zs = [0] if engines == 1 else list(np.linspace(-0.27, 0.27, engines) * width)
        return union(*[(lambda q, z=z: cyl(along_x(q - c(-0.9, -0.02, z)), 0.055, 0.01)) for z in zs])(Q) * min(length, 1)
    cv, av = c(*col), c(*accent)

    def m(p, n, v):
        Q = xf(p, M) / c(length, 1, 1)
        panel = np.floor(Q[:, 0] * 9) + np.floor(Q[:, 2] * 7) * 3.1 + np.floor(Q[:, 1] * 6) * 1.7
        h = np.modf(np.abs(np.sin(panel * 12.989 + seed) * 4375.5))[0]
        t = fbm(p * 16, 3)
        alb = cv * (0.75 + 0.3 * h + 0.15 * t)[:, None]
        alb = np.where(((np.abs(Q[:, 2]) < 0.025) & (Q[:, 1] > 0))[:, None], av, alb)
        alb = alb * np.where(np.abs(np.sin(Q[:, 0] * 18)) < 0.09, 0.45, 1.0)[:, None]
        return dict(albedo=alb, metal=0.85, rough=0.3 + 0.15 * h)
    return scene([(body, m), (eng, glow(engine, 1.6))], cam=(0, 0.95, 3.3), glow_=1.2)


def drone(seed, col=(0.3, 0.32, 0.36), eye=(2.4, 0.4, 0.2)):
    def body(P):
        return sphere(P * c(1, 1.4, 1), 0.32) / 1.4

    def arms(P):
        d = None
        for k in range(4):
            Q = P @ rot('y', 45 + k * 90).T
            arm = box(Q - c(0.35, 0, 0), (0.22, 0.03, 0.04), 0.015)
            rotor = cyl(Q - c(0.6, 0.02, 0), 0.18, 0.02, 0.01)
            rotor = np.maximum(rotor, -cyl(Q - c(0.6, 0.02, 0), 0.15, 0.05))
            d = np.minimum(arm, rotor) if d is None else np.minimum.reduce([d, arm, rotor])
        gun = cyl(along_x((P - c(0.2, -0.2, 0)) @ rot('y', -30).T), 0.03, 0.25, 0.01)
        return np.minimum(d, gun)

    def eye_f(P):
        return sphere((P - c(0.24, 0.02, 0.14)) * c(2, 1, 1), 0.08) / 2
    return scene([(body, paint(col, 0.3, metal_=0.5)), (arms, metal(STEEL, 0.3)), (eye_f, glow(eye, 1.6))], cam=(0, 1.2, 3.4), glow_=1.2)


def station(seed, col=(0.6, 0.62, 0.66), lights=(2.2, 1.5, 0.6)):
    M = rot('x', 22) @ rot('z', 10)

    def ring(P):
        Q = xf(P, M)
        r = torus(Q, 0.62, 0.08)
        spokes = None
        for k in range(4):
            q = Q @ rot('y', k * 45).T
            v = box(q, (0.62, 0.025, 0.025), 0.01)
            spokes = v if spokes is None else np.minimum(spokes, v)
        hub = cyl(Q, 0.16, 0.32, 0.05)
        arm = box(Q - c(0, 0.0, 0), (0.05, 0.05, 0.05))
        return np.minimum.reduce([r, spokes, hub, arm])

    def lamps(P):
        Q = xf(P, M)
        a = np.arctan2(Q[:, 2], Q[:, 0])
        aa = a - (np.pi / 6) * np.round(a / (np.pi / 6))
        r = np.hypot(Q[:, 0], Q[:, 2])
        return np.linalg.norm(np.stack([r * np.cos(aa) - 0.62, Q[:, 1] - 0.07, r * np.sin(aa)], -1), axis=-1) - 0.022
    return scene([(ring, metal(col, 0.3)), (lamps, glow(lights, 1.6))], glow_=1.2)


def kit(seed, col=(0.75, 0.45, 0.1), accent=(0.1, 0.1, 0.1), lamp=(2.2, 1.4, 0.3), tower='refinery'):
    """An outpost kit: a crate with the outpost's top folded on it."""
    def tow(Q):
        if tower == 'refinery':
            return np.minimum(cyl(Q - c(-0.3, 0.6, 0), 0.12, 0.2, 0.02), cyl(Q - c(-0.05, 0.56, 0.1), 0.09, 0.15, 0.02))
        return box(Q - c(-0.2, 0.56, 0), (0.25, 0.14, 0.2), 0.03)

    def lamp_f(Q):
        return sphere(Q - c(0.45, 0.5, 0.2), 0.05)

    def mast(Q):
        return cyl(Q - c(0.45, 0.45, 0.2), 0.02, 0.05)
    return crate(seed, col, accent, size=(0.7, 0.4, 0.45), light=lamp,
                 extra=[(tow, metal(STEEL, 0.3)), (lamp_f, glow(lamp, 1.5)), (mast, metal(STEEL, 0.3))])


def coin(seed, col=GOLD):
    M = rot('x', 65) @ rot('z', 15)

    def f(P):
        Q = xf(P, M)
        d = cyl(Q, 0.6, 0.06, 0.03)
        groove = np.abs(np.hypot(Q[:, 0], Q[:, 2]) - 0.45) - 0.02
        return np.maximum(d, -np.maximum(groove, -(np.abs(Q[:, 1]) - 0.045)))

    def m(p, n, v):
        Q = xf(p, M)
        edge = np.abs(Q[:, 1]) < 0.05
        knurl = (np.sin(np.arctan2(Q[:, 2], Q[:, 0]) * 90) > 0) & edge
        return dict(albedo=c(*col) * np.where(knurl, 0.7, 1.0)[:, None], metal=1.0, rough=0.18)
    return scene([(f, m)], cam=(0, 1.0, 3.3))
