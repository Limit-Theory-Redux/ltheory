local Component = require("Core.ECS.Component")

--- A body turning about an axis of its own at a steady rate: its rotation at time
--- t is `base` turned by rate * t about `axis` (in the body's axes). Closed form,
--- so anything that knows the time (the belt's instanced draw, the system that
--- moves the body) agrees on it without accumulating.
---@class SpinComponent: Component
---@field base Quat rotation at time 0
---@field axis Vec3f unit axis in the body's axes
---@field rate number radians per second
---@field driven boolean another system places the body (it reads rotationAt itself)
---@overload fun(self: SpinComponent, base: Quat, axis: Vec3f, rate: number, driven: boolean|nil): SpinComponent subclass internal
---@overload fun(base: Quat, axis: Vec3f, rate: number, driven: boolean|nil): SpinComponent subclass external
local SpinComponent = Subclass("SpinComponent", Component, function(self, base, axis, rate, driven)
    self:setComponentName("CelestialSpin")
    self.base = base
    self.axis = axis
    self.rate = rate
    self.driven = driven == true
end)

--- The body's rotation at `time` (seconds; AsteroidSpinSystem.clock()).
---@param time number
---@return Quat
function SpinComponent:rotationAt(time)
    return self.base:mul(Quat.FromAxisAngle(self.axis, (self.rate * time) % (2 * math.pi)))
end

return SpinComponent
