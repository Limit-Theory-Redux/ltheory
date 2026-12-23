--- Shared callable factory metatable for HmGui components, layouts, and views.
--- Replaces duplicated `__call = function(cls, ...) return cls:new(...) end` boilerplate.

---@class (exact) UIComponentFactoryClass
---@field new fun(self: UIComponentFactoryClass, ...): unknown

---@class (exact) UIComponentFactoryModule
---@field meta { __call: fun(cls: UIComponentFactoryClass, ...): UIComponent|UIComponentState|UIPage|UIView }
local ComponentFactory = {}

--- Shared metatable forwarding `Factory(...)` calls to `Factory:new(...)`.
ComponentFactory.meta = {
    ---@param cls UIComponentFactoryClass
    ---@param ... unknown
    ---@return unknown
    __call = function(cls, ...)
        return cls:new(...)
    end,
}

UICore.ComponentFactory = ComponentFactory

return ComponentFactory
