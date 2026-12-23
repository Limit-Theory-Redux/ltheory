---@generic K, V
---@param t table<K, V>
function table.clear(t)
    for i = #t, 1, -1 do t[i] = nil end
end

---@generic T
---@param v T
---@return string
local function safeToString(v)
    local tv = type(v)
    if tv == "cdata" then
        -- Convert cdata to readable string
        return tostring(v)
    elseif tv == "string" then
        return string.format("%q", v)
    else
        return tostring(v)
    end
end

---@generic T, K, V
---@param tbl T
---@param recurse boolean?
---@param visited table<table<K, V>, boolean>?
---@param depth integer?
---@return string
function table.tostring(tbl, recurse, visited, depth)
    visited = visited or {}
    depth   = depth or 0
    recurse = recurse ~= false

    local t = type(tbl)
    if t ~= "table" then
        return safeToString(tbl)
    end

    if visited[tbl] then
        return "<cycle>"
    end
    visited[tbl] = true

    local indent = string.rep("  ", depth)
    ---@type string[]
    local parts = {}

    for k, v in pairs(tbl) do
        local keyStr = safeToString(k)
        local valType = type(v)

        if recurse and valType == "table" then
            parts[#parts + 1] =
                string.format("%s  %s = {\n%s\n%s}", indent, keyStr,
                    table.tostring(v, recurse, visited, depth + 1),
                    indent)
        else
            parts[#parts + 1] =
                string.format("%s  %s = %s",
                    indent, keyStr, safeToString(v))
        end
    end

    visited[tbl] = nil
    return table.concat(parts, "\n")
end

---@generic T1, T2, K, V
---@param o1 T1
---@param o2 T2
---@param ignore_mt boolean?
---@return boolean
function table.equal(o1, o2, ignore_mt)
    if o1 == o2 then return true end
    local o1Type = type(o1)
    local o2Type = type(o2)
    if o1Type ~= o2Type then
        -- Log.Warn(tostring(o1Type) .. " ~= " .. tostring(o2Type))
        return false
    end
    if o1Type ~= 'table' then
        -- Log.Warn(tostring(o1Type) .. " ~= 'table'")
        return false
    end

    if not ignore_mt then
        local mt1 = getmetatable(o1)
        if mt1 and mt1.__eq then
            --compare using built in method
            return o1 == o2
        end
    end

    local keySet = {}

    for key1, value1 in pairs(o1) do
        local value2 = o2[key1]
        if value2 == nil then
            -- Log.Warn("Missing key: " .. tostring(key1))
            return false
        end
        if table.equal(value1, value2, ignore_mt) == false then
            -- Log.Warn(tostring(value1) .. " ~= " .. tostring(value2))
            return false
        end
        keySet[key1] = true
    end

    for key2, _ in pairs(o2) do
        if not keySet[key2] then
            -- Log.Warn("Tables have different key: " .. tostring(key2))
            return false
        end
    end
    return true
end

---@generic T
---@param t T[]
---@param value T
function table.removeValue(t, value)
    for i = 1, #t do
        local v = t[i]
        if v == value then
            table.remove(t, i)
            return
        end
    end
    for i = 1, #t do
        print(tostring(i) .. ": " .. tostring(t[i]))
    end
    Log.Error("Cannot find table value " .. tostring(value))
end

---@generic T: table
---@param t T
---@return T
function table.copy(t)
    local copy = {}
    for k, v in pairs(t) do
        copy[k] = v
    end
    return copy
end

---@generic T
---@param list T[]
---@return table<T, boolean>
function table.toSet(list)
    local set = {}
    for i = 1, #list do
        set[list[i]] = true
    end
    return set
end

---@generic K, V
---@param tbl table<K, V>
---@param element V
---@return boolean
function table.contains(tbl, element)
    for _, value in pairs(tbl) do
        if value == element then
            return true
        end
    end
    return false
end
