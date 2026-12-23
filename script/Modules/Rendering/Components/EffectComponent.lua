local Component = require("Core.ECS.Component")

---@class (exact) EffectComponent: Component
---@overload fun(self: EffectComponent, effect?: Component): EffectComponent subclass internal
---@overload fun(effect?: Component): EffectComponent subclass external
local EffectComponent = Subclass("EffectComponent", Component, function(self, _effect)
    ---@cast self EffectComponent
    ---@cast _effect Component|nil
    self:setComponentName("RenderingEffect")
end)

return EffectComponent
