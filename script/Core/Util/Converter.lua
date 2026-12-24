---@class (exact) Converter
---@field ToValuePtr fun(value: number|boolean|ffi.cdata*|nil, type: string): ffi.cdata*|nil
---@field TableToString fun(...): string
local Converter = {}

---@param value number|boolean|ffi.cdata*|nil
---@param type string
---@return ffi.cdata*|nil
function Converter.ToValuePtr(value, type)
    if value then
        -- convert to pointer since we use rust option
        return ffi.new(type .. "[1]", value)
    end
    return nil
end

---@generic T
---@param tbl T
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
    for k, v in pairs(tbl) do
        parts[#parts + 1] = string.rep(" ", indent)
        if (type(k) == "number") then
            parts[#parts + 1] = "[" .. tostring(k) .. "] = "
        elseif (type(k) == "string") then
            parts[#parts + 1] = tostring(k) .. " = "
        end
        if (type(v) == "number") then
            parts[#parts + 1] = tostring(v) .. "/number,\r\n"
        elseif (type(v) == "string") then
            parts[#parts + 1] = tostring(v) .. "/string,\r\n"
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
