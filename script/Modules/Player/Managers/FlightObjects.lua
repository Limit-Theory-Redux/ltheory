local Registry = require("Core.ECS.Registry")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local PaniniProjection = require("Shared.Helpers.PaniniProjection")
local ScreenProjection = require("Shared.Helpers.ScreenProjection")
local QueryKinds = require("Shared.Query.QueryKinds")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ContactNames = require("Modules.Sensors.ContactNames")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local TravelComponents = require("Modules.Travel.Components")
local SalvageComponents = require("Modules.Salvage.Components")
local ContactIndex = require("Modules.Constructs.Systems.ContactIndex")
local AutoPilotPlaces = require("Modules.Constructs.Managers.AutoPilotPlaces")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local PlayerAim = require("Modules.Player.Managers.PlayerAim")
local LockPick = require("Modules.Player.Managers.LockPick")

-- Design: doc/script/player.md ("The free cursor")

---What is under a pixel of the flight view (`at`): any object there, by the rules the map picks with
---(`Modules/Map/MapPick`).
---- **Small things** are marks: ships, drones, stations, gates, wrecks, drifting cargo, located signals, rocks
---  of an ore field, and stars, planets and moons too far to show a disc. The one the pixel is nearest the
---  middle of, for its size on the screen, wins.
---- **The rocks** of belts and rings give way to those. They come from the field's data, entity or not.
---- **A surface**, a star's, planet's or moon's disc, is what is left; it hides what is behind it.
---A ship, a drone, a wreck or cargo counts within the picking range (`Config.game.playerAim.pickRangeM`),
---anything else at any distance. A thing goes by the name the player knows it by, else by its kind.
---@class FlightObjects
local FlightObjects = {}

---@class FlightObject
---@field key string The same for every one made of one thing
---@field kind string "target", "station", "gate", "star", "planet", "moon", "wreck", "cargo", "asteroid" or "signal"
---@field entity Entity|nil Nil for a belt's rock and a signal
---@field place AutoPilotPlace|nil What the autopilot flies beside, for a belt's rock and a wreck
---@field target boolean The ship's weapons can have it as their target
---@field name string
---@field radius number Game units
---@field where fun(): Position|nil Its middle now; nil once it is gone
---@field x number Where it is on the screen, window pixels (`FlightObjects.onScreen`)
---@field y number
---@field half number Its radius there, at the least a mark's
---@field distance number From the eye, game units

-- How near a mark's middle counts as on it, at the least (window pixels at 1080p): a far ship is a speck.
local MARK_PX = 18
-- The least a belt's rock spans to be one that can be seen, and how far beside it still counts (radii in pixels
-- at 1080p).
local ROCK_PX, ROCK_BESIDE_PX = 1.2, 8
-- The least a station the player hasn't located spans.
local UNKNOWN_PX = 2

local BODIES = { star = CelestialComponents.Star, planet = CelestialComponents.Planet, moon = CelestialComponents.Moon }

local projector = {}

-- A step off the middle of the screen (of its half height) small enough to read the projection's scale there.
local STEP = 1e-3

---Window pixels a slope off the view's axis spans, near the middle of the screen (which the Panini projection
---draws larger).
local function pixelsOf(slope)
    local panini = CameraManager:getPanini()
    local scale = 1
    if panini then
        local _, y = PaniniProjection.toScreen(0, STEP, panini)
        scale = y / STEP
    end
    return slope / math.tan(math.rad(CameraManager:getFov()) * 0.5) * Window:height() * 0.5 * scale
end

---The screen's radius of a ball of `radius` at `distance`: its edge's tangent from the eye.
local function discOf(radius, distance)
    if distance <= radius then return math.huge end
    return pixelsOf(radius / math.sqrt(distance * distance - radius * radius))
end

local function radiusOf(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    rb = rb and rb:getRigidBody()
    if rb then return rb:getBoundingRadius() end
    local transform = entity:get(PhysicsComponents.Transform)
    return transform and transform:getScale() or 0
end

---The radius an object of `kind` is picked by: a wreck's is its hulk's, a thing of its own, and a canister of
---cargo, small and tumbling, is always a mark.
local function sizeOf(entity, kind)
    if kind == "cargo" then return 0 end
    return kind == "wreck" and AutoPilotPlaces.wreck(entity).radius() or radiusOf(entity)
end

---The stars, planets and moons, each relative to the eye.
local function bodiesFrom(eye)
    local bodies = {}
    for kind, component in pairs(BODIES) do
        for entity in Registry:view(component) do
            local p = QueryKinds.positionOf(entity)
            if p then
                local x, y, z = p.x - eye.x, p.y - eye.y, p.z - eye.z
                bodies[#bodies + 1] = { entity = entity, kind = kind, x = x, y = y, z = z,
                    distance = math.sqrt(x * x + y * y + z * z), radius = radiusOf(entity) }
            end
        end
    end
    return bodies
end

---Whether a body lies between the eye and what is at `x`, `y`, `z` from it (the body `but` aside).
local function hidden(bodies, x, y, z, but)
    local d = math.sqrt(x * x + y * y + z * z)
    if d <= 0 then return false end
    for _, b in ipairs(bodies) do
        if not (but and b.entity.id == but.id) and b.distance > b.radius then
            local along = (b.x * x + b.y * y + b.z * z) / d
            local half2 = b.radius * b.radius - (b.distance * b.distance - along * along)
            if along > 0 and half2 > 0 and along - math.sqrt(half2) < d then return true end
        end
    end
    return false
end

---A planet without a name of its own, by its number in the system, as the map labels it.
local function planetNumber(planet)
    local n = 0
    for entity in Registry:view(CelestialComponents.Planet) do
        n = n + 1
        if entity.id == planet.id then return "Planet " .. n end
    end
    return nil
end

---What the player calls an entity of `kind`.
local function nameOf(entity, kind)
    if kind == "gate" then
        local gates = require("Modules.Travel.Managers.GateManager").gates
        local record = gates and gates.list[entity:get(TravelComponents.Gate).gateId]
        return record and record.name or "Gate"
    end
    if kind == "target" then return ContactNames.of(entity) or "Contact" end
    local own = DiscoveryThings.ownName(entity)
    if kind == "wreck" or kind == "cargo" then return own or "Wreckage" end
    if kind == "asteroid" then return own or "Asteroid" end
    local full = own or kind == "planet" and planetNumber(entity)
        or DiscoveryThings.kindName(kind, entity)
    return DiscoveryThings.shownName(entity, full) or DiscoveryThings.kindName(kind, entity)
end

---@return boolean
local function isTarget(entity)
    local targetable = entity:get(ConstructComponents.Targetable)
    return targetable ~= nil and targetable:isEnabled()
end

---The object an entity is.
---@param entity Entity
---@param kind string
---@return FlightObject
function FlightObjects.ofEntity(entity, kind)
    local place = kind == "wreck" and AutoPilotPlaces.wreck(entity) or nil
    local radius = sizeOf(entity, kind)
    return {
        key = "entity:" .. tostring(entity.id), kind = kind, entity = entity, place = place,
        target = isTarget(entity), name = nameOf(entity, kind), radius = radius,
        where = function() return Registry:hasEntity(entity) and QueryKinds.positionOf(entity) or nil end,
    }
end

---The object a rock of a belt or ring is.
---@param field Entity
---@param index integer
---@return FlightObject|nil
function FlightObjects.ofRock(field, index)
    local place = AutoPilotPlaces.rock(field, index)
    return place and { key = place.key, kind = "asteroid", place = place, target = false, name = place.name,
        radius = place.radius(), where = place.position } or nil
end

---The object a discovery mark is.
---@param mark DiscoveryMark
---@return FlightObject
local function ofMark(mark)
    local Marks = require("Modules.UI.Systems.DiscoveryRenderSystem")
    local thing = mark.thing
    return { key = "signal:" .. tostring(thing.space) .. ":" .. tostring(thing.key), kind = "signal", target = false,
        name = Marks.markText(mark), radius = 0,
        where = function()
            local now = Marks.markOf(thing)
            return now and now.pos or nil
        end }
end

---Puts where `object` is on the screen now into it.
---@param object FlightObject
---@return boolean shown False when it is gone, behind the eye or no eye is open
function FlightObjects.onScreen(object)
    local eye, p = CameraManager:getEye(), object.where()
    if not (eye and p) then return false end
    local x, y = ScreenProjection.toScreen(ScreenProjection.active(projector), p)
    if not x then return false end
    object.x, object.y, object.distance = x, y, eye:distance(p)
    object.half = math.max(MARK_PX * Window:height() / 1080, discOf(object.radius, object.distance))
    return true
end

---The rock of a belt or ring under the pixel the unit vector `dir` goes through, or nil.
local function rockAt(eye, dir, bodies)
    local px = Window:height() / 1080
    local least, beside = ROCK_PX * px / pixelsOf(1), ROCK_BESIDE_PX * px / pixelsOf(1)
    local best, bestIndex, bestOff, bestAlong
    for field in Registry:view(CelestialComponents.AsteroidBeltData) do
        local index, off, along = AsteroidFieldSystem.rockAlong(field, eye, dir, least, beside)
        if index and (not best or off < bestOff or (off == bestOff and along < bestAlong)) then
            best, bestIndex, bestOff, bestAlong = field, index, off, along
        end
    end
    if not best or hidden(bodies, dir.x * bestAlong, dir.y * bestAlong, dir.z * bestAlong) then return nil end
    return FlightObjects.ofRock(best, bestIndex)
end

---Hands `offer(p, radius, make, a, b)` every small thing of the view but the belts' rocks and the worlds: where it
---is, its radius, and `make(a, b)` for its object.
---@param ship Entity|nil The player's (never offered)
---@param eye Position
---@param offer fun(p: Position, radius: number, make: function, a: any, b: any)
local function things(ship, eye, offer)
    local scale = Window:height() / 1080
    local range = ScaleConfig:toGameUnits(Config.game.playerAim.pickRangeM, "starSystem")
    local seen = { [ship and ship.id or 0] = true }
    ContactIndex:visit(eye.x, eye.y, eye.z, range, function(row, d2)
        local entity = row.entity
        if seen[entity.id] or not row.enabled or row.source ~= "body" or d2 <= 0 or not entity:isValid() then return end
        -- Its place now: the row's may be gone since the index read it.
        local p = entity:get(PhysicsComponents.RigidBody) and QueryKinds.positionOf(entity)
        if not p then return end
        seen[entity.id] = true
        local kind = entity:get(TravelComponents.Gate) and "gate" or "target"
        offer(p, radiusOf(entity), FlightObjects.ofEntity, entity, kind)
    end)
    for entity in Registry:view(ConstructComponents.SpaceStation) do
        local p = not seen[entity.id] and QueryKinds.positionOf(entity)
        if p and (DiscoveryThings.shownName(entity, "")
                or discOf(radiusOf(entity), eye:distance(p)) >= UNKNOWN_PX * scale) then
            offer(p, radiusOf(entity), FlightObjects.ofEntity, entity, "station")
        end
    end
    for entity in Registry:view(TravelComponents.Gate) do
        local p = not seen[entity.id] and QueryKinds.positionOf(entity)
        if p then offer(p, radiusOf(entity), FlightObjects.ofEntity, entity, "gate") end
    end
    local function loose(entity, kind)
        local p = QueryKinds.positionOf(entity)
        if not p or eye:distance(p) > range then return end
        offer(p, sizeOf(entity, kind), FlightObjects.ofEntity, entity, kind)
    end
    for entity in Registry:view(SalvageComponents.Wreck) do loose(entity, "wreck") end
    for entity in Registry:view(SalvageComponents.Canister) do loose(entity, "cargo") end
    for _, rock in ipairs(require("Modules.Spawning.Systems.SpawnerSystem").rocks or {}) do
        local p = Registry:hasEntity(rock) and QueryKinds.positionOf(rock)
        local radius = p and radiusOf(rock)
        if p and discOf(radius, eye:distance(p)) >= ROCK_PX * scale then
            offer(p, radius, FlightObjects.ofEntity, rock, "asteroid")
        end
    end
    for _, m in ipairs(require("Modules.UI.Systems.DiscoveryRenderSystem").marks()) do
        offer(m.pos, 0, ofMark, m)
    end
end

---The object under the pixel `x`, `y` of the flight view, or nil.
---@param ship Entity|nil The player's (never picked)
---@param x number
---@param y number
---@return FlightObject|nil
function FlightObjects.at(ship, x, y)
    local eye = CameraManager:getEye()
    local dir = eye and PlayerAim.directionThrough(x, y)
    if not (eye and dir) then return nil end
    ScreenProjection.active(projector)
    local mark = MARK_PX * Window:height() / 1080
    local bodies = bodiesFrom(eye)
    local best, bestOff, bestDistance = nil, math.huge, math.huge

    -- A thing at `p`: the best so far when the pixel is nearer its middle for its size than any before.
    local function offer(p, radius, make, a, b, but)
        local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
        local sx, sy = ScreenProjection.relativeToScreen(projector, dx, dy, dz)
        if not sx then return end
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        local half = math.max(mark, discOf(radius, distance))
        local off = math.sqrt((sx - x) ^ 2 + (sy - y) ^ 2) / half
        if off > 1 or off > bestOff or (off == bestOff and distance >= bestDistance) then return end
        if hidden(bodies, dx, dy, dz, but) then return end
        best, bestOff, bestDistance = { make, a, b }, off, distance
    end

    things(ship, eye, offer)

    -- The bodies: a small one is a mark too, a larger one the surface the pixel is on, the nearest.
    local surface
    for _, b in ipairs(bodies) do
        if discOf(b.radius, b.distance) <= mark then
            offer(Position(eye.x + b.x, eye.y + b.y, eye.z + b.z), b.radius, FlightObjects.ofEntity, b.entity, b.kind,
                b.entity)
        else
            local along = b.x * dir.x + b.y * dir.y + b.z * dir.z
            local on = b.distance <= b.radius
                or (along > 0 and b.distance * b.distance - along * along <= b.radius * b.radius)
            if on and (not surface or b.distance < surface.distance) then surface = b end
        end
    end

    local object = best and best[1](best[2], best[3]) or rockAt(eye, dir, bodies)
        or (surface and FlightObjects.ofEntity(surface.entity, surface.kind)) or nil
    if not object then return nil end
    -- The middle of a surface the eye is close to can be behind it.
    if not FlightObjects.onScreen(object) then
        object.x, object.y, object.half, object.distance = x, y, math.huge, surface and surface.distance or 0
    end
    return object
end

---What lies within `cone` of the line of sight through the pixel `x`, `y`, for a lock (`LockPick.choose`):
---every kind `at` knows, none hidden by a world.
---@param ship Entity|nil The player's (never listed)
---@param x number
---@param y number
---@param cone number radians
---@return table[] candidates { key, off, distance, rank, object }
function FlightObjects.near(ship, x, y, cone)
    local eye = CameraManager:getEye()
    local dir = eye and PlayerAim.directionThrough(x, y)
    if not (eye and dir) then return {} end
    ScreenProjection.active(projector)
    local mark = MARK_PX * Window:height() / 1080
    local bodies = bodiesFrom(eye)
    local list = {}

    local function add(p, radius, rank, make, a, b, but)
        local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        if distance <= 0 then return end
        local off = LockPick.offOf((dx * dir.x + dy * dir.y + dz * dir.z) / distance, radius, distance)
        if off > cone or hidden(bodies, dx, dy, dz, but) then return end
        local object = make(a, b)
        if object then
            list[#list + 1] = { key = object.key, off = off, distance = distance, rank = rank, object = object }
        end
    end

    things(ship, eye, function(p, radius, make, a, b) add(p, radius, 1, make, a, b) end)
    local rock = rockAt(eye, dir, bodies)
    local at = rock and rock.where()
    if at then add(at, rock.radius, 2, function() return rock end) end
    for _, b in ipairs(bodies) do
        local rank = discOf(b.radius, b.distance) <= mark and 1 or 3
        add(Position(eye.x + b.x, eye.y + b.y, eye.z + b.z), b.radius, rank, FlightObjects.ofEntity, b.entity, b.kind,
            b.entity)
    end
    return list
end

return FlightObjects
