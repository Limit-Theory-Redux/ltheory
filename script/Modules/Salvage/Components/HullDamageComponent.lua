local Component = require("Core.ECS.Component")
local SimClock = require("Shared.Helpers.SimClock")

---How damaged a hull looks: its share of health lost, when it was last hit and the vents that opened
---in its breaches (`HullDamageSystem` keeps it; the hull material draws scorch and breaches from it).
---@class HullDamageComponent: Component
---@field damage number 0 whole .. 1 destroyed
---@field lastHitAt number When it last lost health (`SimClock`), -inf never
---@field seed number Where its scorch and breaches lie (the shader's noise offset)
---@field vents Entity[] The vents open on it (`FireSystem` plumes, vent style)
---@overload fun(self: HullDamageComponent, seed: number): HullDamageComponent subclass internal
---@overload fun(seed: number): HullDamageComponent subclass external
local HullDamageComponent = Subclass("HullDamageComponent", Component, function(self, seed)
    self:setComponentName("HullDamage")
    self.damage = 0
    self.lastHitAt = -math.huge
    self.seed = seed
    self.vents = {}
end)

---@return number 0 whole .. 1 destroyed
function HullDamageComponent:getDamage()
    return self.damage
end

---@return number Seconds since it was last hit (huge for never)
function HullDamageComponent:sinceHit()
    return SimClock:now() - self.lastHitAt
end

---@return number
function HullDamageComponent:getSeed()
    return self.seed
end

return HullDamageComponent
