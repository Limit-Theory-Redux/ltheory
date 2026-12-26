local Component = require("Core.ECS.Component")

---Marks a ship as virtual (`DormantShipSystem`): out of the physics scene, the flight and weapon
---systems and the view while it is far from the camera, its order flown as data. It holds what the
---ship gives up meanwhile, to have it back when it comes back, where it is (kept relative to a
---station while it waits with no order, so it moves with it), and its leg: a line it moves along
---every frame between decisions.
---@class DormantComponent: Component
---@field stashed Component[] The flight components taken off the ship
---@field battery WeaponBattery|nil Its weapon battery, out of the weapons' run
---@field anchorId integer|nil The station it waits by
---@field offset Vec3d|nil Where it waits from the station's centre
---@field position Position Where it is
---@field hidden boolean|nil Its render was hidden (and is shown again when it comes back)
---@field showRange number|nil How far off it is drawn (`DormantShipSystem:showRangeOf`, by its size)
---@field orderId integer|nil The order whose leg `speed` is for
---@field speed number|nil Game units a second along that leg
---@field jumped boolean|nil That leg is long enough to be a jump (`JumpEvents`): its end is an arrival
---@field legKey string|nil The Follow or Patrol leg `speed` is for
---@field alongLength number|nil The way left when that leg was last timed
---@field kindDef table|false|nil Its `ShipKindDefs` entry (false: none), for its fights' rate
---@field luck number|nil Its fire's factor in fights by rates (`DormantShipSystem:fight`), drawn once
---@field velocity Vec3f|nil How it moves now (given to its body when it comes back)
---@field goal table|nil Its MoveTo leg's goal, as last worked out
---@field goalAge number|nil Seconds since `goal` was worked out
---@field body RigidBody|nil Its body (out of the physics world while it is virtual)
---@field lx number|nil Its leg's start (`DormantShipSystem:setLeg`), x
---@field ly number|nil Its leg's start, y
---@field lz number|nil Its leg's start, z
---@field vx number|nil Its leg's velocity, x
---@field vy number|nil Its leg's velocity, y
---@field vz number|nil Its leg's velocity, z
---@field t0 number|nil When its leg began (the system's clock); nil: no leg, it rests
---@field tEnd number|nil When its leg ends (nil: it goes on until the next decision)
---@field legEnded boolean|nil Its leg has ended: it decides this frame
---@field decideDt number|nil Seconds since its last decision
---@field facing Vec3f|nil The heading its body was last turned to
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
