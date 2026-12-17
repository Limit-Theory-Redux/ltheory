local Component = require("Core.ECS.Component")

--- A world's climate: what it was solved from and its summary (`Climate.solve`).
---@class ClimateComponent: Component
---@field inputs ClimateInputs
---@field summary ClimateSummary
---@overload fun(self: ClimateComponent, inputs: ClimateInputs, summary: ClimateSummary): ClimateComponent
---@overload fun(inputs: ClimateInputs, summary: ClimateSummary): ClimateComponent subclass external
local ClimateComponent = Subclass("ClimateComponent", Component, function(self, inputs, summary)
    self:setComponentName("CelestialClimateComponent")
    self.inputs = inputs
    self.summary = summary
end)

---@return ClimateInputs
function ClimateComponent:getInputs()
    return self.inputs
end

---@return ClimateSummary
function ClimateComponent:getSummary()
    return self.summary
end

return ClimateComponent
