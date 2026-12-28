-- A snapshot of the star system for the system planner: every star, planet, moon and station as a
-- body of the planner's body buffer (orbits at the moment of the snapshot, hull and safe radii,
-- travel-drive zones), the cost zones weighted by a cost profile, and the frames that place a
-- plan's waypoints as the bodies move on.
-- Design: doc/script/nav/system-planner.md

local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local OrbitalSystem       = require("Modules.CelestialObjects.Systems.OrbitalSystem")
local GravityWellSystem   = require("Modules.Physics.Systems.GravityWellSystem")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local SystemPlanner       = require("Shared.Helpers.SystemPlanner")
local CostZones           = require("Shared.Helpers.CostZones")

local Body      = SystemPlanner.Body
local Zone      = SystemPlanner.Zone
local NO_PARENT = -1

-- What each unit of length inside the space round a station where no drive runs costs a leg under the
-- drive, in units of length: a ship that crosses it slows down and charges again, while the way round is
-- flown at many times its top speed. So it goes round wherever it can.
local DRIVE_OFF_COST = 10

-- The kinds of body, as the keys of `Config.game.autoPilot.safeRadiusFactor`; a body that orbits
-- or is fixed in place is found by its marker component.
local BODY_KINDS = {
    { marker = CelestialComponents.Star,         kind = "star" },
    { marker = CelestialComponents.Planet,       kind = "planet" },
    { marker = CelestialComponents.Moon,         kind = "moon" },
    { marker = ConstructComponents.SpaceStation, kind = "station" },
}

---@class PlannerSnapshot
---@field bodies number[] The planner's body buffer, `count * BODY_STRIDE` numbers
---@field count integer
---@field layout PlannerLayout What it shares with the snapshots of the same bodies
---@field entities Entity[] The entity of each body, 1-based like a plan's `frame`
---@field rigidBodies RigidBody[] The rigid body of each
---@field frames PlanFrame[] A frame per body, for `PlanFollower`
---@field index table<EntityId, integer> The 1-based body index of an entity
---@field stations integer[] The 1-based body indices of the stations
---@field zones number[] The planner's zone buffer, `zoneCount * ZONE_STRIDE` numbers, costs weighted by the profile
---@field zoneCount integer
---@field age number Seconds since the snapshot was taken
local PlannerSnapshot = {}
PlannerSnapshot.__index = PlannerSnapshot

---The distance from a body's centre that the planner keeps a path outside of.
---@param radius gameunit The body's bounding radius
---@param kind string One of the body kinds above (`star`, `planet`, `moon`, `station`)
---@return gameunit
function PlannerSnapshot.safeRadius(radius, kind)
    return radius * Config.game.autoPilot.safeRadiusFactor[kind]
end

---@param entity Entity
---@return Entity|nil
local function parentOf(entity)
    local parentCmp = entity:get(CoreComponents.Parent)
    return parentCmp and parentCmp:getParent() or nil
end

---What a walk over the bodies met, in its order: each body's id, kind, rigid body and parent's id.
---@class PlannerWalk
---@field ids EntityId[]
---@field kinds string[]
---@field rbs RigidBody[]
---@field parents (EntityId|false)[]
---@field count integer

---Walks the bodies of the system into `met`, and tells whether they are the ones it already holds.
---@param met PlannerWalk
---@return boolean same
local function walkBodies(met)
    local ids, kinds, rbs, parents = met.ids, met.kinds, met.rbs, met.parents
    local n, same = 0, true
    for i = 1, #BODY_KINDS do
        local kind = BODY_KINDS[i].kind
        for entity in Registry:view(BODY_KINDS[i].marker) do
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            local rb = rbCmp and rbCmp:getRigidBody()
            if rb then
                local parent = parentOf(entity)
                local parentId = parent and parent.id or false
                n = n + 1
                if ids[n] ~= entity.id or kinds[n] ~= kind or rbs[n] ~= rb or parents[n] ~= parentId then
                    ids[n], kinds[n], rbs[n], parents[n] = entity.id, kind, rb, parentId
                    same = false
                end
            end
        end
    end
    if n ~= met.count then
        for i = n + 1, met.count do ids[i], kinds[i], rbs[i], parents[i] = nil, nil, nil, nil end
        met.count, same = n, false
    end
    return same
end

---The bodies of the system, each with its kind, in no order.
---@return table<EntityId, { entity: Entity, kind: string }>
local function collectBodies()
    local found = {}
    for _, spec in ipairs(BODY_KINDS) do
        for entity in Registry:view(spec.marker) do
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() then
                found[entity.id] = { entity = entity, kind = spec.kind }
            end
        end
    end
    return found
end

---The bodies in an order that puts a parent before its children.
---@param found table<EntityId, { entity: Entity, kind: string }>
---@return { entity: Entity, kind: string }[]
local function parentsFirst(found)
    local ordered, seen = {}, {}
    local function visit(item)
        if seen[item.entity.id] then return end
        seen[item.entity.id] = true
        local parent = parentOf(item.entity)
        if parent and found[parent.id] then visit(found[parent.id]) end
        ordered[#ordered + 1] = item
    end
    -- Visit in id order so that the same system gives the same snapshot.
    local ids = {}
    for id in pairs(found) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do visit(found[id]) end
    return ordered
end

---Fills `zones` with the zone each body declares now, by body id.
---@param zones table<EntityId, table>
local function readZones(zones)
    for id in pairs(zones) do zones[id] = nil end
    for _, zone in ipairs(GravityWellSystem.zones) do zones[zone.zoneEntity.id] = zone end
end

---Where a body is not on an orbit that the snapshot holds, it stays: its own position, or, for an
---orbit around a body outside the snapshot, that parent's.
---@param entity Entity
---@param orbit OrbitComponent|nil
---@param parent Entity|nil
---@return Position
local function anchorOf(entity, orbit, parent)
    if orbit and parent then return EntityPosition.Get(parent) end
    return EntityPosition.Get(entity)
end

---Writes the row of body `i` into the layout's buffer.
---@param layout PlannerLayout
---@param i integer
local function writeBody(layout, i)
    local entity, rb = layout.entities[i], layout.rigidBodies[i]
    -- The orbit the scene runs; a body whose orbit is not run is a fixed one, as it is for the prediction.
    local orbit = OrbitalSystem:runningOrbit(entity)
    local parent = parentOf(entity)
    local parentIndex = orbit and parent and layout.index[parent.id]
    local at = anchorOf(entity, orbit, not parentIndex and parent or nil)
    local zone = layout.zoneOfBody[entity.id]
    local radius = rb:getBoundingRadius()

    local values, base = layout.bodies, (i - 1) * SystemPlanner.BODY_STRIDE + 1
    values[base + Body.Parent] = parentIndex and parentIndex - 1 or NO_PARENT
    values[base + Body.X], values[base + Body.Y], values[base + Body.Z] = at.x, at.y, at.z
    values[base + Body.OrbitRadius] = orbit and orbit:getOrbitRadius() or 0
    values[base + Body.Phase] = orbit and orbit:getPhase() or 0
    values[base + Body.AngularSpeed] = orbit and orbit:getAngularSpeed() or 0
    values[base + Body.Inclination] = orbit and orbit:getInclination() or 0
    values[base + Body.Node] = orbit and orbit:getNode() or 0
    values[base + Body.Periapsis] = orbit and orbit:getPeriapsis() or 0
    values[base + Body.Eccentricity] = orbit and orbit:getEccentricity() or 0
    values[base + Body.Radius] = radius
    values[base + Body.SafeRadius] = PlannerSnapshot.safeRadius(radius, layout.kinds[i])
    values[base + Body.ZoneRadius] = zone and zone.radius or 0
    values[base + Body.ZoneCap] = zone and Config.game.travelDrive.maxSpeedByZone[zone.zoneType] or 0
end

---What the snapshots of the same bodies have in common: which bodies there are, in which order, and the
---buffer, which each snapshot fills anew.
---@class PlannerLayout
---@field bodies number[]
---@field count integer
---@field entities Entity[]
---@field kinds string[]
---@field rigidBodies RigidBody[]
---@field index table<EntityId, integer>
---@field stations integer[]
---@field met PlannerWalk The walk the layout was made after
---@field zoneOfBody table<EntityId, table>

-- The layout of the last snapshot. The snapshots hold it: with none left, a scene that is gone is let go.
---@type { layout: PlannerLayout|nil }
local last = setmetatable({}, { __mode = "v" })

---@return PlannerLayout
local function newLayout()
    local ordered = parentsFirst(collectBodies())
    local made = {
        bodies = {}, count = #ordered, entities = {}, kinds = {}, rigidBodies = {}, index = {}, stations = {},
        met = { ids = {}, kinds = {}, rbs = {}, parents = {}, count = 0 }, zoneOfBody = {},
    }
    walkBodies(made.met)
    for i = 1, #ordered * SystemPlanner.BODY_STRIDE do made.bodies[i] = 0 end
    for i, item in ipairs(ordered) do
        local entity = item.entity
        made.entities[i], made.kinds[i], made.index[entity.id] = entity, item.kind, i
        made.rigidBodies[i] = entity:get(PhysicsComponents.RigidBody):getRigidBody()
        if item.kind == "station" then made.stations[#made.stations + 1] = i end
    end
    return made
end

-- A snapshot's frames are made as they are asked for: a plan's waypoints ride on one or two of the bodies.
local Frames = {}
Frames.__index = function(frames, i)
    local snapshot = rawget(frames, "snapshot")
    local entity = snapshot.entities[i]
    if not entity then return nil end
    local frame = {
        rb = snapshot.rigidBodies[i],
        -- The entity's orbit runs on from now; the snapshot's time zero was `age` seconds ago.
        positionAt = function(t) return OrbitalSystem:predictPos(entity, t - snapshot.age) end,
    }
    frames[i] = frame
    return frame
end

---@param costProfile CostProfile|nil
---@param index table<EntityId, integer> each body's frame
---@return number[] values
---@return integer count
local function collectZones(costProfile, index)
    return CostZones.collect(costProfile, function(entity) return index[entity.id] end)
end

---Takes a snapshot of the system as it is now. `bodies` holds until the next one is taken: later its
---moving numbers (the orbits' phases, the places) are the later snapshot's.
---@param costProfile CostProfile|nil How the ship weighs the cost zones; nil takes each at its path cost
---@return PlannerSnapshot
function PlannerSnapshot.take(costProfile)
    local layout = last.layout
    -- (A layout whose bodies have changed is left to the snapshots that have it.)
    if not layout or not walkBodies(layout.met) then
        layout = newLayout()
        last.layout = layout
    end
    readZones(layout.zoneOfBody)
    for i = 1, layout.count do writeBody(layout, i) end
    local self = setmetatable({
        bodies = layout.bodies, count = layout.count, entities = layout.entities, rigidBodies = layout.rigidBodies,
        index = layout.index, stations = layout.stations, layout = layout, age = 0,
    }, PlannerSnapshot)
    self.frames = setmetatable({ snapshot = self }, Frames)
    self.zones, self.zoneCount = collectZones(costProfile, layout.index)
    return self
end

---Adds the space round each station in which no travel drive runs, after the cost zones: the rows a
---request's `Drive.OffZones` counts.
---@param gap gameunit How far from a station's hull the ship's drive stops (`FlightProfileHelper.stationGap`)
---@return integer count
function PlannerSnapshot:addDriveOffZones(gap)
    for _, i in ipairs(self.stations) do
        local row = {}
        row[Zone.Frame + 1], row[Zone.X + 1], row[Zone.Y + 1], row[Zone.Z + 1] = i - 1, 0, 0, 0
        row[Zone.Radius + 1] = self.bodies[(i - 1) * SystemPlanner.BODY_STRIDE + Body.Radius + 1] + gap
        row[Zone.Cost + 1] = DRIVE_OFF_COST
        for k = 1, SystemPlanner.ZONE_STRIDE do self.zones[#self.zones + 1] = row[k] end
    end
    self.zoneCount = self.zoneCount + #self.stations
    return #self.stations
end

---Lets time pass for the frames.
---@param dt number Seconds
function PlannerSnapshot:advance(dt)
    self.age = self.age + dt
end

---Whether an entity is a body of the planner's snapshots: a plan to it rides on it, so the plan's
---waypoints follow it as it moves.
---@param entity Entity
---@return boolean
function PlannerSnapshot.isBody(entity)
    for _, spec in ipairs(BODY_KINDS) do
        if entity:get(spec.marker) then
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            return rbCmp ~= nil and rbCmp:getRigidBody() ~= nil
        end
    end
    return false
end

---The 1-based body index of an entity, nil when it isn't a body of the snapshot.
---@param entity Entity
---@return integer|nil
function PlannerSnapshot:indexOf(entity)
    return self.index[entity.id]
end

return PlannerSnapshot
