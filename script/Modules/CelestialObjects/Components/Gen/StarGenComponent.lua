local Component = require("Core.ECS.Component")

---A star's look, as its type's look rules drew it (`StarLook.draw`): what its materials are written
---from, and its light's colour.
---@class StarGenComponent: Component
---@overload fun(self: StarGenComponent, look: StarLookValues): StarGenComponent subclass internal
---@overload fun(look: StarLookValues): StarGenComponent subclass external
local StarGenComponent = Subclass("StarGenComponent", Component, function(self, look)
    self:setComponentName("CelestialStarGenComponent")
    ---@type StarLookValues
    self.look = look
end)

---@return StarLookValues
function StarGenComponent:getLook()
    return self.look
end

---Its black body's colour (linear, brightest channel 1): its disc's and its light's.
---@return Vec3f
function StarGenComponent:getColor()
    return self.look.color
end

return StarGenComponent
