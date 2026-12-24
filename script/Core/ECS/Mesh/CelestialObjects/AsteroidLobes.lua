--- The pieces the procedural asteroids (`AsteroidProcMesh`) are laid out with: random directions and turns, and
--- lobes, the turned ellipsoids a rock is made of.
local AsteroidLobes = {}

local function range(rng, lo, hi) return lo + (hi - lo) * rng:getUniform() end

local function randDir(rng)
    local x, y, z = rng:getGaussian(), rng:getGaussian(), rng:getGaussian()
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-6 then return 0, 1, 0 end
    return x / l, y / l, z / l
end

--- Normalised (x, y, z).
local function norm(x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    if l < 1e-9 then return 0, 1, 0 end
    return x / l, y / l, z / l
end

-- Lobes: turned ellipsoids { c = centre, a = semi-axes, q = rotation quaternion },
-- in the rock's own units (about 1 across before the fit into the volume).

--- A uniformly random rotation (Shoemake).
local function randQuat(rng)
    local u1, u2, u3 = rng:getUniform(), rng:getUniform(), rng:getUniform()
    local a, b = math.sqrt(1 - u1), math.sqrt(u1)
    return { a * math.sin(2 * math.pi * u2), a * math.cos(2 * math.pi * u2),
        b * math.sin(2 * math.pi * u3), b * math.cos(2 * math.pi * u3) }
end

local IDENTITY = { 0, 0, 0, 1 }

--- v turned by q (inverse = true: by its inverse).
local function rotate(q, x, y, z, inverse)
    local ux, uy, uz, w = q[1], q[2], q[3], q[4]
    if inverse then ux, uy, uz = -ux, -uy, -uz end
    local tx, ty, tz = 2 * (uy * z - uz * y), 2 * (uz * x - ux * z), 2 * (ux * y - uy * x)
    return x + w * tx + (uy * tz - uz * ty), y + w * ty + (uz * tx - ux * tz), z + w * tz + (ux * ty - uy * tx)
end

local function lobe(cx, cy, cz, ax, ay, az, q)
    return { c = { cx, cy, cz }, a = { ax, ay, az }, q = q or IDENTITY }
end

--- How far inside the lobe p is (< 1 inside).
local function lobeLevel(l, x, y, z)
    local lx, ly, lz = rotate(l.q, x - l.c[1], y - l.c[2], z - l.c[3], true)
    return math.sqrt((lx / l.a[1]) ^ 2 + (ly / l.a[2]) ^ 2 + (lz / l.a[3]) ^ 2)
end

--- The farthest the lobes reach along the unit direction n (their support).
local function support(lobes, nx, ny, nz)
    local best = -1e9
    for _, l in ipairs(lobes) do
        local lx, ly, lz = rotate(l.q, nx, ny, nz, true)
        local h = math.sqrt((l.a[1] * lx) ^ 2 + (l.a[2] * ly) ^ 2 + (l.a[3] * lz) ^ 2)
            + l.c[1] * nx + l.c[2] * ny + l.c[3] * nz
        if h > best then best = h end
    end
    return best
end

--- A random point on the lobes' outer surface: on a lobe (picked by its volume),
--- pushed out from the body's centre until no other lobe holds it. `f` < 1 sinks it.
local function surfacePoint(rng, lobes, f)
    local total = 0
    for _, l in ipairs(lobes) do total = total + l.a[1] * l.a[2] * l.a[3] end
    local u = rng:getUniform() * total
    local l = lobes[#lobes]
    for _, cand in ipairs(lobes) do
        u = u - cand.a[1] * cand.a[2] * cand.a[3]
        if u <= 0 then l = cand; break end
    end
    local dx, dy, dz = randDir(rng)
    local k = math.sqrt((dx / l.a[1]) ^ 2 + (dy / l.a[2]) ^ 2 + (dz / l.a[3]) ^ 2)
    local wx, wy, wz = rotate(l.q, dx / k, dy / k, dz / k)
    local x, y, z = l.c[1] + wx, l.c[2] + wy, l.c[3] + wz
    local len = math.sqrt(x * x + y * y + z * z)
    if len > 1e-6 then
        local ox, oy, oz = x / len, y / len, z / len
        for _ = 1, 40 do
            local inside = false
            for _, o in ipairs(lobes) do
                if o ~= l and lobeLevel(o, x, y, z) < 1 then inside = true; break end
            end
            if not inside then break end
            x, y, z = x + ox * 0.02, y + oy * 0.02, z + oz * 0.02
        end
    end
    f = f or 1
    return x * f, y * f, z * f
end

--- p moved onto the cut body: pulled back under every plane it sits above.
local function underPlanes(planes, x, y, z)
    for _ = 1, 3 do
        for _, pl in ipairs(planes) do
            local over = x * pl[1] + y * pl[2] + z * pl[3] - pl[4]
            if over > 0 then x, y, z = x - pl[1] * over, y - pl[2] * over, z - pl[3] * over end
        end
    end
    return x, y, z
end

AsteroidLobes.range = range
AsteroidLobes.randDir = randDir
AsteroidLobes.norm = norm
AsteroidLobes.randQuat = randQuat
AsteroidLobes.rotate = rotate
AsteroidLobes.lobe = lobe
AsteroidLobes.lobeLevel = lobeLevel
AsteroidLobes.support = support
AsteroidLobes.surfacePoint = surfacePoint
AsteroidLobes.underPlanes = underPlanes

local function smin(a, b, k)
    if k <= 0 then return math.min(a, b) end
    local h = math.max(0, math.min(1, 0.5 + 0.5 * (b - a) / k))
    return b + (a - b) * h - k * h * (1 - h)
end

--- Signed distance to an ellipsoid of semi-axes a: outside, the density shader's bound; inside, no
--- deeper than the gap to the ellipsoid shrunk to p's level (that bound alone reads the long
--- semi-axis near the centre of a thin one).
local function sdEllipsoid(x, y, z, a)
    local k0 = math.sqrt((x / a[1]) ^ 2 + (y / a[2]) ^ 2 + (z / a[3]) ^ 2)
    local k1 = math.sqrt((x / (a[1] * a[1])) ^ 2 + (y / (a[2] * a[2])) ^ 2 + (z / (a[3] * a[3])) ^ 2)
    local d = k0 * (k0 - 1) / math.max(k1, 1e-6)
    if k0 < 1 then d = math.max(d, -(1 - k0) * math.min(a[1], a[2], a[3])) end
    return d
end

--- Distance from p to the segment a..b.
function AsteroidLobes.segDist(x, y, z, ax, ay, az, bx, by, bz)
    local ux, uy, uz = bx - ax, by - ay, bz - az
    local t = ((x - ax) * ux + (y - ay) * uy + (z - az) * uz) / math.max(ux * ux + uy * uy + uz * uz, 1e-12)
    t = math.max(0, math.min(1, t))
    local dx, dy, dz = x - ax - ux * t, y - ay - uy * t, z - az - uz * t
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- The rock's signed distance without its noise (negative inside, about): the lobes, the cut planes,
--- the archetype's caves and the crater bowls (as spheres as deep as the bowls).
function AsteroidLobes.bodyDist(s, x, y, z)
    local d = 1e9
    for _, l in ipairs(s.lobes) do
        local lx, ly, lz = rotate(l.q, x - l.c[1], y - l.c[2], z - l.c[3], true)
        d = smin(d, sdEllipsoid(lx, ly, lz, l.a), s.lobeK)
    end
    for _, pl in ipairs(s.planes) do d = math.max(d, x * pl[1] + y * pl[2] + z * pl[3] - pl[4]) end
    for _, h in ipairs(s.holes) do
        d = math.max(d, h[4] * 1.4 - AsteroidLobes.segDist(x, y, z, h[1], h[2], h[3], h[5], h[6], h[7]))
    end
    for i, c in ipairs(s.craterList) do
        local dx, dy, dz = x - c[1], y - c[2], z - c[3]
        d = math.max(d, c[4] * s.craterShape[i][1] - math.sqrt(dx * dx + dy * dy + dz * dz))
    end
    return d
end

return AsteroidLobes
