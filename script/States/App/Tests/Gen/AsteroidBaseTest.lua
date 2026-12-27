-- Asteroid bases (`AsteroidBaseGenerator`): every rock archetype a base is dug into x every hull style (base types,
-- kinds and seeds in turn), some built twice:
-- - it builds without an error (a fallback is never one);
-- - it has works, and each stands in its cut: the rock as it is seen from near is close under it and behind it, none
--   over it, and the kit's mesh is where it was laid out; on average the cuts are full;
-- - each kind of base (`AsteroidBaseHulls`) in turn: what it has outside is there, and each hull's foot is in the rock;
-- - every berth is clear round it, and its path out (the chamber, the tunnel, the mouth) meets neither
--   the rock nor the kit, and ends in open space;
-- - it has at least its type's fewest sockets; over many seeds of each type, run as each kind of station it is in the
--   game, every one of them stands on a pad its turret's mount asks for, so no base goes unarmed;
-- - the same seed builds the same base, here and on a worker thread as the game builds it (a digest of its
--   rock, kit mesh, parts, sockets, ports and berths);
-- - its kit's shape alone (its far level) reaches as far out of the rock as the kit, in far fewer triangles.
-- And every kind of entrance in every form: nothing of it stands in the way through unless it is shut.
-- The fallbacks taken are counted and logged. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/AsteroidBaseTest
local Application           = require("States.Application")
local AsteroidBaseGenerator = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local HullStyleDefs         = require("Shared.Definitions.HullStyleDefs")
local FrameScheduler        = require("Shared.Tools.FrameScheduler")
local HullJobs              = require("Shared.Generation.Hulls.HullJobs")
local HullRays              = require("Shared.Helpers.HullRays")
local BaseModules           = require("Shared.Generation.Hulls.BaseModules")
local HullLanguages         = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local Rulesets              = require("Config.Gen.Rulesets")
local ArmamentRecipes       = require("Shared.Definitions.ArmamentRecipeDefs")
local StationEconomies      = require("Shared.Definitions.StationEconomyDefs")
local bit                   = require("bit")

---@class GenAsteroidBaseTest: Application
local AsteroidBaseTest = Subclass("GenAsteroidBaseTest", Application)

-- What the bases have outside, in turn.
local OUTSIDE = { "pit", "ringed", "grown", "clasped", "held", "threaded", "hulls" }
local TYPES = { "den", "miningOutpost", "smugglerHideout" }
-- The archetypes whose bases are built twice, for their digests; how often each archetype and style is built.
local TWICE, ROUNDS = 1, 2
-- The base types and the station kinds they run as, checked for their guns over this many seeds each.
local ARMED = { { "den", "Den" }, { "smugglerHideout", "Den" }, { "miningOutpost", "Outpost" },
    { "miningOutpost", "Refinery" } }
local GUN_SEEDS = 50

-- How many works the bases have on average, at the least: a cut that stays nearly empty now and then is the rock's
-- doing, many of them are not.
local LEAST_WORKS = 4.5

local function seedOf(archetypeIndex, k) return 5000 + k * 7919 + archetypeIndex * 104729 end

function AsteroidBaseTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenAsteroidBaseTest: " .. what .. " FAILED", ...)
    end
    return ok
end

local function v3(t) return Vec3f(t[1], t[2], t[3]) end
local function madd(a, b, k) return { a[1] + b[1] * k, a[2] + b[2] * k, a[3] + b[3] * k } end

local function cast(body, o, d, reach)
    local t = body:castLocalRay(v3(o), Vec3f(d[1] * reach, d[2] * reach, d[3] * reach), 1)
    return t >= 0 and t * reach or nil
end

local function blocked(body, a, b)
    return body:castLocalRay(v3(a), Vec3f(b[1] - a[1], b[2] - a[2], b[3] - a[3]), 1) >= 0
end

-- A running 64-bit (two 32-bit FNV-1a) digest of strings.
local function newHash() return { a = 0x811c9dc5, b = 0x9747b28c } end
local function feed(h, text)
    local a, b = h.a, h.b
    for i = 1, #text do
        local c = text:byte(i)
        a = bit.bxor(a, c)
        a = bit.tobit(bit.lshift(a, 24) + a * 403)
        b = bit.bxor(b, c)
        b = bit.tobit(bit.lshift(b, 24) + b * 403)
    end
    h.a, h.b = a, b
end

local FMT = "%.6g"
local function feedPoint(h, p)
    local x, y, z
    if type(p) == "table" then x, y, z = p[1] or p.x, p[2] or p.y, p[3] or p.z else x, y, z = p.x, p.y, p.z end
    feed(h, string.format(FMT .. "," .. FMT .. "," .. FMT .. ";", x, y, z))
end

local function feedMesh(h, mesh)
    if not mesh then return feed(h, "none") end
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        feed(h, string.format(FMT .. "," .. FMT .. "," .. FMT .. ";", v.px, v.py, v.pz))
    end
    feed(h, tostring(mesh:getIndexCount()))
end

---A base's digest: its rock's fingerprint, its kit's mesh and moving parts, sockets, ports and berths.
local function digestOf(base)
    local h = newHash()
    feed(h, base.host and base.host.fingerprint or "-")
    feedMesh(h, base.kit and base.kit.mesh)
    for _, part in ipairs(base.kit and base.kit.parts or {}) do
        feedMesh(h, part.mesh)
        feedPoint(h, part.pivot)
        feedPoint(h, part.axis)
    end
    for _, s in ipairs(base.sockets) do
        feedPoint(h, s.localPosition)
        feedPoint(h, s.surfaceNormal)
        feed(h, s.mountRole .. s.mountSizeClass)
    end
    for _, p in ipairs(base.ports) do
        feedPoint(h, { p.x, p.y, p.z })
        feedPoint(h, { p.dx, p.dy, p.dz })
    end
    for _, b in ipairs(base.berths) do
        for _, q in ipairs(b.path) do feedPoint(h, q) end
        feed(h, string.format(FMT, b.clear) .. tostring(b.outer))
    end
    return bit.tohex(h.a) .. bit.tohex(h.b)
end

---Whether a works stands in its cut in the rock `rays`: rock under its middle and behind its back, none over its front.
---Returns false and why when not.
local function stands(rays, m, unit)
    local down, back = { -m.up[1], -m.up[2], -m.up[3] }, { -m.e2[1], -m.e2[2], -m.e2[3] }
    local floor = cast(rays, madd(m.base, m.up, unit), down, unit * 3)
    if not floor then return false, "no rock under it" end
    -- Its back at the wall's foot, as high as its lowest tier.
    if not cast(rays, madd(m.base, m.up, unit * 0.6), back, m.hy + unit * 3) then return false, "no rock behind it" end
    if cast(rays, madd(madd(m.base, m.e2, m.hy * 0.8), m.up, unit), m.up, 1) then return false, "rock over it" end
    return true
end

---Whether a berth is clear round it and its path out meets neither the rock nor the kit and ends in
---open space. Returns false and why when not.
local function clearWay(rock, kit, b)
    for i = 1, #b.path - 1 do
        if blocked(rock, b.path[i], b.path[i + 1]) then return false, "the rock across its path at leg " .. i end
        if kit and blocked(kit, b.path[i], b.path[i + 1]) then return false, "the kit across its path at leg " .. i end
    end
    local last, before = b.path[#b.path], b.path[#b.path - 1]
    local d = { last[1] - before[1], last[2] - before[2], last[3] - before[3] }
    local l = math.sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2)
    if cast(rock, last, { d[1] / l, d[2] / l, d[3] / l }, 2) then return false, "its way out ends in rock" end
    return true
end

---The rock archetypes the base types' rules draw from, by name.
local function archetypes()
    local seen, list = {}, {}
    for _, rules in pairs(Rulesets.Bases.Standard.types) do
        for _, v in ipairs(rules.host.archetype.values) do
            if not seen[v.value] then
                seen[v.value], list[#list + 1] = true, v.value
            end
        end
    end
    table.sort(list)
    return list
end

---How far out of the rock `rays` anything of `mesh` stands: its farthest vertex with no rock beyond it.
local function reachOf(mesh, rays)
    local far = 0
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        local l = math.sqrt(v.px ^ 2 + v.py ^ 2 + v.pz ^ 2)
        if l > far and not cast(rays, { v.px, v.py, v.pz }, { v.px / l, v.py / l, v.pz / l }, 3) then far = l end
    end
    return far
end

function AsteroidBaseTest:checkBase(a, archetype, styleName, k, outside, tally)
    local seed = seedOf(a, k)
    local baseType = TYPES[(k - 1) % #TYPES + 1]
    local name = string.format("%s %s %s %s seed %d", archetype, styleName, outside, baseType, seed)
    local ok, base = pcall(AsteroidBaseGenerator.generate, AsteroidBaseGenerator, seed, baseType, styleName, nil,
        { archetype = archetype, outside = outside })
    if not self:check(ok, "%s: builds (%s)", name, ok and "" or tostring(base)) then return end
    local f = base.fallbacks
    if not self:check(base.host and not f.error and f.host ~= "failed", "%s: builds without an error (%s)", name,
            tostring(f.error or f.host)) then
        return
    end
    -- The fallbacks taken.
    tally.bases = tally.bases + 1
    tally["cave." .. tostring(f.cave)] = (tally["cave." .. tostring(f.cave)] or 0) + 1
    tally.caveRerolls = tally.caveRerolls + (f.caveRerolls or 0)
    if f.host then tally["host." .. f.host] = (tally["host." .. f.host] or 0) + 1 end
    for _, key in ipairs({ "berthsShort", "outerShort", "berthsDropped", "socketsDropped" }) do
        tally[key] = tally[key] + (f[key] or 0)
    end
    tally.modules = tally.modules + #base.modules
    tally.berths = tally.berths + #base.berths
    tally.sockets = tally.sockets + #base.sockets

    local rock = base.host.rays
    local kit = base.kit.mesh and HullRays.of(base.kit.mesh)
    local unit = base.kitUnitM / base.hostRadiusM * Config.gen.asteroids.radius
    -- A base with something outside has a smaller cut.
    local fewest = outside == "pit" and 3 or 1
    self:check(#base.modules >= fewest, "%s: %d works in its cut", name, #base.modules)
    tally["outside." .. base.outside] = (tally["outside." .. base.outside] or 0) + 1
    self:check((#base.hulls > 0) == (base.outside ~= "pit"), "%s: %d hulls outside (%s)", name, #base.hulls,
        base.outside)
    for i, h in ipairs(base.hulls) do
        if h.foot then
            -- From outside down its axis, the rock is met before the hull's foot.
            local met = cast(rock, madd(h.foot, h.axis, 3), { -h.axis[1], -h.axis[2], -h.axis[3] }, 3.05)
            self:check(met ~= nil, "%s: hull %d (%s) has its foot in the rock", name, i, h.family)
        end
    end
    local seen = HullRays.of(AsteroidBaseGenerator:hostLods(base)[1])
    for i, m in ipairs(base.modules) do
        local standing, why = stands(seen, m, unit)
        self:check(standing, "%s: works %d (%s) stands in the cut (%s)", name, i, m.kind, why or "")
        -- Its mesh is where it was placed: down its axis from above it, the kit is met.
        local top = madd(m.base, m.up, m.height * 4)
        self:check(kit and cast(kit, top, { -m.up[1], -m.up[2], -m.up[3] }, m.height * 4) ~= nil,
            "%s: works %d (%s) is in the kit's mesh where it stands", name, i, m.kind)
    end
    self:check(#base.berths > 0, "%s: has berths", name)
    for i, b in ipairs(base.berths) do
        local clear, why = clearWay(rock, kit, b)
        self:check(clear, "%s: berth %d (%s) has a clear way out (%s)", name, i, b.outer and "outer" or "inner",
            why or "")
    end
    local least = Rulesets.Bases.Standard.types[base.type].minSockets.value
    self:check(#base.sockets >= least, "%s: %d sockets, at least %d", name, #base.sockets, least)

    local shape = base.kit.shape
    if self:check(shape ~= nil, "%s: its kit has a far level", name) then
        local far, near = shape:getIndexCount(), base.kit.mesh:getIndexCount()
        self:check(far < near * 0.4, "%s: its far level has %d triangles of %d", name, far / 3, near / 3)
        local off = math.abs(reachOf(shape, rock) / reachOf(base.kit.mesh, rock) - 1)
        self:check(off < 0.03, "%s: its far level reaches as far (%.3f off)", name, off)
        tally.triangles = tally.triangles + near / 3
        tally.mostTriangles = math.max(tally.mostTriangles, near / 3)
    end

    local d1, again = "", nil
    if a <= TWICE and k <= #TYPES then
        -- The second in a task, as the game builds them: all past its rock is made on a worker thread.
        local task = FrameScheduler:spawn("again", AsteroidBaseGenerator.generate, AsteroidBaseGenerator, seed,
            baseType, styleName, nil, { archetype = archetype, outside = outside })
        while not task:isDone() do FrameScheduler:run() end
        again = task:getResult()
        local d2 = digestOf(again)
        d1 = digestOf(base)
        self:check(HullJobs.failures == 0, "%s: a worker made it", name)
        self:check(d1 == d2, "%s: the same seed builds the same base (%s, %s)", name, d1, d2)
    end
    Log.Info("GenAsteroidBaseTest: %s: %s cave, %d works, %d sockets, %d berths, %s", name, tostring(f.cave),
        #base.modules, #base.sockets, #base.berths, d1)
    self.keep = { base, again }
    collectgarbage("collect") -- the base before it: fifty bases' worth would fill the memory
end

---Every weapon socket of `GUN_SEEDS` bases of each kind is one its station's recipe takes.
function AsteroidBaseTest:checkGuns()
    for _, armed in ipairs(ARMED) do
        local baseType, kind = armed[1], armed[2]
        local range = StationEconomies[kind].radiusM
        local least = Rulesets.Bases.Standard.types[baseType].minSockets.value
        for i = 1, GUN_SEEDS do
            local seed = 300007 + i * 1299709
            local base = AsteroidBaseGenerator:generate(seed, baseType, nil, kind)
            self:check(#base.sockets >= least, "%s %d as a %s: %d sockets, at least %d", baseType, seed, kind,
                #base.sockets, least)
            local options = ArmamentRecipes.Station(seed, { scale = base.hostRadiusM, turretRadius = range[2],
                leastPad = AsteroidBaseGenerator.leastPad(base.sockets) }).mountDiscovery.options
            local fits = 0
            for _, s in ipairs(base.sockets) do
                if s.footprintRadius >= options.minimumFootprintRadius
                    and s.forwardClearance >= options.minimumForwardClearance then fits = fits + 1 end
            end
            self:check(fits == #base.sockets, "%s %d as a %s: %d of %d sockets fit their turrets", baseType, seed, kind,
                fits, #base.sockets)
            if i % 10 == 0 then collectgarbage("collect") end
        end
    end
end

---Every kind of entrance in every form, open and shut.
function AsteroidBaseTest:checkEntrances()
    for form in pairs(HullLanguages) do
        for kind in pairs(BaseModules:rules().entrances) do
            for seed = 1, 6 do
                local shut = seed % 3 == 0
                local builder = BaseModules:builder(form)
                BaseModules:entrance(builder, RNG.Create(seed * 977), form,
                    { entrance = kind, rough = seed % 2 == 0 and 0.5 or 0.1 }, 55,
                    { r = 4, tr = 0.36, th = 0.6, lamps = 3, shut = shut })
                local nearest = math.huge
                for _, v in ipairs(builder.vertices) do nearest = math.min(nearest, v[1] * v[1] + v[2] * v[2]) end
                nearest = math.sqrt(nearest)
                self:check(shut == (nearest < 1) and (shut or nearest >= 4 - 0.18),
                    "%s %s seed %d (%s): nothing nearer the way through's middle than %.2f of 4", form, kind, seed,
                    shut and "shut" or "open", nearest)
            end
        end
    end
end

function AsteroidBaseTest:onInit()
    self.passed, self.failed = 0, 0
    local styles = {}
    for name in pairs(HullStyleDefs.styles) do styles[#styles + 1] = name end
    table.sort(styles)
    local tally = { bases = 0, caveRerolls = 0, berthsShort = 0, outerShort = 0, berthsDropped = 0,
        socketsDropped = 0, modules = 0, berths = 0, sockets = 0, triangles = 0, mostTriangles = 0 }
    local started = os.clock()
    self:checkEntrances()
    self:checkGuns()
    for round = 0, ROUNDS - 1 do
        for a, archetype in ipairs(archetypes()) do
            for i, styleName in ipairs(styles) do
                self:checkBase(a, archetype, styleName, (a + i) % #TYPES + 1 + round * #TYPES,
                    OUTSIDE[(a * 5 + i + round * 3) % #OUTSIDE + 1], tally)
            end
        end
    end
    self:check(tally.modules >= tally.bases * LEAST_WORKS, "%d works in %d bases, at least %.1f each on average",
        tally.modules, tally.bases, LEAST_WORKS)
    local keys = {}
    for key in pairs(tally) do keys[#keys + 1] = key end
    table.sort(keys)
    local parts = {}
    for _, key in ipairs(keys) do parts[#parts + 1] = string.format("%s %d", key, tally[key]) end
    Log.Info("GenAsteroidBaseTest: fallbacks over %d bases: %s", tally.bases, table.concat(parts, ", "))
    Log.Info("GenAsteroidBaseTest: built in %.0f s", os.clock() - started)
    Log.Info("GenAsteroidBaseTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return AsteroidBaseTest
