-- Ships and gates built as one body (`ShipBodies`, `GateBodies`; doc/script/ship-bodies.md, doc/script/gate-bodies.md),
-- in every faction style: finite vertices, the same hull twice from one seed, a far level of the same size and a
-- triangle count within bounds; the drives and mounts a kind needs, the mounts found as its armament finds them; a
-- gate's mouth clear in every state but closed.
-- Every family builds in every form, seeds of a kind differ in shape, and so do the kinds and the factions of one seed.
-- What a worker thread makes (`HullJobs`) is what is made here.
local Application = require('States.Application')
local ArmamentRecipes = require('Shared.Definitions.ArmamentRecipeDefs')
local GateHull = require('Shared.Generation.Hulls.Generators.GateHull')
local HullBuilder = require('Shared.Generation.Hulls.HullBuilder')
local HullCutter = require('Shared.Generation.Hulls.HullCutter')
local HullGenerators = require('Modules.Constructs.Managers.Generators.HullGenerators')
local HullJobs = require('Shared.Generation.Hulls.HullJobs')
local HullMountDiscovery = require('Modules.Constructs.Managers.Generators.HullMountDiscovery')
local HullStyleDefs = require('Shared.Definitions.HullStyleDefs')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local GateBodies = require('Config.Gen.Rulesets.Gates.GateBodies')
local MeshSilhouette = require('Shared.Tools.MeshSilhouette')
local ShipBodies = require('Config.Gen.Rulesets.Ships.ShipBodies')
local ShipHull = require('Shared.Generation.Hulls.Generators.ShipHull')

---@class HullBodyTest: Application
local HullBodyTest = Subclass('HullBodyTest', Application)

local FORMS = { "industrial", "crystalline", "organic", "ancient" }
local STYLES = { "Industrial", "Crystalline", "Alien", "Ancient" }
local SEEDS = { 11, 4242, 987654, 77 }
-- The seeds each armed kind is armed over: more of them, for a mount is lost on a hull's own shape.
local ARMED, ARMED_SEEDS = { "Drone", "Fighter", "Bomber", "Frigate" }, 24
local STATES = { "active", "building", "damaged", "derelict", "closed" }
-- The most triangles a hull may hold, and its coarsest level.
local MOST = { ship = 90000, gate = 150000 }
local MOST_FAR = { ship = 9000, gate = 22000 }
-- The least two seeds of a kind may differ on average (`MeshSilhouette.apart`), the least any two kinds of one seed
-- may, and the cells across a silhouette.
local LEAST_APART, LEAST_KINDS_APART, CELLS = 0.2, 0.05, 24

local function namesOf(t)
    local names = {}
    for k in pairs(t) do names[#names + 1] = k end
    table.sort(names)
    return names
end

---A hull's vertices summed up (a number that changes when any of them does), and whether all are finite.
local function digest(mesh)
    local sum, finite = 0, true
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        local at = v.px + 3 * v.py + 7 * v.pz + 0.1 * (v.nx + v.ny + v.nz)
        finite = finite and at == at and math.abs(at) < 100
        sum = (sum + at * (1 + i % 97)) % 1e6
    end
    return sum, finite
end

function HullBodyTest:onInit()
    self.passed, self.failed, self.frame = 0, 0, 0
end

function HullBodyTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("HullBodyTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("HullBodyTest: FAILED: %s", text)
    end
    return ok
end

---What a hull holds, checked.
---@param class string "ship" | "gate"
function HullBodyTest:checkHull(class, name, result)
    local mesh, far = result.mesh, result.lods[#result.lods]
    local triangles, coarse = mesh:getIndexCount() / 3, far:getIndexCount() / 3
    local _, finite = digest(mesh)
    self:check(finite and triangles < MOST[class] and coarse < MOST_FAR[class] and coarse < triangles
        and math.abs(far:getRadius() / mesh:getRadius() - 1) < 0.1,
        "%s (%s): %d triangles, %d far, radius %.2f and %.2f far", name, result.generator.preset or class, triangles,
        coarse, mesh:getRadius(), far:getRadius())
end

-- How far out a nozzle's rim reaches at most, in its radius: to the corner of a square one.
local RIM_CORNER = math.sqrt(2) + 0.01

---The least and the most a mesh's nozzle faces lean toward their axis, by the rim's (`HullBuilder:nozzle`): what the
---hull's shader draws their throats and rims by.
---@return number least, number most
local function leans(mesh)
    local least, most = math.huge, 0
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        if math.abs(v.uvy - HullBuilder.Tag.Engine) < 0.01 and v.nz > 0.5 then
            local lean = math.sqrt(v.nx * v.nx + v.ny * v.ny) / (v.nz * 1.2)
            least, most = math.min(least, lean), math.max(most, lean)
        end
    end
    return least, most
end

---How far apart the silhouettes of `results`' hulls are on average.
local function apart(meshes)
    local shapes, sum, count = {}, 0, 0
    for i, mesh in ipairs(meshes) do shapes[i] = MeshSilhouette.of(mesh, CELLS) end
    for i = 1, #shapes do
        for j = i + 1, #shapes do sum, count = sum + MeshSilhouette.apart(shapes[i], shapes[j]), count + 1 end
    end
    return sum / count
end

---Every ship kind in every style over the seeds, and every family in every form.
function HullBodyTest:checkShips()
    local ofKind = {}
    for _, style in ipairs(STYLES) do
        local kinds, firsts = namesOf(ShipBodies.kinds), {}
        for _, kind in ipairs(kinds) do
            local generation = HullStyleDefs.generationOf(HullStyleDefs.styles[style], kind)
            local meshes = {}
            for i, seed in ipairs(SEEDS) do
                local result = HullGenerators:generate(generation.id, seed, generation.params)
                local name = string.format("%s %s seed %d", style, kind, seed)
                self:checkHull("ship", name, result)
                -- An unarmed kind (a hauler, a miner) asks for no mounts, and has none.
                local armed = #(generation.params.hardpoints or {}) > 0
                self:check(#result.exhausts >= ShipBodies.kinds[kind].engines.min and #result.sockets > 0 == armed,
                    "%s: %d drives, %d mounts", name, #result.exhausts, #result.sockets)
                local inner, rim = leans(result.mesh)
                local farInner, farRim = leans(result.lods[#result.lods])
                local throats = inner < 0.75 and farInner < 0.75
                self:check(throats and rim > 0.9 and rim < RIM_CORNER and farRim > 0.9 and farRim < RIM_CORNER,
                    "%s: its nozzles from throat to rim %.2f to %.2f, far %.2f to %.2f", name, inner, rim, farInner,
                    farRim)
                if i == 1 then
                    local again = HullGenerators:generate(generation.id, seed, generation.params)
                    self:check(digest(result.mesh) == digest(again.mesh), "%s: built the same twice", name)
                end
                meshes[i] = result.mesh
            end
            local far = apart(meshes)
            self:check(far > LEAST_APART, "%s %s: its seeds' silhouettes %.2f apart", style, kind, far)
            firsts[#firsts + 1] = meshes[1]
            ofKind[kind] = ofKind[kind] or {}
            table.insert(ofKind[kind], meshes[1])
            collectgarbage("collect")
        end
        local nearest, pair = math.huge, nil
        for i = 1, #firsts do
            for j = i + 1, #firsts do
                local far = apart({ firsts[i], firsts[j] })
                if far < nearest then nearest, pair = far, kinds[i] .. " and " .. kinds[j] end
            end
        end
        self:check(nearest > LEAST_KINDS_APART, "%s: a seed's nearest kinds (%s) %.2f apart", style, pair, nearest)
    end
    for _, kind in ipairs(namesOf(ofKind)) do
        local far = apart(ofKind[kind])
        self:check(far > LEAST_APART, "%s: one seed's in the four styles %.2f apart", kind, far)
    end
    for _, form in ipairs(FORMS) do
        for _, family in ipairs(namesOf(ShipBodies.families)) do
            local result = ShipHull:generate(5, { form = form, kind = "Fighter", family = family })
            self:check(result.generator.preset == family and select(2, digest(result.mesh)),
                "%s: a %s asked for is one",
                form, family)
            collectgarbage("collect")
        end
    end
end

---Every armed kind in every style: a mount found for each of its sockets, as its armament finds them.
function HullBodyTest:checkArmed()
    for _, style in ipairs(STYLES) do
        for _, kind in ipairs(ARMED) do
            local generation = HullStyleDefs.generationOf(HullStyleDefs.styles[style], kind)
            local armed, why = 0, nil
            for i = 1, ARMED_SEEDS do
                local seed = 283611110 + (i - 1) * 7919
                local hull = HullGenerators:generate(generation.id, seed, generation.params)
                local options = ArmamentRecipes[kind](seed, { generation = generation }).mountDiscovery.options
                options.structuralSockets = hull.sockets
                local ok, mounts = pcall(HullMountDiscovery.discover, HullMountDiscovery, hull.mesh, seed, nil, options)
                if ok and #mounts == #hull.sockets and #mounts > 0 then
                    armed = armed + 1
                else
                    why = why or string.format("; seed %d: %s", seed, ok and #mounts .. " mounts" or tostring(mounts))
                end
            end
            self:check(armed == ARMED_SEEDS, "%s %s: %d of %d armed%s", style, kind, armed, ARMED_SEEDS, why or "")
            collectgarbage("collect")
        end
    end
end

---How near a gate's vertices come to the axis through its mouth, in the mouth's radius.
local function clearance(result)
    local mouth, least = result.mouth, math.huge
    for i = 0, result.mesh:getVertexCount() - 1 do
        local v = result.mesh:getVertex(i)
        least = math.min(least, math.sqrt((v.px - mouth.x) ^ 2 + (v.py - mouth.y) ^ 2) / mouth.radius)
    end
    return least
end

---Every gate family in every form, open; every state and size over a style's own gates.
function HullBodyTest:checkGates()
    for _, form in ipairs(FORMS) do
        for _, family in ipairs(namesOf(GateBodies.families)) do
            local result = GateHull:generate(5, { form = form, size = 2, state = "active", family = family })
            local name = string.format("%s gate", form)
            self:checkHull("gate", name, result)
            self:check(result.generator.preset == family, "%s: a %s asked for is one", name, family)
            collectgarbage("collect")
        end
    end
    for _, style in ipairs(STYLES) do
        for i, state in ipairs(STATES) do
            local generation = HullStyleDefs.gateGenerationOf(HullStyleDefs.styles[style], (i - 1) % 3 + 1, state)
            local result = HullGenerators:generate(generation.id, SEEDS[1], generation.params)
            local name = string.format("%s gate %s", style, state)
            self:checkHull("gate", name, result)
            local least = clearance(result)
            self:check(state == "closed" or least > 0.8, "%s: nothing nearer its axis than %.2f of the mouth", name,
                least)
            if i == 1 then
                local again = HullGenerators:generate(generation.id, SEEDS[1], generation.params)
                self:check(digest(result.mesh) == digest(again.mesh), "%s: built the same twice", name)
            end
            collectgarbage("collect")
        end
    end
end

---All that a generator hands back, as text: a mesh by its vertices, a vector by its numbers.
local function told(value)
    if type(value) == "cdata" then
        if ffi.istype("Mesh", value) then
            return string.format("mesh %d %d %.9g", value:getVertexCount(), value:getIndexCount(), (digest(value)))
        end
        return string.format("%.9g %.9g %.9g", value.x, value.y, value.z)
    end
    if type(value) ~= "table" then return tostring(value) end
    local out = {}
    for key, v in pairs(value) do out[#out + 1] = told(key) .. "=" .. told(v) end
    table.sort(out)
    return "{" .. table.concat(out, ",") .. "}"
end

---A hull made on a worker (`HullJobs`) is the one made here, with all that comes with it; so are the pieces of one.
function HullBodyTest:checkWorkers()
    local style = HullStyleDefs.styles.Industrial
    local cases = {
        { "ship", HullStyleDefs.generationOf(style, "Frigate") },
        { "freighter", HullStyleDefs.generationOf(style, "BulkFreighter") },
        { "station", HullStyleDefs.stationGenerationOf(style, "Colony") },
        { "gate", HullStyleDefs.gateGenerationOf(style, 1, "active") },
    }
    local ship
    for _, case in ipairs(cases) do
        local name, generation = case[1], case[2]
        local here = HullGenerators:generate(generation.id, SEEDS[1], generation.params)
        local there = HullJobs.wait(HullJobs.request(generation.id, SEEDS[1], generation.params))
        self:check(HullGenerators:get(generation.id).onWorker and HullJobs.failures == 0 and told(here) == told(there),
            "a %s made on a worker is the one made here (%d mounts, %d parts)", name, #there.sockets,
            #(there.parts or {}))
        ship = ship or { here.mesh, there.mesh }
        collectgarbage("collect")
    end
    -- In a task, as a dying ship's is.
    local task = FrameScheduler:spawn("pieces", HullJobs.cut, ship[1], 12, 1)
    while not task:isDone() do FrameScheduler:run() end
    local here, there = HullCutter.cut(ship[2], 12, 1), task:getResult() or {}
    self:check(#here > 6 and HullJobs.failures == 0 and told(here) == told(there), "its %d pieces too", #there)
end

function HullBodyTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkWorkers()
        self:checkShips()
        self:checkArmed()
        self:checkGates()
        Log.Info("HullBodyTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return HullBodyTest
