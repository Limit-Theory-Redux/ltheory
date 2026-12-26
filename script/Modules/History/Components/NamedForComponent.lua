local Component = require("Core.ECS.Component")

---What a thing named after the history's past is named for: a legend (`Shared/History/Legends`).
---@class NamedForComponent: Component
---@field legend integer|nil Its id in the history's `legends`
---@overload fun(self: NamedForComponent, legend: integer|nil): NamedForComponent subclass internal
---@overload fun(legend: integer|nil): NamedForComponent subclass external
local NamedForComponent = Subclass("NamedForComponent", Component, function(self, legend)
    self:setComponentName("NamedFor")
    self.legend = legend
end)

return NamedForComponent
