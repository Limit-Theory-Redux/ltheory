local Registry          = require("Core.ECS.Registry")
local SpatialComponents = require("Modules.Spatial.Components")
local Components        = require("Modules.Navigation.Components")
local OrderGoals        = require("Shared.Helpers.OrderGoals")
local ZoneSphere        = require("Shared.Helpers.ZoneSphere")

local ZONE_EVENTS = { entered = "NavZoneEntered", left = "NavZoneLeft" }

-- Every zone entity in id order, so that events come in the same order for the same scene, and the state of the
-- zones' store it was made for (`Registry:changesOf`).
local everyZone, zoneStore, zoneChanges = {}, nil, nil

---The zones that are spheres, as they are now: read once an update, as every ship is tested against them and no
---body moves meanwhile.
---@class NavZoneSpheres
---@field n integer How many
---@field ids EntityId[] In increasing order
---@field at number[] Four numbers each: the centre's x, y and z, and the radius squared
---@field live table<EntityId, true> The same ids
local spheres = { n = 0, ids = {}, at = {}, live = {} }

-- Where a zone and the ship under test are.
local scratchZone, scratchShip = Position(), Position()

local function byId(a, b) return a.id < b.id end

---@return NavZoneSpheres spheres The same table each time, good until the next call
local function sphereZones()
    local store, changes = Registry:changesOf(SpatialComponents.Zone)
    if store ~= zoneStore or changes ~= zoneChanges then
        zoneStore, zoneChanges, everyZone = store, changes, {}
        for zone in Registry:view(SpatialComponents.Zone) do everyZone[#everyZone + 1] = zone end
        table.sort(everyZone, byId)
    end
    local ids, at, n, others = spheres.ids, spheres.at, 0, false
    for i = 1, #everyZone do
        local zone = everyZone[i]
        local radius = ZoneSphere.radius(zone)
        if radius then
            local centre, k = ZoneSphere.centreInto(zone, scratchZone), 4 * n
            at[k + 1], at[k + 2], at[k + 3], at[k + 4] = centre.x, centre.y, centre.z, radius * radius
            n = n + 1
            if ids[n] ~= zone.id then ids[n], others = zone.id, true end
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
