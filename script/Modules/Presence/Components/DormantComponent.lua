local Component = require("Core.ECS.Component")

---Marks a ship as dormant (`DormantShipSystem`): out of the physics scene and the flight and weapon
---systems while it waits for work far from the camera. It holds what the ship gives up meanwhile, to
---have it back when it wakes, and where it waits, kept relative to a station so it moves with it.
---@class DormantComponent: Component
---@field stashed Component[] The flight components taken off the ship
---@field battery WeaponBattery|nil Its weapon battery, out of the weapons' run
---@field anchorId integer|nil The station it waits by
---@field offset Vec3d|nil Where it waits from the station's centre
---@field position Position Where it waits (when it has no station)
---@overload fun(self: DormantComponent): DormantComponent subclass internal
---@overload fun(): DormantComponent subclass external
local DormantComponent = Subclass("DormantComponent", Component, function(self)
    self:setComponentName("Dormant")
    self.stashed = {}
    self.battery = nil
    self.anchorId = nil
    self.offset = nil
    self.position = nil
end)

return DormantComponent
