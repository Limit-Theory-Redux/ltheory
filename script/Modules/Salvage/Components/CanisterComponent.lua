local Component = require("Core.ECS.Component")

---A cargo canister jettisoned into space (`CanisterSystem`): what it holds, how it drifts and tumbles,
---and when it is gone.
---@class CanisterComponent: Component
---@field cargo table<integer, integer> Item id -> units
---@field velocity { x: number, y: number, z: number } Game units a second
---@field spinAxis Vec3f
---@field spinRate number Radians a second
---@field expiresAt number Sim seconds (`SimClock`)
---@field droppedBy integer|nil The ship that let it go, until that one has been out of its reach
---@overload fun(self: CanisterComponent, spec: table): CanisterComponent subclass internal
---@overload fun(spec: table): CanisterComponent subclass external
local CanisterComponent = Subclass("CanisterComponent", Component, function(self, spec)
    self:setComponentName("Canister")
    self.cargo = spec.cargo or {}
    self.velocity = spec.velocity or { x = 0, y = 0, z = 0 }
    self.spinAxis = spec.spinAxis
    self.spinRate = spec.spinRate or 0
    self.expiresAt = spec.expiresAt
    self.droppedBy = spec.droppedBy
end)

return CanisterComponent
