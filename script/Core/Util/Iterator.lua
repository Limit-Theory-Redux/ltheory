---@class (exact) Iterator
---@generic T

---@generic K: TableKey, V: TableVal
---@param t table<K, V>
---@return fun(): V
function Iterator(t)
    local keys = {}
    for key in pairs(t --[[@as table<TableKey, TableVal>]]) do
        table.insert(keys, key)
    end
    local i = 0
    local n = #keys
    return function()
        i = i + 1
        if i <= n then return t[keys[i]] end
    end
end

---@class (exact) IteratorIndexed
---@generic T

---@generic K: TableKey, V: TableVal
---@param t table<K, V>
---@return fun(): K, V
function IteratorIndexed(t)
    local keys = {}
    for key in pairs(t --[[@as table<TableKey, TableVal>]]) do
        table.insert(keys, key)
    end
    local i = 0
    local n = #keys
    return function()
        i = i + 1
        if i <= n then return keys[i], t[keys[i]] end
    end
end

--[[
    example of usage:

    function Entity:iterAssets()
        return Iterator(self:getAssets())
    end
]]
