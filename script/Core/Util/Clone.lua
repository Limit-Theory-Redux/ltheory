function ShallowClone(obj)
    local copy = {}
    for key, value in pairs(obj) do
        copy[key] = value
    end

    -- Preserve the metatable
    setmetatable(copy, getmetatable(obj))

    return copy
end

function DeepClone(obj, seen)
    if rawtype(obj) ~= "table" then
        return obj
    end

    if seen and seen[obj] then
        return seen[obj] -- Handle circular references
    end

    local copy = {}
    seen = seen or {}
    seen[obj] = copy

    for key, value in pairs(obj) do
        copy[DeepClone(key, seen)] = DeepClone(value, seen)
    end

    setmetatable(copy, getmetatable(obj)) -- Preserve metatable
    return copy
end

---Whether two values are equal: tables by what they hold.
---@param a any
---@param b any
---@return boolean
function DeepEquals(a, b)
    if rawtype(a) ~= "table" or rawtype(b) ~= "table" then return a == b end
    for key, value in pairs(a) do
        if not DeepEquals(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end
