local Component = require("Core.ECS.Component")

---A lost ship whose hull keeps burning until a time (`Engine:getTime()`): its wreck's hulk carries
---the fires on (`FireSystem`).
---@class BurningComponent: Component
---@field untilTime number
---@overload fun(self: BurningComponent, untilTime: number): BurningComponent subclass internal
---@overload fun(untilTime: number): BurningComponent subclass external
local BurningComponent = Subclass("BurningComponent", Component, function(self, untilTime)
    self:setComponentName("Burning")
    self.untilTime = untilTime
end)

---@return number
function BurningComponent:getUntil()
    return self.untilTime
end

return BurningComponent
