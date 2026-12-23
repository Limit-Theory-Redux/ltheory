local Toml = require("Shared.Data.Toml")

--- Checks one entry of a data file (an `[[item]]`, a `[[recipe]]`...) field
--- by field, and stops with the file, the line the entry starts on, the entry
--- and what is wrong with it:
---
---     res/data/recipes.toml:212: recipe 17 (Steel Refinery): inputs, entry 2 names no item 'Iron Or'
---
--- Unknown fields are an error too, so a misspelt key ("enrgy_density") is
--- caught rather than silently ignored.
---@class (exact) Fields
---@field __index Fields
---@field entry TomlTable
---@field origin TomlContainer
---@field kind string
---@field known table<string, boolean>
---@field of fun(entry: TomlTable, kind: string, known?: string[]|nil, origin?: TomlContainer|nil): Fields
local Fields = {}
Fields.__index = Fields

--- Create a `Fields` checker for a parsed TOML table.
--- When `known` is provided, any key outside `known` raises an error.
---@param entry TomlTable the parsed entry
---@param kind string "item", "recipe", ...
---@param known string[]|nil every field the entry may have (nil skips unknown-field check)
---@param origin TomlContainer|nil optional origin table for `Toml.where` (defaults to `entry`)
---@return Fields
function Fields.of(entry, kind, known, origin)
    ---@type table<string, boolean>
    local knownSet = {}
    if known then
        for _, key in ipairs(known) do knownSet[key] = true end
    end
    local self = setmetatable({
        entry = entry,
        origin = origin or entry,
        kind = kind,
        known = knownSet,
    }, Fields)
    if type(entry) ~= "table" then
        error(self:formatError("is not a table"), 0)
    end
    if known then
        for key in pairs(entry) do
            if not self.known[key] then
                error(self:formatError("has an unknown field '%s' (known: %s)", tostring(key), table.concat(known, ", ")), 0)
            end
        end
    end
    return self
end

--- Format what is wrong, prefixed with where the entry is.
---@param message string
---@param ... string|number|boolean|nil
---@return string
function Fields:formatError(message, ...)
    local origin = type(self.origin) == "table" and self.origin or {}
    local entry = type(self.entry) == "table" and self.entry or {}
    local label = self.kind
    if entry.id ~= nil then label = label .. " " .. tostring(entry.id) end
    local entryName = entry.name
    if type(entryName) == "string" then label = label .. " (" .. entryName .. ")" end
    return string.format("%s: %s: %s", Toml.where(origin), label, string.format(message, ...))
end

--- Stop with what is wrong, prefixed with where the entry is.
---@param message string
---@param ... string|number|boolean|nil
function Fields:fail(message, ...)
    error(self:formatError(message, ...), 0)
end

--- A field as the TOML has it, unchecked.
---@param key string
---@return TomlValue|nil
function Fields:get(key)
    return self.entry[key]
end

--- A whole number above zero (the permanent ids).
---@param key string|nil default "id"
---@return integer
function Fields:id(key)
    local k = key or "id"
    local v = self.entry[k]
    if type(v) == "number" and v >= 1 and v % 1 == 0 then
        return math.floor(v)
    end
    error(self:formatError("needs `%s`, a whole number above 0", k), 0)
end

--- A non-empty string.
---@param key string
---@return string
function Fields:str(key)
    local v = self.entry[key]
    if type(v) == "string" and v ~= "" then return v end
    error(self:formatError("needs `%s`, a non-empty string", key), 0)
end

--- A non-empty string, or nil when there is none.
---@param key string
---@return string|nil
function Fields:optStr(key)
    if self.entry[key] == nil then return nil end
    return self:str(key)
end

--- A string (including empty), or nil when there is none.
---@param key string
---@return string|nil
function Fields:optRawStr(key)
    local v = self.entry[key]
    if v == nil then return nil end
    if type(v) == "string" then return v end
    error(self:formatError("needs `%s`, a string", key), 0)
end

--- A boolean.
---@param key string
---@return boolean
function Fields:bool(key)
    local v = self.entry[key]
    if type(v) == "boolean" then return v end
    error(self:formatError("`%s` is true or false", key), 0)
end

--- A boolean, or nil when there is none.
---@param key string
---@return boolean|nil
function Fields:optBool(key)
    if self.entry[key] == nil then return nil end
    return self:bool(key)
end

--- A number, at least `min` when given.
---@param key string
---@param min number|nil
---@return number
function Fields:num(key, min)
    local v = self.entry[key]
    if type(v) ~= "number" or v ~= v then
        error(self:formatError("needs `%s`, a number", key), 0)
    end
    if min and v < min then
        error(self:formatError("`%s` is %s; it must be at least %s", key, tostring(v), tostring(min)), 0)
    end
    return v
end

--- A number at least `min`, or nil when there is none.
---@param key string
---@param min number|nil
---@return number|nil
function Fields:optNum(key, min)
    if self.entry[key] == nil then return nil end
    return self:num(key, min)
end

--- A whole number, at least `min` when given.
---@param key string
---@param min integer|nil
---@return integer
function Fields:int(key, min)
    local v = self:num(key, min)
    if v % 1 ~= 0 then
        error(self:formatError("`%s` must be a whole number", key), 0)
    end
    return math.floor(v)
end

--- A whole number at least `min`, or nil when there is none.
---@param key string
---@param min integer|nil
---@return integer|nil
function Fields:optInt(key, min)
    if self.entry[key] == nil then return nil end
    return self:int(key, min)
end

--- One of a set of strings.
---@generic V
---@param key string
---@param choices table<string, V> the allowed values as keys
---@return string
function Fields:oneOf(key, choices)
    local v = self.entry[key]
    if type(v) == "string" and choices[v] ~= nil then return v end
    ---@type string[]
    local names = {}
    for name in pairs(choices) do names[#names + 1] = name end
    table.sort(names)
    error(self:formatError("`%s` is '%s'; it must be one of: %s", key, tostring(v), table.concat(names, ", ")), 0)
end

--- One of a set of strings, or nil when there is none.
---@generic V
---@param key string
---@param choices table<string, V>
---@return string|nil
function Fields:optOneOf(key, choices)
    if self.entry[key] == nil then return nil end
    return self:oneOf(key, choices)
end

--- A table (an inline table or a sub-table).
---@param key string
---@return TomlTable
function Fields:tbl(key)
    local v = self.entry[key]
    if type(v) == "table" then return v end
    error(self:formatError("needs `%s`, a table", key), 0)
end

--- A table, or nil when there is none.
---@param key string
---@return TomlTable|nil
function Fields:optTbl(key)
    if self.entry[key] == nil then return nil end
    return self:tbl(key)
end

--- A nested sub-table wrapped as a `Fields` checker.
---@param key string
---@param known string[]|nil every field the sub-table may have (nil skips unknown-field check)
---@return Fields
function Fields:sub(key, known)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a table", key), 0)
    end
    local subOrigin = Toml.where(v, "") ~= "" and v or self.origin
    return Fields.of(v, self.kind .. "." .. key, known, subOrigin)
end

--- A nested sub-table wrapped as a `Fields` checker, or nil when absent.
---@param key string
---@param known string[]|nil every field the sub-table may have (nil skips unknown-field check)
---@return Fields|nil
function Fields:optSub(key, known)
    if self.entry[key] == nil then return nil end
    return self:sub(key, known)
end

--- An array of tables (e.g. `[[array]]` entries or inline-table lists).
---@param key string
---@return TomlTable[]
function Fields:tblList(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a list of tables", key), 0)
    end
    ---@type TomlTable[]
    local out = {}
    for i = 1, #v do
        local elem = v[i]
        if type(elem) ~= "table" then
            error(self:formatError("%s, entry %d is not a table", key, i), 0)
        end
        out[#out + 1] = elem
    end
    return out
end

--- An array of tables, or nil when absent.
---@param key string
---@return TomlTable[]|nil
function Fields:optTblList(key)
    if self.entry[key] == nil then return nil end
    return self:tblList(key)
end

--- An array of `Fields` checkers for a list of tables, preserving each entry's origin.
---@param key string
---@param kind string|nil entry kind label (defaults to `key`)
---@param known string[]|nil every field each entry may have (nil skips unknown-field check)
---@return Fields[]
function Fields:subList(key, kind, known)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a list of tables", key), 0)
    end
    ---@type Fields[]
    local out = {}
    for i = 1, #v do
        local elem = v[i]
        if type(elem) ~= "table" then
            error(self:formatError("%s, entry %d is not a table", key, i), 0)
        end
        local elemOrigin = Toml.where(elem, "") ~= "" and elem or self.origin
        out[#out + 1] = Fields.of(elem, kind or key, known, elemOrigin)
    end
    return out
end

--- An array of `Fields` checkers, or nil when absent.
---@param key string
---@param kind string|nil
---@param known string[]|nil
---@return Fields[]|nil
function Fields:optSubList(key, kind, known)
    if self.entry[key] == nil then return nil end
    return self:subList(key, kind, known)
end

--- An array of strings.
---@param key string
---@return string[]
function Fields:strList(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a list of strings", key), 0)
    end
    ---@type string[]
    local out = {}
    for i = 1, #v do
        local elem = v[i]
        if type(elem) ~= "string" then
            error(self:formatError("%s[%d] must be a string", key, i), 0)
        end
        out[#out + 1] = elem
    end
    return out
end

--- An array of strings, or nil when absent.
---@param key string
---@return string[]|nil
function Fields:optStrList(key)
    if self.entry[key] == nil then return nil end
    return self:strList(key)
end

--- An array of numbers.
---@param key string
---@return number[]
function Fields:numList(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a list of numbers", key), 0)
    end
    ---@type number[]
    local out = {}
    for i = 1, #v do
        local elem = v[i]
        if type(elem) ~= "number" or elem ~= elem then
            error(self:formatError("%s[%d] must be a number", key, i), 0)
        end
        out[#out + 1] = elem
    end
    return out
end

--- An array of numbers, or nil when absent.
---@param key string
---@return number[]|nil
function Fields:optNumList(key)
    if self.entry[key] == nil then return nil end
    return self:numList(key)
end

--- An array of whole numbers.
---@param key string
---@return integer[]
function Fields:intList(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a list of whole numbers", key), 0)
    end
    ---@type integer[]
    local out = {}
    for i = 1, #v do
        local elem = v[i]
        if type(elem) ~= "number" or elem ~= elem or elem % 1 ~= 0 then
            error(self:formatError("%s[%d] must be a whole number", key, i), 0)
        end
        out[#out + 1] = math.floor(elem)
    end
    return out
end

--- An array of whole numbers, or nil when absent.
---@param key string
---@return integer[]|nil
function Fields:optIntList(key)
    if self.entry[key] == nil then return nil end
    return self:intList(key)
end

--- A string -> number map.
---@param key string
---@return table<string, number>
function Fields:numMap(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a table of numbers", key), 0)
    end
    ---@type table<string, number>
    local out = {}
    for k, val in pairs(v) do
        if type(k) == "string" then
            if type(val) ~= "number" or val ~= val then
                error(self:formatError("%s.%s must be a number", key, k), 0)
            end
            out[k] = val
        end
    end
    return out
end

--- A string -> number map, or nil when absent.
---@param key string
---@return table<string, number>|nil
function Fields:optNumMap(key)
    if self.entry[key] == nil then return nil end
    return self:numMap(key)
end

--- A string -> integer map.
---@param key string
---@return table<string, integer>
function Fields:intMap(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a table of whole numbers", key), 0)
    end
    ---@type table<string, integer>
    local out = {}
    for k, val in pairs(v) do
        if type(k) == "string" then
            if type(val) ~= "number" or val ~= val or val % 1 ~= 0 then
                error(self:formatError("%s.%s must be a whole number", key, k), 0)
            end
            out[k] = math.floor(val)
        end
    end
    return out
end

--- A string -> integer map, or nil when absent.
---@param key string
---@return table<string, integer>|nil
function Fields:optIntMap(key)
    if self.entry[key] == nil then return nil end
    return self:intMap(key)
end

--- A string -> string map.
---@param key string
---@return table<string, string>
function Fields:strMap(key)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a table of strings", key), 0)
    end
    ---@type table<string, string>
    local out = {}
    for k, val in pairs(v) do
        if type(k) == "string" then
            if type(val) ~= "string" then
                error(self:formatError("%s.%s must be a string", key, k), 0)
            end
            out[k] = val
        end
    end
    return out
end

--- A string -> string map, or nil when absent.
---@param key string
---@return table<string, string>|nil
function Fields:optStrMap(key)
    if self.entry[key] == nil then return nil end
    return self:strMap(key)
end

--- A string -> sub-table (`Fields`) map, preserving each sub-table's origin.
---@param key string
---@param known string[]|nil every field each sub-table may have (nil skips unknown-field check)
---@return table<string, Fields>
function Fields:subMap(key, known)
    local v = self.entry[key]
    if type(v) ~= "table" then
        error(self:formatError("needs `%s`, a table of tables", key), 0)
    end
    ---@type table<string, Fields>
    local out = {}
    for k, val in pairs(v) do
        if type(k) == "string" then
            if type(val) ~= "table" then
                error(self:formatError("%s.%s must be a table", key, k), 0)
            end
            local subOrigin = Toml.where(val, "") ~= "" and val or self.origin
            out[k] = Fields.of(val, self.kind .. "." .. key .. "." .. k, known, subOrigin)
        end
    end
    return out
end

--- A string -> sub-table (`Fields`) map, or nil when absent.
---@param key string
---@param known string[]|nil
---@return table<string, Fields>|nil
function Fields:optSubMap(key, known)
    if self.entry[key] == nil then return nil end
    return self:subMap(key, known)
end

--- Ids must not repeat across a file: `seen` collects them.
---@param seen table<integer, string>
---@param id integer
---@param what string|nil what the id is, for the message (default "id")
function Fields:unique(seen, id, what)
    if seen[id] then
        error(self:formatError("uses the %s %s, already used by '%s'", what or "id", tostring(id), seen[id]), 0)
    end
    local name = self.entry.name
    seen[id] = type(name) == "string" and name or "another entry"
end

return Fields
