local DamageEvents = require("Shared.Helpers.DamageEvents")
local SimClock = require("Shared.Helpers.SimClock")
local PlayerAssets = require("Modules.Player.Managers.PlayerAssets")

-- Design: doc/script/map.md ("Command")

---Which of the player's ships and stations are being shot at: each hit on one (`DamageEvents`) is kept with its
---time, and one hit in the last `firedS` seconds is under fire.
---@class AssetAlerts
local AssetAlerts = Class("AssetAlerts", function(self)
    ---@type table<integer, number> When each was last hit, simulated seconds, by entity id
    self.hitAt = {}
    DamageEvents:subscribe(function(victim) self:onHit(victim) end)
end)

-- How long after a hit a ship still counts as under fire.
AssetAlerts.firedS = 8

---@param victim Entity
function AssetAlerts:onHit(victim)
    local ship = DamageEvents:rootOf(victim)
    if ship and PlayerAssets.ownIds[ship.id] then self.hitAt[ship.id] = SimClock:now() end
end

---Whether the ship or station was hit just now.
---@param entity Entity
---@return boolean
function AssetAlerts:underFire(entity)
    local at = self.hitAt[entity.id]
    if not at then return false end
    local age = SimClock:now() - at
    if age >= 0 and age <= self.firedS then return true end
    self.hitAt[entity.id] = nil
    return false
end

---Forgets every hit (another game).
function AssetAlerts:clear()
    self.hitAt = {}
end

return AssetAlerts()
