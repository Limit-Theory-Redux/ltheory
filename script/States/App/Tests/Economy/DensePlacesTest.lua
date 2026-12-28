-- Checks what of a planned economy sits in rocks, and its dense places (`DensePlaces`, `DenseScene`,
-- `DenseFieldLayout`), over many seeds, without a scene:
-- - a plan has at most one mine and one den in a rock, a mine whenever it has a refinery or an outpost, and
--   at most three dense places; a held system nearly always has one, a wild one less often; the plan itself is
--   not changed, and the same plan gives the same places;
-- - the mine's ore field lies round it, no rock in its clearance or in its lane, and its rocks are those the
--   field's seed gave before when nothing is kept free;
-- - in the scene the first dense place is the asked distance from its station, clear of bodies, with the mine in
--   its middle and a lane to the station; ore fields and dens elsewhere have loose rocks round them;
-- - a dense field has the asked rocks, no two in each other, none in its lane, its mine's clearance or an ore
--   rock, a share of them in its knots, and the same ones for the same spec, also one read back from a save;
-- - its culling boxes hold every rock once, and travel drives are off in all of it;
-- - as an entity it stops drives inside and is seen ahead, its knots are pockets of rubble, and none of that is in
--   its lane.
-- Logs each failed check and ends with a failure exit code. Design: doc/script/dense-places.md
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Economy/DensePlacesTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local PhysicalEntity = require("Modules.PhysicalEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local EconomyPlanner = require("Modules.Spawning.Managers.EconomyPlanner")
local DensePlaces = require("Modules.Spawning.Managers.DensePlaces")
local DenseScene = require("Modules.Spawning.Managers.DenseScene")
local DenseFieldLayout = require("Modules.CelestialObjects.Managers.DenseFieldLayout")
local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
local AsteroidPockets = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local AsteroidRubbleSystem = require("Modules.CelestialObjects.Systems.AsteroidRubbleSystem")
local GravityWellSystem = require("Modules.Physics.Systems.GravityWellSystem")
local OreField = require("Shared.Helpers.OreField")

---@class EconomyDensePlacesTest: Application
local DensePlacesTest = Subclass("EconomyDensePlacesTest", Application)

local SEEDS = 200
local PLANETS = 3
-- A mine's clearance, in game units.
local CLEARANCE = 1.1

function DensePlacesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("DensePlacesTest: FAILED: " .. what, ...)
    end
    return ok
end

---Plain data as text, to compare.
local function textOf(value)
    if rawtype(value) ~= "table" then return tostring(value) end
    local keys, out = {}, {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for i, k in ipairs(keys) do
        out[i] = tostring(k) .. "=" .. (k == "item" and tostring(value[k].id) or textOf(value[k]))
    end
    return "{" .. table.concat(out, ",") .. "}"
end

function DensePlacesTest:plans()
    local wrong, unsteady, changed, noMine, places, wildPlaces, most = 0, 0, 0, 0, 0, 0, 0
    for seed = 1, SEEDS do
        local layout = EconomyPlanner.plan(nil, seed, PLANETS)
        local before = textOf(layout)
        local plan = DensePlaces.plan(layout, PLANETS)
        if textOf(plan) ~= textOf(DensePlaces.plan(layout, PLANETS)) then unsteady = unsteady + 1 end
        if textOf(layout) ~= before then changed = changed + 1 end
        local mines, dens, minable = 0, 0, false
        for i, faction in ipairs(layout.factions) do
            for n, place in ipairs(faction.stations) do
                local type = DensePlaces.baseType(plan, i, n)
                minable = minable or place.kind == "Refinery" or place.kind == "Outpost"
                local isMine = place.kind == "Refinery" or place.kind == "Outpost"
                if type == "miningOutpost" then mines = mines + 1 end
                if type == "den" then dens = dens + 1 end
                if type == "miningOutpost" and not isMine then wrong = wrong + 1 end
            end
        end
        if mines > 1 or dens > 1 or (layout.marauders ~= nil) ~= (plan.marauderDen ~= nil) then wrong = wrong + 1 end
        if minable and mines == 0 then noMine = noMine + 1 end
        if #plan.places > 0 then places = places + 1 end
        most = math.max(most, #plan.places)
        layout.history = { system = 1, year = 1 }
        if #DensePlaces.plan(layout, PLANETS).places > 0 then wildPlaces = wildPlaces + 1 end
    end
    self:check(wrong == 0, "at most one mine and one den in a rock (%d wrong)", wrong)
    self:check(noMine == 0, "a system with a refinery or an outpost has a mine (%d without)", noMine)
    self:check(unsteady == 0, "the same plan gives the same places (%d differ)", unsteady)
    self:check(changed == 0, "the plan is not changed (%d were)", changed)
    self:check(places >= 0.88 * SEEDS, "nearly every held system has a dense place (%d of %d)", places, SEEDS)
    self:check(wildPlaces >= 0.25 * SEEDS and wildPlaces <= 0.65 * SEEDS, "fewer wild ones have one (%d of %d)",
        wildPlaces, SEEDS)
    self:check(most >= 2 and most <= 3, "three places at most (%d)", most)
end

---Whether a ball reaches into the lane from the middle.
local function inLane(lane, radius, x, y, z, r)
    local t = x * lane.x + y * lane.y + z * lane.z
    if t < 0 then return false end
    return math.sqrt(math.max(0, x * x + y * y + z * z - t * t)) < radius + r
end

function DensePlacesTest:ore()
    local plain = { halfExtent = 1, count = 8, minRadius = 0.06, maxRadius = 0.1, gap = 0.25, seed = 77 }
    local a = OreField.layOut(RNG.Create(77), plain)
    -- The draws of a field: a radius, a place, and a seed once the rock has room.
    local rng = RNG.Create(77)
    local first = { r = rng:getUniformRange(0.06, 0.1), x = rng:getUniformRange(-1, 1),
        y = rng:getUniformRange(-0.25, 0.25), z = rng:getUniformRange(-1, 1), seed = rng:get31() }
    self:check(#a == 8 and textOf(a[1]) == textOf(first), "a plain field's rocks are its seed's")
    local bad, few = 0, 0
    for seed = 1, 100 do
        local spec = { halfExtent = 1, count = 8, minRadius = 0.06, maxRadius = 0.1, gap = 0.25, seed = seed }
        DensePlaces.oreRound(spec, Position(0, 0, 0), CLEARANCE, { x = 0.6, y = 0, z = 0.8, radiusM = 750 }, nil)
        local rocks = OreField.layOut(RNG.Create(seed), spec)
        if #rocks < 8 then few = few + 1 end
        for _, p in ipairs(rocks) do
            if math.sqrt(p.x ^ 2 + p.y ^ 2 + p.z ^ 2) < CLEARANCE + p.r
                or inLane({ x = 0.6, y = 0, z = 0.8 }, 0.075, p.x, p.y, p.z, p.r) then bad = bad + 1 end
        end
    end
    self:check(bad == 0, "no ore rock in the mine's clearance or lane (%d are)", bad)
    -- Where missions send the player for ore.
    local marked, off = { seed = 77, centre = { 5, 6, 7 } }, 0
    for k, v in pairs(plain) do marked[k] = v end
    local c = OreField.mark(marked)
    self:check(c.x == 5 and c.y == 6 and c.z == 7, "a field without a mine is marked at its middle")
    for seed = 1, 100 do
        local spec = { halfExtent = 1, count = 8, minRadius = 0.06, maxRadius = 0.1, gap = 0.25, seed = seed }
        DensePlaces.oreRound(spec, { 5, 6, 7 }, CLEARANCE, { x = 0.6, y = 0, z = 0.8, radiusM = 750 }, nil)
        local at, onRock = OreField.mark(spec), false
        for _, p in ipairs(OreField.layOut(RNG.Create(seed), spec)) do
            onRock = onRock or at:distance(Position(5 + p.x, 6 + p.y, 7 + p.z)) < 1e-6
        end
        if not onRock then off = off + 1 end
    end
    self:check(off == 0, "a mine's field is marked at one of its rocks (%d are not)", off)
    self:check(few == 0, "a mine's field keeps all its rocks (%d fields are short)", few)
end

---A planet's or station's stand-in at (x, y, z).
local function standIn(component, x, y, z, radius)
    local entity = PhysicalEntity("Stand-in", 1, component)
    local transform = entity:get(PhysicsComponents.Transform)
    transform:setPos(Position(x, y, z))
    transform:setScale(radius)
    return entity
end

---The dense scene of a plan, with the specs of the fields it would make.
---@return DenseScene scene, table[] fields, table[] ore
local function sceneOf(layout, planets, at)
    local fields, ore = {}, {}
    local spawner = { spawnDenseField = function(_, spec) fields[#fields + 1] = spec end }
    local plan = DensePlaces.plan(layout, #planets)
    local scene = DenseScene(spawner, layout, plan, planets, at)
    local made = {}
    for i, faction in ipairs(layout.factions) do
        for n, place in ipairs(faction.stations) do
            local rock = scene:stationAt(i, n)
            if rock then
                local p = rock.position or at(place)
                local base = ConstructComponents.AsteroidBase({ clearanceRadius = CLEARANCE })
                local station = standIn(base, p.x, p.y, p.z, 0.3)
                made[#made + 1] = station
                scene:built(i, n, station)
            end
        end
    end
    for k, field in ipairs(layout.oreFields) do
        local spec = { centre = at(field), halfExtent = 1, count = field.count, minRadius = 0.06, maxRadius = 0.1,
            gap = 0.25, seed = field.seed }
        scene:layOre(k, spec)
        ore[k] = spec
        scene:roundOre(k, spec)
    end
    scene:buildPlaces()
    for _, station in ipairs(made) do Registry:destroyEntity(station) end
    return scene, fields, ore
end

function DensePlacesTest:scenes()
    local planets = {}
    for i = 1, PLANETS do planets[i] = standIn(CelestialComponents.Planet(), 9000 * i, 0, 4000 * i, 300 + 100 * i) end
    local function at(place)
        local planet = planets[math.min(place.planet, #planets)]:get(PhysicsComponents.Transform)
        local c, r, a = planet:getPos(), planet:getScale(), math.rad(place.angleDeg)
        return Position(c.x + math.cos(a) * place.radii * r, c.y + place.heightRadii * r,
            c.z + math.sin(a) * place.radii * r)
    end
    local far, close, noLane, off, loose, dense, inOre, sample = 0, 0, 0, 0, 0, 0, 0, nil
    for seed = 1, 60 do
        local layout = EconomyPlanner.plan(nil, seed, PLANETS)
        local scene, fields, ore = sceneOf(layout, planets, at)
        for place, centre in pairs(scene.centres) do
            for _, planet in ipairs(planets) do
                local t = planet:get(PhysicsComponents.Transform)
                if centre:distance(t:getPos()) < 1.3 * t:getScale() + 20 then close = close + 1 end
            end
            if place.station then
                local station = at(layout.factions[place.station.faction].stations[place.station.index])
                local km = centre:distance(station) * 10
                if km < 990 or km > 3010 then far = far + 1 end
                local lane = scene:laneOf(place)
                local d = station:relativeTo(centre):normalize()
                local along = lane and lane[1] * d.x + lane[2] * d.y + lane[3] * d.z or 0
                if math.abs(along - 1) > 1e-4 then noLane = noLane + 1 end
            end
        end
        for _, spec in ipairs(fields) do
            if spec.driveOff then
                dense = dense + 1
                if spec.lane and #spec.clear > 1 then sample = sample or spec end
            else
                loose = loose + 1
            end
        end
        local place, centre = scene:minePlace()
        if place then
            local spec = ore[scene.plan.mine.ore]
            if spec.centre:distance(centre) > 1e-3 then off = off + 1 end
            if spec.halfExtent < CLEARANCE then inOre = inOre + 1 end
        end
    end
    self:check(far == 0, "the first dense place is 1,000 to 3,000 km from its station (%d are not)", far)
    self:check(close == 0, "the dense places keep off the planets (%d don't)", close)
    self:check(noLane == 0, "the lane leads to the station (%d don't)", noLane)
    self:check(off == 0 and inOre == 0, "the mine's ore field is round it (%d are not)", off + inOre)
    self:check(loose >= 60 and dense >= 60, "fields are made (%d of loose rocks, %d dense)", loose, dense)
    for _, planet in ipairs(planets) do Registry:destroyEntity(planet) end
    return sample
end

function DensePlacesTest:field(spec)
    if not self:check(spec, "there is a dense place with a mine to check") then return end
    local clock = TimeStamp.Now()
    local rocks, knots = DenseFieldLayout.build(spec)
    local ms = clock:getElapsed() * 1000
    Log.Info("DensePlacesTest: %d of %d rocks and %d knots laid out in %.0f ms", #rocks, spec.count, #knots, ms)
    self:check(#rocks >= 0.93 * spec.count and #rocks <= spec.count, "a dense field has its rocks (%d of %d)", #rocks,
        spec.count)
    self:check(#knots >= 3, "it has knots (%d)", #knots)
    local blocked, inKnots, hills, outside = 0, 0, 0, 0
    local R = spec.radiusM / 1e4
    for _, a in ipairs(rocks) do
        if not DenseFieldLayout.isFree(spec, a.px, a.py, a.pz, a.scale) then blocked = blocked + 1 end
        if inLane(spec.lane, spec.lane.radiusM / 1e4, a.px, a.py, a.pz, a.scale * 0.999) then blocked = blocked + 1 end
        if a.scale * 1e4 > spec.maxM + 1 then hills = hills + 1 end
        if math.sqrt(a.px ^ 2 + a.pz ^ 2) > 1.25 * R then outside = outside + 1 end
        for _, k in ipairs(knots) do
            if (a.px - k.x) ^ 2 + (a.py - k.y) ^ 2 + (a.pz - k.z) ^ 2 < k.radius ^ 2 then
                inKnots = inKnots + 1
                break
            end
        end
    end
    self:check(blocked == 0, "no rock where none may be (%d are)", blocked)
    self:check(outside == 0, "its rocks lie round its middle (%d are far out)", outside)
    self:check(hills >= 10 and hills <= spec.hills, "it has its big rocks (%d of %d)", hills, spec.hills)
    self:check(inKnots > 0.35 * #rocks, "many rocks crowd in knots (%d of %d)", inKnots, #rocks)
    local touching = 0
    for i = 1, #rocks, 7 do
        local a = rocks[i]
        for j, b in ipairs(rocks) do
            if j ~= i and (a.px - b.px) ^ 2 + (a.py - b.py) ^ 2 + (a.pz - b.pz) ^ 2 < (a.scale + b.scale) ^ 2 then
                touching = touching + 1
            end
        end
    end
    self:check(touching == 0, "no two rocks are in each other (%d are)", touching)
    -- What a save gives back is plain data.
    local again = DenseFieldLayout.build(DeepClone(spec))
    local differ = #again ~= #rocks and 1 or 0
    for i, a in ipairs(again) do
        local b = rocks[i]
        if not b or a.px ~= b.px or a.py ~= b.py or a.pz ~= b.pz or a.scale ~= b.scale or a.rotSeed ~= b.rotSeed then
            differ = differ + 1
        end
    end
    self:check(differ == 0, "the same spec gives the same rocks (%d differ)", differ)

    local list = {}
    for i = 1, #rocks do list[i] = i end
    local chunkOf, count = AsteroidBeltRenderer.chunksOf(rocks, list, R / 2)
    local seen, wide, box = 0, 0, {}
    for k, c in ipairs(chunkOf) do
        seen = seen + 1
        local a = rocks[k]
        local b = box[c] or { a.px, a.px, a.pz, a.pz }
        box[c] = { math.min(b[1], a.px), math.max(b[2], a.px), math.min(b[3], a.pz), math.max(b[4], a.pz) }
    end
    for c = 1, count do
        local b, most = box[c], R / 2 + 1e-6
        if not b or b[2] - b[1] > most or b[4] - b[3] > most then wide = wide + 1 end
    end
    self:check(seen == #rocks and wide == 0 and count >= 16 and count <= 80,
        "culling boxes hold every rock (%d boxes, %d wrong)", count, wide)

    local open, spheres = 0, DenseFieldLayout.driveOff(spec)
    local gap = 0.4
    for _, a in ipairs(rocks) do
        local covered = false
        for _, s in ipairs(spheres) do
            local d2 = (a.px - s[1]) ^ 2 + (a.py - s[2]) ^ 2 + (a.pz - s[3]) ^ 2
            covered = covered or d2 < (s[4] + gap) ^ 2
        end
        if not covered then open = open + 1 end
    end
    self:check(open <= 0.01 * #rocks, "travel drives are off in it (%d of %d rocks are outside, %d spheres)", open,
        #rocks, #spheres)
end

---The rubble of a pocket's middle, some cells across.
---@param pocket AsteroidPocket
---@return { x: number, y: number, z: number, r: number }[]
local function rubbleOf(pocket)
    local rubble, rocks = CelestialComponents.AsteroidRubble(), {}
    local cell = Config.render.asteroidDebris.rubble.cell
    local cx, cy, cz = math.floor(pocket.x / cell), math.floor(pocket.y / cell), math.floor(pocket.z / cell)
    local c = { n = 0, key = {}, fx = {}, fy = {}, fz = {}, r = {}, hj = {}, d2 = {}, rock = {},
        ix = {}, iy = {}, iz = {} }
    for ix = cx - 6, cx + 6 do
        for iy = cy - 6, cy + 6 do
            for iz = cz - 6, cz + 6 do
                AsteroidRubbleSystem:cellRocks(rubble, pocket, ix, iy, iz, pocket.x, pocket.y, pocket.z, math.huge, c)
            end
        end
    end
    for i = 1, c.n do rocks[i] = { x = c.fx[i], y = c.fy[i], z = c.fz[i], r = c.r[i] } end
    return rocks
end

---The field as an entity: where drives stop, and where its rubble lies.
---@param spec DenseFieldSpec
function DensePlacesTest:inScene(spec)
    if not spec then return end
    local _, knots = DenseFieldLayout.build(spec)
    local entity = standIn(CelestialComponents.DenseField(spec, knots, DenseFieldLayout.driveOff(spec)), 0, 0, 0, 1)
    local R, c = spec.radiusM / 1e4, Position(spec.centre[1], spec.centre[2], spec.centre[3])
    entity:get(PhysicsComponents.Transform):setPos(c)
    entity:add(CelestialComponents.AsteroidBeltData({}, R, 0))
    GravityWellSystem:refreshStations()
    local function at(x, y, z) return Position(c.x + x * R, c.y + y * R, c.z + z * R) end
    local function isOff(x, y, z) return GravityWellSystem:isStationNear(at(x, y, z), 0) end
    self:check(isOff(0.1, 0, 0.2) and isOff(-0.8, 0, 0),
        "no drive runs inside")
    self:check(not isOff(1.3, 0, 0) and not isOff(0, 1, 0),
        "it runs outside and above")
    local far, isRocks = GravityWellSystem:distanceToStation(at(5, 0, 0), Vec3f(-1, 0, 0), 0)
    self:check(isRocks and far > 3.6 * R and far < 4.4 * R, "the rocks ahead are seen (%.2f of the radius)", far / R)
    self:check(GravityWellSystem:distanceToStation(at(5, 0, 0), Vec3f(1, 0, 0), 0) == math.huge, "not those behind")
    local way = GravityWellSystem:wayFromStations(at(0.5, 0, 0), 0)
    self:check(way > 0.3 * R and not isOff(0.5 + way / R + 0.01, 0, 0),
        "flying out by the way asked the drive runs again")

    local pockets = AsteroidPockets.of(entity)
    self:check(#pockets == #knots and #pockets <= 8, "its knots are pockets of rubble (%d of %d)", #pockets, #knots)
    -- A pocket laid over the lane on purpose: the way stays free, the rest doesn't.
    local lane, dt = spec.lane, 0.4 * R
    local over = { x = lane.x * dt, y = lane.y * dt, z = lane.z * dt, radius = pockets[1].radius, seed = 5,
        spec = spec }
    local rocks = rubbleOf(over)
    local free = { x = over.x, y = over.y, z = over.z, radius = over.radius, seed = 5 }
    local all = rubbleOf(free)
    local blocked = 0
    for _, p in ipairs(rocks) do
        if inLane(lane, lane.radiusM / 1e4, p.x, p.y, p.z, p.r * 0.999) then blocked = blocked + 1 end
    end
    self:check(#all > #rocks and blocked == 0, "no rubble in the lane (%d of %d rocks left, %d in it)", #rocks, #all,
        blocked)
    Registry:destroyEntity(entity)
    GravityWellSystem:refreshStations()
    self:check(not isOff(0, 0, 0), "with the field gone drives run there again")
end

function DensePlacesTest:onInit()
    self.passed, self.failed = 0, 0
    self:plans()
    self:ore()
    local sample = self:scenes()
    self:field(sample)
    self:inScene(sample)
    Log.Info("DensePlacesTest: %d passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and 0 or 1)
end

return DensePlacesTest
