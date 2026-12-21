"""A small SDF raymarcher for item icons: studio lighting, GGX speculars, environment
reflections, glass with dispersion, soft shadows, ambient occlusion, emission with bloom,
a contact shadow on a transparent background."""
import numpy as np
from PIL import Image, ImageFilter

# ---------------------------------------------------------------- maths


def norm(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def dot(a, b):
    return np.sum(a * b, axis=-1)


def rot(axis, deg):
    a = np.radians(deg)
    c, s = np.cos(a), np.sin(a)
    if axis == 'x':
        return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    if axis == 'y':
        return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def xf(P, M=None, t=(0, 0, 0)):
    """Into an object's frame: translate by -t then rotate by M (world->local)."""
    Q = P - np.array(t)
    return Q @ M.T if M is not None else Q

# ---------------------------------------------------------------- noise


def _hash(i, j, k):
    return np.modf(np.sin(i * 127.1 + j * 311.7 + k * 74.7) * 43758.5453)[0] % 1.0


def vnoise(P):
    f = np.floor(P)
    t = P - f
    t = t * t * (3 - 2 * t)
    i, j, k = f[:, 0], f[:, 1], f[:, 2]
    out = 0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (t[:, 0] if dx else 1 - t[:, 0]) * (t[:, 1] if dy else 1 - t[:, 1]) * (t[:, 2] if dz else 1 - t[:, 2])
                out = out + w * _hash(i + dx, j + dy, k + dz)
    return out


def fbm(P, octaves=4, lac=2.03, gain=0.5):
    a, s, total = 1.0, 1.0, 0
    norm_ = 0
    for _ in range(octaves):
        total = total + a * vnoise(P * s)
        norm_ += a
        a *= gain
        s *= lac
    return total / norm_

# ---------------------------------------------------------------- primitives


def sphere(P, r):
    return np.linalg.norm(P, axis=-1) - r


def box(P, b, r=0.0):
    q = np.abs(P) - (np.array(b) - r)
    return np.linalg.norm(np.maximum(q, 0), axis=-1) + np.minimum(np.max(q, axis=-1), 0) - r


def cyl(P, r, h, rr=0.0):
    """Capped cylinder along y, radius r, half height h, edge rounding rr."""
    d = np.stack([np.hypot(P[:, 0], P[:, 2]) - (r - rr), np.abs(P[:, 1]) - (h - rr)], -1)
    return np.minimum(np.max(d, -1), 0) + np.linalg.norm(np.maximum(d, 0), axis=-1) - rr


def torus(P, R, r):
    q = np.stack([np.hypot(P[:, 0], P[:, 2]) - R, P[:, 1]], -1)
    return np.linalg.norm(q, axis=-1) - r


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - h) + a * h - k * h * (1 - h)


def planes(P, ns, ds):
    """Convex polyhedron: max over planes dot(p, n) - d."""
    out = None
    for n, d in zip(ns, ds):
        v = P @ norm(np.array(n, dtype=float)) - d
        out = v if out is None else np.maximum(out, v)
    return out


class Scene:
    """parts: list of (fn(P) -> d, material id). Union, the nearest part's material."""

    def __init__(self, parts, mats, cam=(0, 0.75, 3.3), target=(0, 0, 0), fov=30, ground=-1.0, glow=1.0):
        self.parts, self.mats, self.cam, self.target, self.fov, self.ground, self.glow = parts, mats, cam, target, fov, ground, glow

    def dist(self, P):
        d = None
        for fn, _ in self.parts:
            v = fn(P)
            d = v if d is None else np.minimum(d, v)
        return d

    def mat(self, P):
        ds = np.stack([fn(P) for fn, _ in self.parts], -1)
        ids = np.array([m for _, m in self.parts])
        return ids[np.argmin(ds, -1)]

# ---------------------------------------------------------------- environment & lights

# (direction, colour, intensity, sharpness): a studio: a big softbox top-left, a strip on the
# right, a warm kicker behind, a cool fill low left
EXPOSURE = 0.6

LIGHTS = [
    (norm(np.array([-0.55, 0.75, 0.55])), np.array([1.0, 0.97, 0.92]), 3.2, 14.0),
    (norm(np.array([0.85, 0.25, 0.35])), np.array([0.75, 0.85, 1.0]), 1.1, 40.0),
    (norm(np.array([0.3, 0.45, -0.85])), np.array([1.0, 0.82, 0.62]), 2.2, 30.0),
    (norm(np.array([-0.7, -0.1, 0.5])), np.array([0.55, 0.7, 1.0]), 0.35, 6.0),
]


def env(D, rough=None, sharp=1.0):
    """Studio environment radiance along directions D (N,3)."""
    y = D[:, 1]
    base = 0.015 + 0.07 * np.clip(y, 0, 1) ** 0.7
    out = np.repeat(base[:, None], 3, 1) * np.array([0.8, 0.88, 1.0])
    for c, col, intensity, k in LIGHTS:
        kk = k * sharp
        if rough is not None:
            kk = kk / (1 + 60 * rough ** 2)
        lobe = np.exp((dot(D, c) - 1) * kk)
        Ie = (intensity * (kk / (k * sharp)) ** 0.6)[:, None] if rough is not None else intensity
        out = out + lobe[:, None] * col * Ie * 1.6
    # a floor bounce, dim
    out = out + (np.clip(-y, 0, 1) * 0.02)[:, None]
    return out

# ---------------------------------------------------------------- rendering


def march(scene, ro, rd, tmax=12.0, steps=170):
    n = ro.shape[0]
    t = np.zeros(n)
    hit = np.zeros(n, bool)
    alive = np.ones(n, bool)
    for _ in range(steps):
        idx = np.nonzero(alive)[0]
        if idx.size == 0:
            break
        P = ro[idx] + rd[idx] * t[idx, None]
        d = scene.dist(P)
        t[idx] += d * 0.9
        h = d < 4e-4 * (1 + t[idx])
        hit[idx[h]] = True
        gone = h | (t[idx] > tmax)
        alive[idx[gone]] = False
    return t, hit


def normal(scene, P, e=1.2e-3):
    ex = np.array([e, 0, 0])
    ey = np.array([0, e, 0])
    ez = np.array([0, 0, e])
    g = np.stack([scene.dist(P + ex) - scene.dist(P - ex), scene.dist(P + ey) - scene.dist(P - ey),
                  scene.dist(P + ez) - scene.dist(P - ez)], -1)
    return norm(g)


def softshadow(scene, P, L, k=10.0, steps=40):
    res = np.ones(P.shape[0])
    t = np.full(P.shape[0], 0.02)
    for _ in range(steps):
        d = scene.dist(P + L * t[:, None])
        res = np.minimum(res, k * d / t)
        t += np.clip(d, 0.015, 0.25)
    return np.clip(res, 0, 1)


def ao(scene, P, N, n=5):
    occ = np.zeros(P.shape[0])
    for i in range(1, n + 1):
        h = 0.03 + 0.09 * i
        occ += (h - scene.dist(P + N * h)) / (2 ** i)
    return np.clip(1 - 2.2 * occ, 0, 1)


def shade(scene, P, V, N, mid):
    """Radiance at hits P (N,3), view direction V (towards camera)."""
    n = P.shape[0]
    col = np.zeros((n, 3))
    emitted = np.zeros((n, 3))
    occ = ao(scene, P, N)
    for m_id, m in scene.mats.items():
        sel = mid == m_id
        if not sel.any():
            continue
        p, v, nn, oc = P[sel], V[sel], N[sel], occ[sel]
        props = m(p, nn, v) if callable(m) else dict(m)
        alb = np.broadcast_to(np.array(props.get('albedo', (0.5, 0.5, 0.5))), p.shape) if not isinstance(props.get('albedo'), np.ndarray) or props['albedo'].ndim == 1 else props['albedo']
        metal = np.broadcast_to(np.asarray(props.get('metal', 0.0), float), p.shape[:1])
        rough = np.clip(np.broadcast_to(np.asarray(props.get('rough', 0.5), float), p.shape[:1]), 0.03, 1)
        emit = props.get('emit')
        if props.get('glass'):
            c = glass(scene, p, v, nn, props)
        else:
            F0 = 0.04 * (1 - metal)[:, None] + alb * metal[:, None]
            ndv = np.clip(dot(nn, v), 1e-4, 1)
            F = F0 + (1 - F0) * ((1 - ndv) ** 5)[:, None]
            c = np.zeros_like(p)
            for L, lc, intensity, _ in LIGHTS:
                ndl = np.clip(dot(nn, L), 0, 1)
                if not ndl.any():
                    continue
                sh = softshadow(scene, p + nn * 2e-3, L) if intensity > 1 else 1.0
                H = norm(L + v)
                ndh = np.clip(dot(nn, H), 0, 1)
                a2 = rough ** 4
                D = a2 / (np.pi * (ndh ** 2 * (a2 - 1) + 1) ** 2)
                k = (rough + 1) ** 2 / 8
                G = (ndl / (ndl * (1 - k) + k)) * (ndv / (ndv * (1 - k) + k))
                spec = (D * G / (4 * ndl * ndv + 1e-4))[:, None] * F
                diff = alb * (1 - metal)[:, None] / np.pi * 0.55
                c = c + (diff + spec) * (lc * intensity * 2.2) * (ndl * sh)[:, None]
            R = norm(2 * dot(nn, v)[:, None] * nn - v)
            envr = env(R, rough)
            c = c + envr * F * oc[:, None] * 0.9
            amb = env(nn, np.full(len(nn), 1.0)) * 0.25
            c = c + amb * alb * (1 - metal)[:, None] * oc[:, None]
        if emit is not None:
            e = np.broadcast_to(np.asarray(emit, float), p.shape)
            c = c + e
            emitted[sel] = e
        col[sel] = c
    return col, emitted


def glass(scene, p, v, nn, props):
    """A clear or tinted dielectric, one surface: reflection plus dispersed refraction of the studio."""
    ior = props.get('ior', 1.5)
    tint = np.array(props.get('tint', (1, 1, 1)))
    disp = props.get('dispersion', 0.0)
    ndv = np.clip(dot(nn, v), 1e-4, 1)
    F = 0.04 + 0.96 * (1 - ndv) ** 5
    R = norm(2 * ndv[:, None] * nn - v)
    out = env(R, None, sharp=props.get('sharp', 1.0)) * F[:, None]
    incident = -v
    res = np.zeros_like(p)
    for ch, eta in enumerate([ior - disp, ior, ior + disp]):
        k = 1 / eta
        c = dot(-nn, incident)
        sq = 1 - k * k * (1 - c * c)
        T = norm(k * incident + (k * c - np.sqrt(np.clip(sq, 0, 1)))[:, None] * nn)
        # a second internal facet bend, faked: the exit normal is the view-mirrored one
        nb = props.get('facets')
        if nb is not None:
            T = norm(T + nb(p) * 0.9)
        e = env(T, None, sharp=props.get('sharp', 1.0))[:, ch]
        if props.get('spots'):
            az = np.arctan2(T[:, 2], T[:, 0])
            el = np.arcsin(np.clip(T[:, 1], -1, 1))
            ph = (ch - 1) * 0.35 if props.get('fire', True) else 0.0
            spot = np.clip((np.sin(az * 5 + 1 + ph) * np.sin(el * 6 + 0.5 + ph * 0.7) - 0.15) * 3.0, 0, 1)
            e = np.mean(env(T, None), -1) * 0.5 + 0.03 + spot * 3.0 * (0.6 + 0.4 * np.clip(T[:, 1] + 0.6, 0, 1))
        res[:, ch] = e
    out = out + res * tint * (1 - F)[:, None] * props.get('trans', 1.0)
    return out


def _rays(cam, tgt, fov, W, center=(0.0, 0.0)):
    fwd = norm(tgt - cam)
    right = norm(np.cross(fwd, [0, 1, 0]))
    up = np.cross(right, fwd)
    f = 1 / np.tan(np.radians(fov) / 2)
    ys, xs = np.mgrid[0:W, 0:W]
    u = (xs + 0.5) / W * 2 - 1
    vv = 1 - (ys + 0.5) / W * 2
    rd = norm(u.reshape(-1, 1) * right + vv.reshape(-1, 1) * up + f * fwd)
    return rd, right, up, fwd, f


def frame(scene, fill=0.84):
    """Aim the camera at what is there: a coarse pass finds the object's extent on screen,
    then the target and the field of view are set so it fills `fill` of the frame, and the
    ground goes under its lowest point."""
    cam = np.array(scene.cam, float)
    tgt = np.array(scene.target, float)
    W = 72
    rd, right, up, fwd, f = _rays(cam, tgt, 62, W)
    ro = np.broadcast_to(cam, rd.shape).copy()
    t, hit = march(scene, ro, rd, steps=90)
    if not hit.any():
        return
    P = ro[hit] + rd[hit] * t[hit, None]
    scene.ground = float(P[:, 1].min()) - 0.004
    # the object's corners in the camera's plane, as tangents
    rel = P - cam
    z = rel @ fwd
    u = (rel @ right) / z
    v = (rel @ up) / z
    cu, cv = (u.min() + u.max()) / 2, (v.min() + v.max()) / 2
    half = max(u.max() - u.min(), v.max() - v.min()) / 2 + 1.5 / W * (1 / f) * 2
    d = np.linalg.norm(tgt - cam)
    scene.target = tuple(cam + norm(fwd + cu * right + cv * up) * d)
    scene.fov = float(np.degrees(2 * np.arctan(half / fill)))


def render(scene, size=256, ss=2, name='out', autoframe=True):
    if autoframe:
        frame(scene)
    W = size * ss
    cam = np.array(scene.cam, float)
    tgt = np.array(scene.target, float)
    rd, right, up, fwd, f = _rays(cam, tgt, scene.fov, W)
    ro = np.broadcast_to(cam, rd.shape).copy()
    t, hit = march(scene, ro, rd)
    rgb = np.zeros((W * W, 3))
    emit = np.zeros((W * W, 3))
    alpha = np.zeros(W * W)
    idx = np.nonzero(hit)[0]
    if idx.size:
        P = ro[idx] + rd[idx] * t[idx, None]
        N = normal(scene, P)
        mid = scene.mat(P)
        c, e = shade(scene, P, -rd[idx], N, mid)
        rgb[idx] = c
        emit[idx] = e
        alpha[idx] = 1
    # a glass overlay (a shell or sleeve): reflection and tint over what is behind it
    ov = getattr(scene, 'overlay', None)
    if ov is not None:
        osc = Scene([(ov[0], 0)], {})
        to, ho = march(osc, ro, rd)
        front = ho & (~hit | (to < t))
        j = np.nonzero(front)[0]
        if j.size:
            P = ro[j] + rd[j] * to[j, None]
            N = normal(osc, P)
            V = -rd[j]
            ndv = np.clip(dot(N, V), 1e-4, 1)
            F = 0.04 + 0.96 * (1 - ndv) ** 5
            R = norm(2 * ndv[:, None] * N - V)
            refl = env(R, None, sharp=1.5) * (F + 0.06)[:, None]
            tint = np.array(ov[1].get('tint', (1, 1, 1)))
            behind = np.where(alpha[j, None] > 0, rgb[j], 0.02)
            rgb[j] = behind * tint * (1 - F)[:, None] * 0.92 + refl
            alpha[j] = np.maximum(alpha[j], 0.18 + 0.8 * F + np.max(refl, -1).clip(0, 1) * 0.6)
            alpha[j] = np.clip(alpha[j], 0, 1)
    # contact shadow on the ground plane, for what missed
    miss = np.nonzero((alpha == 0) & (rd[:, 1] < -1e-3))[0]
    if miss.size:
        tg = (scene.ground - ro[miss, 1]) / rd[miss, 1]
        G = ro[miss] + rd[miss] * tg[:, None]
        vis = softshadow(scene, G + np.array([0, 2e-3, 0]), LIGHTS[0][0], k=6, steps=48)
        occ = ao(scene, G, np.tile([0, 1, 0], (len(G), 1)), n=6)
        sh = np.clip(1 - 0.55 * vis - 0.45 * occ, 0, 1)
        r = np.hypot(G[:, 0] - tgt[0], G[:, 2] - tgt[2])
        sh = sh * np.clip(1.6 - r / 1.6, 0, 1)
        alpha[miss] = sh * 0.85
    # tone map (ACES fit), bloom from the emission and the hottest highlights
    img = rgb.reshape(W, W, 3)
    al = alpha.reshape(W, W)
    hot = np.clip(img - 1.2, 0, None) * 0.3 + emit.reshape(W, W, 3) * 0.8
    bloom = np.zeros_like(img)
    for rad, wgt in ((W * 0.012, 0.6), (W * 0.04, 0.55), (W * 0.1, 0.35)):
        for ch in range(3):
            im = Image.fromarray(np.clip(hot[:, :, ch] / 4 * 255, 0, 255).astype(np.uint8))
            bloom[:, :, ch] += np.asarray(im.filter(ImageFilter.GaussianBlur(rad)), float) / 255 * 4 * wgt
    bloom *= scene.glow

    def aces(x):
        return np.clip((x * (2.51 * x + 0.03)) / (x * (2.43 * x + 0.59) + 0.14), 0, 1)
    lin = aces(img * EXPOSURE)
    lb = aces(bloom)
    # over a transparent ground: premultiplied object, shadow black, bloom adds light
    a = np.clip(al + np.max(lb, -1) * (1 - al), 0, 1)
    premul = lin * al[:, :, None] + lb * (1 - al[:, :, None])
    col = np.where(a[:, :, None] > 1e-4, premul / np.maximum(a[:, :, None], 1e-4), 0)
    col = np.clip(col, 0, 1) ** (1 / 2.2)
    out = np.dstack([col, a])
    out = (out.reshape(size, ss, size, ss, 4).mean(axis=(1, 3)) * 255 + 0.5).astype(np.uint8)
    Image.fromarray(out, 'RGBA').save(name)
    return name
