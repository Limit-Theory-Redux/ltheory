local Component = require("Core.ECS.Component")

---Marks a ship as virtual (`DormantShipSystem`): out of the physics scene, the flight and weapon
---systems and the view while it is far from the camera, its order flown as data. It holds what the
---ship gives up meanwhile, to have it back when it comes back, where it is (kept relative to a
---station while it waits with no order, so it moves with it), and its leg's speed.
---@class DormantComponent: Component
---@field stashed Component[] The flight components taken off the ship
---@field battery WeaponBattery|nil Its weapon battery, out of the weapons' run
---@field anchorId integer|nil The station it waits by
---@field offset Vec3d|nil Where it waits from the station's centre
---@field position Position Where it is
---@field hidden boolean|nil Its render was hidden (and is shown again when it comes back)
---@field orderId integer|nil The order whose leg `speed` is for
---@field speed number|nil Game units a second along that leg
---@field jumped boolean|nil That leg is long enough to be a jump (`JumpEvents`): its end is an arrival
---@field legKey string|nil The Follow or Patrol leg `speed` is for
---@field kindDef table|false|nil Its `ShipKindDefs` entry (false: none), for its fights' rate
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
