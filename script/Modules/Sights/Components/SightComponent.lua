local Component = require("Core.ECS.Component")

---A star system's big sight, on the entity that is its solid middle (a comet's core).
---@class SightComponent: Component
---@field spec SightSpec
---@field driveOff number[][]
---@overload fun(self: SightComponent, spec: SightSpec): SightComponent subclass internal
---@overload fun(spec: SightSpec): SightComponent subclass external
local SightComponent = Subclass("SightComponent", Component, function(self, spec)
    self:setComponentName("Sight")
    self.spec = spec
    self.driveOff = { { 0, 0, 0, spec.driveOff } }
end)

---@return SightSpec
function SightComponent:getSpec() return self.spec end

---@return string "comet"
function SightComponent:getKind() return self.spec.kind end

---The spheres in which travel drives don't run, as a dense field's (`DenseFieldComponent:getDriveOff`).
---@return number[][]
function SightComponent:getDriveOff() return self.driveOff end

return SightComponent
