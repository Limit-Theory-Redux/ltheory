-- Stations built as one body (`StationBodies`, doc/script/station-bodies.md): for every station kind in every
-- form over some seeds, a seed builds the same hull twice, with a finite vertex everywhere, docks with a clear and
-- straight way in that no large berth's ship lies across, mounts its armament finds, rings that turn through
-- nothing, a coarser level of the same size and a triangle count within bounds. Every family builds in every form, a
-- kind's seeds draw several hulls, none of them most of the time, and look farther apart than its grown stations do.
-- A building depot, of its own family and unarmed, has all its docks; its racks fold up clear of its hull and of each
-- other, and its crates come in steps, all of them inside the racks.
local Application = require('States.Application')
local ArmamentRecipes = require('Shared.Definitions.ArmamentRecipeDefs')
local DockingPortsComponent = require('Modules.Docking.Components.DockingPortsComponent')
local HullMountDiscovery = require('Modules.Constructs.Managers.Generators.HullMountDiscovery')
local HullRays = require('Shared.Helpers.HullRays')
local HullStyleDefs = require('Shared.Definitions.HullStyleDefs')
local MeshSilhouette = require('Shared.Tools.MeshSilhouette')
local Rulesets = require('Config.Gen.Rulesets')
local StationBodies = require('Shared.Generation.Hulls.StationBodies')
local StationHull = require('Shared.Generation.Hulls.Generators.StationHull')
local StationMotionSystem = require('Modules.Constructs.Systems.StationMotionSystem')

---@class StationBodyTest: Application
local StationBodyTest = Subclass('StationBodyTest', Application)

local FORMS = { "industrial", "crystalline", "organic", "ancient" }
local SEEDS = { 11, 4242, 987654, 77 }
-- The most triangles a station and its coarser level may hold, the fewest docks and mounts, and the fewest of those
-- its armament keeps (none in a crowd, nor with the hull over it).
local MOST, MOST_COARSE, FEWEST_DOCKS, FEWEST_MOUNTS, FEWEST_ARMED = 300000, 45000, 2, 8, 6
-- The fewest docks with nothing between them and the ring ships come in from, how far off its mouth that is looked at,
-- the steps a ring's turn is looked at in, and how much of its radius its rim is.
local FEWEST_CLEAR, OFF_MOUTH, TURN_STEPS, RIM = 3, 0.02, 48, 0.75
-- How wide a ship that comes in at a dock is taken to be (its radius, metres), and how far apart its way is looked at.
local SHIP_M, STEP_M = 50, 10
-- The cells across a silhouette.
local CELLS = 24
-- The seeds a kind's hulls are drawn over, and the most of them one hull may be; of a shipyard's.
local DRAWS, MOST_OF_ONE, MOST_OF_YARDS = 200, 0.5, 0.75
-- The kind of a building depot, its docks, the steps its racks' way is looked at in, and how much of its open width it
-- has left folded.
local DEPOT, DEPOT_DOCKS, FOLD_STEPS, FOLDED = "Depot", 4, 24, 0.5

local bodies = Rulesets.Stations.Standard.bodies

local function namesOf(t)
    local names = {}
    for k in pairs(t) do names[#names + 1] = k end
    table.sort(names)
    return names
end

local function paramsOf(form, kind)
    local params = { form = form, kind = kind }
    for k, v in pairs(HullStyleDefs.stationEconomyParams(kind)) do params[k] = v end
    return params
end

---A kind of station built as a family: a colony where there are such.
local function kindOf(family)
    if bodies.kinds.Colony[family] then return "Colony" end
    for _, kind in ipairs(namesOf(bodies.kinds)) do if bodies.kinds[kind][family] then return kind end end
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

function StationBodyTest:onInit()
    self.passed, self.failed, self.frame = 0, 0, 0
end

function StationBodyTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("StationBodyTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("StationBodyTest: FAILED: %s", text)
    end
    return ok
end

---How many of a station's docks have nothing of its hull between their mouth and the ring ships come in from.
local function clearDocks(result)
    local rays, ring, clear = HullRays.of(result.mesh), StationBodies.RING, 0
    for _, p in ipairs(result.ports) do
        local along = p.x * p.dx + p.y * p.dy + p.z * p.dz
        local out = math.sqrt(along * along + ring * ring - p.x * p.x - p.y * p.y - p.z * p.z) - along - OFF_MOUTH
        local from = Vec3f(p.x + p.dx * OFF_MOUTH, p.y + p.dy * OFF_MOUTH, p.z + p.dz * OFF_MOUTH)
        if rays:castLocalRay(from, Vec3f(p.dx * out, p.dy * out, p.dz * out), 1) < 0 then clear = clear + 1 end
    end
    return clear
end

---How many of a station's docks have a way in that meets the ship in a large berth, past the hull's ends along y
---(`DockingPortsComponent.berths`).
local function throughBerths(result, radiusM)
    local whole = result.mesh:getRadius()
    local m = radiusM / whole
    local bound = result.mesh:getBound()
    local top, bottom = bound.uppery, -bound.lowery
    for _, part in ipairs(result.parts) do
        local b = part.mesh:getBound()
        top, bottom = math.max(top, part.pivot.y + b.uppery), math.max(bottom, -part.pivot.y - b.lowery)
    end
    local ring, crossed = StationBodies.RING * whole, 0
    for _, p in ipairs(result.ports) do
        local along = p.x * p.dx + p.y * p.dy + p.z * p.dz
        local out = math.sqrt(along * along + ring * ring - p.x * p.x - p.y * p.y - p.z * p.z) - along
        local met = false
        for k = 0, math.ceil(out * m / STEP_M) do
            local t = math.min(k * STEP_M / m, out)
            local x, y, z = (p.x + p.dx * t) * m, (p.y + p.dy * t) * m, (p.z + p.dz * t) * m
            for _, berth in ipairs(DockingPortsComponent.berths) do
                local from = (berth.up > 0 and top or bottom) * m
                local dx, dz = math.max(math.abs(x) - berth.beamM / 2, 0), math.max(math.abs(z) - berth.beamM / 2, 0)
                local dy = math.max(from - y * berth.up, y * berth.up - from - berth.lengthM, 0)
                met = met or dx * dx + dy * dy + dz * dz < SHIP_M * SHIP_M
            end
        end
        if met then crossed = crossed + 1 end
    end
    return crossed
end

---Whether a ring's rim, turned once round, passes through the hull that stands still: each place on its rim by its
---distance from the axis and its height along it, taken round in short straight steps.
local function turnsThrough(result, part)
    local rays, mesh, a = HullRays.of(result.mesh), part.mesh, part.axis
    -- Two ways across the axis.
    local ux, uy, uz = -a.y, a.x, 0
    if math.abs(a.z) > 0.9 then ux, uy, uz = 0, -a.z, a.y end
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    ux, uy, uz = ux / ul, uy / ul, uz / ul
    local wx, wy, wz = a.y * uz - a.z * uy, a.z * ux - a.x * uz, a.x * uy - a.y * ux
    local far, places, seen = 0, {}, {}
    for i = 0, mesh:getVertexCount() - 1 do
        local v = mesh:getVertex(i)
        local h = v.px * a.x + v.py * a.y + v.pz * a.z
        local r = math.sqrt(math.max(v.px * v.px + v.py * v.py + v.pz * v.pz - h * h, 0))
        far = math.max(far, r)
        local key = math.floor(r * 200) * 4096 + math.floor(h * 200)
        if not seen[key] then
            seen[key] = true
            places[#places + 1] = { r, h }
        end
    end
    local function at(r, h, i)
        local c, s = r * math.cos(i * 2 * math.pi / TURN_STEPS), r * math.sin(i * 2 * math.pi / TURN_STEPS)
        return part.pivot.x + a.x * h + ux * c + wx * s, part.pivot.y + a.y * h + uy * c + wy * s,
            part.pivot.z + a.z * h + uz * c + wz * s
    end
    for _, place in ipairs(places) do
        if place[1] > far * RIM then
            local x, y, z = at(place[1], place[2], 0)
            for i = 1, TURN_STEPS do
                local x1, y1, z1 = at(place[1], place[2], i)
                if rays:castLocalRay(Vec3f(x, y, z), Vec3f(x1 - x, y1 - y, z1 - z), 1) >= 0 then return true end
                x, y, z = x1, y1, z1
            end
        end
    end
    return false
end

---How far a rack turned by `angle` reaches, {low, high} each: out from the mast (y), along it, and across.
---@return { out: number[], along: number[], across: number[] }
local function rackBox(part, angle)
    local turn = Quat.FromAxisAngle(Vec3f(part.axis.x, part.axis.y, part.axis.z), angle)
    local long = math.sqrt(part.pivot.x ^ 2 + part.pivot.z ^ 2)
    local ox, oz = part.pivot.x / long, part.pivot.z / long
    local function none() return { math.huge, -math.huge } end
    local box = { out = none(), along = none(), across = none() }
    local function grow(range, v) range[1], range[2] = math.min(range[1], v), math.max(range[2], v) end
    for i = 0, part.mesh:getVertexCount() - 1 do
        local v = part.mesh:getVertex(i)
        local p = turn:mulV(Vec3f(v.px, v.py, v.pz))
        local x, y, z = p.x + part.pivot.x, p.y + part.pivot.y, p.z + part.pivot.z
        grow(box.out, x * ox + z * oz)
        grow(box.along, y * (part.pivot.y < 0 and -1 or 1))
        grow(box.across, z * ox - x * oz)
    end
    return box
end

---A depot: its docks, its racks folding up, and its crates.
---@param result table
---@param name string
function StationBodyTest:checkDepot(result, name)
    local racks, loads, open, folded, inside, last = {}, {}, 0, 0, true, -1
    for _, part in ipairs(result.parts) do
        if part.info.fold then racks[#racks + 1] = part end
        if part.info.load then loads[#loads + 1] = part end
    end
    -- Folded, what lies either side of a rack leaves it this much width at its inner side.
    local perEnd = #racks / 2
    local clear, spare = true, math.huge
    for _, part in ipairs(racks) do
        local fold = part.info.fold
        local at = rackBox(part, 0)
        open = math.max(open, at.out[2])
        for step = 0, FOLD_STEPS do
            local box = rackBox(part, StationMotionSystem.foldAngleOf(fold, step / FOLD_STEPS))
            -- It never comes nearer to the mast than it lies folded.
            if step == 0 then
                at = box
                folded = math.max(folded, box.out[2])
                spare = math.min(spare, box.out[1] * math.tan(math.pi / perEnd) - box.across[2],
                    box.out[1] * math.tan(math.pi / perEnd) + box.across[1])
            elseif box.out[1] < at.out[1] - 0.01 then
                clear = false
            end
        end
    end
    for _, part in ipairs(loads) do
        local bound = part.mesh:getBound()
        inside = inside and part.info.load > last and part.info.load < 1 and part.mesh:getVertexCount() > 0
            and math.max(bound.upperx, -bound.lowerx, bound.upperz, -bound.lowerz) <= open
        last = part.info.load
    end
    self:check(#result.ports == DEPOT_DOCKS, "%s: %d docks", name, #result.ports)
    self:check(perEnd >= 3 and perEnd % 1 == 0 and clear and spare > 0 and folded < FOLDED * open,
        "%s: %d racks reach %.2f out, %.2f folded, %.3f between them", name, #racks, open, folded, spare)
    self:check(#loads >= 8 and inside, "%s: its crates come in %d steps, inside its racks", name, #loads)
end

---What a built station holds, checked.
function StationBodyTest:checkOne(form, kind, seed, family)
    local params = paramsOf(form, kind)
    local result = StationHull:oneBody(seed, params, family)
    local triangles, coarse = result.mesh:getIndexCount() / 3, result.lods[1]:getIndexCount() / 3
    local whole = result.mesh:getRadius()
    for _, part in ipairs(result.parts) do
        triangles, coarse = triangles + part.mesh:getIndexCount() / 3, coarse + part.lods[1]:getIndexCount() / 3
    end
    local sum, finite = digest(result.mesh)
    local name = string.format("%s/%s seed %d (%s)", form, kind, seed, result.family)
    self:check(finite and #result.ports >= FEWEST_DOCKS and (#result.sockets >= FEWEST_MOUNTS or kind == DEPOT)
        and triangles < MOST and coarse < MOST_COARSE
        and math.abs(result.lods[1]:getRadius() / whole - 1) < 0.05,
        "%s: %d triangles, %d coarse, %d docks, %d mounts, radius %.2f and %.2f coarse", name, triangles, coarse,
        #result.ports, #result.sockets, whole, result.lods[1]:getRadius())
    local clear, rings, through = clearDocks(result), 0, 0
    for _, part in ipairs(result.parts) do
        if part.info.kind == "ring" then
            rings = rings + 1
            if turnsThrough(result, part) then through = through + 1 end
        end
    end
    self:check(clear >= FEWEST_CLEAR, "%s: %d of %d docks with a clear way in", name, clear, #result.ports)
    -- A kind without an economy is built at 1 km (`StationHull:oneBody`).
    local radiusM = params.radiusM and (params.radiusM[1] + params.radiusM[2]) / 2 or 1000
    local crossed = throughBerths(result, radiusM)
    self:check(crossed == 0, "%s: %d of %d docks' ways in through a large berth", name, crossed, #result.ports)
    self:check(#result.parts > 0 and through == 0, "%s: %d moving parts, %d of %d rings through the hull", name,
        #result.parts, through, rings)
    if kind == DEPOT then
        self:checkDepot(result, name)
        return result, sum
    end
    local recipe = ArmamentRecipes.Station(seed, { scale = 1, generation = { params = params } })
    local options = recipe.mountDiscovery.options
    options.structuralSockets = result.sockets
    local ok, mounts = pcall(HullMountDiscovery.discover, HullMountDiscovery, result.mesh, seed, nil, options)
    self:check(ok and #mounts >= FEWEST_ARMED, "%s: %s of its mounts armed", name,
        ok and tostring(#mounts) or tostring(mounts))
    return result, sum
end

---Every kind in every form, and every family in every form.
function StationBodyTest:checkAll()
    local kinds = {}
    for _, kind in ipairs(namesOf(bodies.kinds)) do if kind ~= DEPOT then kinds[#kinds + 1] = kind end end
    kinds[#kinds + 1] = DEPOT
    for _, form in ipairs(FORMS) do
        for i, kind in ipairs(kinds) do
            local seed = SEEDS[(i - 1) % #SEEDS + 1]
            local _, first = self:checkOne(form, kind, seed)
            if i % 4 == 1 then
                local again = digest(StationHull:oneBody(seed, paramsOf(form, kind)).mesh)
                self:check(first == again, "%s/%s seed %d: built the same twice", form, kind, seed)
            end
            collectgarbage("collect")
        end
        for _, seed in ipairs(SEEDS) do self:checkOne(form, DEPOT, seed) end
        for _, family in ipairs(namesOf(bodies.families)) do
            -- One of no kind is not a station's: it stands on an asteroid base (`AsteroidBaseTest`).
            local kind = kindOf(family)
            if kind then
                self:check(self:checkOne(form, kind, 5, family).family == family, "%s: a %s asked for is one", form,
                    family)
                collectgarbage("collect")
            end
        end
    end
end

---A kind's seeds look farther apart than its grown stations do.
function StationBodyTest:checkVariety()
    local totals, kinds = { grown = 0, body = 0 }, { "Colony", "Refinery", "Fabricator" }
    for _, kind in ipairs(kinds) do
        for way in pairs(totals) do
            local shapes, sum, count = {}, 0, 0
            for _, seed in ipairs(SEEDS) do
                local params = paramsOf("industrial", kind)
                local result = way == "body" and StationHull:oneBody(seed, params) or StationHull:grown(seed, params)
                shapes[#shapes + 1] = MeshSilhouette.of(result.mesh, CELLS)
                collectgarbage("collect")
            end
            for i = 1, #shapes do
                for j = i + 1, #shapes do sum, count = sum + MeshSilhouette.apart(shapes[i], shapes[j]), count + 1 end
            end
            totals[way] = totals[way] + sum / count / #kinds
        end
    end
    self:check(totals.body > totals.grown, "seeds' silhouettes: %.2f apart, %.2f grown", totals.body, totals.grown)
end

---The seeds of a kind draw many hulls: none is most of them. (A shipyard is most often built as its slip.)
function StationBodyTest:checkFamilies()
    for _, form in ipairs(FORMS) do
        for _, kind in ipairs(namesOf(bodies.kinds)) do
            -- A depot is always one.
            if kind == DEPOT then goto next end
            local seen, most, families = {}, 0, 0
            for seed = 1, DRAWS do
                local family = StationBodies:familyOf(seed * 7919, kind, form)
                if not seen[family] then families = families + 1 end
                seen[family] = (seen[family] or 0) + 1
                most = math.max(most, seen[family])
            end
            local share = kind == "Shipyard" and MOST_OF_YARDS or MOST_OF_ONE
            self:check(families >= 4 and most <= share * DRAWS, "%s/%s: %d hulls, the commonest %.0f%% of its seeds",
                form, kind, families, 100 * most / DRAWS)
            ::next::
        end
    end
end

function StationBodyTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkAll()
        self:checkFamilies()
        self:checkVariety()
        Log.Info("StationBodyTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return StationBodyTest
