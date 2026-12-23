local Component = require("Core.ECS.Component")

---@param self EffectComponent
---@param _effect? Component
local function initEffectComponent(self, _effect)
    self:setComponentName("RenderingEffect")
end

---@class (exact) EffectComponent: Component
---@overload fun(self: EffectComponent, effect?: Component): EffectComponent subclass internal
---@overload fun(effect?: Component): EffectComponent subclass external
local EffectComponent = Subclass("EffectComponent", Component, initEffectComponent)

return EffectComponent
