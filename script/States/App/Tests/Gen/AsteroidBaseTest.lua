-- Asteroid bases (`AsteroidBaseGenerator`): every rock archetype x every hull style x four seeds (the
-- base types in turn), the first seed's built twice:
-- - it builds without an error (a fallback is never one);
-- - every module stands on the rock: re-cast on the rock's 64^3 level, at least four of its footprint's
--   five rays meet the ground within tolerance under its base, or every gap is within a strut's reach;
--   nothing of the rock rises through it, and the kit's mesh is where the module was placed;
-- - every berth is clear round it, and its path out (the chamber, the tunnel, the mouth) meets neither
--   the rock nor the kit, and ends in open space;
-- - it has at least its type's fewest sockets;
-- - the same seed builds the same base, here and on a worker thread as the game builds it (a digest of its
--   rock, kit mesh, parts, sockets, ports and berths);
-- - its kit's shape alone (its far level) reaches as far as the kit, in far fewer triangles.
-- And every kind of entrance in every form: nothing of it stands in the way through, and it reaches the rock.
-- The fallbacks taken are counted and logged. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/AsteroidBaseTest
local Application           = require("States.Application")
local AsteroidProcMesh      = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local AsteroidBaseGenerator = require("Modules.Constructs.Managers.Generators.AsteroidBaseGenerator")
local HullStyleDefs         = require("Shared.Definitions.HullStyleDefs")
local FrameScheduler        = require("Shared.Tools.FrameScheduler")
local HullJobs              = require("Shared.Generation.Hulls.HullJobs")
local HullRays              = require("Shared.Helpers.HullRays")
local BaseModules           = require("Shared.Generation.Hulls.BaseModules")
local HullLanguages         = require("Config.Gen.Rulesets.Hulls.HullLanguages")
local Rulesets              = require("Config.Gen.Rulesets")
local bit                   = require("bit")

---@class GenAsteroidBaseTest: Application
local AsteroidBaseTest = Subclass("GenAsteroidBaseTest", Application)

local SEEDS = 3
local TYPES = { "den", "miningOutpost", "smugglerHideout" }
-- As the generator places them: the footprint's rays, contacts and gaps (shares of a module's size).
local FOOT = { { 0, 0 }, { 0.8, 0.8 }, { -0.8, 0.8 }, { -0.8, -0.8 }, { 0.8, -0.8 } }
local TOLERANCE, STRUT_GAP = 0.1, 0.3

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

---Whether a module stands on the rock `rays` as placed: its footprint's rays meet the ground under its
---base (four within tolerance, or every gap within a strut's reach where it has struts), none above
---it, and nothing of the rock rises through it. Returns false and why when not.
local function stands(rays, m)
    local size, height = m.size, m.height
    local lift = height + size
    local gaps, contacts = {}, 0
    for k, f in ipairs(FOOT) do
        local o = madd(madd(madd(m.base, m.e1, f[1] * m.hx), m.e2, f[2] * m.hy), m.up, lift)
        local t = cast(rays, o, { -m.up[1], -m.up[2], -m.up[3] }, lift + size)
        if t then
            gaps[k] = t - lift
            -- Ground above its base: it is sunk.
            if gaps[k] < -1e-4 * size - 1e-6 then return false, string.format("ground above its base by %.4f",
                -gaps[k]) end
            if gaps[k] <= TOLERANCE * size then contacts = contacts + 1 end
        end
    end
    if contacts < 4 then
        if m.struts == 0 then return false, string.format("%d contacts and no struts", contacts) end
        for k = 1, #FOOT do
            if not gaps[k] or gaps[k] > STRUT_GAP * size then
                return false, string.format("%d contacts, a gap of %s", contacts, tostring(gaps[k]))
            end
        end
    end
    for _, f in ipairs(FOOT) do
        local o = madd(madd(madd(m.base, m.e1, f[1] * m.hx), m.e2, f[2] * m.hy), m.up, 0.03 * size)
        if cast(rays, o, m.up, height) then return false, "rock rises through it" end
    end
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

function AsteroidBaseTest:checkBase(a, archetype, styleName, k, tally)
    local seed = seedOf(a, k)
    local baseType = TYPES[(k - 1) % #TYPES + 1]
    local name = string.format("%s %s %s seed %d", archetype, styleName, baseType, seed)
    local ok, base = pcall(AsteroidBaseGenerator.generate, AsteroidBaseGenerator, seed, baseType, styleName, nil,
        { archetype = archetype })
    if not self:check(ok, "%s: builds (%s)", name, ok and "" or tostring(base)) then return end
    local f = base.fallbacks
    self:check(not f.broken, "%s: every module of it builds (%s)", name, tostring(f.broken))
    if not self:check(base.host and not f.error and f.host ~= "failed", "%s: builds without an error (%s)", name,
            tostring(f.error or f.host)) then
        return
    end
    -- The fallbacks taken.
    tally.bases = tally.bases + 1
    tally["cave." .. tostring(f.cave)] = (tally["cave." .. tostring(f.cave)] or 0) + 1
    tally.caveRerolls = tally.caveRerolls + (f.caveRerolls or 0)
    if f.host then tally["host." .. f.host] = (tally["host." .. f.host] or 0) + 1 end
    if f.frame then tally["frame." .. f.frame] = (tally["frame." .. f.frame] or 0) + 1 end
    for _, key in ipairs({ "dropped", "retried", "struts", "extraBatteries", "berthsShort", "outerShort" }) do
        tally[key] = tally[key] + (f[key] or 0)
    end
    tally.modules = tally.modules + #base.modules
    tally.berths = tally.berths + #base.berths
    tally.sockets = tally.sockets + #base.sockets

    local rock = base.host.rays
    local kit = base.kit.mesh and HullRays.of(base.kit.mesh)
    for i, m in ipairs(base.modules) do
        local standing, why = stands(rock, m)
        self:check(standing, "%s: module %d (%s) stands on the rock (%s)", name, i, m.kind, why or "")
        -- Its mesh is where it was placed: down its axis from above it, the kit is met.
        local top = madd(m.base, m.up, m.height + m.size)
        self:check(kit and cast(kit, top, { -m.up[1], -m.up[2], -m.up[3] }, m.height + m.size * 1.2) ~= nil,
            "%s: module %d (%s) is in the kit's mesh where it stands", name, i, m.kind)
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
        local off = math.abs(shape:getRadius() / base.kit.mesh:getRadius() - 1)
        self:check(off < 0.03, "%s: its far level reaches as far (%.3f off)", name, off)
        tally.triangles = tally.triangles + near / 3
        tally.mostTriangles = math.max(tally.mostTriangles, near / 3)
    end

    local d1, again = "", nil
    if k == 1 then
        -- The second in a task, as the game builds them: all past its rock is made on a worker thread.
        local task = FrameScheduler:spawn("again", AsteroidBaseGenerator.generate, AsteroidBaseGenerator, seed,
            baseType, styleName, nil, { archetype = archetype })
        while not task:isDone() do FrameScheduler:run() end
        again = task:getResult()
        local d2 = digestOf(again)
        d1 = digestOf(base)
        self:check(HullJobs.failures == 0, "%s: a worker made it", name)
        self:check(d1 == d2, "%s: the same seed builds the same base (%s, %s)", name, d1, d2)
    end
    Log.Info("GenAsteroidBaseTest: %s: %s cave (frame %s), %d modules (%d dropped, %d struts), %d sockets, "
            .. "%d berths, %s",
        name, tostring(f.cave), f.frame or "fitted", #base.modules, f.dropped, f.struts, #base.sockets, #base.berths,
            d1)
    self.keep = { base, again }
end

---Every kind of entrance in every form, cut into the rock and not: the way through kept clear.
function AsteroidBaseTest:checkEntrances()
    local walls = { 7, 6.5, 8, false, 7.5, 6, 6.8, 7.2, 9, 6.6 }
    for form in pairs(HullLanguages) do
        for kind in pairs(BaseModules:rules().entrances) do
            for seed = 1, 6 do
                local cut = seed % 2 == 0
                local builder = BaseModules:builder(form)
                BaseModules:entrance(builder, RNG.Create(seed * 977), form,
                    { entrance = kind, rough = cut and 0.5 or 0.1 },
                    55, { r = 4, tr = 0.36, th = 0.6, walls = walls, struts = { { 0, 7 }, { 2.51, 7.5 } },
                        arms = { { 1, 8, 5 } }, mouthZ = 2, lamps = 3, sink = cut and 0.4 or nil,
                            rim = cut and 0.5 or nil })
                local nearest, farthest = math.huge, 0
                for _, v in ipairs(builder.vertices) do
                    local r = v[1] * v[1] + v[2] * v[2]
                    nearest, farthest = math.min(nearest, r), math.max(farthest, r)
                end
                nearest, farthest = math.sqrt(nearest), math.sqrt(farthest)
                self:check(nearest >= 4 - 0.36 / 2, "%s %s seed %d: the way through is clear (%.2f of %.2f)", form,
                    kind,
                    seed, nearest, 4 - 0.36 / 2)
                self:check(farthest > 7, "%s %s seed %d: it reaches the rock (%.2f)", form, kind, seed, farthest)
            end
        end
    end
end

function AsteroidBaseTest:onInit()
    self.passed, self.failed = 0, 0
    local styles = {}
    for name in pairs(HullStyleDefs.styles) do styles[#styles + 1] = name end
    table.sort(styles)
    local tally = { bases = 0, caveRerolls = 0, dropped = 0, retried = 0, struts = 0, extraBatteries = 0,
        berthsShort = 0, outerShort = 0, modules = 0, berths = 0, sockets = 0, triangles = 0,
        mostTriangles = 0 }
    local started = os.clock()
    self:checkEntrances()
    for a, archetype in ipairs(AsteroidProcMesh.ARCHETYPES) do
        for k = 1, SEEDS do
            for _, styleName in ipairs(styles) do self:checkBase(a, archetype, styleName, k, tally) end
        end
    end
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
