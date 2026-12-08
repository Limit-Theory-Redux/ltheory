local Component = require("Core.ECS.Component")

---A death blast's gas shell: the hull's air, fuel and vaporised metal flung out, a shell expanding
---from it that thins out of sight within a second (`DestructionSystem` ages it and draws it).
---@class GasShellComponent: Component
---@field radius number How far it reaches at the end (game units)
---@field life number Seconds
---@field age number Seconds
---@field brightness number
---@field seed number
---@field velocity table {x, y, z}: it carries on with the hull's motion
---@overload fun(self: GasShellComponent, spec: table): GasShellComponent subclass internal
---@overload fun(spec: table): GasShellComponent subclass external
local GasShellComponent = Subclass("GasShellComponent", Component, function(self, spec)
    self:setComponentName("GasShell")
    self.radius = spec.radius
    self.life = spec.life
    self.age = 0
    self.brightness = spec.brightness or 1
    self.seed = spec.seed or 0
    self.velocity = spec.velocity or { x = 0, y = 0, z = 0 }
end)

return GasShellComponent
