--- Shared callable factory metatable for HmGui components, layouts, and views.
--- Replaces duplicated `__call = function(cls, ...) return cls:new(...) end` boilerplate.

---@alias UIComponentFactoryInstance UIComponent|UIComponentState|UIPage|UIView

---@class (exact) UIComponentFactoryClass
---@field new fun(self: UIComponentFactoryClass, ...: UIComponentStateConstructor|UIComponentFactoryInstance|string|number|boolean|nil): UIComponentFactoryInstance

---@class (exact) UIComponentFactoryModule
---@field meta { __call: fun(cls: UIComponentFactoryClass, ...: UIComponentStateConstructor|UIComponentFactoryInstance|string|number|boolean|nil): UIComponentFactoryInstance }
local ComponentFactory = {}

--- Shared metatable forwarding `Factory(...)` calls to `Factory:new(...)`.
ComponentFactory.meta = {
    ---@param cls UIComponentFactoryClass
    ---@param ... UIComponentStateConstructor|UIComponentFactoryInstance|string|number|boolean|nil
    ---@return UIComponentFactoryInstance
    __call = function(cls, ...)
        return cls:new(...)
    end,
}

UICore.ComponentFactory = ComponentFactory

return ComponentFactory
