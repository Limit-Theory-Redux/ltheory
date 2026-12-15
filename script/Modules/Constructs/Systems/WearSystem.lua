local CoreComponents = require("Modules.Core.Components")
local Constructs = require("Modules.Constructs.Components")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local JumpEvents = require("Shared.Helpers.JumpEvents")
local WeatherSystem = require("Modules.Weather.Systems.WeatherSystem")
local Wear = require("Shared.Helpers.Wear")

-- Design: doc/script/economy.md (Wear)

---Wears ships down as things happen to them (`Config.game.wear`), never by frame: `hullShare` of each
---hit to a ship's hull, as a share of its hull, stays as wear; each jump out of its travel drive
---wears it by `perJump`, and by `stormPerJump` more at full severity of an ion storm where it jumps
---out or drops out. Flown and virtual ships alike: the damage and the drives' moments are reported
---for both (`DamageEvents`, `JumpEvents`). Only ships with a travel drive wear; stations and drones
---don't. Repairs are `RepairSystem`'s.
---@class WearSystem
---@overload fun(self: WearSystem): WearSystem class internal
---@overload fun(): WearSystem class external
local WearSystem = Class("WearSystem", function(self)
    -- Condition worn off ships since the start, by cause (for the tests and the logs).
    self.worn = { hits = 0, jumps = 0, storms = 0 }
    DamageEvents:subscribe(function(victim, _, amount) self:onHit(victim, amount) end)
    JumpEvents:subscribe(function(kind, ship, pos) self:onJump(kind, ship, pos) end)
end)

---@param ship Entity
---@param amount number Hull damage
function WearSystem:onHit(ship, amount)
    if not ship:get(Constructs.TravelDrive) then return end
    local health = ship:get(CoreComponents.Health)
    local max = health and health:getMaxHealth() or 0
    if max <= 0 then return end
    local wear = Config.game.wear.hullShare * math.min(amount, max) / max
    Wear.wear(ship, wear)
    self.worn.hits = self.worn.hits + wear
end

---@param kind JumpEventKind
---@param ship Entity
---@param pos Position
function WearSystem:onJump(kind, ship, pos)
    if kind ~= JumpEvents.Depart and kind ~= JumpEvents.Arrive then return end
    if not ship:get(Constructs.TravelDrive) then return end
    local cfg = Config.game.wear
    local storm = pos and cfg.stormPerJump * WeatherSystem:severityAt(pos) or 0
    local jump = kind == JumpEvents.Depart and cfg.perJump or 0
    Wear.wear(ship, jump + storm)
    self.worn.jumps = self.worn.jumps + jump
    self.worn.storms = self.worn.storms + storm
end

return WearSystem()
