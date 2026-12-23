-- Carved asteroid caves (`AsteroidProcMesh.roll` with `carve`): for every archetype and six seeds of
-- large rocks with a cave:
-- - the rock rolls and generates;
-- - rays along the cave's path (outside the mouth to the chamber's centre) meet no rock at the 64^3 LOD;
-- - of rays out from a tunnel's chamber centre, at least 80 % meet rock (the chamber is closed but for
--   its tunnel and shafts);
-- - a seed rolls the same fingerprint twice, and its carved and plain rolls differ;
-- - its plain roll's fingerprint is the golden one: the cave draws on a stream of its own, so rocks
--   without one (and their disk cache) are unchanged;
-- - a cached mesh gives the same cave frame as a generated one.
-- The caves are counted by mode (tunnel, dent, none) and re-rolls and logged; a fallback is never a
-- failure. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/AsteroidCaveTest
local Application      = require("States.Application")
local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local HullRays         = require("Shared.Helpers.HullRays")

---@class GenAsteroidCaveTest: Application
local AsteroidCaveTest = Subclass("GenAsteroidCaveTest", Application)

local SEEDS = 6
local RAY_LOD = 2        -- the 64^3 level
local CHAMBER_RAYS = 160
local CHAMBER_CLOSED = 0.8

-- The fingerprints of the plain (uncarved) large rocks of each archetype, seeds `seedOf(a, 1..6)`.
-- They change only with the generator's cache version, lod grids or radius (Config.gen.asteroids).
local GOLDEN = {
    chunk     = { "69f1f4cd", "727eced9", "1449a666", "3ddf14d6", "519540ea", "777e6f9f" },
    crag      = { "1d2cf6be", "30205ea2", "5fe32223", "7b89aca4", "56c30c91", "5800b235" },
    slab      = { "0b6df67f", "0cd5bb18", "0d07bbdc", "3417895c", "44b904c5", "54864e3c" },
    rubble    = { "57b8cc25", "44a9d84e", "73e09d3b", "00ee879d", "2b0412bf", "3bbe9dc5" },
    binary    = { "41f6f8b9", "624eb15b", "34cd5028", "20ccb9b9", "7e5360f0", "06cb710c" },
    elongated = { "2791e8df", "40e9700c", "1cc1de62", "307fa170", "56745ae9", "666f3336" },
    cratered  = { "18f52a52", "575c23b4", "7ac8ad6c", "4a3398bc", "30e306ba", "11bd50dc" },
    shard     = { "40312d78", "272c7549", "62b5e980", "60e1cf39", "3eb5a90c", "0397f2bd" },
    metallic  = { "66304db7", "2a2b4c21", "0b121e09", "466f411b", "0eef91b1", "60fe8a5c" },
}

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
    for a, kind in ipairs(AsteroidProcMesh.ARCHETYPES) do
        local tally = {}
        for k = 1, SEEDS do self:checkRock(a, kind, k, tally) end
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
