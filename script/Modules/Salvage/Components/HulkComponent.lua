local Component = require("Core.ECS.Component")

---Marks the hull a wreck shows near the camera (`WreckSystem`). The wreck builds it anew each time it is seen, so a
---save leaves it out.
---@class HulkComponent: Component
---@overload fun(self: HulkComponent): HulkComponent subclass internal
---@overload fun(): HulkComponent subclass external
local HulkComponent = Subclass("HulkComponent", Component, function(self)
    self:setComponentName("Hulk")
end)

return HulkComponent
