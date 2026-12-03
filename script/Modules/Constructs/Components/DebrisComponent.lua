local Component = require("Core.ECS.Component")

---A piece of a ship that broke up: how it drifts and tumbles, and how long it lasts (`DebrisSystem`).
---@class DebrisComponent: Component
---@field velocity table {x, y, z} game units a second
---@field spinAxis Vec3f The axis it tumbles about (unit)
---@field spinRate number Radians a second
---@field size number Its scale (game units)
---@field age number Seconds since it broke off
---@field life number Seconds it lasts
---@overload fun(self: DebrisComponent, spec: table): DebrisComponent subclass internal
---@overload fun(spec: table): DebrisComponent subclass external
local DebrisComponent = Subclass("DebrisComponent", Component, function(self, spec)
    self:setComponentName("Debris")
    self.velocity = spec.velocity
    self.spinAxis = spec.spinAxis
    self.spinRate = spec.spinRate
    self.size = spec.size
    self.age = 0
    self.life = spec.life
end)

return DebrisComponent
