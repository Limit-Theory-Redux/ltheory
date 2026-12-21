---@class Map
---@overload fun(ctor: (fun(): unknown)|List): MapInstance<unknown, unknown>
local Map = Class("Map",
    ---@param self MapInstance<unknown, unknown>
    ---@param ctor fun(): unknown
    function(self, ctor)
        self.__ctor = ctor
    end)

---@class MapInstance<K, V>: { [K]: V }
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
---@param self table<any, any>
---@return table<any, any>
function Map:clone()
    ---@type table<any, any>
    local clone = Map(self.__ctor)
    for k, v in pairs(self) do clone[k] = v end
    return clone
end

---@param self table<any, any>
---@param other table<any, any>
---@return table<any, any>
function Map:iMerge(other)
    for k, v in pairs(other) do self[k] = v end
    return self
end

return Map
