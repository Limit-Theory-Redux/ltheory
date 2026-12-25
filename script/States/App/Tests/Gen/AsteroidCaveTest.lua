-- Carved asteroid caves (`AsteroidProcMesh.roll` with `carve`): for every archetype and six seeds of
-- large rocks with a cave:
-- - the rock rolls and generates;
-- - rays along the cave's path (outside the mouth to the chamber's centre) meet no rock at the 64^3 LOD;
-- - of rays out from a tunnel's chamber centre, at least 80 % meet rock (the chamber is closed but for
--   its tunnel and shafts);
-- - a seed rolls the same fingerprint twice, and its carved and plain rolls differ;
-- - its plain roll's fingerprint is the golden one: the cave draws on a stream of its own, so rocks
--   without one (and their disk cache) are unchanged;
-- - a cached mesh gives the same cave frame as a generated one;
-- - on the kinds of rock a base may have, a base's cut is dug whole, with its way in clear, and the rock the shader
--   makes is the one the cut's place was measured on (`AsteroidSurface`).
-- The caves are counted by mode (tunnel, dent, none) and re-rolls and logged; a fallback is never a
-- failure. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/AsteroidCaveTest
local Application      = require("States.Application")
local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local AsteroidSurface  = require("Core.ECS.Mesh.CelestialObjects.AsteroidSurface")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local HullRays         = require("Shared.Helpers.HullRays")
local Rulesets         = require("Config.Gen.Rulesets")

---@class GenAsteroidCaveTest: Application
local AsteroidCaveTest = Subclass("GenAsteroidCaveTest", Application)

local SEEDS, CUTS = 6, 4
local RAY_LOD = 2        -- the 64^3 level
local CHAMBER_RAYS = 160
local CHAMBER_CLOSED = 0.8
-- The share of a rock's vertices that lie on `AsteroidSurface`, but for its relief (rock units): the others are its
-- boulders, its cut and its cave.
local ON_SURFACE, RELIEF = 0.7, 0.04

-- The fingerprints of the plain (uncarved) large rocks of each archetype, seeds `seedOf(a, 1..6)`.
-- They change only with the generator's cache version, lod grids or radius (Config.gen.asteroids).
local GOLDEN = {
    chunk     = { "69f1f550", "727ecf5c", "1449a6e9", "3ddf1559", "5195416d", "777e7022" },
    crag      = { "1d2cf741", "30205f25", "5fe322a6", "7b89ad27", "56c30d14", "5800b2b8" },
    slab      = { "0b6df702", "0cd5bb9b", "0d07bc5f", "341789df", "44b90548", "54864ebf" },
    rubble    = { "57b8cca8", "44a9d8d1", "73e09dbe", "00ee8820", "2b041342", "3bbe9e48" },
    binary    = { "41f6f93c", "624eb1de", "34cd50ab", "20ccba3c", "7e536173", "06cb718f" },
    elongated = { "2791e962", "40e9708f", "1cc1dee5", "307fa1f3", "56745b6c", "666f33b9" },
    cratered  = { "18f52ad5", "575c2437", "7ac8adef", "4a33993f", "30e3073d", "11bd515f" },
    shard     = { "40312dfb", "272c75cc", "62b5ea03", "60e1cfbc", "3eb5a98f", "0397f340" },
    metallic  = { "66304e3a", "2a2b4ca4", "0b121e8c", "466f419e", "0eef9234", "60fe8adf" },
}

-- A cut as a mining outpost's (`Rulesets.Bases.Standard`), in shares of the rock's size.
local CUT = { long = 0.42, wide = 0.26, round = 0.4, deep = 0.22, gate = -0.15, tunnel = 0.08, benches = 1,
    benchHigh = 0.09, benchWide = 0.04, noise = 0.02 }

local function seedOf(archetypeIndex, k) return 1000 + k * 7919 + archetypeIndex * 104729 end

function AsteroidCaveTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenAsteroidCaveTest: " .. what .. " FAILED", ...)
    end
    return ok
end

local function v3(t) return Vec3f(t[1], t[2], t[3]) end

---How many of `n` directions spread evenly over the sphere (a Fibonacci spiral) meet the trimesh
---`body` within `reach` of `at`.
local function raysHitting(body, at, n, reach)
    local hits = 0
    local origin = v3(at)
    local golden = math.pi * (3 - math.sqrt(5))
    for i = 0, n - 1 do
        local y = 1 - 2 * (i + 0.5) / n
        local r = math.sqrt(1 - y * y)
        local x, z = math.cos(golden * i) * r, math.sin(golden * i) * r
        if body:castLocalRay(origin, Vec3f(x * reach, y * reach, z * reach), 1) >= 0 then hits = hits + 1 end
    end
    return hits
end

---The first segment of the cave's path that meets rock on the trimesh `body` (nil when all are clear).
local function blockedSegment(body, path)
    for i = 1, #path - 1 do
        local a, b = path[i], path[i + 1]
        local t = body:castLocalRay(v3(a), Vec3f(b[1] - a[1], b[2] - a[2], b[3] - a[3]), 1)
        if t >= 0 then return i, t end
    end
    return nil
end

local function sameFrame(a, b)
    if not a or not b or a.mode ~= b.mode or #(a.path or {}) ~= #(b.path or {}) then return false end
    for i, p in ipairs(a.path or {}) do
        for k = 1, 3 do
            if math.abs(p[k] - b.path[i][k]) > 1e-4 then return false end
        end
    end
    return true
end

function AsteroidCaveTest:checkRock(a, kind, k, tally)
    local seed = seedOf(a, k)
    local name = string.format("%s seed %d", kind, seed)
    local opts = { sizeClass = "large", archetype = kind, carve = true }
    local ok, spec = pcall(AsteroidProcMesh.roll, seed, opts)
    if not self:check(ok, "%s: rolls with a cave (%s)", name, ok and "" or tostring(spec)) then return end
    local again = AsteroidProcMesh.roll(seed, opts)
    local plain = AsteroidProcMesh.roll(seed, { sizeClass = "large", archetype = kind })
    local fp, fpPlain = AsteroidProcMesh.fingerprint(spec), AsteroidProcMesh.fingerprint(plain)
    self:check(fp == AsteroidProcMesh.fingerprint(again), "%s: the same fingerprint twice", name)
    self:check(fp ~= fpPlain, "%s: carved and plain fingerprints differ (%s)", name, fp)
    self:check(plain.shape.carve == nil and fpPlain == GOLDEN[kind][k],
        "%s: the plain roll's fingerprint is the golden one (%s, golden %s)", name, fpPlain, GOLDEN[kind][k])

    local genOk, lodMesh, stats = pcall(AsteroidProcMesh.generate, spec)
    if not self:check(genOk and lodMesh ~= nil, "%s: generates (%s)", name, genOk and "" or tostring(lodMesh)) then
        return
    end
    local cave = stats.cave
    if not self:check(cave ~= nil and spec.shape.carve ~= nil, "%s: a cave frame with the mesh", name) then return end
    tally[cave.mode] = (tally[cave.mode] or 0) + 1
    tally.rerolls = (tally.rerolls or 0) + (cave.rerolls or 0)
    Log.Info("GenAsteroidCaveTest: %s: %s after %d re-rolls, %d path points, %d shafts", name, cave.mode,
        cave.rerolls or 0, #(cave.path or {}), #(cave.shafts or {}))
    if cave.mode == "none" then return end

    local axisLen = math.sqrt(cave.axis[1] ^ 2 + cave.axis[2] ^ 2 + cave.axis[3] ^ 2)
    self:check(math.abs(axisLen - 1) < 1e-4 and cave.radius > 0, "%s: a unit mouth axis and a tunnel radius", name)

    local mesh = AsteroidMeshPool.meshAt(lodMesh, RAY_LOD)
    local body = HullRays.of(mesh)
    local seg, t = blockedSegment(body, cave.path)
    self:check(seg == nil, "%s (%s): the path is clear at the 64^3 LOD (segment %s meets rock at %.2f)", name,
        cave.mode, tostring(seg), t or 0)
    if cave.mode == "tunnel" then
        local hits = raysHitting(body, cave.chamber.centre, CHAMBER_RAYS, 3)
        tally.closedMin = math.min(tally.closedMin or 1, hits / CHAMBER_RAYS)
        self:check(hits >= CHAMBER_CLOSED * CHAMBER_RAYS, "%s: the chamber is closed (%d of %d rays meet rock)", name,
            hits, CHAMBER_RAYS)
    end
end

---The share of the vertices of `mesh` that lie on the surface its spec's `shape` has in Lua.
local function onSurface(mesh, shape, xform)
    local on, n = 0, 0
    for i = 0, mesh:getVertexCount() - 1, 23 do
        local v = mesh:getVertex(i)
        local d = AsteroidSurface.dist(shape, (v.px / xform[4] + xform[1]) / shape.fit,
            (v.py / xform[4] + xform[2]) / shape.fit, (v.pz / xform[4] + xform[3]) / shape.fit)
        n = n + 1
        if math.abs(d) < RELIEF then on = on + 1 end
    end
    return on / n
end

---A rock with a cut dug for a base (`AsteroidCuts`): its floor is level and open to space, walls stand round it, and
---the tunnel's mouth lies in its floor.
function AsteroidCaveTest:checkCut(a, kind, k)
    local seed = seedOf(a, k)
    local name = string.format("%s seed %d with a cut", kind, seed)
    local ok, spec = pcall(AsteroidProcMesh.roll, seed,
        { sizeClass = "large", archetype = kind, carve = { cut = CUT } })
    if not self:check(ok, "%s: rolls (%s)", name, ok and "" or tostring(spec)) then return end
    local lodMesh, stats = AsteroidProcMesh.generate(spec)
    local cut = stats.cave and stats.cave.cut
    if not self:check(cut ~= nil, "%s: its cave frame has the cut", name) then return end
    local mesh = AsteroidMeshPool.meshAt(lodMesh, RAY_LOD)
    local on = onSurface(mesh, spec.shape, stats.xform)
    self:check(on >= ON_SURFACE, "%s: %.2f of it lies on its surface in Lua", name, on)
    local body = HullRays.of(mesh)
    local up, open, level, walls, n = cut.axis, 0, 0, 0, 24
    for i = 0, n - 1 do
        local w = i * 2 * math.pi / n
        local c, s = math.cos(w), math.sin(w)
        local at, out = {}, {}
        for k = 1, 3 do
            at[k] = cut.floor[k] + (cut.e1[k] * c * cut.long + cut.e2[k] * s * cut.wide) * 0.6
                + up[k] * cut.deep * 0.4
            out[k] = cut.e1[k] * c * cut.long + cut.e2[k] * s * cut.wide
        end
        if body:castLocalRay(v3(at), Vec3f(up[1] * 3, up[2] * 3, up[3] * 3), 1) < 0 then open = open + 1 end
        -- The way in's hole goes on down, its edge rounded.
        local down = body:castLocalRay(v3(at), Vec3f(-up[1] * cut.deep, -up[2] * cut.deep, -up[3] * cut.deep), 1)
        local hole = math.sqrt((c * cut.long * 0.6 - cut.gate) ^ 2 + (s * cut.wide * 0.6) ^ 2)
        if down < 0 or math.abs(down - 0.4) < 0.15 or hole < stats.cave.radius * 1.6 then level = level + 1 end
        if body:castLocalRay(v3(at), Vec3f(out[1], out[2], out[3]), 1) >= 0 then walls = walls + 1 end
    end
    self:check(open == n and level >= n - 2, "%s: its floor is open and level (%d, %d of %d)", name, open, level, n)
    self:check(walls >= n * 0.6, "%s: walls stand round it (%d of %d)", name, walls, n)
    -- The ground past its walls' tops, seen from above: at least half its walls' height over its floor, but for a
    -- spill or two. Its outline is a rounded rectangle: an ellipse would pass inside its corners.
    local off, high = cut.benches * cut.benchWide + cut.noise + 0.12 * math.max(cut.deep, cut.down), 0
    local corner = 0.45 + 0.55 * cut.round / math.min(cut.long, cut.wide)
    local function squared(v) return (v < 0 and -1 or 1) * math.abs(v) ^ corner end
    for i = 0, n - 1 do
        local w = (i + 0.5) * 2 * math.pi / n
        local c, s = squared(math.cos(w)), squared(math.sin(w))
        local at = {}
        for k = 1, 3 do
            at[k] = cut.floor[k] + (cut.e1[k] * c * (cut.long + off) + cut.e2[k] * s * (cut.wide + off)) * 1.1
                + up[k] * 2
        end
        local reach = 2 - cut.deep * 0.5
        if body:castLocalRay(v3(at), Vec3f(-up[1] * reach, -up[2] * reach, -up[3] * reach), 1) >= 0 then
            high = high + 1
        end
    end
    self:check(high >= n * 0.8, "%s: its rim stands high all round (%d of %d)", name, high, n)
    if stats.cave.mode == "tunnel" then
        local seg, t = blockedSegment(body, stats.cave.path)
        self:check(seg == nil, "%s: the way in is clear (leg %s of %d meets rock at %.2f)", name, tostring(seg),
            #stats.cave.path - 1, t or 0)
    end
    Log.Info("GenAsteroidCaveTest: %s: %s, %d of %d walls, %d of %d rim, %.2f on its surface", name, stats.cave.mode,
        walls, n, high, n, on)
end

---A generated mesh saved to a disk cache and loaded back gives the same cave frame.
function AsteroidCaveTest:checkCached(seed)
    local dir = string.format("%s/ltr_asteroid_cave_test_%d", os.getenv("TMPDIR") or os.getenv("TEMP") or ".", seed)
    local spec = AsteroidProcMesh.roll(seed, { sizeClass = "large", archetype = "crag", carve = true })
    local fp = AsteroidProcMesh.fingerprint(spec)
    local function clear()
        for i = 0, #AsteroidMeshPool.getLodRanges() - 1 do os.remove(string.format("%s/%s_lod%d.mesh", dir, fp, i)) end
        os.remove(string.format("%s/%s.xform", dir, fp))
        os.remove(dir)
    end
    clear()
    local _, made = AsteroidProcMesh.generate(spec, nil, dir)
    local _, loaded = AsteroidProcMesh.generate(spec, nil, dir)
    self:check(not made.cached and loaded.cached and sameFrame(made.cave, loaded.cave),
        "a cached mesh's cave frame is the generated one's")
    clear()
end

function AsteroidCaveTest:onInit()
    self.passed, self.failed = 0, 0
    local total = {}
    -- The kinds of rock the rules give a base.
    local hosts = {}
    for _, rules in pairs(Rulesets.Bases.Standard.types) do
        for _, v in ipairs(rules.host.archetype.values) do hosts[v.value] = true end
    end
    for a, kind in ipairs(AsteroidProcMesh.ARCHETYPES) do
        local tally = {}
        for k = 1, SEEDS do self:checkRock(a, kind, k, tally) end
        -- A cut only where a base may have one: a thin or drawn out rock has no face for it.
        for k = 1, hosts[kind] and CUTS or 0 do self:checkCut(a, kind, k) end
        Log.Info("GenAsteroidCaveTest: %-9s %d tunnels, %d dents, %d none; %d re-rolls; closed chambers >= %.2f",
            kind, tally.tunnel or 0, tally.dent or 0, tally.none or 0, tally.rerolls or 0, tally.closedMin or 1)
        for key, n in pairs(tally) do
            if key ~= "closedMin" then total[key] = (total[key] or 0) + n end
        end
    end
    Log.Info("GenAsteroidCaveTest: all: %d tunnels, %d dents, %d none; %d re-rolls", total.tunnel or 0,
        total.dent or 0, total.none or 0, total.rerolls or 0)
    self:checkCached(seedOf(2, 1))
    Log.Info("GenAsteroidCaveTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AsteroidCaveTest
