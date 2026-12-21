---@alias TableKey string|number|boolean|table<unknown, unknown>|function|userdata|thread
---@alias TableVal string|number|boolean|table<unknown, unknown>|function|userdata|thread|ffi.cdata*

---@generic K, V
---@param t table<K, V>
function table.clear(t)
    for i = #t, 1, -1 do t[i] = nil end
end

---@param v TableVal|nil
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

---@param tbl TableVal|nil
---@param recurse boolean?
---@param visited table<table<TableKey, TableVal>, boolean>?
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

    local tblMap = tbl --[[@as table<TableKey, TableVal>]]
    if visited[tblMap] then
        return "<cycle>"
    end
    visited[tblMap] = true

    local indent = string.rep("  ", depth)
    ---@type string[]
    local parts = {}

    for k, v in pairs(tblMap) do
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

    visited[tblMap] = nil
    return table.concat(parts, "\n")
end

---@param o1 TableVal|nil
---@param o2 TableVal|nil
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

    local t1 = o1 --[[@as table<TableKey, TableVal>]]
    local t2 = o2 --[[@as table<TableKey, TableVal>]]
    if not ignore_mt then
        local mt1 = getmetatable(t1)
        if mt1 and mt1.__eq then
            --compare using built in method
            return t1 == t2
        end
    end

    ---@type table<TableKey, boolean>
    local keySet = {}

    for key1, value1 in pairs(t1) do
        local value2 = t2[key1]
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

    for key2, _ in pairs(t2) do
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

---@generic T
---@param t T
---@return T
function table.copy(t)
    ---@type table<TableKey, TableVal>
    local copy = {}
    for k, v in pairs(t --[[@as table<TableKey, TableVal>]]) do
        copy[k] = v
    end
    return copy
end

---@generic T
---@param list T[]
---@return table<T, boolean>
function table.toSet(list)
    ---@type table<TableKey, boolean>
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
    for _, value in pairs(tbl --[[@as table<TableKey, TableVal>]]) do
        if value == element then
            return true
        end
    end
    return false
end
