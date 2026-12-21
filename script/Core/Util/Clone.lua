--- Return a shallow copy of a table, preserving its metatable.
---@generic T
---@param obj T
---@return T
function ShallowClone(obj)
    ---@type table<TableKey, TableVal>
    local copy = {}
    for key, value in pairs(obj --[[@as table<TableKey, TableVal>]]) do
        copy[key] = value
    end

    -- Preserve the metatable
    setmetatable(copy, getmetatable(obj))

    return copy
end

---@generic T
---@param obj T
---@param seen table<table<TableKey, TableVal>, table<TableKey, TableVal>>?
---@return T
function DeepClone(obj, seen)
    if rawtype(obj) ~= "table" then
        return obj
    end

    local tbl = obj --[[@as table<TableKey, TableVal>]]
    if seen and seen[tbl] then
        return seen[tbl] -- Handle circular references
    end

    ---@type table<TableKey, TableVal>
    local copy = {}
    seen = seen or {}
    seen[tbl] = copy

    for key, value in pairs(tbl) do
        copy[DeepClone(key, seen)] = DeepClone(value, seen)
    end

    setmetatable(copy, getmetatable(tbl)) -- Preserve metatable
    return copy
end
