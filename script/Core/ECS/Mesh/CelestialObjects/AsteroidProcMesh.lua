--- Procedural asteroids: a seed rolls a spec (archetype, composition, the shape's
--- features and the surface's colours), and the spec builds a LodMesh with the
--- `sdf/asteroid_proc` density shader. Every random choice is made here, in Lua
--- with the engine RNG, and handed to the shader as arrays, so a seed gives the
--- same rock on any GPU. The archetype and composition tables are
--- Config.gen.asteroids.
---
---   local spec = AsteroidProcMesh.roll(seed, { sizeClass = "medium" })
---   local lodMesh = AsteroidProcMesh.generate(spec)
---   AsteroidProcMesh.writeSurface(params, spec) -- surfA..surfE of a material

local QuickProfiler = require('Shared.Tools.QuickProfiler')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local profiler = QuickProfiler("Generate Procedural Asteroid", false, false, false)

local AsteroidProcMesh = {}

local MAX_LOBES, MAX_PLANES, MAX_RUBBLE, MAX_CRATERS, MAX_BOULDERS, MAX_CHIPS = 8, 16, 32, 48, 32, 48
-- A piece of a rock that hangs on nothing is dropped when it is under this share of the largest piece.
local LOOSE_SHARE = 0.02

--- Archetypes in a fixed order (weights tables are keyed by name; iterating a
--- fixed list keeps the pick deterministic).
AsteroidProcMesh.ARCHETYPES = { "chunk", "crag", "slab", "rubble", "binary", "elongated", "cratered", "shard", "metallic" }
AsteroidProcMesh.COMPOSITIONS = { "C", "S", "M", "D" }
AsteroidProcMesh.SIZE_CLASSES = { "small", "medium", "large" }

local function cfg() return Config.gen.asteroids end

local function range(rng, lo, hi) return lo + (hi - lo) * rng:getUniform() end

local function pickWeighted(rng, order, weights)
    local total = 0
    for _, k in ipairs(order) do total = total + (weights[k] or 0) end
    local u = rng:getUniform() * total
    for _, k in ipairs(order) do
        u = u - (weights[k] or 0)
        if u <= 0 and (weights[k] or 0) > 0 then return k end
    end
    for i = #order, 1, -1 do
        if (weights[order[i]] or 0) > 0 then return order[i] end
    end
    return order[1]
end

--- The key of `order` picked by `weights` (order fixes the result for a seed).
AsteroidProcMesh.pickWeighted = function(rng, order, weights) return pickWeighted(rng, order, weights) end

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

--- A plane cutting the body: normal n, at `frac` of its reach along n.
local function cutPlane(rng, s, frac)
    local nx, ny, nz = randDir(rng)
    return { nx, ny, nz, support(s.lobes, nx, ny, nz) * frac }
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

--- Chips: `n` flat scars of power-law reach (many small, few large) on the cut
--- body, each scar's plane tilted off the outward direction and sunk `depth` of
--- its reach under the surface.
local function addChips(rng, s, n, rMin, rMax, depth)
    s.chips = s.chips or {}
    for _ = 1, n do
        if #s.chips >= MAX_CHIPS then return end
        local x, y, z = surfacePoint(rng, s.lobes, 1.0)
        x, y, z = underPlanes(s.planes, x, y, z)
        local len = math.sqrt(x * x + y * y + z * z)
        local ox, oy, oz = x / len, y / len, z / len
        local tx, ty, tz = randDir(rng)
        local tilt = range(rng, 0.15, 0.55)
        local nx, ny, nz = ox + tx * tilt, oy + ty * tilt, oz + tz * tilt
        local nl = math.sqrt(nx * nx + ny * ny + nz * nz)
        local r = rMin * (rMax / rMin) ^ (rng:getUniform() ^ 2)
        s.chips[#s.chips + 1] = { x, y, z, r, nx / nl, ny / nl, nz / nl, r * range(rng, depth[1], depth[2]) }
    end
end

-- Shape recipes per archetype. Each fills `s` (the spec's shape) in the rock's own
-- units: lobes, rubble, planes, crater counts and sizes, boulders, noise. `big`
-- (0..1) is the size class: big bodies are less deformed and more cratered.
local shapes = {}

function shapes.chunk(rng, s, big)
    -- A broken block (the original game's rocks): an irregular polyhedron of large
    -- flat faces meeting at slightly worn edges, the faces gently uneven
    s.lobes[1] = lobe(0, 0, 0, range(rng, 0.8, 0.95), range(rng, 0.6, 0.9), range(rng, 0.45, 0.75), randQuat(rng))
    if rng:getUniform() < 0.4 then
        local dx, dy, dz = randDir(rng)
        local r = range(rng, 0.4, 0.55)
        s.lobes[2] = lobe(dx * 0.35, dy * 0.35, dz * 0.35, r, r * 0.85, r * 0.7, randQuat(rng))
    end
    s.lobeK = 0.1
    s.deepCuts = { math.floor(range(rng, 7, 10.99)), 0.45, 0.72 }
    s.chipCuts = { math.floor(range(rng, 2, 4.99)), 0.8, 0.94 }
    s.bevel = range(rng, 0.008, 0.02)
    s.deform = { range(rng, 0.015, 0.03), range(rng, 1.2, 2.0) }
    s.warp = range(rng, 0.015, 0.035)
    s.craters = rng:getUniform() < 0.3 and 1 or 0
    s.craterR = { 0.05, 0.12 }
    s.boulders = 0
    s.bump = { range(rng, 0.004, 0.009), range(rng, 4, 7) }
    s.chipCount = { math.floor(range(rng, 28, 48)), 0.05, 0.32, { 0.04, 0.16 } }
    -- A little crag on the faces: they read as rock, not cut stone
    s.crag = { range(rng, 0.02, 0.05), range(rng, 2.0, 3.5), 4, 2.0 }
    if rng:getUniform() < 0.25 then s.strata = { range(rng, 0.006, 0.012), range(rng, 4, 8) } end
    s.brokenBy = { faces = { 0.0, 0.0 }, step = { 0.02, 0.036 }, freq = { 3.5, 6 } }
end

function shapes.crag(rng, s, big)
    -- A craggy mass: ridged crests and gullies across the whole body, overhangs,
    -- caves and arches carved through it, spurs on the outline
    s.lobes[1] = lobe(0, 0, 0, range(rng, 0.6, 0.72), range(rng, 0.45, 0.62), range(rng, 0.4, 0.55), randQuat(rng))
    for _ = 1, math.floor(range(rng, 2, 4.99)) do
        local dx, dy, dz = randDir(rng)
        local r = range(rng, 0.25, 0.42)
        local d = range(rng, 0.3, 0.5)
        s.lobes[#s.lobes + 1] = lobe(dx * d, dy * d, dz * d, r * range(rng, 1, 1.5), r * range(rng, 0.6, 1), r * range(rng, 0.5, 0.8), randQuat(rng))
    end
    s.lobeK = range(rng, 0.08, 0.16)
    s.crag = { range(rng, 0.16, 0.28), range(rng, 1.4, 2.4), 5, range(rng, 1.5, 2.5) }
    s.deform = { range(rng, 0.04, 0.08), range(rng, 1.0, 1.6) }
    s.warp = range(rng, 0.1, 0.2)
    s.holeCount = math.floor(range(rng, 2, 6.99))
    s.craters = math.floor(range(rng, 0, 2.99))
    s.craterR = { 0.05, 0.18 }
    s.boulders = math.floor(range(rng, 4, 14))
    s.boulderR = { 0.02, 0.06 }
    s.bump = { range(rng, 0.006, 0.012), range(rng, 4, 7) }
    s.cuts = math.floor(range(rng, 1, 4.99))
    s.chipCount = { math.floor(range(rng, 16, 32)), 0.04, 0.2, { 0.04, 0.16 } }
    s.brokenBy = { faces = { 0.1, 0.25 }, step = { 0.014, 0.028 }, freq = { 4, 7 } }
end

function shapes.slab(rng, s, big)
    -- A flat broken plate: the chunk's faces on a body much thinner than it is wide
    s.lobes[1] = lobe(0, 0, 0, range(rng, 0.85, 0.95), range(rng, 0.6, 0.85), range(rng, 0.22, 0.35), randQuat(rng))
    s.lobeK = 0.1
    s.deepCuts = { math.floor(range(rng, 5, 8.99)), 0.55, 0.82 }
    s.chipCuts = { math.floor(range(rng, 2, 5.99)), 0.82, 0.95 }
    s.bevel = range(rng, 0.01, 0.025)
    s.deform = { range(rng, 0.02, 0.04), range(rng, 1.2, 2.0) }
    s.warp = range(rng, 0.02, 0.06)
    s.craters = math.floor(range(rng, 0, 2.99))
    s.craterR = { 0.05, 0.12 }
    s.boulders = 0
    s.bump = { range(rng, 0.004, 0.01), range(rng, 3, 6) }
    if rng:getUniform() < 0.4 then s.fracture = { range(rng, 0.003, 0.007), range(rng, 1.5, 3), range(rng, 0.02, 0.04) } end
    s.chipCount = { math.floor(range(rng, 20, 40)), 0.05, 0.28, { 0.04, 0.14 } }
    -- Plates split along their bedding: ledges on the broad faces
    if rng:getUniform() < 0.5 then s.strata = { range(rng, 0.006, 0.014), range(rng, 4, 9), "flat" } end
    s.brokenBy = { faces = { 0.0, 0.0 }, step = { 0.016, 0.028 }, freq = { 4, 7 } }
end

function shapes.rubble(rng, s, big)
    -- A core with lumps of every size stuck on: a loose aggregate
    s.lobes[1] = lobe(0, 0, 0, 0.55, range(rng, 0.42, 0.5), range(rng, 0.36, 0.45), randQuat(rng))
    for _ = 1, math.floor(range(rng, 4, 7.99)) do
        local dx, dy, dz = randDir(rng)
        local d = range(rng, 0.35, 0.6)
        local r = range(rng, 0.22, 0.4)
        s.lobes[#s.lobes + 1] = lobe(dx * d, dy * d * 0.8, dz * d * 0.7,
            r, r * range(rng, 0.6, 1), r * range(rng, 0.5, 0.9), randQuat(rng))
    end
    s.lobeK = range(rng, 0.06, 0.12)
    s.rubbleCount = math.floor(range(rng, 14, 28))
    s.rubbleR = { 0.08, 0.2 }
    s.rubbleK = range(rng, 0.02, 0.045)
    s.deform = { range(rng, 0.06, 0.1), range(rng, 1.4, 2.0) }
    s.warp = range(rng, 0.04, 0.1)
    s.craters = math.floor(range(rng, 3, 8.99))
    s.craterR = { 0.06, 0.22 }
    s.boulders = math.floor(range(rng, 12, MAX_BOULDERS))
    s.boulderR = { 0.02, 0.06 }
    s.bump = { range(rng, 0.012, 0.022), range(rng, 4, 6) }
    s.cuts = math.floor(range(rng, 0, 2.99))
    s.chipCount = { math.floor(range(rng, 8, 20)), 0.04, 0.16, { 0.04, 0.14 } }
    s.brokenBy = { faces = { 0.3, 0.5 }, step = { 0.012, 0.024 }, freq = { 5, 8 } }
end

function shapes.binary(rng, s, big)
    -- Two bodies resting on each other: a neck, often bent, sometimes a third lump
    local ra = range(rng, 0.5, 0.6)
    local rb = ra * range(rng, 0.55, 0.9)
    local gap = (ra + rb) * range(rng, 0.7, 0.88)
    local ca = -gap * rb / (ra + rb)
    s.lobes[1] = lobe(ca, 0, 0, ra, ra * range(rng, 0.7, 0.95), ra * range(rng, 0.6, 0.85), randQuat(rng))
    s.lobes[2] = lobe(ca + gap, range(rng, -0.15, 0.15), range(rng, -0.12, 0.12),
        rb, rb * range(rng, 0.65, 0.95), rb * range(rng, 0.55, 0.85), randQuat(rng))
    for _ = 1, math.floor(range(rng, 0, 2.99)) do
        local base = s.lobes[rng:getInt(1, 2)]
        local dx, dy, dz = randDir(rng)
        local r = range(rng, 0.15, 0.26)
        s.lobes[#s.lobes + 1] = lobe(base.c[1] + dx * base.a[1] * 0.8, base.c[2] + dy * base.a[2] * 0.8,
            base.c[3] + dz * base.a[3] * 0.8, r, r * range(rng, 0.6, 1), r * range(rng, 0.5, 0.9), randQuat(rng))
    end
    s.neck = { 2, 0.5 }
    s.lobeK = range(rng, 0.12, 0.25)
    s.deform = { range(rng, 0.07, 0.12), range(rng, 1.2, 1.8) }
    s.warp = range(rng, 0.06, 0.14)
    s.craters = math.floor(range(rng, 10, 22))
    s.craterR = { 0.04, 0.26 }
    s.boulders = math.floor(range(rng, 4, 14))
    s.boulderR = { 0.015, 0.045 }
    s.bump = { range(rng, 0.012, 0.022), range(rng, 3, 5) }
    if rng:getUniform() < 0.4 then s.ridge = { range(rng, 0.01, 0.025), range(rng, 2, 4) } end
    s.cuts = math.floor(range(rng, 1, 3.99))
    s.chipCount = { math.floor(range(rng, 12, 28)), 0.04, 0.2, { 0.04, 0.14 } }
    s.brokenBy = { faces = { 0.2, 0.4 }, step = { 0.014, 0.028 }, freq = { 4, 7 } }
end

function shapes.elongated(rng, s, big)
    -- A chain of lumps along a bent spine: bananas, potatoes and dog bones
    local n = math.floor(range(rng, 3, 5.99))
    local L = range(rng, 0.75, 0.95)
    local bend = range(rng, 0.15, 0.4) * (rng:getUniform() < 0.5 and -1 or 1)
    local twist = range(rng, -0.15, 0.15)
    local fat = range(rng, 0.26, 0.38)
    for i = 1, n do
        local t = (i - 1) / (n - 1) * 2 - 1
        local r = fat * range(rng, 0.75, 1.15) * (1 - 0.25 * t * t)
        s.lobes[#s.lobes + 1] = lobe(t * L, bend * (t * t - 0.35), twist * t,
            r * range(rng, 1.0, 1.4), r * range(rng, 0.7, 1), r * range(rng, 0.55, 0.85), randQuat(rng))
    end
    s.neck = { n, 0.8 }
    s.lobeK = range(rng, 0.15, 0.25)
    s.deform = { range(rng, 0.08, 0.14), range(rng, 1.2, 2.0) }
    s.warp = range(rng, 0.08, 0.18)
    s.craters = math.floor(range(rng, 10, 24))
    s.craterR = { 0.04, 0.24 }
    -- A big saddle crater on the concave side, now and then
    if rng:getUniform() < 0.5 then s.basins = 1; s.basinR = { 0.28, 0.4 } end
    s.boulders = math.floor(range(rng, 2, 10))
    s.boulderR = { 0.015, 0.04 }
    s.bump = { range(rng, 0.014, 0.026), range(rng, 2.5, 4.5) }
    s.ridge = { range(rng, 0.01, 0.03), range(rng, 1.5, 3.5) }
    s.cuts = math.floor(range(rng, 1, 3.99))
    s.chipCount = { math.floor(range(rng, 14, 30)), 0.04, 0.22, { 0.04, 0.14 } }
    s.brokenBy = { faces = { 0.2, 0.4 }, step = { 0.014, 0.028 }, freq = { 4, 7 } }
end

function shapes.cratered(rng, s, big)
    -- A blocky body whose outline is bitten by basins as wide as half the rock
    local r = range(rng, 0.62, 0.72)
    s.lobes[1] = lobe(0, 0, 0, r, r * range(rng, 0.78, 0.95), r * range(rng, 0.7, 0.9), randQuat(rng))
    for _ = 1, math.floor(range(rng, 0, 2.99) * (1 - 0.5 * big)) do
        local dx, dy, dz = randDir(rng)
        local lr = range(rng, 0.32, 0.48)
        local d = range(rng, 0.28, 0.42)
        s.lobes[#s.lobes + 1] = lobe(dx * d, dy * d, dz * d, lr, lr * range(rng, 0.7, 1), lr * range(rng, 0.6, 0.9), randQuat(rng))
    end
    s.lobeK = range(rng, 0.12, 0.22)
    s.deform = { range(rng, 0.06, 0.1) * (1 - 0.3 * big), range(rng, 1.2, 1.8) }
    s.warp = range(rng, 0.04, 0.1)
    s.basins = math.floor(range(rng, 2, 4.99))
    s.basinR = { 0.32, 0.6 }
    s.craters = math.floor(range(rng, 20, 40) * (0.7 + 0.3 * big))
    s.craterR = { 0.035, 0.3 }
    s.boulders = math.floor(range(rng, 0, 8))
    s.boulderR = { 0.01, 0.03 }
    s.bump = { range(rng, 0.008, 0.016), range(rng, 3, 5) }
    s.ejecta = true
    s.cuts = math.floor(range(rng, 1, 3.99) * (1 - 0.5 * big))
    s.chipCount = { math.floor(range(rng, 6, 16)), 0.04, 0.16, { 0.04, 0.12 } }
    s.brokenBy = { faces = { 0.15, 0.3 }, step = { 0.012, 0.024 }, freq = { 4, 7 } }
end

function shapes.shard(rng, s, big)
    -- A fragment: deep cleavage faces, chipped edges, cracks
    s.lobes[1] = lobe(0, 0, 0, range(rng, 0.8, 0.95), range(rng, 0.5, 0.8), range(rng, 0.35, 0.55), randQuat(rng))
    if rng:getUniform() < 0.5 then
        local dx, dy, dz = randDir(rng)
        local r = range(rng, 0.35, 0.5)
        s.lobes[2] = lobe(dx * 0.4, dy * 0.4, dz * 0.4, r, r * 0.8, r * 0.6, randQuat(rng))
    end
    s.lobeK = 0.08
    s.deepCuts = { math.floor(range(rng, 4, 7.99)), 0.35, 0.7 }
    s.chipCuts = { math.floor(range(rng, 4, 8.99)), 0.75, 0.92 }
    s.bevel = range(rng, 0.004, 0.012)
    s.deform = { range(rng, 0.03, 0.06), range(rng, 1.5, 2.2) }
    s.warp = range(rng, 0.02, 0.06)
    s.craters = math.floor(range(rng, 0, 4.99))
    s.craterR = { 0.04, 0.12 }
    s.boulders = 0
    s.bump = { range(rng, 0.006, 0.014), range(rng, 4, 7) }
    s.fracture = { range(rng, 0.006, 0.014), range(rng, 2, 3.5), range(rng, 0.03, 0.06) }
    s.ridge = { range(rng, 0.008, 0.02), range(rng, 3, 5) }
    s.chipCount = { math.floor(range(rng, 24, 44)), 0.04, 0.25, { 0.04, 0.16 } }
    s.brokenBy = { faces = { 0.0, 0.0 }, step = { 0.022, 0.04 }, freq = { 3, 5 } }
end

function shapes.metallic(rng, s, big)
    -- Dense and smooth: a dog bone (two heads on a thick neck) or a lumpy pebble
    if rng:getUniform() < 0.5 then
        local r = range(rng, 0.4, 0.5)
        local half = range(rng, 0.45, 0.6)
        s.lobes[1] = lobe(-half, 0, 0, r, r * range(rng, 0.8, 1), r * range(rng, 0.7, 0.95), randQuat(rng))
        s.lobes[2] = lobe(half, range(rng, -0.1, 0.1), 0, r * range(rng, 0.8, 1.1), r * range(rng, 0.7, 1), r * 0.8, randQuat(rng))
        s.lobes[3] = lobe(0, 0, 0, half * 1.1, r * 0.55, r * 0.5)
    else
        for i = 1, 3 do
            local dx, dy, dz = randDir(rng)
            local d = i == 1 and 0 or range(rng, 0.2, 0.35)
            local r = range(rng, 0.45, 0.6)
            s.lobes[i] = lobe(dx * d, dy * d, dz * d, r, r * range(rng, 0.75, 0.95), r * range(rng, 0.65, 0.9), randQuat(rng))
        end
    end
    s.lobeK = range(rng, 0.2, 0.3)
    s.deform = { range(rng, 0.05, 0.08), range(rng, 1.0, 1.6) }
    s.warp = range(rng, 0.06, 0.12)
    s.craters = math.floor(range(rng, 6, 16))
    s.craterR = { 0.03, 0.14 }
    s.pits = true -- deep, rimless
    s.boulders = 0
    s.bump = { range(rng, 0.005, 0.012), range(rng, 2.5, 4) }
    s.cuts = math.floor(range(rng, 0, 2.99))
    s.bevel = 0.05
    s.chipCount = { math.floor(range(rng, 6, 14)), 0.04, 0.14, { 0.04, 0.1 } }
    s.brokenBy = { faces = { 0.05, 0.15 }, step = { 0.004, 0.01 }, freq = { 3, 5 } }
end

--- The lobes' and planes' signed distance at p (negative inside, about).
local function hullDist(s, x, y, z)
    local d = 1e9
    for _, l in ipairs(s.lobes) do
        d = math.min(d, (lobeLevel(l, x, y, z) - 1) * math.min(l.a[1], l.a[2], l.a[3]))
    end
    for _, pl in ipairs(s.planes) do d = math.max(d, x * pl[1] + y * pl[2] + z * pl[3] - pl[4]) end
    return d
end

--- Boulders and rubble that the cut planes left hanging in the open, pulled in until they lie on the rock.
local function settle(s)
    for _, list in ipairs { s.rubble, s.boulderList } do
        for _, b in ipairs(list) do
            for _ = 1, 60 do
                if hullDist(s, b[1], b[2], b[3]) < -0.15 * b[4] then break end
                b[1], b[2], b[3] = b[1] * 0.97, b[2] * 0.97, b[3] * 0.97
            end
        end
    end
end

--- Necks (`s.necks`, lobes) from each of the first lobes to the next, so the rock is one piece where they do
--- not reach each other. `s.neck`: how many lobes, and a neck's thickness by the thinner lobe's.
local function bridge(s)
    s.necks = {}
    if not s.neck then return end
    for i = 1, s.neck[1] - 1 do
        local a, b = s.lobes[i], s.lobes[i + 1]
        local dx, dy, dz = b.c[1] - a.c[1], b.c[2] - a.c[2], b.c[3] - a.c[3]
        local len = math.sqrt(dx * dx + dy * dy + dz * dz)
        -- Its long axis from one middle to the other
        local r = s.neck[2] * math.min((a.a[1] + a.a[2] + a.a[3]) / 3, (b.a[1] + b.a[2] + b.a[3]) / 3)
        local ux, uy, uz = dx / len, dy / len, dz / len
        -- The shortest turn from x onto the spine
        local w = 1 + ux
        local ql = math.sqrt(w * w + uy * uy + uz * uz)
        local q = ql > 1e-4 and { 0, -uz / ql, uy / ql, w / ql } or { 0, 0, 1, 0 }
        s.necks[#s.necks + 1] = lobe((a.c[1] + b.c[1]) / 2, (a.c[2] + b.c[2]) / 2, (a.c[3] + b.c[3]) / 2,
            math.max(0.65 * len, r), r, 0.85 * r, q)
    end
end

--- The surface of a rock of `composition` (colours, regolith, metal, ice) and `archetype` (its ground:
--- stones, craters, blocks, dust), rolled from `seed`; `albedo` scales its brightness (a field
--- profile's).
---@param seed integer
---@param composition string "C"|"S"|"M"|"D"
---@param albedo number|nil
---@param archetype string|nil "chunk" when nil
---@return table surface
function AsteroidProcMesh.rollSurface(seed, composition, albedo, archetype)
    local comp = cfg().compositions[composition]
    local ground = cfg().grounds[archetype or "chunk"]
    local srng = RNG.Create(seed * 131 + 17)
    local j = comp.jitter
    local function tint(t)
        local k = 1 + range(srng, -j, j) * 2
        return { t[1] * k * (1 + range(srng, -j, j)), t[2] * k * (1 + range(srng, -j, j)), t[3] * k * (1 + range(srng, -j, j)) }
    end
    local function draw(r) return range(srng, r[1], r[2]) end
    return {
        seed = srng:getUniformRange(0, 100),
        regolith = draw(comp.regolithAmount) * draw(ground.regolith),
        metal = draw(comp.metal),
        rock = tint(comp.rock),
        albedo = draw(comp.albedo) * (albedo or 1),
        regolithTint = tint(comp.regolith),
        ice = draw(comp.ice),
        boulders = draw(ground.boulders),
        craters = draw(ground.craters),
        blocks = draw(ground.blocks),
        tone = draw(comp.tone),
        streaks = draw(comp.streaks),
        fresh = draw(comp.fresh),
        craterDepth = draw(ground.craterDepth),
    }
end

-- Carved caves -----------------------------------------------------------------
-- A cave a base can sit in: a mouth on the surface, a bent tunnel of capsules to a chamber
-- (a turned ellipsoid) deep near the middle, and thin light shafts from the chamber to the
-- surface. It is rolled on a stream of its own, after the rest of the shape, so the rest of the
-- shape is the same with or without one (but for archetype caves that would run into the
-- chamber, which it fills). The density shader carves it last, in unwarped
-- coordinates, with noise that only widens it: the core path is clear whatever the rest of the
-- rock does.

local MAX_CARVE = 8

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
local function segDist(x, y, z, ax, ay, az, bx, by, bz)
    local ux, uy, uz = bx - ax, by - ay, bz - az
    local t = ((x - ax) * ux + (y - ay) * uy + (z - az) * uz) / math.max(ux * ux + uy * uy + uz * uz, 1e-12)
    t = math.max(0, math.min(1, t))
    local dx, dy, dz = x - ax - ux * t, y - ay - uy * t, z - az - uz * t
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- The rock's signed distance without its noise (negative inside, about): the lobes, the cut planes,
--- the archetype's caves and the crater bowls (as spheres as deep as the bowls).
local function bodyDist(s, x, y, z)
    local d = 1e9
    for _, l in ipairs(s.lobes) do
        local lx, ly, lz = rotate(l.q, x - l.c[1], y - l.c[2], z - l.c[3], true)
        d = smin(d, sdEllipsoid(lx, ly, lz, l.a), s.lobeK)
    end
    for _, pl in ipairs(s.planes) do d = math.max(d, x * pl[1] + y * pl[2] + z * pl[3] - pl[4]) end
    for _, h in ipairs(s.holes) do
        d = math.max(d, h[4] * 1.4 - segDist(x, y, z, h[1], h[2], h[3], h[5], h[6], h[7]))
    end
    for i, c in ipairs(s.craterList) do
        local dx, dy, dz = x - c[1], y - c[2], z - c[3]
        d = math.max(d, c[4] * s.craterShape[i][1] - math.sqrt(dx * dx + dy * dy + dz * dz))
    end
    return d
end

--- About how far the shape's noise (warp, deformation, crags, bumps, fractures, ridges, strata,
--- chips) moves its surface in: half the sum of how far each can, as they seldom all dig in at
--- one place. Rock thinner than this round a hollow may break.
local function relief(s)
    return 0.5 * (s.deform[1] + s.warp * 0.5 + (s.crag and s.crag[1] * 0.35 or 0) + s.bump[1]
        + (s.fracture and s.fracture[1] or 0) + (s.ridge and s.ridge[1] * 0.5 or 0)
        + (s.strata and s.strata[1] or 0) + (s.chips and #s.chips > 0 and 0.02 or 0))
end

local function lobeVolume(l) return l.a[1] * l.a[2] * l.a[3] end

--- The lobes' centre, weighted by their volumes.
local function lobeCentroid(lobes)
    local x, y, z, w = 0, 0, 0, 0
    for _, l in ipairs(lobes) do
        local v = lobeVolume(l)
        x, y, z, w = x + l.c[1] * v, y + l.c[2] * v, z + l.c[3] * v, w + v
    end
    return x / w, y / w, z / w
end

--- Where the two lobes that overlap the most meet: on the line between their centres, the point
--- deepest in both. Nil when no lobe overlaps another.
local function largestOverlap(lobes)
    local best, bx, by, bz = 0, nil, nil, nil
    for i = 1, #lobes - 1 do
        for j = i + 1, #lobes do
            local a, b = lobes[i], lobes[j]
            local level, px, py, pz = 1e9, 0, 0, 0
            for k = 0, 16 do
                local t = k / 16
                local x = a.c[1] + (b.c[1] - a.c[1]) * t
                local y = a.c[2] + (b.c[2] - a.c[2]) * t
                local z = a.c[3] + (b.c[3] - a.c[3]) * t
                local m = math.max(lobeLevel(a, x, y, z), lobeLevel(b, x, y, z))
                if m < level then level, px, py, pz = m, x, y, z end
            end
            local size = (1 - level) * math.min(lobeVolume(a), lobeVolume(b)) ^ (1 / 3)
            if level < 1 and size > best then best, bx, by, bz = size, px, py, pz end
        end
    end
    return bx, by, bz
end

--- The point of the lobes that reaches farthest along the unit direction n (on the lobe that
--- holds the support), pulled under the cut planes: where n leaves the rock's outline.
local function supportPoint(s, nx, ny, nz)
    local best, bx, by, bz = -1e9, 0, 0, 0
    for _, l in ipairs(s.lobes) do
        local lx, ly, lz = rotate(l.q, nx, ny, nz, true)
        local ax, ay, az = l.a[1] * l.a[1] * lx, l.a[2] * l.a[2] * ly, l.a[3] * l.a[3] * lz
        local k = math.sqrt((l.a[1] * lx) ^ 2 + (l.a[2] * ly) ^ 2 + (l.a[3] * lz) ^ 2)
        local h = k + l.c[1] * nx + l.c[2] * ny + l.c[3] * nz
        if h > best then
            local wx, wy, wz = rotate(l.q, ax / k, ay / k, az / k)
            best, bx, by, bz = h, l.c[1] + wx, l.c[2] + wy, l.c[3] + wz
        end
    end
    return underPlanes(s.planes, bx, by, bz)
end

--- The chamber's centre: of a grid of points over the rock (and a finer one round the best), the
--- one deepest in it, less a share of its distance from the lobes' centre.
local function chamberCentre(s, reach)
    local cx, cy, cz = lobeCentroid(s.lobes)
    local best, bx, by, bz = -1e9, 0, 0, 0
    local function probe(x, y, z)
        local score = -bodyDist(s, x, y, z) - 0.3 * math.sqrt((x - cx) ^ 2 + (y - cy) ^ 2 + (z - cz) ^ 2)
        if score > best then best, bx, by, bz = score, x, y, z end
    end
    local N = 13
    local step = 2 * reach / N
    for i = 0, N - 1 do
        for j = 0, N - 1 do
            for k = 0, N - 1 do
                probe(-reach + step * (i + 0.5), -reach + step * (j + 0.5), -reach + step * (k + 0.5))
            end
        end
    end
    local ox, oy, oz = bx, by, bz
    for i = -2, 2 do
        for j = -2, 2 do
            for k = -2, 2 do probe(ox + i * step * 0.4, oy + j * step * 0.4, oz + k * step * 0.4) end
        end
    end
    return bx, by, bz
end

--- p moved along the unit direction d until it lies `clear` outside the noiseless rock (or stops
--- `limit` out). Nil when it never leaves the rock.
local function exitPoint(s, x, y, z, dx, dy, dz, clear, limit)
    local step = 0.02
    for i = 1, math.floor(limit / step) do
        local px, py, pz = x + dx * step * i, y + dy * step * i, z + dz * step * i
        if bodyDist(s, px, py, pz) > clear then return px, py, pz end
    end
    return nil
end

--- p pulled back inside the ball of radius `edge` (the density volume's reach, in rock units).
local function inside(edge, x, y, z)
    local l = math.sqrt(x * x + y * y + z * z)
    if l <= edge then return x, y, z end
    return x * edge / l, y * edge / l, z * edge / l
end

--- One try at the tunnel: the mouth where the rock reaches farthest along n, a straight entry
--- under it, then a polyline bent sideways to the chamber at c. Nil when the rock does not hold
--- it: a point of it past the entry lies less than `need` deep.
local function tryTunnel(rng, s, o, nx, ny, nz, c, need, edge, rel)
    local mx, my, mz = supportPoint(s, nx, ny, nz)
    local out = rel + o.tunnelR * (1 + o.noise)
    local ox, oy, oz = inside(edge, mx + nx * out, my + ny * out, mz + nz * out)
    local entry = 2 * o.tunnelR + rel
    local ex, ey, ez = mx - nx * entry, my - ny * entry, mz - nz * entry
    if bodyDist(s, ex, ey, ez) >= 0 then return nil end
    local vx, vy, vz = c[1] - ex, c[2] - ey, c[3] - ez
    local len = math.sqrt(vx * vx + vy * vy + vz * vz)
    if len < 1e-3 then return nil end
    -- Sideways: a random direction across the entry-to-chamber line
    local sx, sy, sz = randDir(rng)
    local along = (sx * vx + sy * vy + sz * vz) / (len * len)
    sx, sy, sz = norm(sx - vx * along, sy - vy * along, sz - vz * along)
    local bend = range(rng, o.bend[1], o.bend[2]) * len
    local caps = rng:getInt(o.capsules[1], o.capsules[2])
    local path = { { ox, oy, oz }, { ex, ey, ez } }
    local inner = caps - 2
    for k = 1, inner do
        local t = k / (inner + 1)
        local b = bend * math.sin(math.pi * t)
        path[#path + 1] = { ex + vx * t + sx * b, ey + vy * t + sy * b, ez + vz * t + sz * b }
    end
    path[#path + 1] = { c[1], c[2], c[3] }
    -- Every point past the entry deep enough for the tunnel and its wall
    local walked = 0
    for k = 2, #path - 1 do
        local a, b = path[k], path[k + 1]
        local sl = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2 + (b[3] - a[3]) ^ 2)
        local n = math.max(1, math.ceil(sl / 0.02))
        for i = 1, n do
            local t = i / n
            walked = walked + sl / n
            if walked > need and -bodyDist(s, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t,
                    a[3] + (b[3] - a[3]) * t) < need then
                return nil
            end
        end
    end
    return { mouth = { mx, my, mz }, axis = { nx, ny, nz }, path = path, cap = out }
end

--- The rotation that turns +z onto the unit direction n.
local function quatToward(nx, ny, nz)
    if nz < -0.9999 then return { 1, 0, 0, 0 } end
    local x, y, z, w = -ny, nx, 0, 1 + nz
    local l = math.sqrt(x * x + y * y + z * z + w * w)
    return { x / l, y / l, z / l, w / l }
end

--- A sideways unit direction across the unit direction n.
local function across(rng, nx, ny, nz)
    local sx, sy, sz = randDir(rng)
    local d = sx * nx + sy * ny + sz * nz
    return norm(sx - nx * d, sy - ny * d, sz - nz * d)
end

--- The mouth's funnel (`carve.flare`): from `core` wide `depth` under the mouth m to `rimR` at the
--- surface round the axis n, its outline wandering and broken (`o.outline`, `o.rimBlocks`), cut no
--- farther out than `cap`. { mx, my, mz, rimR, nx, ny, nz, depth, outline, blocks, cap, core }.
local function flare(o, m, nx, ny, nz, rimR, depth, cap, core)
    return { m[1], m[2], m[3], rimR, nx, ny, nz, depth, o.outline, o.rimBlocks, cap, core }
end

--- A shallow hangar dent at the mouth along n: a funnel sunk into the surface, its axis tilted, its
--- foot narrow and its rim broken. Nil when the rock behind its floor is too thin.
local function tryDent(rng, s, o, nx, ny, nz, edge, rel)
    local mx, my, mz = supportPoint(s, nx, ny, nz)
    local depth = o.dent.depth + 0.5 * rel
    local back = depth + o.wall + rel
    if bodyDist(s, mx - nx * back, my - ny * back, mz - nz * back) > -o.wall then return nil end
    local out = rel + o.tunnelR * (1 + o.noise)
    local ox, oy, oz = inside(edge, mx + nx * out, my + ny * out, mz + nz * out)
    local fx, fy, fz = mx - nx * depth * 0.4, my - ny * depth * 0.4, mz - nz * depth * 0.4
    local core = o.tunnelR * o.dent.core
    local sx, sy, sz = across(rng, nx, ny, nz)
    local tilt = range(rng, 0, o.dent.tilt)
    local tx, ty, tz = norm(nx + sx * tilt, ny + sy * tilt, nz + sz * tilt)
    local rimR = o.dent.radius * range(rng, 0.85, 1.15)
    return {
        mouth = { mx, my, mz }, axis = { nx, ny, nz },
        path = { { ox, oy, oz }, { fx, fy, fz } },
        chamber = { c = { mx, my, mz }, a = { rimR, rimR, depth }, q = quatToward(tx, ty, tz) },
        radius = core,
        flare = flare(o, { mx, my, mz }, tx, ty, tz, rimR, depth, out, core),
    }
end

--- Roll the shape's carved cave (`s.carve`) from `seed` with the options `o`: a tunnel, else (no
--- path the rock holds after `o.rerolls` re-rolls) a dent, else none. `edge` is the density
--- volume's reach in rock units.
local function rollCarve(seed, s, o, reach, edge)
    local rng = RNG.Create(seed * 47 + 13)
    local rel = relief(s)
    local need = o.tunnelR * (1 + o.noise) + o.wall + rel
    local carve = { mode = "none", rerolls = 0, radius = o.tunnelR, noise = o.noise, noiseFreq = o.noiseFreq }

    -- The mouth faces away from where the lobes overlap most (a neck or a crease is a poor
    -- door); a rock of one lobe, or one whose overlap sits at its centre, faces anywhere
    local gx, gy, gz = lobeCentroid(s.lobes)
    local ax, ay, az = largestOverlap(s.lobes)
    local n0x, n0y, n0z
    if ax and math.sqrt((gx - ax) ^ 2 + (gy - ay) ^ 2 + (gz - az) ^ 2) > 0.05 then
        n0x, n0y, n0z = norm(gx - ax, gy - ay, gz - az)
    else
        n0x, n0y, n0z = randDir(rng)
    end

    -- The chamber: where the rock is deepest without the archetype's caves, which are filled where
    -- they would run into it; as large as the rock round its centre then holds
    local cx, cy, cz = chamberCentre(setmetatable({ holes = {} }, { __index = s }), reach)
    local keep = o.chamberR[2] * (1 + o.noise) + o.wall + rel
    for i = #s.holes, 1, -1 do
        local h = s.holes[i]
        if segDist(cx, cy, cz, h[1], h[2], h[3], h[5], h[6], h[7]) < keep + h[4] * 1.4 then
            table.remove(s.holes, i)
        end
    end
    local depth = -bodyDist(s, cx, cy, cz)
    local rC = math.min(o.chamberR[2], (depth - o.wall - rel) / (1 + o.noise))
    local chamber = {
        c = { cx, cy, cz },
        a = { rC, rC * range(rng, o.chamberShape[1], o.chamberShape[2]),
            rC * range(rng, o.chamberShape[1], o.chamberShape[2]) },
        q = randQuat(rng),
    }

    local dirs = {}
    local tunnel
    for attempt = 0, o.rerolls do
        -- Each re-roll strays further from the first direction
        local jx, jy, jz = randDir(rng)
        local j = 0.35 + 0.3 * attempt
        local nx, ny, nz = norm(n0x + jx * j, n0y + jy * j, n0z + jz * j)
        dirs[#dirs + 1] = { nx, ny, nz }
        if rC >= o.chamberR[1] then
            tunnel = tryTunnel(rng, s, o, nx, ny, nz, chamber.c, need, edge, rel)
            if tunnel then carve.rerolls = attempt; break end
        end
    end

    if tunnel then
        carve.mode, carve.mouth, carve.axis, carve.path, carve.chamber = "tunnel", tunnel.mouth, tunnel.axis,
            tunnel.path, chamber
        local R = o.tunnelR
        carve.flare = flare(o, tunnel.mouth, tunnel.axis[1], tunnel.axis[2], tunnel.axis[3],
            R * range(rng, o.flare[1], o.flare[2]), R * range(rng, o.flareDepth[1], o.flareDepth[2]) + 0.5 * rel,
            tunnel.cap, R)
        -- Light shafts: thin capsules from inside the chamber out through the rock, not toward the mouth
        carve.shafts = {}
        local nShafts = math.min(rng:getInt(o.shafts[1], o.shafts[2]), MAX_CARVE - (#tunnel.path - 1))
        for _ = 1, nShafts do
            local dx, dy, dz = randDir(rng)
            if dx * tunnel.axis[1] + dy * tunnel.axis[2] + dz * tunnel.axis[3] > 0.3 then
                dx, dy, dz = -dx, -dy, -dz
            end
            local r = range(rng, o.shaftR[1], o.shaftR[2])
            local sx, sy, sz = cx + dx * rC * 0.5, cy + dy * rC * 0.5, cz + dz * rC * 0.5
            local fx, fy, fz = exitPoint(s, sx, sy, sz, dx, dy, dz, rel + r * 2, 2 * reach)
            if fx then
                fx, fy, fz = inside(edge, fx, fy, fz)
                carve.shafts[#carve.shafts + 1] = { sx, sy, sz, r, fx, fy, fz }
            end
        end
    else
        carve.rerolls = o.rerolls
        for _, d in ipairs(dirs) do
            local dent = tryDent(rng, s, o, d[1], d[2], d[3], edge, rel)
            if dent then
                carve.mode, carve.mouth, carve.axis, carve.path, carve.chamber = "dent", dent.mouth, dent.axis,
                    dent.path, dent.chamber
                carve.radius, carve.flare, carve.shafts = dent.radius, dent.flare, {}
                break
            end
        end
    end
    -- Boulders the mouth's funnel would undercut are left out (they would float)
    local f = carve.flare
    if f then
        local reachF = 2.5 * f[12] + (f[4] - f[12]) * (1.9 + f[9] + f[10] + 0.25) + f[8]
        for i = #s.boulderList, 1, -1 do
            local b = s.boulderList[i]
            if math.sqrt((b[1] - f[1]) ^ 2 + (b[2] - f[2]) ^ 2 + (b[3] - f[3]) ^ 2) < reachF + b[4] then
                table.remove(s.boulderList, i)
            end
        end
    end
    return carve
end

--- The capsules the density shader carves for a cave: the path's segments at the tunnel's
--- radius, then the shafts. { ax, ay, az, r, bx, by, bz } each, at most MAX_CARVE.
local function carveCapsules(carve)
    local caps = {}
    for k = 1, #carve.path - 1 do
        local a, b = carve.path[k], carve.path[k + 1]
        caps[#caps + 1] = { a[1], a[2], a[3], carve.radius, b[1], b[2], b[3] }
    end
    for _, sh in ipairs(carve.shafts or {}) do caps[#caps + 1] = sh end
    while #caps > MAX_CARVE do table.remove(caps) end
    return caps
end

--- The carve options: Config.gen.asteroids.carve, with the fields of `opts` over it (when it is a
--- table; `true` keeps the defaults).
local function carveOptions(opts)
    local o = {}
    for k, v in pairs(cfg().carve) do o[k] = v end
    if rawtype(opts) == "table" then
        for k, v in pairs(opts) do o[k] = v end
    end
    return o
end

--- Roll a procedural asteroid. `opts`: sizeClass ("small"|"medium"|"large", rolled
--- from the seed when absent), archetype and composition (forced instead of rolled),
--- detail (x its chips and strata; Config.gen.asteroids.detail of its size class
--- when absent), albedo (x its surface's brightness), carve (a carved cave: true, or a
--- table over Config.gen.asteroids.carve; `shape.carve`, its mode "tunnel", "dent" or "none").
---@param seed integer
---@param opts table|nil
---@return table spec
function AsteroidProcMesh.roll(seed, opts)
    opts = opts or {}
    local c = cfg()
    local rng = RNG.Create(seed)
    local sizeClass = opts.sizeClass or AsteroidProcMesh.SIZE_CLASSES[rng:getInt(1, 3)]
    local big = sizeClass == "large" and 1 or (sizeClass == "medium" and 0.5 or 0)
    local archetype = opts.archetype
        or pickWeighted(rng, AsteroidProcMesh.ARCHETYPES, c.archetypeWeights[sizeClass])
    local composition = opts.composition
        or pickWeighted(rng, AsteroidProcMesh.COMPOSITIONS, c.compositionWeights[archetype])

    -- A fresh stream per stage keeps a forced archetype from shifting the shape
    local shapeRng = RNG.Create(seed * 31 + 7)
    local s = {
        lobes = {}, lobeK = 0.1,
        rubble = {}, rubbleK = 0.04, planes = {}, bevel = 0.01,
        craters = 0, craterR = { 0.05, 0.2 }, basins = 0, basinR = { 0.3, 0.45 },
        boulders = 0, boulderR = { 0.02, 0.05 },
        deform = { 0, 1 }, warp = 0.1, bump = { 0.015, 4 }, fracture = nil, ridge = nil,
        noiseSeed = shapeRng:getUniformRange(0, 500),
    }
    shapes[archetype](shapeRng, s, big)
    while #s.lobes > MAX_LOBES do table.remove(s.lobes) end

    -- Detail by size: chips and strata thin out on small rocks (they read as noise there)
    local detail = opts.detail or (c.detail and c.detail[sizeClass]) or 1
    if s.chipCount then
        s.chipCount = { math.floor(s.chipCount[1] * detail + 0.5), s.chipCount[2], s.chipCount[3], s.chipCount[4] }
    end
    if s.strata and shapeRng:getUniform() > detail then s.strata = nil end
    s.detail = detail

    -- Rubble: smaller lumps stuck on the surface
    for _ = 1, math.min(MAX_RUBBLE, s.rubbleCount or 0) do
        local px, py, pz = surfacePoint(shapeRng, s.lobes, range(shapeRng, 0.85, 1.0))
        s.rubble[#s.rubble + 1] = { px, py, pz, range(shapeRng, s.rubbleR[1], s.rubbleR[2]) }
    end

    -- Cleavage faces: deep cuts, then chips off the edges; a few broken faces on the rest
    if s.deepCuts then
        for _ = 1, s.deepCuts[1] do s.planes[#s.planes + 1] = cutPlane(shapeRng, s, range(shapeRng, s.deepCuts[2], s.deepCuts[3])) end
    end
    if s.chipCuts then
        for _ = 1, s.chipCuts[1] do s.planes[#s.planes + 1] = cutPlane(shapeRng, s, range(shapeRng, s.chipCuts[2], s.chipCuts[3])) end
    end
    if s.cuts and s.cuts > 0 then
        for _ = 1, s.cuts do s.planes[#s.planes + 1] = cutPlane(shapeRng, s, range(shapeRng, 0.65, 0.88)) end
        s.bevel = math.max(s.bevel, 0.02)
    end
    while #s.planes > MAX_PLANES do table.remove(s.planes) end

    -- Chips on the cut body, and the bedding direction of strata
    if s.chipCount then
        local c4 = s.chipCount
        addChips(shapeRng, s, c4[1], c4[2], c4[3], c4[4])
    end
    -- Caves and arches: hollows centred near the surface, some passing right through
    s.holes = {}
    for _ = 1, math.min(12, s.holeCount or 0) do
        local x, y, z = surfacePoint(shapeRng, s.lobes, range(shapeRng, 0.7, 1.0))
        -- The other end: inward and sideways, so tunnels dive in at a slant (and
        -- the longer ones come out elsewhere: arches)
        local dx, dy, dz = randDir(shapeRng)
        local len = range(shapeRng, 0.2, 0.7)
        local bx, by, bz = x * 0.4 + dx * len, y * 0.4 + dy * len, z * 0.4 + dz * len
        s.holes[#s.holes + 1] = { x, y, z, range(shapeRng, 0.07, 0.17), bx, by, bz }
    end
    if s.strata then
        local bx, by, bz
        if s.strata[3] == "flat" then
            -- Along the plate's thin axis: the first lobe's local z
            bx, by, bz = rotate(s.lobes[1].q, 0, 0, 1)
        else
            bx, by, bz = randDir(shapeRng)
        end
        s.strataDir = { bx, by, bz }
    end

    -- Craters: centres on the surface, basins first, then power-law radii (many small, few large)
    s.craterList, s.craterShape = {}, {}
    local rMin, rMax = s.craterR[1], s.craterR[2]
    local total = math.min(MAX_CRATERS, s.craters + (s.basins or 0))
    for i = 1, total do
        local r
        local basin = i <= (s.basins or 0)
        if basin then
            r = range(shapeRng, s.basinR[1], s.basinR[2])
        else
            r = rMin * (rMax / rMin) ^ (shapeRng:getUniform() ^ 2.5)
        end
        local px, py, pz = surfacePoint(shapeRng, s.lobes, basin and 0.97 or 0.99)
        s.craterList[i] = { px, py, pz, r }
        local depth = s.pits and range(shapeRng, 0.6, 0.9) or range(shapeRng, 0.3, 0.5)
        local rim = s.pits and range(shapeRng, 0.0, 0.03) or range(shapeRng, 0.08, 0.2)
        local rimW = range(shapeRng, 0.3, 0.55)
        local floorF = math.min(1, r / 0.25) * range(shapeRng, 0.5, 1.0)
        -- Large craters are shallower for their size
        if r > 0.2 then depth = depth * 0.7 end
        -- and their rims lower: one that stands off a rock no bigger than the crater is a thin shell
        rim = rim * math.min(1, 0.14 / r)
        s.craterShape[i] = { depth, rim, rimW, floorF }
    end

    s.boulderList = {}
    for i = 1, math.min(MAX_BOULDERS, s.boulders) do
        local px, py, pz = surfacePoint(shapeRng, s.lobes, range(shapeRng, 0.98, 1.02))
        s.boulderList[i] = { px, py, pz, s.boulderR[1] * (s.boulderR[2] / s.boulderR[1]) ^ (shapeRng:getUniform() ^ 1.5) }
    end

    -- Fit: the scale that brings the whole rock inside the volume
    local reach = 0
    for _, l in ipairs(s.lobes) do
        reach = math.max(reach, math.sqrt(l.c[1] ^ 2 + l.c[2] ^ 2 + l.c[3] ^ 2) + math.max(l.a[1], l.a[2], l.a[3]))
    end
    for _, r in ipairs(s.rubble) do
        reach = math.max(reach, math.sqrt(r[1] ^ 2 + r[2] ^ 2 + r[3] ^ 2) + r[4])
    end
    reach = reach + s.deform[1] + s.warp * 0.5 + (s.crag and s.crag[1] * 0.65 or 0) + 0.05
    s.fit = 0.9 / reach

    -- Larger bodies: finer, gentler bumps (more octaves); small ones keep coarse relief
    s.bumpOctaves = 4 + math.floor(2 * big + 0.5)

    -- A carved cave, last and on its own stream: the rest of the shape does not depend on it
    if opts.carve then
        s.carve = rollCarve(seed, s, carveOptions(opts.carve), reach, 0.97 / s.fit)
    end

    -- How the surface is broken, on a stream of its own, and the loose parts put right: after the fit
    -- and the cave, which like the veins are laid out over the lobes, planes and craters as rolled
    local extraRng = RNG.Create(seed * 53 + 29)
    settle(s)
    bridge(s)
    s.broken = { range(extraRng, table.unpack(s.brokenBy.faces)), range(extraRng, table.unpack(s.brokenBy.step)),
        range(extraRng, table.unpack(s.brokenBy.freq)) }
    s.brokenBy = nil

    local surface = AsteroidProcMesh.rollSurface(seed, composition, opts.albedo, archetype)

    return {
        seed = seed,
        sizeClass = sizeClass,
        archetype = archetype,
        composition = composition,
        shape = s,
        surface = surface,
    }
end

-- Veins ------------------------------------------------------------------------

local MAX_VEIN_SEGS = 128

--- The veins of a rock, as fractures filled with mineral (the way veins show in
--- real rock): two or three sets of roughly parallel cracks, each set at its own
--- angle, so the sets cross. A vein is a sheet through the rock along a gently
--- wavy path, stepping aside now and then (en echelon), its thickness pinching
--- and swelling and thinning out at its ends; mostly hairlines, a few thicker.
--- The surface shows the veins where it cuts them. Rock units, like the shape.
---@param spec table from roll()
---@return table { segs = { { ax, ay, az, ra, bx, by, bz, rb, ex, ey, ez, h, set } }, roots = { { x, y, z } } }
function AsteroidProcMesh.veins(spec)
    local c = cfg().veins
    local s = spec.shape
    local rng = RNG.Create(spec.seed * 19 + 3)
    local segs, roots = {}, {}
    -- How far the rock reaches: the sheets are swept right through it
    local reach = 0.2
    for _, l in ipairs(s.lobes) do
        reach = math.max(reach, math.sqrt(l.c[1] ^ 2 + l.c[2] ^ 2 + l.c[3] ^ 2) + math.max(l.a[1], l.a[2], l.a[3]))
    end

    -- The rock's broad faces (its cleavage planes, the thin axis of a flat lobe): a vein
    -- lying along one would show as a smear across it, not a line, so veins keep off them
    local faces = {}
    for _, pl in ipairs(s.planes) do faces[#faces + 1] = { pl[1], pl[2], pl[3] } end
    for _, l in ipairs(s.lobes) do
        if math.min(l.a[1], l.a[2], l.a[3]) < 0.5 * math.max(l.a[1], l.a[2], l.a[3]) then
            local x, y, z = rotate(l.q, 0, 0, 1)
            faces[#faces + 1] = { x, y, z }
        end
    end
    local function alongFace(nx, ny, nz)
        for _, f in ipairs(faces) do
            if math.abs(nx * f[1] + ny * f[2] + nz * f[3]) > c.faceClearance then return true end
        end
        return false
    end
    -- A direction not along any face (the best of a few tries)
    local function crackNormal(bx, by, bz, spread)
        local nx, ny, nz
        for _ = 1, 12 do
            local tx, ty, tz = randDir(rng)
            if bx then
                nx, ny, nz = norm(bx + tx * spread, by + ty * spread, bz + tz * spread)
            else
                nx, ny, nz = tx, ty, tz
            end
            if not alongFace(nx, ny, nz) then break end
        end
        return nx, ny, nz
    end

    local nSets = math.floor(range(rng, c.sets[1], c.sets[2] + 0.99))
    local perSet = math.floor(MAX_VEIN_SEGS / nSets)
    for set = 1, nSets do
        -- The set: a crack orientation (its normal), each vein turned a little off it
        local snx, sny, snz = crackNormal(nil, nil, nil, 0)
        local budget = set * perSet
        local nVeins = math.floor(range(rng, c.perSet[1], c.perSet[2] + 0.99))
        for _ = 1, nVeins do
            if #segs >= budget then break end
            local nx, ny, nz = crackNormal(snx, sny, snz, c.spread)
            -- The path's direction in the crack's plane, and the sweep across it
            local ax, ay, az = randDir(rng)
            local d = ax * nx + ay * ny + az * nz
            local ux, uy, uz = norm(ax - nx * d, ay - ny * d, az - nz * d)
            local ex, ey, ez = norm(ny * uz - nz * uy, nz * ux - nx * uz, nx * uy - ny * ux)
            -- Where it passes: somewhere through the rock, offset along the set's normal
            local off = range(rng, -0.8, 0.8) * reach
            local cx = nx * off + ex * range(rng, -0.3, 0.3) * reach
            local cy = ny * off + ey * range(rng, -0.3, 0.3) * reach
            local cz = nz * off + ez * range(rng, -0.3, 0.3) * reach
            local len = reach * range(rng, c.length[1], c.length[2])
            local thick = c.thickness[1] * (c.thickness[2] / c.thickness[1]) ^ (rng:getUniform() ^ 2)
            local n = c.segments
            -- Thickness along the path: a random walk, thinning out at both ends
            local w = range(rng, 0.7, 1.1)
            local widths = {}
            for k = 0, n do
                w = math.max(c.pulse[1], math.min(c.pulse[2], w + (rng:getUniform() - 0.5) * c.pulse[3]))
                local t = k / n
                widths[k] = thick * w * math.min(1, math.sin(math.pi * t) * 2.5 + 0.05)
            end
            -- The path: along u, bending smoothly across the crack (two sines of random phase)
            -- and now and then stepping aside, the step eased in over a couple of segments
            local b1, b2 = range(rng, -1, 1) * c.bend * len, range(rng, -1, 1) * c.bend * 0.4 * len
            local f1, f2 = range(rng, 0.6, 1.4) * math.pi, range(rng, 1.8, 3.2) * math.pi
            local ph1, ph2 = rng:getUniform() * 6.28, rng:getUniform() * 6.28
            local shift, target = 0, 0
            local pts = {}
            for k = 0, n do
                local t = k / n - 0.5
                if k > 0 and rng:getUniform() < c.stepChance then target = target + range(rng, -1, 1) * c.step * reach end
                shift = shift + (target - shift) * 0.5
                local along = t * len
                local across = b1 * math.sin(f1 * t + ph1) + b2 * math.sin(f2 * t + ph2) + shift
                pts[k] = { cx + ux * along + nx * across, cy + uy * along + ny * across, cz + uz * along + nz * across }
            end
            for k = 0, n - 1 do
                if #segs >= budget then break end
                local p, q = pts[k], pts[k + 1]
                segs[#segs + 1] = { p[1], p[2], p[3], widths[k], q[1], q[2], q[3], widths[k + 1],
                    ex, ey, ez, reach * 1.2, (set - 1) / math.max(1, nSets - 1) }
            end
            -- A mining spot where the vein meets the surface: its middle, pushed out to the hull
            local mx, my, mz = norm(pts[math.floor(n / 2)][1], pts[math.floor(n / 2)][2], pts[math.floor(n / 2)][3])
            roots[#roots + 1] = { mx, my, mz }
        end
    end
    return { segs = segs, roots = roots }
end

--- Bake a rock's veins into a volume (RG16F, Config.gen.asteroids.veins.resolution^3)
--- over the same space as its density: R the signed distance across the nearest vein
--- in its half-thicknesses (the vein where |R| < 1), G the distance to it (rock units).
---@param spec table
---@param veins table from veins()
---@param size integer|nil the grid (Config.gen.asteroids.veins.resolution)
---@return Tex3D
function AsteroidProcMesh.bakeVeins(spec, veins, size)
    local shader = Cache.Shader('fullscreen_ndc', 'sdf/asteroid_veins')
    local T = shader:blockType('Params')
    local p = T()
    local n = math.min(MAX_VEIN_SEGS, #veins.segs)
    p.frame.x, p.frame.y = spec.shape.fit, n
    for i = 1, n do
        local g = veins.segs[i]
        local b = (i - 1) * 12
        for k = 0, 11 do p.segs[b + k] = g[k + 1] end
    end
    return TexGen.Volume {
        label  = 'AsteroidProcMesh.veins',
        shader = shader,
        size   = size or cfg().veins.resolution,
        format = TexFormat.RG16F,
        params = p,
    }
end

local function set4(dst, i, v)
    dst[i * 4 + 0], dst[i * 4 + 1], dst[i * 4 + 2], dst[i * 4 + 3] = v[1] or 0, v[2] or 0, v[3] or 0, v[4] or 0
end

local function vec4(field, x, y, z, w)
    field.x, field.y, field.z, field.w = x or 0, y or 0, z or 0, w or 0
end

--- The density shader's `Params` for a spec.
local function buildParams(shader, spec)
    local T = shader:blockType('Params')
    local p = T()
    local s = spec.shape
    vec4(p.frame, s.fit, #s.lobes + #s.necks, s.lobeK, s.deform[1])
    vec4(p.broken, s.broken[1], s.broken[2], s.broken[3])
    local chips = s.chips or {}
    local nChips = math.min(MAX_CHIPS, #chips)
    if s.strata then
        vec4(p.strata, s.strataDir[1], s.strataDir[2], s.strataDir[3], s.strata[1])
    end
    vec4(p.strataB, s.strata and s.strata[2] or 0, 0.25, 0.006, nChips)
    for i = 1, nChips do
        local c = chips[i]
        set4(p.chips, (i - 1) * 2, { c[1], c[2], c[3], c[4] })
        set4(p.chips, (i - 1) * 2 + 1, { c[5], c[6], c[7], c[8] })
    end
    local function putLobe(i, l)
        set4(p.lobes, i * 3, { l.c[1], l.c[2], l.c[3], 0 })
        set4(p.lobes, i * 3 + 1, { l.a[1], l.a[2], l.a[3], 0 })
        set4(p.lobes, i * 3 + 2, l.q)
    end
    for i, l in ipairs(s.lobes) do putLobe(i - 1, l) end
    for i, l in ipairs(s.necks) do putLobe(#s.lobes + i - 1, l) end
    local nPlanes = math.min(MAX_PLANES, #s.planes)
    local nRubble = math.min(MAX_RUBBLE, #s.rubble)
    local nCraters = math.min(MAX_CRATERS, #s.craterList)
    local nBoulders = math.min(MAX_BOULDERS, #s.boulderList)
    vec4(p.counts, nPlanes, nRubble, nCraters, nBoulders)
    vec4(p.blend, s.bevel, s.rubbleK, 0.012, s.warp)
    vec4(p.noiseA, s.noiseSeed, s.bump[1], s.bump[2], s.bumpOctaves)
    if s.fracture then
        vec4(p.noiseB, s.fracture[1], s.fracture[2], s.fracture[3], s.ridge and s.ridge[1] or 0)
    else
        vec4(p.noiseB, 0, 0, 0, s.ridge and s.ridge[1] or 0)
    end
    vec4(p.ridgeA, s.ridge and s.ridge[2] or 0, s.ejecta and 1 or 0, s.deform[2], #s.holes)
    if s.crag then vec4(p.crag, s.crag[1], s.crag[2], s.crag[3], s.crag[4]) end
    for i, h in ipairs(s.holes) do
        set4(p.holes, (i - 1) * 2, { h[1], h[2], h[3], h[4] })
        set4(p.holes, (i - 1) * 2 + 1, { h[5], h[6], h[7], 0 })
    end
    for i = 1, nPlanes do set4(p.planes, i - 1, s.planes[i]) end
    for i = 1, nRubble do set4(p.rubble, i - 1, s.rubble[i]) end
    for i = 1, nCraters do
        set4(p.craters, i - 1, s.craterList[i])
        set4(p.craterShape, i - 1, s.craterShape[i])
    end
    for i = 1, nBoulders do set4(p.boulders, i - 1, s.boulderList[i]) end
    -- The carved cave: left all zero (off) without one
    local cv = s.carve
    if cv and cv.mode ~= "none" then
        local caps = carveCapsules(cv)
        -- A dent is its funnel alone; a tunnel's chamber is carved as an ellipsoid
        vec4(p.carve, #caps, cv.mode == "tunnel" and 1 or 0, cv.noise, cv.noiseFreq)
        for i, cap in ipairs(caps) do
            set4(p.carveCaps, (i - 1) * 2, { cap[1], cap[2], cap[3], cap[4] })
            set4(p.carveCaps, (i - 1) * 2 + 1, { cap[5], cap[6], cap[7], 0 })
        end
        local ch = cv.chamber
        set4(p.carveRoom, 0, { ch.c[1], ch.c[2], ch.c[3], 0 })
        set4(p.carveRoom, 1, { ch.a[1], ch.a[2], ch.a[3], 0 })
        set4(p.carveRoom, 2, ch.q)
        local f = cv.flare
        if f then
            set4(p.carveMouth, 0, { f[1], f[2], f[3], f[4] })
            set4(p.carveMouth, 1, { f[5], f[6], f[7], f[8] })
            set4(p.carveMouth, 2, { f[9], f[10], f[11], f[12] })
        end
    end
    return p
end

--- One density volume of the spec at `res`^3.
---@return Tex3D
function AsteroidProcMesh.density(spec, res)
    local shader = Cache.Shader('fullscreen_ndc', 'sdf/asteroid_proc')
    return TexGen.Volume {
        label  = 'AsteroidProcMesh.density',
        shader = shader,
        size   = res,
        format = TexFormat.R32F,
        params = buildParams(shader, spec),
    }
end

--- A fingerprint of everything that shapes the spec's mesh (its shape numbers,
--- the grid and the generator's cache version): the disk cache's key, so a
--- changed config or generator never loads a stale mesh.
---@return string
function AsteroidProcMesh.fingerprint(spec)
    local c = cfg()
    -- A polynomial hash of the numbers' text, mod a prime below 2^31 (exact in doubles)
    local P = 2147483629
    local h = 7
    local function mix(x)
        local str = string.format("%.5g;", x)
        for i = 1, #str do h = (h * 131 + str:byte(i)) % P end
    end
    local function walk(t)
        local keys = {}
        for k in pairs(t) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        for _, k in ipairs(keys) do
            local v = t[k]
            mix(#tostring(k))
            if rawtype(v) == "table" then walk(v)
            elseif rawtype(v) == "number" then mix(v)
            elseif rawtype(v) == "boolean" then mix(v and 1 or 0) end
        end
    end
    walk(spec.shape)
    for _, r in ipairs(c.lodResolutions) do mix(r) end
    mix(c.radius); mix(c.cacheVersion)
    return string.format("%08x", h)
end

--- Create a directory and every missing parent. Handles both POSIX paths and
--- Windows paths (drive letters, and mixed '/' and '\\' separators).
local function makeDirs(path)
    path = path:gsub("[/\\]+$", "")
    if path == "" or File.IsDir(path) then return true end
    local parent = path:match("^(.*)[/\\][^/\\]+$")
    if parent and parent ~= path and not makeDirs(parent) then return false end
    return Directory.Create(path)
end

local function cachePath(dir, fp, lod)
    return string.format("%s/%s_lod%d.mesh", dir, fp, lod)
end

-- The mesh's placement in its volume (centre and scale), next to the cached meshes:
-- the veins' volume is read through it
local function xformPath(dir, fp)
    return string.format("%s/%s.xform", dir, fp)
end

local function saveXform(dir, fp, x)
    local f = io.open(xformPath(dir, fp), "w")
    if f then f:write(string.format("%.9g %.9g %.9g %.9g\n", x[1], x[2], x[3], x[4])); f:close() end
end

local function loadXform(dir, fp)
    local f = io.open(xformPath(dir, fp), "r")
    if not f then return nil end
    local line = f:read("*l")
    f:close()
    local a, b, c, d = (line or ""):match("(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
    if not d then return nil end
    return { tonumber(a), tonumber(b), tonumber(c), tonumber(d) }
end

--- The spec's meshes from the disk cache, or nil when any LOD is missing.
local function loadCached(dir, fp, lodRanges)
    for i = 1, #lodRanges do
        if not File.Exists(cachePath(dir, fp, i - 1)) then return nil end
    end
    if not File.Exists(xformPath(dir, fp)) then return nil end
    local lodMesh = LodMesh.Create()
    for i = 1, #lodRanges do
        lodMesh:add(Mesh.Load(cachePath(dir, fp, i - 1)), lodRanges[i][1], lodRanges[i][2])
        FrameScheduler:checkpoint()
    end
    return lodMesh
end

--- Build the spec's LodMesh: one mesh per LOD range, each from a coarser volume. In a task
--- (`FrameScheduler`), the frames are drawn between the steps of each level: its volume, its
--- surface, its occlusion.
--- All LODs share the most detailed one's centring and scale, so they line up.
--- With `cacheDir`, the meshes are loaded from there when an earlier run saved
--- them (keyed by `fingerprint`), and saved there after generating.
---@param spec table from roll()
---@param lodRanges table|nil { {min, max}, ... } raw distances (AsteroidMeshPool's by default)
---@param cacheDir string|nil
---@return LodMesh, table stats { ms, verts, cached, xform = { cx, cy, cz, scale }, cave = caveFrame(spec, xform) }
function AsteroidProcMesh.generate(spec, lodRanges, cacheDir)
    local t0 = TimeStamp.Now()
    local c = cfg()
    lodRanges = lodRanges
        or require("Modules.CelestialObjects.Systems.AsteroidMeshPool").getLodRanges()

    local fp = cacheDir and AsteroidProcMesh.fingerprint(spec)
    if fp then
        local cached = loadCached(cacheDir, fp, lodRanges)
        if cached then
            local xform = loadXform(cacheDir, fp)
            return cached, { ms = t0:getElapsedMs(), verts = 0, cached = true, xform = xform,
                cave = AsteroidProcMesh.caveFrame(spec, xform) }
        end
    end

    -- A folder that cannot be made (read-only, no space) only turns the cache off
    if fp and (not makeDirs(cacheDir) or not File.IsDir(cacheDir)) then
        Log.Warn("AsteroidProcMesh: cannot write the mesh cache at %s; not caching", cacheDir)
        fp = nil
    end

    profiler:start()
    local lodMesh = LodMesh.Create()
    local resolutions = c.lodResolutions
    local center, scale
    local verts = 0
    for i = 1, #lodRanges do
        local r = math.max(6, math.floor(resolutions[math.min(i, #resolutions)]))
        -- The volume is read back in the frame it is drawn: read in a later one, it would wait on that
        -- frame's whole queue.
        local volume = AsteroidProcMesh.density(spec, r)
        local field = SDF.FromTex3D(volume)
        FrameScheduler:checkpoint()
        -- Crumbs and boulders that the cuts and ridges left hanging in the open
        field:dropLoose(LOOSE_SHARE)
        field:computeNormals()
        local mesh = field:toMesh()
        FrameScheduler:checkpoint()
        mesh:computeOcclusion(volume, 0.1)
        FrameScheduler:checkpoint()
        if not center then
            center = Vec3f(0, 0, 0)
            mesh:getCenter(center)
            mesh:translate(-center.x, -center.y, -center.z)
            local radius = mesh:getRadius()
            scale = radius > 1e-6 and c.radius / radius or 1
            verts = mesh:getVertexCount()
        else
            mesh:translate(-center.x, -center.y, -center.z)
        end
        mesh:scaleUniform(scale)
        -- Saved before `add`, which takes the mesh over
        if fp then mesh:save(cachePath(cacheDir, fp, i - 1)) end
        lodMesh:add(mesh, lodRanges[i][1], lodRanges[i][2])
    end
    profiler:stop()
    local xform = { center.x, center.y, center.z, scale }
    if fp then saveXform(cacheDir, fp, xform) end
    return lodMesh, { ms = t0:getElapsedMs(), verts = verts, cached = false, xform = xform,
        cave = AsteroidProcMesh.caveFrame(spec, xform) }
end

--- The spec's carved cave in its mesh's coordinates (through `xform`, generate's { cx, cy, cz,
--- scale }, as the vertices are), or nil when it has none or no xform is given:
---   mode     "tunnel", "dent" (a shallow hangar at the mouth) or "none"
---   rerolls  the paths rolled again before this one (or before giving up on a tunnel)
--- and, unless the mode is "none":
---   mouth    where the tunnel leaves the rock's outline (its noiseless surface)
---   axis     the mouth's outward direction (unit)
---   path     points from outside the mouth to the chamber's centre: the tunnel's core line
---   radius   the tunnel's radius (its walls are only ever wider)
---   rimRadius  the mouth funnel's radius at the surface (its outline wanders wider)
---   chamber  { centre, radii, rotation }: an ellipsoid (radii along its rotated axes); a dent's
---            bounds its hollow (its third axis the dent's tilted axis)
---   shafts   { { from, to, radius } }: thin light shafts from the chamber to the surface
---@param spec table from roll()
---@param xform table|nil { cx, cy, cz, scale }
---@return table|nil
function AsteroidProcMesh.caveFrame(spec, xform)
    local cv = spec.shape.carve
    if not cv or not xform then return nil end
    if cv.mode == "none" then return { mode = "none", rerolls = cv.rerolls } end
    local fit, scale = spec.shape.fit, xform[4]
    local function at(x, y, z)
        return { (x * fit - xform[1]) * scale, (y * fit - xform[2]) * scale, (z * fit - xform[3]) * scale }
    end
    local path = {}
    for i, v in ipairs(cv.path) do path[i] = at(v[1], v[2], v[3]) end
    local shafts = {}
    for i, sh in ipairs(cv.shafts or {}) do
        shafts[i] = { from = at(sh[1], sh[2], sh[3]), to = at(sh[5], sh[6], sh[7]), radius = sh[4] * fit * scale }
    end
    local ch = cv.chamber
    return {
        mode = cv.mode,
        rerolls = cv.rerolls,
        mouth = at(cv.mouth[1], cv.mouth[2], cv.mouth[3]),
        axis = { cv.axis[1], cv.axis[2], cv.axis[3] },
        path = path,
        radius = cv.radius * fit * scale,
        rimRadius = cv.flare and cv.flare[4] * fit * scale or nil,
        chamber = {
            centre = at(ch.c[1], ch.c[2], ch.c[3]),
            radii = { ch.a[1] * fit * scale, ch.a[2] * fit * scale, ch.a[3] * fit * scale },
            rotation = { ch.q[1], ch.q[2], ch.q[3], ch.q[4] },
        },
        shafts = shafts,
    }
end

-- Metres in a game unit: the ground's stones are sized by the metre.
local metresPerUnit
local UserSettings

--- Write the spec's surface into a params block with `surfA` to `surfE` (include/asteroid_surface.glsl:
--- the asteroid_proc materials' MaterialParams, the belt's InstanceParams, the debris' blocks).
--- How fine the ground is drawn (surfA.x) is the Asteroid Detail setting's now; a block kept longer than a frame
--- takes it from its draw instead.
function AsteroidProcMesh.writeSurface(p, spec)
    metresPerUnit = metresPerUnit or 1 / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem")
    UserSettings = UserSettings or require("Shared.UserSettings")
    local s = spec.surface
    vec4(p.surfA, UserSettings.asteroidGround(), s.seed, s.regolith, s.metal)
    vec4(p.surfB, s.rock[1], s.rock[2], s.rock[3], s.albedo)
    vec4(p.surfC, s.regolithTint[1], s.regolithTint[2], s.regolithTint[3], s.ice)
    vec4(p.surfD, s.boulders, s.craters, s.blocks, metresPerUnit)
    vec4(p.surfE, s.tone, s.streaks, s.fresh, s.craterDepth)
end

--- A one-line description of a spec (logs, the showcase's labels).
function AsteroidProcMesh.describe(spec)
    local s = spec.shape
    return string.format("%s %s-type (%s): %d lobes, %d facets, %d chips, %d craters, %d boulders, %d rubble%s",
        spec.archetype, spec.composition, spec.sizeClass, #s.lobes, #s.planes, #(s.chips or {}), #s.craterList,
        #s.boulderList, #s.rubble, (s.strata and ", strata" or "")
        .. (#s.holes > 0 and string.format(", %d caves", #s.holes) or "")
        .. (s.carve and string.format(", carved (%s)", s.carve.mode) or ""))
end

return AsteroidProcMesh
