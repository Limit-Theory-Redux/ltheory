--- Shared callable factory metatable for HmGui components, layouts, and views.
--- Replaces duplicated `__call = function(cls, ...) return cls:new(...) end` boilerplate.

---@class UIComponentFactoryClass
---@field new fun(self: table, ...): table

local ComponentFactory = {}

--- Shared metatable forwarding `Factory(...)` calls to `Factory:new(...)`.
ComponentFactory.meta = {
    ---@param cls UIComponentFactoryClass
    ---@param ... unknown
    ---@return table
    __call = function(cls, ...)
        return cls:new(...)
    end,
}

UICore.ComponentFactory = ComponentFactory

return ComponentFactory
