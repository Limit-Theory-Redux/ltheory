local Component = require("Core.ECS.Component")

--- Marker component for pooled ambient station logistics drones (`StationDroneSystem`).
---@class (exact) StationDroneComponent: Component
---@overload fun(self: StationDroneComponent): StationDroneComponent
---@overload fun(): StationDroneComponent
local StationDroneComponent = Subclass("StationDroneComponent", Component, function(self)
    self:setComponentName("StationDrone")
end)

return StationDroneComponent
