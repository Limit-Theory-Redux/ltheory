local Registry          = require("Core.ECS.Registry")
local CoreComponents    = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local SpatialComponents = require("Modules.Spatial.Components")
local Components        = require("Modules.Navigation.Components")
local OrderGoals        = require("Shared.Helpers.OrderGoals")
local ZoneSphere        = require("Shared.Helpers.ZoneSphere")

local ZONE_EVENTS = { entered = "NavZoneEntered", left = "NavZoneLeft" }

---A zone, with the components its sphere is read from.
---@class NavZoneMember
---@field zone Entity
---@field shape SpatialShapeComponent|nil
---@field parent ParentComponent|nil
---@field carrier Entity|nil What it rode on when it was listed
---@field body RigidBodyComponent|nil Its carrier's

-- Every zone in id order, so that events come in the same order for the same scene, and the states of the stores
-- they were listed from (`Registry:changesOf`).
local LISTED_FROM = { SpatialComponents.Zone, SpatialComponents.Shape, CoreComponents.Parent,
    PhysicsComponents.RigidBody }
---@type NavZoneMember[]
local members = {}
local stores, counts = {}, {}
-- The bodies the zones ride on, read in one call (made with the first read).
---@type BodyList|nil
local carriers

---The zones that are spheres, as they are now: read once an update, as every ship is tested against them and no
---body moves meanwhile.
---@class NavZoneSpheres
---@field n integer How many
---@field ids EntityId[] In increasing order
---@field at number[] Four numbers each: the centre's x, y and z, and the radius squared
---@field live table<EntityId, true> The same ids
local spheres = { n = 0, ids = {}, at = {}, live = {} }

-- Where the ship under test is.
local scratchShip = Position()

local function byId(a, b) return a.zone.id < b.zone.id end

---Lists the zones again when a zone, or one of the components they are read from, came or went.
local function refreshMembers()
    local same = true
    for i = 1, #LISTED_FROM do
        local store, changes = Registry:changesOf(LISTED_FROM[i])
        store = store or false
        if stores[i] ~= store or counts[i] ~= changes then stores[i], counts[i], same = store, changes, false end
    end
    if same then return end
    local listed = {}
    for zone in Registry:view(SpatialComponents.Zone) do
        local parent = zone:get(CoreComponents.Parent)
        local carrier = parent and parent:getParent() or nil
        listed[#listed + 1] = { zone = zone, shape = zone:get(SpatialComponents.Shape), parent = parent,
            carrier = carrier, body = carrier and carrier:get(PhysicsComponents.RigidBody) }
    end
    table.sort(listed, byId)
    members = listed
end

---@return NavZoneSpheres spheres The same table each time, good until the next call
local function sphereZones()
    refreshMembers()
    carriers = carriers or RigidBody.List()
    carriers:reserve(#members)
    local bodies, ids, at, n, others = carriers.bodies, spheres.ids, spheres.at, 0, false
    for i = 1, #members do
        local member = members[i]
        local radius = ZoneSphere.radiusOf(member.shape)
        if radius then
            local parent = member.parent
            if parent and parent:getParent() ~= member.carrier then
                member.carrier = parent:getParent()
                member.body = member.carrier and member.carrier:get(PhysicsComponents.RigidBody)
            end
            local body = member.body and member.body:getRigidBody() or nil
            bodies[n] = body
            local x, y, z = 0, 0, 0
            if not body then
                local centre = ZoneSphere.centre(member.zone)
                x, y, z = centre.x, centre.y, centre.z
            end
            at[4 * n + 1], at[4 * n + 2], at[4 * n + 3], at[4 * n + 4] = x, y, z, radius * radius
            n = n + 1
            local id = member.zone.id
            if ids[n] ~= id then ids[n], others = id, true end
        end
    end
    local read = carriers:readPositions(n)
    for i = 0, n - 1 do
        if bodies[i] ~= nil then
            at[4 * i + 1], at[4 * i + 2], at[4 * i + 3] = read[3 * i], read[3 * i + 1], read[3 * i + 2]
        end
    end
    if others or n ~= spheres.n then
        for i = n + 1, #ids do ids[i] = nil end
        spheres.n, spheres.live = n, {}
        for i = 1, n do spheres.live[ids[i]] = true end
    end
    return spheres
end

---@param event string
---@param ship Entity
---@param zoneId EntityId
local function announce(event, ship, zoneId)
    EventBus:dispatch(Event[event], { ship = ship.id, zone = zoneId })
    local WorldEvents = require("Shared.Helpers.WorldEvents")
    local kind = event == "NavZoneEntered" and "ZoneEntered" or "ZoneLeft"
    if WorldEvents:heard(kind) then WorldEvents:report(kind, { ship = ship, zone = require("Core.ECS.Entity")(zoneId) }) end
end

--- Navigation zone system: tells, with events, when a ship that has orders enters or leaves a zone (a
--- sphere zone entity). A ship's first check announces the zones it is already in. A ship whose
--- orders have all ended is no longer watched, with no event for the zones it was in. A zone that
--- is destroyed is left. Design: doc/script/nav/navigation.md
---@class NavZoneSystem
---@overload fun(): NavZoneSystem
local NavZoneSystem = Class("NavZoneSystem", function(self)
    local names = {}
    for _, name in pairs(ZONE_EVENTS) do names[#names + 1] = name end
    Event.AddEvents(names)
    for _, name in ipairs(names) do
        EventBus:register(Event[name], name, FrameStage.PostSim)
    end
end)

---Checks one ship against the zones, announcing what changed since its last check.
---@param ship Entity
---@param rb RigidBody
---@param zones NavZoneSpheres
---@return boolean changed Whether the ship entered or left a zone
local function checkShip(ship, rb, zones)
    local membership = ship:get(Components.ZoneMembership)
    if not membership then
        membership = Components.ZoneMembership()
        ship:add(membership)
    end
    local changed = false
    rb:getPos(scratchShip)
    local x, y, z = scratchShip.x, scratchShip.y, scratchShip.z
    local ids, at, live, held = zones.ids, zones.at, zones.live, membership:held()
    for i = 1, zones.n do
        local id, k = ids[i], 4 * i
        local dx, dy, dz = at[k - 3] - x, at[k - 2] - y, at[k - 1] - z
        local inside = dx * dx + dy * dy + dz * dz <= at[k]
        if inside ~= (held[id] == true) then
            membership:setInside(id, inside)
            announce(inside and ZONE_EVENTS.entered or ZONE_EVENTS.left, ship, id)
            changed = true
        end
    end
    if not membership:hasOther(live) then return changed end
    for _, id in ipairs(membership:ids()) do
        if not live[id] then
            membership:setInside(id, false)
            announce(ZONE_EVENTS.left, ship, id)
            changed = true
        end
    end
    return changed
end

---Announces the zones entered and left since the last update by the ships that have orders.
---@return table<EntityId, true> changed The ships that entered or left a zone
function NavZoneSystem:update()
    local zones = sphereZones()
    local changed = {}
    for ship, queue in Registry:view(Components.OrderQueue) do
        local rb = OrderGoals.bodyOf(ship)
        if queue:count() > 0 and rb then
            if checkShip(ship, rb, zones) then changed[ship.id] = true end
        elseif ship:get(Components.ZoneMembership) then
            ship:remove(Components.ZoneMembership)
        end
    end
    return changed
end

return NavZoneSystem
