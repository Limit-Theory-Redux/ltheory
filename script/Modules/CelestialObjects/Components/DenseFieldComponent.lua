local Component = require("Core.ECS.Component")

---A field of rocks round a place of its own rather than along an orbit (`DenseFieldLayout`): the spec its
---rocks were laid out from, and what else that gives it. Its rocks are in its `AsteroidBeltData`.
---@class DenseFieldComponent: Component
---@field spec DenseFieldSpec
---@field knots DenseFieldKnot[]
---@field driveOff number[][]
---@overload fun(self: DenseFieldComponent, spec: table, knots: table, driveOff: table): DenseFieldComponent
---@overload fun(spec: table, knots: table, driveOff: table): DenseFieldComponent
local DenseFieldComponent = Subclass("DenseFieldComponent", Component, function(self, spec, knots, driveOff)
    self:setComponentName("DenseField")
    self.spec = spec
    self.knots = knots
    self.driveOff = driveOff
end)

---@return DenseFieldSpec
function DenseFieldComponent:getSpec() return self.spec end

---Where its rocks crowd, relative to its middle.
---@return DenseFieldKnot[]
function DenseFieldComponent:getKnots() return self.knots end

---The spheres in which travel drives don't run: { x, y, z, radius } each, relative to its middle.
---@return number[][]
function DenseFieldComponent:getDriveOff() return self.driveOff end

return DenseFieldComponent
