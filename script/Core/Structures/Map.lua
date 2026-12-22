---@class (exact) Map
---@field __index fun(...): ...
---@overload fun(ctor: (fun(): unknown)|List): MapInstance<unknown, unknown>
local Map = Class("Map",
    ---@param self MapInstance<unknown, unknown>
    ---@param ctor fun(): unknown
    function(self, ctor)
        self.__ctor = ctor
    end)

---@class MapInstance<K, V>: { [K]: V }
---@field [K] V
---@field __ctor fun(): V

---@generic K, V
---@param t MapInstance<K, V>
---@param k K
---@return V
function Map.__index(t, k)
    local method = rawget(Map --[[@as table<string, unknown>]], k)
    if method ~= nil then
        return method
    end
    t[k] = t.__ctor()
    return t[k]
end

-- Return a shallow copy of the map
---@generic K: TableKey, V: TableVal
---@param self MapInstance<K, V>
---@return MapInstance<K, V>
function Map:clone()
    local clone = Map(self.__ctor)
    for k, v in pairs(self --[[@as table<TableKey, TableVal>]]) do
        (clone --[[@as table<TableKey, TableVal>]])[k] = v
    end
    return clone
end

---@generic K: TableKey, V: TableVal
---@param self MapInstance<K, V>
---@param other table<K, V>
---@return MapInstance<K, V>
function Map:iMerge(other)
    for k, v in pairs(other --[[@as table<TableKey, TableVal>]]) do
        (self --[[@as table<TableKey, TableVal>]])[k] = v
    end
    return self
end

return Map
