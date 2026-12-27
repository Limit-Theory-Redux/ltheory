local Registry = require('Core.ECS.Registry')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local CoreComponents = require('Modules.Core.Components')
local Constructs = require('Modules.Constructs.Components')
local PhysicsComponents = require('Modules.Physics.Components')
local FactionManager = require('Modules.Factions.Managers.FactionManager')
local SpawnerSystem = require('Modules.Spawning.Systems.SpawnerSystem')
local ScaleConfig = require('Config.Gen.UniverseScaleConfig')

-- Where a ship can start with something to see: a few kilometres off a station, on its sunlit side, facing it
-- with its planet behind it.
local StartPlace = {}

-- How far off the station: this many of its radii, within a range in metres.
local STATION_RADII, NEAREST_M, FURTHEST_M = 5, 4e3, 15e3
-- The room it needs round the ship, and along its view of the station, in metres.
local ROOM_M, VIEW_ROOM_M = 1000, 150
-- How far off the station's own planet a station can be, in its radii: further off, the planet is no background.
local PLANET_RADII = 8
-- How far the ship's place turns off the line from the planet through the station, in degrees: first toward the
-- sun, for a planet that is lit and off the middle of the view, then less, then round the line. The planet stays
-- in view at all of them.
local TURNS = {
    { 25, 0 }, { 15, 0 }, { 25, 40 }, { 25, -40 }, { 5, 0 }, { 25, 80 }, { 25, -80 }, { 15, 60 }, { 15, -60 },
    { 32, 0 }, { 32, 25 }, { 32, -25 },
}

---@alias StartVector { [1]: number, [2]: number, [3]: number }

---@param p Position
---@return StartVector
local function vector(p) return { p.x, p.y, p.z } end

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end

---`a` + `b` times `s`.
local function plus(a, b, s) return { a[1] + b[1] * s, a[2] + b[2] * s, a[3] + b[3] * s } end

---@return StartVector unit, number length
local function unit(a)
    local l = math.sqrt(dot(a, a))
    if l < 1e-9 then return { 1, 0, 0 }, 0 end
    return { a[1] / l, a[2] / l, a[3] / l }, l
end

local function cross(a, b)
    return { a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1] }
end

---`out` turned by a turn of `TURNS`: toward the side of `sun`, and round itself.
---@param out StartVector
---@param sun StartVector
---@param turn number[]
---@return StartVector
local function turned(out, sun, turn)
    local side, l = unit(plus(sun, out, -dot(sun, out)))
    -- With the sun straight along `out` any side is as good.
    if l < 1e-3 then side = unit(cross(out, math.abs(out[2]) < 0.9 and { 0, 1, 0 } or { 1, 0, 0 })) end
    local other, a, b = cross(out, side), math.rad(turn[1]), math.rad(turn[2])
    local toward = plus({ 0, 0, 0 }, side, math.cos(b))
    toward = plus(toward, other, math.sin(b))
    return unit(plus(plus({ 0, 0, 0 }, out, math.cos(a)), toward, math.sin(a)))
end

---Whether `at` lies in the shadow of a planet.
local function inShadow(at, planet, sun)
    local from = plus(at, planet.at, -1)
    local along = dot(from, sun)
    if along >= 0 then return false end
    local _, off = unit(plus(from, sun, -along))
    return off < planet.radius
end

---Whether a place is clear: nothing within `room` of it, nor within `viewRoom` of its line to `station`.
---@param at StartVector
---@param station { at: StartVector, radius: number }
---@param obstacles { at: StartVector, radius: number }[]
---@return boolean
local function isClear(at, station, obstacles, room, viewRoom)
    local look, length = unit(plus(station.at, at, -1))
    length = length - station.radius
    for _, o in ipairs(obstacles) do
        local to = plus(o.at, at, -1)
        if dot(to, to) < (o.radius + room) ^ 2 then return false end
        local along = math.max(0, math.min(length, dot(to, look)))
        local off = plus(to, look, -along)
        if dot(off, off) < (o.radius + viewRoom) ^ 2 then return false end
    end
    return true
end

---How far a place is from the nearest of `obstacles`, less its radius: below zero inside its bounds.
---@param at StartVector
---@param obstacles { at: StartVector, radius: number, entity: Entity|nil }[]
---@return number gap, table|nil nearest
local function gapAt(at, obstacles)
    local gap, nearest = math.huge, nil
    for _, o in ipairs(obstacles) do
        local _, d = unit(plus(o.at, at, -1))
        if d - o.radius < gap then gap, nearest = d - o.radius, o end
    end
    return gap, nearest
end

---The best place to look at one of `stations` from, all of one planet: at the station that has its planet lit
---most, and clear of `obstacles`. Nil when every place clear is dark. In game units, from any one origin.
---@param planet { at: StartVector, radius: number }
---@param stations { at: StartVector, radius: number }[]
---@param sunAt StartVector
---@param obstacles fun(station: table, within: number): { at: StartVector, radius: number }[] What is near a station
---@param units fun(metres: number): number
---@return StartVector|nil at, StartVector|nil look
function StartPlace.find(planet, stations, sunAt, obstacles, units)
    local places = {}
    for _, station in ipairs(stations) do
        local out, height = unit(plus(station.at, planet.at, -1))
        local sun = unit(plus(sunAt, station.at, -1))
        if height <= PLANET_RADII * planet.radius and not inShadow(station.at, planet, sun) then
            places[#places + 1] = { station = station, out = out, sun = sun, lit = dot(out, sun) }
        end
    end
    table.sort(places, function(a, b) return a.lit > b.lit end)
    for _, place in ipairs(places) do
        local station = place.station
        local distance = math.max(units(NEAREST_M), math.min(units(FURTHEST_M), STATION_RADII * station.radius))
        distance = math.max(distance, station.radius + units(NEAREST_M))
        local near
        for _, turn in ipairs(TURNS) do
            local way = turned(place.out, place.sun, turn)
            if dot(way, place.sun) > 0 then
                local at = plus(station.at, way, distance)
                near = near or obstacles(station, 1.5 * distance)
                if not inShadow(at, planet, place.sun)
                    and isClear(at, station, near, units(ROOM_M), units(VIEW_ROOM_M)) then
                    return at, { -way[1], -way[2], -way[3] }
                end
            end
        end
    end
    return nil
end

local function bodyOf(entity)
    local cmp = entity:get(PhysicsComponents.RigidBody)
    return cmp and cmp:getRigidBody() or nil
end

---Everything solid within `within` of a station but itself and the player's ship: hulls, rocks, and the rocks of
---belts and rings that have no body before a ship is near.
local function solidsNear(game, station, within)
    local out = {}
    local function add(x, y, z, radius, entity)
        local dx, dy, dz = x - station.at[1], y - station.at[2], z - station.at[3]
        if dx * dx + dy * dy + dz * dz < (within + radius) ^ 2 then
            out[#out + 1] = { at = { x, y, z }, radius = radius, entity = entity }
        end
    end
    for entity in Registry:view(PhysicsComponents.RigidBody) do
        local body = entity ~= station.entity and entity ~= game.playerShip and bodyOf(entity)
        -- A planet is no obstacle but what the ship is to look at, and nothing collides with a moving part, whose
        -- owner is here itself.
        if body and not entity:get(CelestialComponents.Planet) and not entity:get(Constructs.StationPart) then
            local p = body:getPos()
            add(p.x, p.y, p.z, body:getBoundingRadius(), entity)
        end
    end
    for _, belt in ipairs(game.beltEntities or {}) do
        local data = belt:get(CelestialComponents.AsteroidBeltData)
        local parent = belt:get(CoreComponents.Parent)
        parent = parent and parent:getParent()
        local transform = parent and parent:get(PhysicsComponents.Transform) or belt:get(PhysicsComponents.Transform)
        local origin = transform and transform:getPos() or Position(0, 0, 0)
        for _, rock in ipairs(data and data:getAsteroidData() or {}) do
            add(origin.x + rock.px, origin.y + rock.py, origin.z + rock.pz, rock.scale)
        end
    end
    return out
end

---Where the player's ship starts in a system with stations: before one of the first planet's that isn't hostile to
---them; without one that can be seen in light, of the nearest planet's that has one. Nil when there is none.
---@param game table The game state, its stations made
---@param only Entity|nil This station alone
---@return Position|nil at, Quat|nil rotation
function StartPlace.byStation(game, only)
    local home = game.planets and game.planets[1]
    if not home or not game.starEntity then return nil end
    local planets = {}
    for i, entity in ipairs(game.planets) do
        local transform, body = entity:get(PhysicsComponents.Transform), bodyOf(entity)
        planets[i] = { at = vector(transform:getPos()), stations = {}, order = i,
            radius = body and body:getBoundingRadius() or transform:getScale() }
    end
    for _, entry in ipairs(SpawnerSystem:getStations()) do
        local body = bodyOf(entry.entity)
        if body and (not only or entry.entity == only)
            and not FactionManager:isHostile(FactionManager:factionOf(entry.entity), nil) then
            local at, best, least = vector(body:getPos()), nil, nil
            for _, planet in ipairs(planets) do
                local _, d = unit(plus(at, planet.at, -1))
                if not least or d / planet.radius < least then best, least = planet, d / planet.radius end
            end
            best.stations[#best.stations + 1] = { at = at, radius = body:getBoundingRadius(), entity = entry.entity }
        end
    end
    for _, planet in ipairs(planets) do
        planet.away = select(2, unit(plus(planet.at, planets[1].at, -1)))
    end
    table.sort(planets, function(a, b)
        if a.away ~= b.away then return a.away < b.away end
        return a.order < b.order
    end)
    local sunAt = vector(game.starEntity:get(PhysicsComponents.Transform):getPos())
    local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end
    for _, planet in ipairs(planets) do
        local at, look = StartPlace.find(planet, planet.stations, sunAt,
            function(station, within) return solidsNear(game, station, within) end, units)
        if at then
            local up = math.abs(look[2]) > 0.9 and Vec3f(1, 0, 0) or Vec3f(0, 1, 0)
            return Position(at[1], at[2], at[3]), Quat.FromLookUp(Vec3f(look[1], look[2], look[3]), up)
        end
    end
    return nil
end

---A place before `station` as `byStation` finds one, else, for one in the dark, far from every planet or hemmed in, the
---one round it with the most room. Nil only for a station without a body.
---@param game table
---@param station Entity
---@return Position|nil at, Quat|nil rotation
function StartPlace.before(game, station)
    local at, rotation = StartPlace.byStation(game, station)
    if at then return at, rotation end
    local body = bodyOf(station)
    if not body then return nil end
    local function units(metres) return ScaleConfig:toGameUnits(metres, "starSystem") end
    local place = { at = vector(body:getPos()), radius = body:getBoundingRadius(), entity = station }
    local distance = place.radius + units(NEAREST_M)
    local near = solidsNear(game, place, 1.5 * distance)
    local best, most, blocking
    for _, turn in ipairs(TURNS) do
        for _, out in ipairs({ { 1, 0, 0 }, { -1, 0, 0 }, { 0, 0, 1 }, { 0, 0, -1 } }) do
            local way = turned(out, { 0, 1, 0 }, turn)
            local spot = plus(place.at, way, distance)
            local gap, nearest = gapAt(spot, near)
            -- A clear view of the station goes before more room.
            if isClear(spot, place, near, units(ROOM_M), units(VIEW_ROOM_M)) then gap = math.huge end
            if not most or gap > most then best, most, blocking = { spot = spot, way = way }, gap, nearest end
        end
    end
    if most < math.huge then
        Log.Info("No clear place before %s: %.0f m from %s, whose radius is %.0f m", tostring(station),
            ScaleConfig:toRealMeters(most, "starSystem"), tostring(blocking and blocking.entity or "a belt's rock"),
            ScaleConfig:toRealMeters(blocking and blocking.radius or 0, "starSystem"))
    end
    local spot, way = best.spot, best.way
    return Position(spot[1], spot[2], spot[3]), Quat.FromLookUp(Vec3f(-way[1], -way[2], -way[3]), Vec3f(0, 1, 0))
end

return StartPlace
