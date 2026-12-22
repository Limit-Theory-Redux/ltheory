local Component = require("Core.ECS.Component")

---@class (exact) PhysicsDensityComponent: Component
---@overload fun(self: PhysicsDensityComponent): PhysicsDensityComponent subclass internal
---@overload fun(): PhysicsDensityComponent subclass external
local DensityComponent = Subclass("DensityComponent", Component, function(self)
    self:setComponentName("PhysicsDensityComponent")
end)

return DensityComponent
