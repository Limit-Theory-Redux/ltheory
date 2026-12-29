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
local AsteroidCaves = require('Core.ECS.Mesh.CelestialObjects.AsteroidCaves')
local AsteroidLobes = require('Core.ECS.Mesh.CelestialObjects.AsteroidLobes')
local profiler = QuickProfiler("Generate Procedural Asteroid", false, false, false)

local AsteroidProcMesh = {}

local MAX_LOBES, MAX_PLANES, MAX_RUBBLE, MAX_CRATERS, MAX_BOULDERS, MAX_CHIPS = 8, 16, 32, 48, 32, 48
-- A piece of a rock that hangs on nothing is dropped when it is under this share of the largest piece.
local LOOSE_SHARE = 0.02
-- How far round a vertex the rock shades it, in its volume (which is 1 across).
local OCCLUSION_RADIUS = 0.1
-- Texels of a volume drawn a frame, when the frames go on meanwhile.
local TEXELS_A_FRAME = 300000

--- Archetypes in a fixed order (weights tables are keyed by name; iterating a
--- fixed list keeps the pick deterministic).
AsteroidProcMesh.ARCHETYPES = { "chunk", "crag", "slab", "rubble", "binary", "elongated", "cratered", "shard", "metallic" }
AsteroidProcMesh.COMPOSITIONS = { "C", "S", "M", "D" }
AsteroidProcMesh.SIZE_CLASSES = { "small", "medium", "large" }

local range, randDir = AsteroidLobes.range, AsteroidLobes.randDir
local norm, randQuat, rotate = AsteroidLobes.norm, AsteroidLobes.randQuat, AsteroidLobes.rotate
local lobe, lobeLevel = AsteroidLobes.lobe, AsteroidLobes.lobeLevel
local support, surfacePoint, underPlanes = AsteroidLobes.support, AsteroidLobes.surfacePoint, AsteroidLobes.underPlanes

local function cfg() return Config.gen.asteroids end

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

--- A plane cutting the body: normal n, at `frac` of its reach along n.
local function cutPlane(rng, s, frac)
    local nx, ny, nz = randDir(rng)
    return { nx, ny, nz, support(s.lobes, nx, ny, nz) * frac }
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

    -- How the surface is broken, on a stream of its own, and the loose parts put right: after the fit, which like the
    -- veins is laid out over the lobes, planes and craters as rolled
    local extraRng = RNG.Create(seed * 53 + 29)
    settle(s)
    bridge(s)
    s.broken = { range(extraRng, table.unpack(s.brokenBy.faces)), range(extraRng, table.unpack(s.brokenBy.step)),
        range(extraRng, table.unpack(s.brokenBy.freq)) }
    s.brokenBy = nil

    -- A carved cave, last and on its own stream: the rest of the shape does not depend on it
    if opts.carve then
        s.carve = AsteroidCaves.roll(seed, s, AsteroidCaves.options(opts.carve), reach, 0.97 / s.fit)
    end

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
        local caps = AsteroidCaves.capsules(cv)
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
        local cut = cv.cut
        if cut then
            local at, n, e = cut.floor, cut.axis, cut.e1
            set4(p.carveCut, 0, { at[1], at[2], at[3], cut.long })
            set4(p.carveCut, 1, { n[1], n[2], n[3], cut.wide })
            set4(p.carveCut, 2, { e[1], e[2], e[3], cut.round * math.min(cut.long, cut.wide) })
            set4(p.carveCut, 3, { cut.benches, cut.benchHigh, cut.benchWide, cut.noise })
        end
    end
    return p
end

--- What `TexGen` draws the spec's density volume at `res`^3 with.
local function densityOptions(spec, res)
    local shader = Cache.Shader('fullscreen_ndc', 'sdf/asteroid_proc')
    return {
        label  = 'AsteroidProcMesh.density',
        shader = shader,
        size   = res,
        format = TexFormat.R32F,
        params = buildParams(shader, spec),
    }
end

--- One density volume of the spec at `res`^3.
---@return Tex3D
function AsteroidProcMesh.density(spec, res)
    return TexGen.Volume(densityOptions(spec, res))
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
    for _, r in ipairs(spec.resolutions or c.lodResolutions) do mix(r) end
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

--- The mesh of the spec's surface out of a volume of `res`^3 texels, with its occlusion, made at once.
---@return Mesh
local function meshLevel(spec, res)
    local volume = AsteroidProcMesh.density(spec, res)
    local field = SDF.FromTex3D(volume)
    -- Crumbs and boulders that the cuts and ridges left hanging in the open
    field:dropLoose(LOOSE_SHARE)
    field:computeNormals()
    local mesh = field:toMesh()
    mesh:computeOcclusion(volume, OCCLUSION_RADIUS)
    return mesh
end

--- `meshLevel` of each of `sizes` in a task, over frames that go on meanwhile: some slices of the volumes are
--- drawn a frame, a thread makes each surface, and a band of an occlusion is drawn a frame. A level's step
--- starts while the ones before it are on their way back from the GPU.
---@return Mesh[]
local function meshLevels(spec, sizes)
    local volumes, surfaces, meshes, shades = {}, {}, {}, {}
    for i, res in ipairs(sizes) do
        local job = TexGen.VolumeJob(densityOptions(spec, res))
        while not job:drawSlices(Renderer, math.max(1, math.floor(TEXELS_A_FRAME / (res * res)))) do
            FrameScheduler:nextFrame()
        end
        volumes[i] = job:volume()
        surfaces[i] = SDF.MeshJob(volumes[i], LOOSE_SHARE)
        FrameScheduler:nextFrame()
    end
    -- A task that is ended early (`FrameScheduler:finish`) has no more frames to wait for: its jobs are waited for.
    for i, surface in ipairs(surfaces) do
        while not surface:poll() do
            if FrameScheduler:inTask() then FrameScheduler:nextFrame() else surface:wait(Renderer) end
        end
        meshes[i] = surface:takeMesh()
        shades[i] = meshes[i]:occlusionJob(volumes[i], OCCLUSION_RADIUS)
        shades[i]:poll(Renderer)
        FrameScheduler:nextFrame()
    end
    for _, shade in ipairs(shades) do
        while not shade:poll(Renderer) do
            if FrameScheduler:inTask() then FrameScheduler:nextFrame() else shade:wait(Renderer) end
        end
    end
    return meshes
end

--- Build the spec's LodMesh: one mesh per LOD range, each from a coarser volume. In a task
--- (`FrameScheduler`), the frames go on while the meshes are made (`meshLevels`).
--- All LODs share the most detailed one's centring and scale, so they line up.
--- A spec's own `resolutions` stand in for the config's (`lodResolutions`).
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
    local resolutions = spec.resolutions or c.lodResolutions
    local sizes = {}
    for i = 1, #lodRanges do
        sizes[i] = math.max(6, math.floor(resolutions[math.min(i, #resolutions)]))
    end
    local meshes = FrameScheduler:inTask() and meshLevels(spec, sizes)
    local center, scale
    local verts = 0
    for i = 1, #lodRanges do
        local mesh = meshes and meshes[i] or meshLevel(spec, sizes[i])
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
        FrameScheduler:checkpoint()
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
---   cut      the pit the mouth lies in the floor of, when it has one: { floor (its middle), axis (out), e1 (along it),
---            e2, long, wide (half sizes), round (its corners' radius), down (its floor under the ground at its
---            middle), deep (how high its walls are meant to be), gate (how far along e1 the mouth is), benches, benchHigh, benchWide, noise (how far its broken walls
----            step back) }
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
    local ch, k = cv.chamber, fit * scale
    local cut = cv.cut and { floor = at(cv.cut.floor[1], cv.cut.floor[2], cv.cut.floor[3]), axis = cv.cut.axis,
        e1 = cv.cut.e1, e2 = cv.cut.e2, long = cv.cut.long * k, wide = cv.cut.wide * k,
        round = cv.cut.round * math.min(cv.cut.long, cv.cut.wide) * k, down = cv.cut.down * k,
        deep = cv.cut.deep * k, gate = cv.cut.gate * k, benches = cv.cut.benches, benchHigh = cv.cut.benchHigh * k, benchWide = cv.cut.benchWide * k,
        noise = cv.cut.noise * k } or nil
    return {
        mode = cv.mode,
        cut = cut,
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
