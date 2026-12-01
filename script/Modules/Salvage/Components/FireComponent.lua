local Component = require("Core.ECS.Component")

---One fire on a burning hull, or a vent on a damaged one: a plume jetting out of a breach
---(`FireSystem` keeps it on its hull).
---@class FireComponent: Component
---@field anchorId integer The burning hull's entity id
---@field offset Vec3f The breach, from the hull's centre in its own axes (game units)
---@field direction Vec3f Out of the breach, in the hull's axes (unit)
---@field halfWidth number Game units
---@field halfLength number Game units
---@field untilTime number When it goes out (`Engine:getTime()`)
---@field seed number
---@field style integer `FireSystem.Style`: a fire, or a vent of atmosphere and sparks
---@field worldDirection Vec3f|nil Out of the breach, in the world (set each frame)
---@field strength number 0 out .. 1 full (set each frame)
---@overload fun(self: FireComponent, spec: table): FireComponent subclass internal
---@overload fun(spec: table): FireComponent subclass external
local FireComponent = Subclass("FireComponent", Component, function(self, spec)
    self:setComponentName("Fire")
    self.anchorId = spec.anchorId
    self.offset = spec.offset
    self.direction = spec.direction
    self.halfWidth = spec.halfWidth
    self.halfLength = spec.halfLength
    self.untilTime = spec.untilTime
    self.seed = spec.seed
    self.style = spec.style or 0
    self.worldDirection = nil
    self.strength = 1
end)

return FireComponent
