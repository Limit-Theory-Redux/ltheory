local Registry          = require("Core.ECS.Registry")
local SpatialComponents = require("Modules.Spatial.Components")
local Components        = require("Modules.Navigation.Components")
local OrderGoals        = require("Shared.Helpers.OrderGoals")
local ZoneSphere        = require("Shared.Helpers.ZoneSphere")

local ZONE_EVENTS = { entered = "NavZoneEntered", left = "NavZoneLeft" }

-- Kept between updates and refilled in place: the zone list is rebuilt every update, so fresh tables
-- would be garbage every frame. `zoneCount` entries of `zoneScratch` are the current ones.
local zoneScratch, liveScratch, zoneCount = {}, {}, 0

-- Where the ship under test is.
local scratchShip = Position()

local function byZoneId(a, b) return a.zone.id < b.zone.id end

---The zones that are spheres, in id order so that events come in the same order for the same scene.
---The tables are reused by the next call: valid until then.
---@return table<integer, { zone: Entity, radius: gameunit, centre: Position }> zones
---@return table<EntityId, true> live The ids of those zones
local function sphereZones()
    local previous = zoneCount
    zoneCount = 0
    for zone in Registry:view(SpatialComponents.Zone) do
        local radius = ZoneSphere.radius(zone)
        if radius then
            zoneCount = zoneCount + 1
            local entry = zoneScratch[zoneCount]
            if entry then
                entry.zone, entry.radius = zone, radius
            else
                entry = { zone = zone, radius = radius, scratch = Position() }
                zoneScratch[zoneCount] = entry
            end
            -- (Read once: every ship is tested against it, and no body moves meanwhile.)
            entry.centre = ZoneSphere.centreInto(zone, entry.scratch)
        end
    end
    for i = zoneCount + 1, previous do zoneScratch[i] = nil end
    table.sort(zoneScratch, byZoneId)
    for id in pairs(liveScratch) do liveScratch[id] = nil end
    for _, entry in ipairs(zoneScratch) do liveScratch[entry.zone.id] = true end
    return zoneScratch, liveScratch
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
---@param zones table<integer, { zone: Entity, radius: gameunit, centre: Position }>
---@param live table<EntityId, true>
---@return boolean changed Whether the ship entered or left a zone
local function checkShip(ship, rb, zones, live)
    local membership = ship:get(Components.ZoneMembership)
    if not membership then
        membership = Components.ZoneMembership()
        ship:add(membership)
    end
    local changed = false
    local position = rb:getPos(scratchShip)
    for _, entry in ipairs(zones) do
        local id = entry.zone.id
        local inside = entry.centre:distance(position) <= entry.radius
        if inside ~= membership:isInside(id) then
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
    local zones, live = sphereZones()
    local changed = {}
    for ship, queue in Registry:view(Components.OrderQueue) do
        local rb = OrderGoals.bodyOf(ship)
        if queue:count() > 0 and rb then
            if checkShip(ship, rb, zones, live) then changed[ship.id] = true end
        elseif ship:get(Components.ZoneMembership) then
            ship:remove(Components.ZoneMembership)
        end
    end
    return changed
end

return NavZoneSystem
