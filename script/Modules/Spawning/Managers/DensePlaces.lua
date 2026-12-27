local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local DenseFieldLayout = require("Modules.CelestialObjects.Managers.DenseFieldLayout")
local OreField = require("Shared.Helpers.OreField")
local StationEconomies = require("Shared.Definitions.StationEconomyDefs")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Rules = require("Config.Gen.Rulesets.Shared.DensePlaces")

-- Design: doc/script/dense-places.md

---The rocks round a planned economy's stations: which of them are built into a rock, which ore field lies
---round the mine, and where the system's dense places are. `plan` decides it from the plan alone; the rest
---works out where that is in the scene, without making anything. The plan itself is not changed.
---@class DensePlaces
local DensePlaces = {}

-- A plan's own draws are apart from the economy's (`EconomyPlanner`).
local SEED = 61283
-- The station kinds a mine is made of, the first there is.
local MINES = { "Refinery", "Outpost" }
-- The kind of a planet's port (`ColonyPortSystem.PORT_KIND`).
local PORT = "Colony"
-- What an ore field keeps from its mine's clearance, as a share of that; and what loose rocks reach past it.
local ORE_ROOM, LOOSE_ROOM = 1.6, 1.8
-- What a dense place keeps from planets, moons and stations: a body's radius this many times over, and more.
local BODY_ROOM = 1.3
local ROOM_KM = 300
-- What loose rocks and a dense place's rocks keep from an ore rock's surface, so that a miner has room there.
local ORE_GAP_M = 350

-- The radius of the way swept free of rocks from a mine's middle, in metres.
DensePlaces.LANE_M = Rules.field.laneM.value

---@class DensePlan
---@field seed integer
---@field mine { faction: integer, index: integer, ore: integer }|nil The station in the rock, and its ore field
---@field den { faction: integer, index: integer }|nil A realm's den in a rock
---@field marauderDen integer|nil The seed of the marauders' den, when that one is in a rock
---@field places DensePlace[]

---@class DensePlace
---@field seed integer
---@field station { faction: integer, index: integer }|nil The station it is near; without one it is by a planet
---@field mine boolean|nil Whether the mine is in its middle
---@field distanceKm number|nil From that station
---@field asideDeg number|nil
---@field planet integer
---@field angleDeg number|nil As a `LayoutPlace`'s
---@field radii number|nil
---@field heightRadii number|nil

---@param metres number
local function gu(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end

---The first station of the plan of one of `kinds`, the first kind there is.
---@param layout EconomyLayout
---@param kinds string[]
---@return { faction: integer, index: integer }|nil
local function firstOf(layout, kinds)
    for _, kind in ipairs(kinds) do
        for i, faction in ipairs(layout.factions) do
            for n, place in ipairs(faction.stations) do
                if place.kind == kind and not place.base then return { faction = i, index = n } end
            end
        end
    end
    return nil
end

---The ore field a station's modules are fed from: the first whose ore they use, else the first.
local function oreOf(layout, station)
    local used = {}
    for _, m in ipairs(StationEconomies[station.kind].modules or {}) do
        for _, stack in ipairs(m.recipe.inputs) do used[stack.item.id] = true end
    end
    for k, field in ipairs(layout.oreFields) do
        if field.item and used[field.item.id] then return k end
    end
    return 1
end

---The station most ships pass: the first by the innermost planet that has one, but a colony's port (it hangs low
---over its planet), a den, or the mine.
local function busiest(layout, mine)
    local best, found
    for i, faction in ipairs(layout.factions) do
        for n, place in ipairs(faction.stations) do
            local own = mine and mine.faction == i and mine.index == n
            if place.kind ~= PORT and place.kind ~= "Den" and not own then
                if not best or place.planet < best.planet
                    or (place.planet == best.planet and place.angleDeg < best.angleDeg) then
                    best, found = place, { faction = i, index = n }
                end
            end
        end
    end
    return found
end

---What of a plan sits in rocks, and its dense places. The same for the same plan.
---@param layout EconomyLayout
---@param planetCount integer
---@return DensePlan|nil plan Nil for a plan without ore fields
function DensePlaces.plan(layout, planetCount)
    local first = layout.oreFields and layout.oreFields[1]
    if not first or not first.seed or planetCount < 1 then return nil end
    local seed = (first.seed + SEED) % 2147483647
    local rng = RNG.Create(seed)
    local context = GenerationContext()
    -- A system no realm of the history holds is a wild one.
    context:set("claimed", (not layout.history or layout.governor) and 1 or 0)
    local function draw(rule, name, default)
        return RuleEvaluator.evaluateOr(rng, rule, context, "densePlaces." .. name, default)
    end

    local plan = { seed = seed, places = {} }
    if draw(Rules.mine, "mine", false) then
        plan.mine = firstOf(layout, MINES)
        if plan.mine then
            plan.mine.ore = oreOf(layout, layout.factions[plan.mine.faction].stations[plan.mine.index])
        end
    end
    local denSeed = rng:get31()
    if draw(Rules.den, "den", false) then
        plan.den = firstOf(layout, { "Den" })
        if not plan.den and layout.marauders then plan.marauderDen = denSeed end
    end

    -- Each rule draws whether or not there is a place, so one place doesn't depend on another's.
    local wanted = { draw(Rules.first, "first", false), draw(Rules.second, "second", false),
        draw(Rules.third, "third", false) }
    local station = busiest(layout, plan.mine)
    for i = 1, 3 do
        local own = { seed = rng:get31(), distanceKm = draw(Rules.distanceKm, "distanceKm", 2000),
            asideDeg = draw(Rules.aside, "aside", 30) * (rng:getUniform() < 0.5 and -1 or 1),
            planet = rng:getInt(1, planetCount), angleDeg = rng:getUniformRange(0, 360),
            radii = draw(Rules.radii, "radii", 4), heightRadii = draw(Rules.heightRadii, "heightRadii", 1.2) }
        if i == 1 and station then
            own.station, own.mine = station, plan.mine ~= nil or nil
            own.planet = math.min(planetCount, layout.factions[station.faction].stations[station.index].planet)
        else
            own.distanceKm, own.asideDeg = nil, nil
        end
        if wanted[i] then plan.places[#plan.places + 1] = own end
    end
    return plan
end

---@param plan DensePlan
---@param faction integer
---@param index integer
---@return string|nil type The asteroid base type a planned station is built as (`Rulesets.Bases.Standard`)
function DensePlaces.baseType(plan, faction, index)
    if plan.mine and plan.mine.faction == faction and plan.mine.index == index then return "miningOutpost" end
    if plan.den and plan.den.faction == faction and plan.den.index == index then return "den" end
    return nil
end

---Whether a ball of `room` round (x, y, z) keeps off every body and station.
---@param bodies { x: number, y: number, z: number, radius: number }[]
local function isClear(bodies, x, y, z, room)
    for _, b in ipairs(bodies) do
        local dx, dy, dz = x - b.x, y - b.y, z - b.z
        local least = b.radius * BODY_ROOM + room
        if dx * dx + dy * dy + dz * dz < least * least then return false end
    end
    return true
end

---Where a place near a station has its middle: out from the planet past the station, to a side.
---@param place DensePlace
---@param station { x: number, y: number, z: number }
---@param planet { x: number, y: number, z: number, radius: number }
---@param bodies { x: number, y: number, z: number, radius: number }[] Planets and moons, and stations (radius 0)
---@return number|nil x, number|nil y, number|nil z Nothing where no place is clear
function DensePlaces.beside(place, station, planet, bodies)
    local ox, oy, oz = station.x - planet.x, station.y - planet.y, station.z - planet.z
    local l = math.max(1e-9, math.sqrt(ox * ox + oy * oy + oz * oz))
    ox, oy, oz = ox / l, oy / l, oz / l
    -- The side: along the planet's equator, so the place is no nearer to the planet's rings than the station.
    local h = math.max(1e-9, math.sqrt(ox * ox + oz * oz))
    local tx, tz = -oz / h, ox / h
    local d = gu(place.distanceKm * 1000)
    for try = 0, 11 do
        local a = math.rad(place.asideDeg) * (try % 2 == 0 and 1 or -1) * (1 - 0.15 * math.floor(try / 2))
        local c, s = math.cos(a), math.sin(a)
        local x, y, z = station.x + (ox * c + tx * s) * d, station.y + oy * c * d, station.z + (oz * c + tz * s) * d
        if isClear(bodies, x, y, z, gu(ROOM_KM * 1000)) then return x, y, z end
    end
    return nil
end

---Where a place by a planet has its middle.
---@param place DensePlace
---@param at fun(place: LayoutPlace): Position Where a layout place is in the scene
---@param bodies { x: number, y: number, z: number, radius: number }[]
---@return Position|nil
function DensePlaces.byPlanet(place, at, bodies)
    for try = 0, 11 do
        local p = at({ planet = place.planet, angleDeg = place.angleDeg + try * 47, radii = place.radii,
            heightRadii = place.heightRadii })
        if isClear(bodies, p.x, p.y, p.z, gu(ROOM_KM * 1000)) then return p end
    end
    return nil
end

---An ore field's rocks as spheres to stay clear of, with room for a miner.
---@param spec table The field's spec (`SpawnerSystem:spawnOreField`)
---@return number[][] { x, y, z, radius } each, from the field's middle
function DensePlaces.oreSpheres(spec)
    local out = {}
    for i, p in ipairs(OreField.layOut(RNG.Create(spec.seed), spec)) do
        out[i] = { p.x, p.y, p.z, p.r + gu(ORE_GAP_M) }
    end
    return out
end

---Lays an ore field round a mine: its middle there, wide enough past the mine's clearance.
---@param spec table The field's spec, changed
---@param centre Position
---@param clearance number The mine's, in game units (`AsteroidBaseComponent.clearanceRadius`)
---@param lane table|nil The way swept free, `DenseFieldSpec.lane`
---@param name string|nil
function DensePlaces.oreRound(spec, centre, clearance, lane, name)
    spec.centre, spec.keepOut, spec.lane, spec.name = centre, clearance, lane, name
    spec.halfExtent = math.max(spec.halfExtent, clearance * ORE_ROOM)
end

---Loose rocks round an ore field or a den.
---@param seed integer
---@param centre Position
---@param clear number[][]|nil Spheres they keep out of
---@param clearance number|nil How far round the middle there is no room for them
---@return DenseFieldSpec
function DensePlaces.looseSpec(seed, centre, clear, clearance)
    local rules, rng = Rules.loose, RNG.Create((seed + SEED) % 2147483647)
    local v = RuleEvaluator.evaluateAll(rng, rules)
    local spheres = {}
    for i, s in ipairs(clear or {}) do spheres[i] = s end
    if clearance and clearance > 0 then spheres[#spheres + 1] = { 0, 0, 0, clearance } end
    local least = LOOSE_ROOM * ScaleConfig:toRealMeters(clearance or 0, "starSystem")
    return {
        seed = rng:get31(), centre = { centre.x, centre.y, centre.z }, count = v.count, minM = v.minM, maxM = v.maxM,
        power = v.power, radiusM = math.max(least, v.radiusKm * 1000), thickM = math.max(least * 0.6, v.thickKm * 1000),
        clear = spheres, reach = Config.gen.denseFields.looseReach,
    }
end

---A dense place's field.
---@param place DensePlace
---@param centre Position
---@param options { clear: number[][]|nil, lane: number[]|nil, trail: number[]|nil, name: string|nil }
---`lane`: the way it is swept free along, `trail`: its orbit's direction, both unit vectors
---@return DenseFieldSpec
function DensePlaces.fieldSpec(place, centre, options)
    local rng = RNG.Create(place.seed)
    local v = RuleEvaluator.evaluateAll(rng, Rules.field)
    local km = RuleEvaluator.evaluateOr(rng, Rules.trail, GenerationContext(), "densePlaces.trail", 4000)
    local lane, trail = options.lane, options.trail
    return {
        seed = rng:get31(), centre = { centre.x, centre.y, centre.z }, count = v.count, minM = v.minM, maxM = v.maxM,
        power = v.power, radiusM = v.radiusKm * 1000, thickM = v.thickKm * 1000, hills = v.hills, hillM = v.hillM,
        knots = v.knots, knotM = v.knotKm * 1000, knotShare = v.knotShare, veins = v.veins, veinShare = v.veinShare,
        clear = options.clear,
        lane = lane and { x = lane[1], y = lane[2], z = lane[3], radiusM = v.laneM } or nil,
        trail = trail and { x = trail[1], y = trail[2], z = trail[3], km = km } or nil,
        driveOff = true, name = options.name,
    }
end

return DensePlaces
