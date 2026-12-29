local Registry = require("Core.ECS.Registry")
local EntityPosition = require("Shared.Helpers.EntityPosition")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local TravelComponents = require("Modules.Travel.Components")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local SensorKinds = require("Modules.Sensors.SensorKinds")
local Sight = require("Modules.Sights.Components").Sight

-- Design: doc/script/hud-profile.md ("Places in view")

---The lasting places of the star system the player knows, for the HUD's `places` feed: its stars, planets,
---moons, stations, big sight and gates, at any distance, under the name the player knows them by (`DiscoveryThings.shownName`).
---Which there are and what they are called is looked up every `PERIOD` seconds, where they are at every refresh.
---@class HudPlaces
local HudPlaces = { PERIOD = 1 }

---@class HudKnownPlace
---@field entity Entity
---@field kind string "star", "planet", "moon", "station", "sight" or "gate"
---@field name string its name, or its kind ("Planet") until it is surveyed
---@field named boolean the player knows its name
---@field position Position
---@field distance number game units from the player's ship
---@field radius number game units
---@field sensed boolean one of the sensor's marks in the view is its
---@field targeted boolean it is the sensor's target

---@type HudKnownPlace[]
local places = {}
local untilLook = 0

---@param list HudKnownPlace[]
---@param entity Entity
---@param kind string
---@param name string|nil what it is called, once known
local function add(list, entity, kind, name)
    local kindName = kind == "gate" and "Gate" or DiscoveryThings.kindName(kind, entity)
    local shown = DiscoveryThings.shownName(entity, name or kindName)
    if not shown then return end
    list[#list + 1] = { entity = entity, kind = kind, name = shown, named = shown ~= kindName,
        sensed = false, targeted = false,
        distance = 0, radius = DiscoveryThings.radiusOf(entity) }
end

---@return HudKnownPlace[]
local function look()
    local list = {}
    for entity in Registry:view(CelestialComponents.Star) do
        add(list, entity, "star", DiscoveryThings.ownName(entity))
    end
    for entity in Registry:view(CelestialComponents.Planet) do
        add(list, entity, "planet", DiscoveryThings.ownName(entity))
    end
    for entity in Registry:view(CelestialComponents.Moon) do
        add(list, entity, "moon", DiscoveryThings.ownName(entity))
    end
    for entity in Registry:view(ConstructComponents.SpaceStation) do
        add(list, entity, "station", DiscoveryThings.ownName(entity))
    end
    for entity in Registry:view(Sight) do
        add(list, entity, "sight", DiscoveryThings.ownName(entity))
    end
    local gates = require("Modules.Travel.Managers.GateManager").gates
    for entity, gate in Registry:view(TravelComponents.Gate) do
        local record = gates and gates.list[gate.gateId]
        add(list, entity, "gate", record and record.name)
    end
    return list
end

---The entities the sensor's marks in the view show: what it hears but the natural bodies (a star, a planet and a
---moon are marked as places, a rock isn't), and its target.
---@param picture SensorPictureData|nil
---@return table<integer, boolean>
---@return integer|nil target its target's entity id
local function sensedIn(picture)
    local sensed = {}
    local target = picture and picture.target and picture.target.contact.object
    for _, c in ipairs(picture and picture.objects or {}) do
        local o = c.object
        if o.entity and (o == target or (c.reading.tier >= 1 and not SensorKinds[o.kind].natural)) then
            sensed[o.entity.id] = true
        end
    end
    return sensed, target and target.entity and target.entity.id
end

---The places as they are now.
---@param from Position the player's ship's
---@param picture SensorPictureData|nil the sensor feed
---@param dt number seconds since the last refresh
---@return HudKnownPlace[]
function HudPlaces:refresh(from, picture, dt)
    untilLook = untilLook - dt
    if untilLook <= 0 then
        untilLook = self.PERIOD
        places = look()
    end
    local sensed, target = sensedIn(picture)
    for i = #places, 1, -1 do
        local place = places[i]
        if Registry:hasEntity(place.entity) then
            -- A station is where its body is.
            place.position = EntityPosition.Get(place.entity)
            place.distance = from:distance(place.position)
            place.sensed = sensed[place.entity.id] == true
            place.targeted = place.entity.id == target
        else
            table.remove(places, i)
        end
    end
    return places
end

---Forgets the places, for another star system.
function HudPlaces:clear()
    places, untilLook = {}, 0
end

return HudPlaces
