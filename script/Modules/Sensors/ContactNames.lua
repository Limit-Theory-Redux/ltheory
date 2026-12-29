local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local SensorPicture = require("Modules.Sensors.SensorPicture")

---What the player knows a ship, station or other contact by, for whatever names one outside the sensor's own marks
---(the free cursor, the aim's target), so all of them say the same.
local ContactNames = {}

---The sensor's contact of `entity`, or nil while it hears none.
---@param entity Entity
---@return SensorContact|nil
local function contactOf(entity)
    local picture = require("Modules.UI.HudFeeds").sensor
    for _, c in ipairs(picture and picture.objects or {}) do
        if c.object.entity and c.object.entity.id == entity.id then return c end
    end
    return nil
end

---Its name: a place's as discovery gives it, one of the player's own ships' always, any other's once the sensor,
---or a ship of theirs, has identified it; its class once that is known ("T3 ship"); nil before.
---@param entity Entity
---@return string|nil
function ContactNames.of(entity)
    local own = DiscoveryThings.ownName(entity)
    local what = DiscoveryThings.whatOf(entity)
    if what then
        local shown = DiscoveryThings.shownName(entity, own or DiscoveryThings.kindName(what, entity))
        if shown then return shown end
    end
    if own and require("Modules.Player.Managers.PlayerFleet"):commands(entity) then return own end
    local contact = contactOf(entity)
    if not contact then return nil end
    local known = SensorPicture.tierKnown(contact)
    if known >= 3 and contact.object.name then return contact.object.name end
    if known < 2 then return nil end
    local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
    return Style.classOf(contact.object, Style.hullIcon(contact.object), known >= 3)
end

return ContactNames
