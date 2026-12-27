local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local NameComponent = require("Modules.Core.Components.NameComponent")
local ConstructComponents = require("Modules.Constructs.Components")
local DensePlaces = require("Modules.Spawning.Managers.DensePlaces")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local EntityPosition = require("Shared.Helpers.EntityPosition")

-- The room round a station that is not in a rock, in game units.
local OPEN_ROOM = 0.8

-- Design: doc/script/dense-places.md

---What a planned economy's rocks (`DensePlaces.plan`) come to in the scene it is built into: where the
---stations in rocks go and what they are built as, the ore field round the mine, and the fields of rocks
---made after them. One is made for each `SpawnerSystem:populate`, and forgotten with it.
---@class DenseScene
---@field spawner SpawnerSystem
---@field layout EconomyLayout
---@field plan DensePlan
---@field planets Entity[] By orbit
---@field at fun(place: LayoutPlace): Position Where a layout place is
---@field centres table<DensePlace, Position>
---@field clearance number How far round the mine no rock stands (0 until it is built)
---@overload fun(spawner: table, layout: EconomyLayout, plan: DensePlan, planets: Entity[], at: function): DenseScene
local DenseScene = Class("DenseScene", function(self, spawner, layout, plan, planets, at)
    self.spawner, self.layout, self.plan, self.planets, self.at = spawner, layout, plan, planets, at
    self.centres = {}
    self.clearance = 0
    self:findPlaces()
end)

---@param entity Entity
---@return { x: number, y: number, z: number, radius: number }
local function bodyOf(entity)
    local transform = entity:get(PhysicsComponents.Transform)
    local p = transform:getPos()
    return { x = p.x, y = p.y, z = p.z, radius = transform:getScale() }
end

---Works out where the dense places' middles are, clear of the bodies, the planned stations and each other;
---one that finds no room is left out.
---@private
function DenseScene:findPlaces()
    local bodies = {}
    for _, kind in ipairs({ CelestialComponents.Planet, CelestialComponents.Moon }) do
        for body in Registry:view(kind) do
            if body:get(PhysicsComponents.Transform) then bodies[#bodies + 1] = bodyOf(body) end
        end
    end
    local function keepOff(place)
        local p = self.at(place)
        bodies[#bodies + 1] = { x = p.x, y = p.y, z = p.z, radius = 0 }
    end
    for _, faction in ipairs(self.layout.factions) do
        for _, place in ipairs(faction.stations) do keepOff(place) end
    end
    if self.layout.marauders then keepOff(self.layout.marauders.place) end
    for _, place in ipairs(self.plan.places) do
        local centre
        if place.station then
            local near = self.layout.factions[place.station.faction].stations[place.station.index]
            local x, y, z = DensePlaces.beside(place, self.at(near), bodyOf(self.planets[place.planet]), bodies)
            centre = x and Position(x, y, z)
        else
            centre = DensePlaces.byPlanet(place, self.at, bodies)
        end
        if centre then
            self.centres[place] = centre
            bodies[#bodies + 1] = { x = centre.x, y = centre.y, z = centre.z, radius = 0 }
        end
    end
end

---The dense place the mine is in the middle of, when it has room.
---@return DensePlace|nil place, Position|nil centre
function DenseScene:minePlace()
    for _, place in ipairs(self.plan.places) do
        if place.mine and self.centres[place] then return place, self.centres[place] end
    end
    return nil, nil
end

---The way from a place near a station to it.
---@param place DensePlace
---@return number[]|nil direction A unit vector
function DenseScene:laneOf(place)
    local centre = self.centres[place]
    if not place.station or not centre then return nil end
    local p = self.at(self.layout.factions[place.station.faction].stations[place.station.index])
    local d = p:relativeTo(centre):normalize()
    return { d.x, d.y, d.z }
end

---What a planned station in a rock is built as, by which planet and where; nil for any other station.
---@param faction integer
---@param index integer
---@return { base: table, planet: integer|nil, position: Position|nil }|nil
function DenseScene:stationAt(faction, index)
    local type = DensePlaces.baseType(self.plan, faction, index)
    if not type then return nil end
    local out = { base = { type = type } }
    if type == "miningOutpost" then
        local place, centre = self:minePlace()
        if place then out.planet, out.position = place.planet, centre end
    end
    return out
end

---How far round a station's middle no rock may stand.
---@param station Entity
---@return number
local function clearanceOf(station)
    local base = station:get(ConstructComponents.AsteroidBase)
    return base and base:getClearanceRadius() or OPEN_ROOM
end

---@param station Entity
---@return Position
local function placeOf(station)
    local p = EntityPosition.Get(station)
    return Position(p.x, p.y, p.z)
end

---Hears of a planned station that was built.
---@param faction integer
---@param index integer
---@param station Entity
function DenseScene:built(faction, index, station)
    local mine, den = self.plan.mine, self.plan.den
    if mine and mine.faction == faction and mine.index == index then
        self.clearance, self.minePosition = clearanceOf(station), placeOf(station)
    elseif den and den.faction == faction and den.index == index then
        self:roundDen(station)
    end
end

---The rocks round a den.
---@param station Entity
function DenseScene:roundDen(station)
    self.spawner:spawnDenseField(DensePlaces.looseSpec(self.plan.seed + 1, placeOf(station), nil, clearanceOf(station)))
end

---The name of what is by planet `index`: "Bropo II Rubble".
---@param index integer
---@return string|nil
function DenseScene:nameBy(index)
    local planet = self.planets[index]
    local name = planet and planet:get(NameComponent)
    name = name and name:getName()
    return name and name .. " Rubble" or nil
end

---Lays the mine's ore field round it: changes that field's spec, before its rocks are made.
---@param k integer The field's number in the plan
---@param spec table `SpawnerSystem:spawnOreField`'s
function DenseScene:layOre(k, spec)
    local mine = self.plan.mine
    if not mine or mine.ore ~= k or self.clearance <= 0 then return end
    local place = self:minePlace()
    local lane = place and self:laneOf(place)
    local free = lane and { x = lane[1], y = lane[2], z = lane[3], radiusM = DensePlaces.LANE_M }
    DensePlaces.oreRound(spec, self.minePosition, self.clearance, free, place and self:nameBy(place.planet) or nil)
    if place then self.oreSpheres = DensePlaces.oreSpheres(spec) end
end

---Loose rocks round an ore field that was made; none round the mine's in a dense place, which has its own.
---@param k integer
---@param spec table Its spec
function DenseScene:roundOre(k, spec)
    local mine = self.plan.mine
    local own = mine and mine.ore == k and self.clearance > 0
    if own and self.oreSpheres then return end
    self.spawner:spawnDenseField(DensePlaces.looseSpec(spec.seed, spec.centre, DensePlaces.oreSpheres(spec),
        own and self.clearance or nil))
end

---Makes the dense places, once the stations and ore fields stand.
function DenseScene:buildPlaces()
    for _, place in ipairs(self.plan.places) do
        local centre = self.centres[place]
        if centre then
            local clear
            if place.mine then
                clear = {}
                for i, s in ipairs(self.oreSpheres or {}) do clear[i] = s end
                if self.clearance > 0 then clear[#clear + 1] = { 0, 0, 0, self.clearance } end
            end
            -- Along its planet's orbit round the star, in the middle of the system.
            local planet = bodyOf(self.planets[place.planet])
            local l = math.sqrt(planet.x * planet.x + planet.z * planet.z)
            local trail = l > 0 and { -planet.z / l, 0, planet.x / l } or { 1, 0, 0 }
            self.spawner:spawnDenseField(DensePlaces.fieldSpec(place, centre, { clear = clear,
                lane = self:laneOf(place), trail = trail, name = self:nameBy(place.planet) }))
            FrameScheduler:checkpoint()
        end
    end
end

return DenseScene
