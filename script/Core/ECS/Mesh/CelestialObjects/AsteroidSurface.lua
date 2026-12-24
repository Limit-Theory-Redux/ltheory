--- A procedural asteroid's surface as its density shader (res/shader/fragment/sdf/asteroid_proc.glsl) makes it, for
--- what is laid out on it before the rock is baked: the shader's body with its warp, broken faces, swells, rubble,
--- chips and craters. Only its boulders and what roughens it (blocks, fractures, ledges, bumps) are left out.
--- `AsteroidLobes.bodyDist` is the plain body: quicker, but well over the real one where a face broke off.
--- The two must say the same: a change to the shader's body is made here too.

local AsteroidLobes = require("Core.ECS.Mesh.CelestialObjects.AsteroidLobes")

local rotate = AsteroidLobes.rotate
local floor, sqrt, abs, max, min, sin, exp = math.floor, math.sqrt, math.abs, math.max, math.min, math.sin, math.exp

local AsteroidSurface = {}

local function fract(x) return x - floor(x) end
local function mix(a, b, t) return a + (b - a) * t end

local function smin(a, b, k)
    if k <= 0 then return min(a, b) end
    local h = max(0, min(1, 0.5 + 0.5 * (b - a) / k))
    return mix(b, a, h) - k * h * (1 - h)
end

local function smax(a, b, k) return -smin(-a, -b, k) end

---The shader's `hash33`.
local function hash33(x, y, z)
    x, y, z = fract(x * 0.1031), fract(y * 0.1030), fract(z * 0.0973)
    local d = x * (y + 33.33) + y * (x + 33.33) + z * (z + 33.33)
    x, y, z = x + d, y + d, z + d
    return fract((x + y) * z), fract((x + x) * y), fract((y + x) * x)
end

---The shader's `vnoise`.
local function vnoise(x, y, z)
    local i, j, k = floor(x), floor(y), floor(z)
    local u, v, w = x - i, y - j, z - k
    u, v, w = u * u * (3 - 2 * u), v * v * (3 - 2 * v), w * w * (3 - 2 * w)
    local a, b = hash33(i, j, k), hash33(i + 1, j, k)
    local c, d = hash33(i, j + 1, k), hash33(i + 1, j + 1, k)
    local e, g = hash33(i, j, k + 1), hash33(i + 1, j, k + 1)
    local h, l = hash33(i, j + 1, k + 1), hash33(i + 1, j + 1, k + 1)
    return mix(mix(mix(a, b, u), mix(c, d, u), v), mix(mix(e, g, u), mix(h, l, u), v), w)
end

---The shader's `fbm`, -0.5 to 0.5.
local function fbm(x, y, z, octaves)
    local a, w, all = 0, 0.5, 0
    for _ = 1, octaves do
        a, all, w = a + w * (vnoise(x, y, z) - 0.5), all + w, w * 0.5
        x, y, z = x * 2.03 + 17.1, y * 2.03 + 3.7, z * 2.03 + 9.2
    end
    return a / max(all, 1e-6)
end

---The shader's `ridgedMulti`, 0 to 1.
local function ridgedMulti(x, y, z, octaves, sharp)
    local a, w, all, prev = 0, 1, 0, 1
    for _ = 1, octaves do
        local n = (1 - abs(2 * vnoise(x, y, z) - 1)) ^ sharp
        a, all, prev, w = a + w * n * prev, all + w, n, w * 0.5
        x, y, z = x * 2.07 + 3.1, y * 2.07 + 7.7, z * 2.07 + 1.9
    end
    return a / max(all, 1e-6)
end

-- The shader's `FACES`.
local FACES = { { 0.98, 0.17, 0.10 }, { -0.21, 0.96, 0.19 }, { 0.09, -0.24, 0.97 }, { 0.62, 0.60, 0.51 },
    { -0.66, 0.49, 0.57 }, { 0.55, -0.68, 0.49 }, { -0.50, -0.57, 0.65 } }

---The shader's `blockLevel`: how far outside a block of broken faces (x, y, z) lies.
local function blockLevel(x, y, z, cut, id)
    x, y, z = x + 0.072, y - 0.096, z + 0.06
    local m = 0
    for i = 1, 7 do
        local f = FACES[i]
        m = max(m, abs(x * f[1] + y * f[2] + z * f[3]) / (1 - cut * fract(0.37 + 0.618 * (i - 1) + 0.271 * id)))
    end
    return m - 1
end

local function unit(x, y, z)
    local l = max(sqrt(x * x + y * y + z * z), 1e-9)
    return x / l, y / l, z / l
end

local function cross(ax, ay, az, bx, by, bz) return ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx end

---The shader's `sdBoulder`: an angular block in the ball of radius r round the origin.
local function boulder(x, y, z, r, id)
    local ball = sqrt(x * x + y * y + z * z) - r
    if ball > 0.6 * r then return ball + 0.12 * r end
    local hx, hy, hz = hash33(id * 3.1 + 7.7, id * 1.7 + 2.3, id + 5.9)
    local ax, ay, az = unit(hx * 2 - 0.999, hy * 2 - 0.999, hz * 2 - 0.999)
    local bx, by, bz = unit(cross(ax, ay, az, hz - 0.5, hx - 0.5, 0.61))
    local cx, cy, cz = cross(ax, ay, az, bx, by, bz)
    return max(blockLevel((x * ax + y * ay + z * az) / r, (x * bx + y * by + z * bz) / (r * mix(0.7, 0.95, hy)),
        (x * cx + y * cy + z * cz) / (r * mix(0.55, 0.85, hz)), 0.35, id) * 0.6 * r, ball)
end

---The shader's `craterProfile`, its rim evenly high and its ejecta without rays.
local function crater(t, c)
    local depth, high, wide = c[1], c[2], c[3]
    local bowl = smax((t * t - 1) * depth, -depth * (1 - 0.6 * c[4]), 0.15 * depth)
    local x = min(t - 1 - wide, 0)
    local h = smin(bowl, high * x * x / max(wide * wide, 1e-4), 0.2 * wide + 0.02)
    return t > 1 and h + high * 0.28 * exp(-3 * (t - 1)) or h
end

---An ellipsoid's distance bound, turned and with its broken faces.
local function lobe(l, x, y, z, broken, id)
    local a = l.a
    local lx, ly, lz = rotate(l.q, x - l.c[1], y - l.c[2], z - l.c[3], true)
    local ux, uy, uz = lx / a[1], ly / a[2], lz / a[3]
    local k0 = sqrt(ux * ux + uy * uy + uz * uz)
    local k1 = sqrt((ux / a[1]) ^ 2 + (uy / a[2]) ^ 2 + (uz / a[3]) ^ 2)
    local e = k0 * (k0 - 1) / max(k1, 1e-6)
    if broken <= 0 then return e end
    return smax(e, blockLevel(ux, uy, uz, broken, id) * min(a[1], a[2], a[3]), 0.02)
end

---How deep in the hollow `h` (a cleft between two points) the point lies, the shader's caves and arches.
local function hollow(h, i, x, y, z, seed)
    local dx, dy, dz = h[5] - h[1], h[6] - h[2], h[7] - h[3]
    local ox, oy, oz = x - h[1], y - h[2], z - h[3]
    local t = max(0, min(1, (ox * dx + oy * dy + oz * dz) / max(dx * dx + dy * dy + dz * dz, 1e-6)))
    local wob = 0.5 * (vnoise(x * 5 + i * 4.3, y * 5 + i * 4.3, z * 5 + i * 4.3) - 0.5)
    local r = h[4] * (0.85 + 0.55 * sin(t * math.pi) + wob)
    local hx, hy, hz = hash33(i * 3.7 + 1.9, i + 6.1, fract(seed * 0.137) * 9 + 2.3)
    local ax, ay, az = unit(dx + 1e-4, dy + 1e-4, dz + 1e-4)
    local ux, uy, uz = unit(cross(ax, ay, az, hx * 2 - 0.999, hy * 2 - 0.999, hz * 2 - 0.999))
    local vx, vy, vz = cross(ax, ay, az, ux, uy, uz)
    ox, oy, oz = ox - dx * t, oy - dy * t, oz - dz * t
    return -0.55 * r * blockLevel((ox * ux + oy * uy + oz * uz) / (1.35 * r),
        (ox * vx + oy * vy + oz * vz) / (mix(0.5, 0.75, hx) * r), (ox * ax + oy * ay + oz * az) / r, 0.4, hy * 9)
end

---How deep in the scar `c` the point lies, the shader's chips.
local function chip(c, i, x, y, z, seed)
    local ox, oy, oz, r = x - c[1], y - c[2], z - c[3], c[4]
    local over = ox * c[5] + oy * c[6] + oz * c[7]
    local inside = r - sqrt(ox * ox + oy * oy + oz * oz)
    if inside > -0.5 * r then
        local id = i + fract(seed * 0.137) * 9
        local hx, hy, hz = hash33(id * 1.9 + 4.1, id + 3.3, id * 0.7 + 8.9)
        local ux, uy, uz = unit(cross(c[5], c[6], c[7], hx * 2 - 0.999, hy * 2 - 0.999, hz * 2 - 0.999))
        local vx, vy, vz = cross(c[5], c[6], c[7], ux, uy, uz)
        inside = -0.6 * r * blockLevel((ox * ux + oy * uy + oz * uz) / (1.45 * r),
            (ox * vx + oy * vy + oz * vz) / (mix(0.8, 1.15, hx) * r), over / r, 0.35, id)
    end
    return min(over + c[8], inside)
end

---The signed distance to the rock `s` (a spec's shape), negative inside, about. Rock units.
function AsteroidSurface.dist(s, x, y, z)
    local seed, w = s.noiseSeed, s.warp
    local qx, qy, qz = x, y, z
    if w > 0 then
        local a, b, c = x * 1.7 + seed, y * 1.7 + seed, z * 1.7 + seed
        qx = x + w * (vnoise(a, b, c) - 0.5)
        qy = y + w * (vnoise(a + 31.7, b + 31.7, c + 31.7) - 0.5)
        qz = z + w * (vnoise(a + 67.3, b + 67.3, c + 67.3) - 0.5)
    end
    local d, n = 1e9, #s.lobes
    for i, l in ipairs(s.lobes) do d = smin(d, lobe(l, qx, qy, qz, s.broken[1], i - 1 + seed), s.lobeK) end
    for i, l in ipairs(s.necks) do d = smin(d, lobe(l, qx, qy, qz, s.broken[1], n + i - 1 + seed), s.lobeK) end
    if s.deform[1] > 0 then
        local f, o = s.deform[2], seed * 0.37
        d = d - s.deform[1] * 2 * fbm(qx * f + o, qy * f + o, qz * f + o, 3)
    end
    local c = s.crag
    if c and c[1] > 0 then
        local o = seed * 0.71
        d = d - c[1] * (ridgedMulti(qx * c[2] + o, qy * c[2] + o, qz * c[2] + o, math.floor(c[3]), c[4]) - 0.35)
    end
    for i, h in ipairs(s.holes) do d = smax(d, hollow(h, i - 1, qx, qy, qz, seed), 0.012) end
    for i, r in ipairs(s.rubble) do
        d = smin(d, boulder(qx - r[1], qy - r[2], qz - r[3], r[4], i - 1 + 40), s.rubbleK)
    end
    for _, p in ipairs(s.planes) do d = smax(d, qx * p[1] + qy * p[2] + qz * p[3] - p[4], s.bevel) end
    for i, p in ipairs(s.chips or {}) do d = smax(d, chip(p, i - 1, qx, qy, qz, seed), 0.006) end
    local h = 0
    for i, p in ipairs(s.craterList) do
        local t = sqrt((x - p[1]) ^ 2 + (y - p[2]) ^ 2 + (z - p[3]) ^ 2) / p[4]
        if t < 3.5 then h = h + crater(t, s.craterShape[i]) * p[4] end
    end
    return d - h
end

AsteroidSurface.hash33 = hash33
AsteroidSurface.vnoise = vnoise
AsteroidSurface.fbm = fbm
AsteroidSurface.boulder = boulder
AsteroidSurface.smin = smin
AsteroidSurface.smax = smax

return AsteroidSurface
