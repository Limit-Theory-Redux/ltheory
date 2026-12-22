local Component = require("Core.ECS.Component")

---@class (exact) MassComponent: Component
---@field mass number
---@overload fun(self:MassComponent, mass: number|nil): MassComponent subclass internal
---@overload fun(mass: number|nil): MassComponent subclass external
local MassComponent = Subclass("MassComponent", Component, function(self, mass)
    self:setComponentName("PhysicsMass")

    self:setMass(mass or 0)
end)

---@param mass number
function MassComponent:setMass(mass)
    self.mass = mass
end

---@return number mass
function MassComponent:getMass()
    return self.mass
end

return MassComponent
