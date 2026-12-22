---@class (exact) Converter
---@field ToValuePtr fun(value: number|boolean|ffi.cdata*|nil, type: string): ffi.cdata*|nil
---@field TableToString fun(...): string
local Converter = {}

---@param value number|boolean|ffi.cdata*|nil
---@param type string
---@return ffi.cdata*|nil
function Converter.ToValuePtr(value, type)
    ---@type ffi.cdata*|nil
    local valuePtr = nil
    if value then
        local ptr = ffi.new(type .. "[1]") --[[@as { [integer]: number|boolean|ffi.cdata* }]] -- convert to pointer since we use rust option
        ptr[0] = value
        valuePtr = ptr --[[@as ffi.cdata*]]
    end
    return valuePtr
end

---@param tbl TableVal|nil
---@param indent? integer
---@return string
function Converter.TableToString(tbl, indent)
    if not isPlainTable(tbl) then
        return tostring(tbl)
    end
    if not indent then indent = 0 end
    ---@type string[]
    local parts = { "{\r\n" }
    indent = indent + 2
    for k, v in pairs(tbl --[[@as table<TableKey, TableVal>]]) do
        parts[#parts + 1] = string.rep(" ", indent)
        if (type(k) == "number") then
            parts[#parts + 1] = "[" .. tostring(k) .. "] = "
        elseif (type(k) == "string") then
            parts[#parts + 1] = (k --[[@as string]]) .. " = "
        end
        if (type(v) == "number") then
            parts[#parts + 1] = tostring(v) .. "/number,\r\n"
        elseif (type(v) == "string") then
            parts[#parts + 1] = (v --[[@as string]]) .. "/string,\r\n"
        elseif isPlainTable(v) then
            parts[#parts + 1] = Converter.TableToString(v, indent + 2) .. ",\r\n"
        elseif (type(v) == "boolean") then
            parts[#parts + 1] = tostring(v) .. "/boolean,\r\n"
        else
            parts[#parts + 1] = "\"" .. tostring(v) .. "\",\r\n"
        end
    end
    parts[#parts + 1] = string.rep(" ", indent - 2) .. "}"
    return table.concat(parts)
end

return Converter
