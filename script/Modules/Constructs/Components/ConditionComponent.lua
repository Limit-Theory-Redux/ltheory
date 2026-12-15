local Component = require("Core.ECS.Component")

---A ship's condition (`Wear`, doc/script/economy.md): 1 as built, falling as the ship wears (hits it
---took, its drive's jumps, storms) and raised again by repairs. A ship without one is as built.
---@class ConditionComponent: Component
---@overload fun(self: ConditionComponent, condition: number|nil): ConditionComponent subclass internal
---@overload fun(condition: number|nil): ConditionComponent subclass external
local ConditionComponent = Subclass("ConditionComponent", Component, function(self, condition)
    self:setComponentName("Condition")
    self.condition = math.max(0, math.min(condition or 1, 1))
end)

---@return number condition 0..1
function ConditionComponent:get()
    return self.condition
end

---@param condition number Clamped to 0..1
function ConditionComponent:set(condition)
    self.condition = math.max(0, math.min(condition, 1))
end

return ConditionComponent
