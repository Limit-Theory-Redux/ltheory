local ffi                 = require("ffi")
local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local SpatialComponents   = require("Modules.Spatial.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local SightComponents     = require("Modules.Sights.Components")
local OrbitalSystem       = require("Modules.CelestialObjects.Systems.OrbitalSystem")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local TravelDriveMath     = require("Shared.Helpers.TravelDriveMath")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

-- A planet's well reaches at least this far past its outermost moon's orbit radius.
local MOON_ORBIT_WELL_FACTOR = 1.5
-- m: largest body move in one update that is motion; a larger one is a jump (a rebuilt or rebased
-- scene), and the ship's carried velocity is kept through it.
local MAX_FOLLOW_DELTA_M = 1e7

--- Gravity Well System — finds the well each ship with a `GravityWellComponent` is in, carries it with
--- the body it orbits, gives the travel-drive speed cap at any position, and tells where a station is too
--- near for a drive.
---@class GravityWellSystem
---@overload fun(): GravityWellSystem
local GravityWellSystem = Class("GravityWellSystem", function(self)
    self.zones = {} -- collected wells: { zoneEntity, parentEntity, parentName, zoneType, radius }
    -- The wells' bodies, read in one call (`refreshZones`), and the state of the store the wells' rigid body
    -- components were looked up in (nil: not looked up).
    ---@type BodyList|nil
    self.bodies = nil
    self.bodyStore, self.bodyChanges = nil, nil
    -- Where the stations are (`refreshStations`): x, y, z and radius of each, one after the other.
    self.stations, self.stationCount = nil, 0
    -- The dense fields of rocks no drive runs in (`refreshStations`): each one's middle, how far it reaches, and its
    -- spheres (`DenseFieldComponent:getDriveOff`).
    ---@type { x: number, y: number, z: number, reach: number, spheres: number[][] }[]
    self.rocks = {}
end)

-- The kinds of body that have a well. `nameFromEntity` takes the body's name from its entity name
-- (the text before the id) instead of `bodyName`.
local WELL_BODIES = {
    { marker = CelestialComponents.Star,   zoneType = Enums.GravityWellZone.Star,   bodyName = "Star" },
    { marker = CelestialComponents.Planet, zoneType = Enums.GravityWellZone.Planet, bodyName = "Planet",
        nameFromEntity = true },
    { marker = CelestialComponents.Moon,   zoneType = Enums.GravityWellZone.Moon,   bodyName = "Moon" },
}

--- The id of an entity's parent, nil without one.
---@param entity Entity
---@return EntityId|nil
local function parentId(entity)
    local parentCmp = entity:get(CoreComponents.Parent)
    local parent = parentCmp and parentCmp:getParent()
    return parent and parent.id
end

--- The radius of the zone each body declares, by body id.
---@return table<EntityId, number>
local function declaredZoneRadii()
    local radii = {}
    for zone in Registry:view(SpatialComponents.Zone) do
        local shapeCmp = zone:get(SpatialComponents.Shape)
        local bodyId = parentId(zone)
        if shapeCmp and bodyId then
            radii[bodyId] = shapeCmp:getRadius()
        end
    end
    return radii
end

--- The largest moon orbit radius around each body, by body id.
---@return table<EntityId, number>
local function outermostMoonOrbits()
    local orbits = {}
    for moon in Registry:view(CelestialComponents.Moon) do
        local orbitCmp = moon:get(SpatialComponents.Orbit)
        local bodyId = parentId(moon)
        if orbitCmp and bodyId then
            orbits[bodyId] = math.max(orbits[bodyId] or 0, orbitCmp:getOrbitRadius() or 0)
        end
    end
    return orbits
end

--- Collect the wells of every star, planet and moon that has a zone (or, for a planet, moons).
function GravityWellSystem:collectZones()
    self.zones, self.bodyStore = {}, nil
    local declaredRadii = declaredZoneRadii()
    local moonOrbits = outermostMoonOrbits()

    for _, kind in ipairs(WELL_BODIES) do
        for body in Registry:view(kind.marker) do
            local zoneRadius = declaredRadii[body.id]
            local outermostMoonOrbit = moonOrbits[body.id] or 0

            -- For planets: the well must cover the outermost moon orbit
            if kind.zoneType == Enums.GravityWellZone.Planet and outermostMoonOrbit > 0 then
                local moonBasedRadius = outermostMoonOrbit * MOON_ORBIT_WELL_FACTOR
                zoneRadius = zoneRadius and math.max(zoneRadius, moonBasedRadius) or moonBasedRadius
            end

            if zoneRadius then
                local bodyName = kind.bodyName
                if kind.nameFromEntity then
                    bodyName = tostring(body):match("^(.-)%(") or bodyName
                end
                local rbCmp = body:get(PhysicsComponents.RigidBody)
                local rb = rbCmp and rbCmp:getRigidBody()
                table.insert(self.zones, {
                    zoneEntity   = body,
                    parentEntity = body,
                    parentName   = bodyName,
                    zoneType     = kind.zoneType,
                    radius       = zoneRadius,
                    bodyRadius   = rb and rb:getBoundingRadius() or 0,
                })
            end
        end
    end
    Log.Info("GravityWellSystem: found %d zones", #self.zones)
end

-- Values a call works with and nobody keeps.
local scratchBody, scratchShip, scratchForce = Position(), Position(), Vec3f()

--- The position of the body a well belongs to, nil if it has no rigid body. Good until the next call.
---@param zone table
---@return Position|nil
local function bodyPosition(zone)
    local rbCmp = zone.parentEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    return rb and rb:getPos(scratchBody) or nil
end

--- The smallest well that contains `position`, nil in open space.
---@param zones table[]
---@param position Position
---@return table|nil
local function innermostZone(zones, position)
    local best, bestRadius = nil, math.huge
    local x, y, z = position.x, position.y, position.z
    for _, zone in ipairs(zones) do
        -- The body's position as `refreshZones` left it this frame (else read now).
        local bx, by, bz = zone.bx, zone.by, zone.bz
        if not bx then
            local bodyPos = bodyPosition(zone)
            if bodyPos then bx, by, bz = bodyPos.x, bodyPos.y, bodyPos.z end
        end
        if bx and zone.radius < bestRadius then
            local dx, dy, dz = x - bx, y - by, z - bz
            if dx * dx + dy * dy + dz * dz < zone.radius * zone.radius then best, bestRadius = zone, zone.radius end
        end
    end
    return best
end

---Reads each zone's body position once for the frame, and forgets the frame's predicted positions.
function GravityWellSystem:refreshZones()
    local zones = self.zones
    local store, changes = Registry:changesOf(PhysicsComponents.RigidBody)
    if store ~= self.bodyStore or changes ~= self.bodyChanges then
        self.bodyStore, self.bodyChanges = store, changes
        for i = 1, #zones do zones[i].rbComponent = zones[i].parentEntity:get(PhysicsComponents.RigidBody) end
    end
    local list = self.bodies or RigidBody.List()
    self.bodies = list
    list:reserve(#zones)
    local bodies = list.bodies
    for i = 1, #zones do
        local rbComponent = zones[i].rbComponent
        bodies[i - 1] = rbComponent and rbComponent:getRigidBody() or nil
    end
    local at = list:readPositions(#zones)
    for i = 1, #zones do
        local zone, k = zones[i], 3 * (i - 1)
        if bodies[i - 1] ~= nil then
            zone.bx, zone.by, zone.bz = at[k], at[k + 1], at[k + 2]
        else
            zone.bx, zone.by, zone.bz = nil, nil, nil
        end
        zone.predicted = nil
    end
end

--- The velocity the ship's well body has over the coming physics step: its move from where it was
--- (the previous update's position, or where its rigid body stands when the ship has just entered) to
--- where this step puts it, over `dt`. A jump keeps the ship's carried velocity.
---@param well GravityWellComponent
---@param zone table
---@param dt number
---@return gameunit vx, gameunit vy, gameunit vz Game units per second
local function frameVelocity(well, zone, dt)
    -- The body's position for this step: its rigid body only reaches it when the step runs.
    -- Predicted once a frame for the zone, shared by the ships in it.
    local now = zone.predicted
    if not now then
        now = OrbitalSystem:predictPos(zone.parentEntity, 0)
        zone.predicted = now
    end
    local own = well:getPrevBodyPos()
    local prev = own or bodyPosition(zone)
    local dx, dy, dz = now.x - prev.x, now.y - prev.y, now.z - prev.z
    if own then
        own.x, own.y, own.z = now.x, now.y, now.z
    else
        well:setPrevBodyPos(Position(now.x, now.y, now.z))
    end
    if math.max(math.abs(dx), math.abs(dy), math.abs(dz)) > ScaleConfig:toGameUnits(MAX_FOLLOW_DELTA_M, "starSystem") then
        return well:getCarriedVelocity()
    end
    return dx / dt, dy / dt, dz / dt
end

--- Give the ship the frame velocity `(vx, vy, vz)` for the coming step: a force that makes the ship
--- move with the body, as the physics step integrates it. A step of `dt` runs `n` equal substeps of
--- `s = dt/n`. In each one the force adds `g/n` to the solver velocity, where `g = dt·F/m`, and the
--- position moves by `s·w/(1 + s·k)`; the stored velocity is the final solver velocity over
--- `1 + dt·k`. For the carried part `V` of the ship's velocity the step then moves it by
--- `dt·(V + g·(n+1)/(2n))/(1 + s·k)`. The force sets that equal to the body's move `dt·vNew`, and `V`
--- becomes the stored velocity `(V + g)/(1 + dt·k)`. The solver is linear, so the rest of the ship's
--- velocity (thrust, collisions) moves it relative to the body as it would next to a body that
--- stands still; `V` is what the ship's velocity has over that.
---@param well GravityWellComponent
---@param rb RigidBody
---@param dt number
---@param substeps integer The physics step's substep count
---@param vx gameunit
---@param vy gameunit
---@param vz gameunit
local function carry(well, rb, dt, substeps, vx, vy, vz)
    local k = well:getLinearDrag()
    local substepDamping = 1 + dt / substeps * k
    local stepDamping = 1 + dt * k
    local forceScale = 2 * substeps / (substeps + 1) -- from the mean of the substeps' force increments
    local oldX, oldY, oldZ = well:getCarriedVelocity()
    local gx = (vx * substepDamping - oldX) * forceScale
    local gy = (vy * substepDamping - oldY) * forceScale
    local gz = (vz * substepDamping - oldZ) * forceScale
    if gx ~= 0 or gy ~= 0 or gz ~= 0 then
        local scale = rb:getMass() / dt
        -- `applyForce` takes single precision and the engine sums the forces in double: the second call
        -- adds what the first one's rounding left out, so the carry's error doesn't build up as a drift.
        local fx, fy, fz = scale * gx, scale * gy, scale * gz
        local force = scratchForce
        force.x, force.y, force.z = fx, fy, fz
        rb:applyForce(force)
        force.x, force.y, force.z = fx - force.x, fy - force.y, fz - force.z
        rb:applyForce(force)
    end
    well:setCarriedVelocity((oldX + gx) / stepDamping, (oldY + gy) / stepDamping, (oldZ + gz) / stepDamping)
end

--- Update one ship's well and carry the ship with the body it is in.
---@param shipEntity Entity
---@param well GravityWellComponent
---@param rb RigidBody
---@param dt number
---@param substeps integer
function GravityWellSystem:_updateShip(shipEntity, well, rb, dt, substeps)
    local zone = innermostZone(self.zones, rb:getPos(scratchShip))

    local prevType = well:getZoneType()
    local vx, vy, vz = 0, 0, 0 -- open space carries nothing
    if not zone then
        well:leave()
    else
        if well:getBodyEntity() ~= zone.parentEntity then
            well:enter(zone.parentEntity, zone.parentName, zone.zoneType)
            well:setPrevBodyPos(nil)
        end
        vx, vy, vz = frameVelocity(well, zone, dt)
    end
    carry(well, rb, dt, substeps, vx, vy, vz)

    if well:getZoneType() ~= prevType then
        if zone then
            Log.Info("%s entered %s gravity well (%s)", tostring(shipEntity), zone.parentName,
                Enums.GravityWellZoneNames[zone.zoneType]:lower())
        else
            Log.Info("%s entered open space", tostring(shipEntity))
        end
    end
end

--- Update every ship that has a gravity-well component and a rigid body, before the physics step of
--- `dt` seconds that runs `substeps` solver substeps (`Physics:getSolverSubsteps`). A step of no time
--- (paused) changes nothing.
---@param dt number
---@param substeps integer
function GravityWellSystem:update(dt, substeps)
    assert(substeps >= 1, "a physics step has at least one substep")
    if #self.zones == 0 or dt <= 0 then return end
    -- `Physics:update` takes single precision: the carry has to use the step the engine integrates.
    dt = tonumber(ffi.new("float[1]", dt)[0])
    self:refreshZones()
    for shipEntity, well in Registry:iterEntities(PhysicsComponents.GravityWell) do
        local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            self:_updateShip(shipEntity, well, rb, dt, substeps)
        end
    end
end

---@param field table Its place and spheres; its `reach` is worked out
---@param at Position
---@param spheres number[][]
local function placeRocks(field, at, spheres)
    field.x, field.y, field.z, field.spheres, field.reach = at.x, at.y, at.z, spheres, 0
    for _, s in ipairs(spheres) do
        field.reach = math.max(field.reach, math.sqrt(s[1] * s[1] + s[2] * s[2] + s[3] * s[3]) + s[4])
    end
end

---Reads where the dense fields of rocks are that no drive runs in, and the system's big sight.
---@param rocks table `GravityWellSystem.rocks`, filled again
local function refreshRocks(rocks)
    local n = 0
    for entity, dense in Registry:view(CelestialComponents.DenseField) do
        local spheres = dense:getDriveOff()
        local transform = #spheres > 0 and entity:get(PhysicsComponents.Transform)
        if transform then
            n = n + 1
            rocks[n] = rocks[n] or {}
            placeRocks(rocks[n], transform:getPos(), spheres)
        end
    end
    for entity, sight in Registry:view(SightComponents.Sight) do
        n = n + 1
        rocks[n] = rocks[n] or {}
        placeRocks(rocks[n], entity:get(PhysicsComponents.Transform):getPos(), sight:getDriveOff())
    end
    for i = #rocks, n + 1, -1 do rocks[i] = nil end
end

--- Reads where the stations and the dense fields of rocks are now, for `isStationNear` and the caps of a ship that
--- flies toward one. The drive system calls it once an update, so the ships of a frame share one look.
function GravityWellSystem:refreshStations()
    local stations, n = self.stations or {}, 0
    for entity in Registry:view(ConstructComponents.SpaceStation) do
        local rbCmp = entity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            local at = rb:getPos()
            stations[n + 1], stations[n + 2], stations[n + 3] = at.x, at.y, at.z
            stations[n + 4] = rb:getBoundingRadius()
            n = n + 4
        end
    end
    self.stations, self.stationCount = stations, n / 4
    refreshRocks(self.rocks)
end

---The dense field of rocks a place is in, where no drive runs or charges; nil outside of any.
---@param position Position
---@return { x: number, y: number, z: number, reach: number }|nil field
function GravityWellSystem:rocksAt(position)
    for _, field in ipairs(self.rocks) do
        local x, y, z = position.x - field.x, position.y - field.y, position.z - field.z
        if x * x + y * y + z * z < field.reach * field.reach then
            for _, s in ipairs(field.spheres) do
                local dx, dy, dz = x - s[1], y - s[2], z - s[3]
                if dx * dx + dy * dy + dz * dz < s[4] * s[4] then return field end
            end
        end
    end
    return nil
end

--- Whether a station is so near, or the place so deep in a dense field of rocks, that no drive runs or charges.
---@param position Position The ship's
---@param gap gameunit How far from a station's hull its drive stops (`FlightProfileHelper.stationGap`)
---@return boolean
function GravityWellSystem:isStationNear(position, gap)
    if not self.stations then self:refreshStations() end
    local stations, x, y, z = self.stations, position.x, position.y, position.z
    for i = 0, self.stationCount - 1 do
        local dx, dy, dz = stations[i * 4 + 1] - x, stations[i * 4 + 2] - y, stations[i * 4 + 3] - z
        local reach = stations[i * 4 + 4] + gap
        if dx * dx + dy * dy + dz * dz < reach * reach then return true end
    end
    return self:rocksAt(position) ~= nil
end

--- How far a ship is inside the space round a station that is too near for its drive, or inside a dense field of
--- rocks: what is left to fly straight away from it.
---@param position Position The ship's
---@param gap gameunit As in `isStationNear`
---@return gameunit distance 0 when no station is too near
function GravityWellSystem:wayFromStations(position, gap)
    if not self.stations then self:refreshStations() end
    local stations, x, y, z = self.stations, position.x, position.y, position.z
    local most = 0
    for i = 0, self.stationCount - 1 do
        local dx, dy, dz = stations[i * 4 + 1] - x, stations[i * 4 + 2] - y, stations[i * 4 + 3] - z
        most = math.max(most, stations[i * 4 + 4] + gap - math.sqrt(dx * dx + dy * dy + dz * dz))
    end
    local field = self:rocksAt(position)
    if field then
        local dx, dy, dz = x - field.x, y - field.y, z - field.z
        most = math.max(most, field.reach - math.sqrt(dx * dx + dy * dy + dz * dz))
    end
    return most
end

--- The body (star, planet or moon) a place is closest to, for its size, when that is within `radii` of the body's own
--- radii of its surface.
---@param position Position
---@param radii number
---@return table|nil zone Its entry in `zones`
---@return Position|nil centre Good until the next call
---@return gameunit reach How far from its centre a place is clear of it
function GravityWellSystem:bodyNear(position, radii)
    local best, nearest = nil, 1 + radii
    for _, zone in ipairs(self.zones) do
        local at = zone.bodyRadius > 0 and bodyPosition(zone)
        local d = at and position:distance(at) / zone.bodyRadius
        if d and d < nearest then best, nearest = zone, d end
    end
    if not best then return nil, nil, 0 end
    return best, bodyPosition(best), (1 + radii) * best.bodyRadius
end

--- The station whose hull is nearest to a place, when that is nearer than `gap`.
---@param position Position
---@param gap gameunit
---@return Position|nil centre
---@return gameunit reach How far from its centre a place is clear of it
function GravityWellSystem:stationNear(position, gap)
    if not self.stations then self:refreshStations() end
    local stations, best, nearest = self.stations, nil, gap
    for i = 0, self.stationCount - 1 do
        local dx, dy, dz = stations[i * 4 + 1] - position.x, stations[i * 4 + 2] - position.y,
            stations[i * 4 + 3] - position.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz) - stations[i * 4 + 4]
        if d < nearest then best, nearest = i, d end
    end
    if not best then return nil, 0 end
    return Position(stations[best * 4 + 1], stations[best * 4 + 2], stations[best * 4 + 3]),
        stations[best * 4 + 4] + gap
end

--- How far a ship can fly straight on before a station is too near for its drive, or a dense field of rocks begins.
---@param position Position The ship's
---@param dir Vec3f Unit; the way it flies
---@param gap gameunit As in `isStationNear`
---@return gameunit distance Infinite when nothing is in the way
---@return boolean isRocks Whether it is rocks that are
function GravityWellSystem:distanceToStation(position, dir, gap)
    if not self.stations then self:refreshStations() end
    local stations, x, y, z = self.stations, position.x, position.y, position.z
    local nearest = math.huge
    for i = 0, self.stationCount - 1 do
        local from, to = TravelDriveMath.crossing(stations[i * 4 + 1] - x, stations[i * 4 + 2] - y,
            stations[i * 4 + 3] - z, dir.x, dir.y, dir.z, stations[i * 4 + 4] + gap)
        if from and to > 0 then nearest = math.min(nearest, math.max(0, from)) end
    end
    local isRocks = false
    for _, field in ipairs(self.rocks) do
        local fx, fy, fz = field.x - x, field.y - y, field.z - z
        local from, to = TravelDriveMath.crossing(fx, fy, fz, dir.x, dir.y, dir.z, field.reach)
        if from and to > 0 and from < nearest then
            for _, s in ipairs(field.spheres) do
                from, to = TravelDriveMath.crossing(fx + s[1], fy + s[2], fz + s[3], dir.x, dir.y, dir.z, s[4])
                if from and to > 0 and from < nearest then nearest, isRocks = math.max(0, from), true end
            end
        end
    end
    return nearest, isRocks
end

--- The travel drive's speed multiplier at a position for a ship of `profile`: each body's cap
--- (`TravelDriveMath.bodyCap`: the height over its surface covered in a braking time, so slower the
--- closer it is), the lowest winning, at most the open-space cap. A station caps the drive of a ship that
--- flies toward it (`TravelDriveMath.stationCap`), given its way, and not one that passes it.
---@param position Position
---@param profile FlightProfile The ship's (its top speed)
---@param dir Vec3f|nil Unit; the way the ship flies. Nil leaves the stations out
---@param gap gameunit|nil With `dir`: how far from a station's hull the ship's drive stops
---@return number multiplier
function GravityWellSystem:getMaxDriveSpeedAt(position, profile, dir, gap)
    local drive = Config.game.travelDrive
    local cfg = drive.maxSpeedByZone
    local openCap = FlightProfileHelper.driveOpenCap(profile)
    local rampLength = TravelDriveMath.rampLength(drive.rampDownSpeed, drive.drag, profile.maxSpeed)
    local multiplier = openCap

    -- (Every driven ship asks this of every body each step: plain numbers, and one call a body.)
    local x, y, z, zones = position.x, position.y, position.z, self.zones
    local _, _, bodies = Registry:arraysOf(PhysicsComponents.RigidBody)
    for i = 1, #zones do
        local zone = zones[i]
        local rbCmp = bodies[zone.parentEntity.id]
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            rb:getPos(scratchBody)
            local dx, dy, dz = scratchBody.x - x, scratchBody.y - y, scratchBody.z - z
            local cap = TravelDriveMath.bodyCap(openCap, cfg[zone.zoneType], zone.bodyRadius or 0,
                math.sqrt(dx * dx + dy * dy + dz * dz), rampLength)
            if cap < multiplier then multiplier = cap end
        end
    end
    if dir then
        multiplier = math.min(multiplier,
            TravelDriveMath.stationCap(openCap, (self:distanceToStation(position, dir, gap or 0)), rampLength))
    end

    return multiplier
end

return GravityWellSystem()
