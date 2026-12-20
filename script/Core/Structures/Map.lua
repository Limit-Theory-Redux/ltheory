local Map = Class("Map", function(self, ctor)
    self.__ctor = ctor
end)

---@class MapInstance: table<unknown, unknown>
---@field __ctor fun(): unknown

---@param t MapInstance
---@param k unknown
---@return unknown
function Map.__index(t, k)
    local method = rawget(Map, k)
    if method ~= nil then
        return method
    end
    t[k] = t.__ctor()
    return t[k]
end

-- Return a shallow copy of the map
function Map:clone()
    local clone = Map(self.__ctor)
    for k, v in pairs(self) do clone[k] = v end
    return clone
end

function Map:iMerge(other)
    for k, v in pairs(other) do self[k] = v end
    return self
end

return Map
