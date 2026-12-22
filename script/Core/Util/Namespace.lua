--[[----------------------------------------------------------------------------
  Simple wrapper around namespace loading (for phx, util, etc.) Provides
  automatic loading of a module and assigning it to a global key. LoadInline
  additionally injects all of the module's symbols into global scope and warns
  about possible conflicts.

  The keySource table, which knows from which module global keys originated,
  could be used to provide additional debug information in the future.
----------------------------------------------------------------------------]]
--

---@class (exact) Namespace
---@field Inline fun(...)
---@field Inject fun(...)
---@field Load fun(path: string): ...
---@field LoadInline fun(path: string): ...
---@field LoadInject fun(...): ...
local Namespace = {}

---@type table<table<string, TableVal>, table<string, string>>
local keySource = {}

---@param namespace table<string, TableVal>
---@param name string
function Namespace.Inline(namespace, name)
    Namespace.Inject(_G, '_G', namespace, name)
end

---@param dst table<string, TableVal>
---@param _dstName string
---@param src table<string, TableVal>
---@param srcName string
function Namespace.Inject(dst, _dstName, src, srcName)
    keySource[dst] = keySource[dst] or {}
    for k, v in pairs(src) do
        if type(v) ~= 'boolean' then
            -- We don't allow shadowing. If the type is there already, leave it.
            if not rawget(dst, k) then
                keySource[dst][k] = srcName
                rawset(dst, k, v)
            end
        end
    end
end

---@param path string
---@return table<string, TableVal>
function Namespace.Load(path)
    local self = requireAll(path)
    rawset(_G, path, self)
    return self
end

---@param path string
---@return table<string, TableVal>
function Namespace.LoadInline(path)
    local self = Namespace.Load(path)
    Namespace.Inject(_G, '_G', self, path)
    return self
end

---@param dst table<string, TableVal>
---@param dstName string
---@param path string
---@param srcName string
---@return table<string, TableVal>
function Namespace.LoadInject(dst, dstName, path, srcName)
    local self = Namespace.Load(path)
    Namespace.Inject(dst, dstName, self, srcName)
    return self
end

return Namespace
