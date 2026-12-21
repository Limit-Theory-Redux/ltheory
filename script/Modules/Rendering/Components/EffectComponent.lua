local Component = require("Core.ECS.Component")

---@class EffectComponent: Component
---@overload fun(self: EffectComponent, effect: TableVal|nil): EffectComponent subclass internal
---@overload fun(effect: TableVal|nil): EffectComponent subclass external
local EffectComponent = Subclass("EffectComponent", Component, function(self, _effect)
    ---@cast self EffectComponent
    ---@cast _effect TableVal|nil
    self:setComponentName("RenderingEffect")
end)

return EffectComponent
