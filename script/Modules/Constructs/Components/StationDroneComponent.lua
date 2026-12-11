local Component = require("Core.ECS.Component")

---@class StationDroneComponent: Component
---@overload fun(self: StationDroneComponent): StationDroneComponent subclass internal
---@overload fun(): StationDroneComponent subclass external
--- Marks a station's logistics drone (`StationDroneSystem`): drawn only, placed every frame, never saved.
local StationDroneComponent = Subclass("StationDroneComponent", Component, function(self)
    self:setComponentName("StationDrone")
end)

return StationDroneComponent
