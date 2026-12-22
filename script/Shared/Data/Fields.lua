local Toml = require("Shared.Data.Toml")

--- Checks one entry of a data file (an `[[item]]`, a `[[recipe]]`...) field
--- by field, and stops with the file, the line the entry starts on, the entry
--- and what is wrong with it:
---
---     res/data/recipes.toml:212: recipe 17 (Steel Refinery): inputs, entry 2 names no item 'Iron Or'
---
--- Unknown fields are an error too, so a misspelt key ("enrgy_density") is
--- caught rather than silently ignored.
---@class Fields
---@field entry table<string, TableVal>
---@field kind string
---@field known table<string, boolean>
local Fields = {}
Fields.__index = Fields

---@generic T: table
---@param entry T the parsed entry
---@param kind string "item", "recipe", ...
---@param known string[] every field the entry may have
---@return Fields
function Fields.of(entry, kind, known)
    local self = setmetatable({ entry = entry, kind = kind, known = {} }, Fields)
    for _, key in ipairs(known) do self.known[key] = true end
    if type(entry) ~= "table" then self:fail("is not a table") end
    for key in pairs(entry --[[@as table<TableKey, TableVal>]]) do
        if not self.known[key] then
            self:fail("has an unknown field '%s' (known: %s)", tostring(key), table.concat(known, ", "))
        end
    end
    return self
end

--- Stop with what is wrong, prefixed with where the entry is.
---@param message string
function Fields:fail(message, ...)
    local entry = type(self.entry) == "table" and self.entry or {}
    local label = self.kind
    if entry.id ~= nil then label = label .. " " .. tostring(entry.id) end
    local entryName = entry.name
    if type(entryName) == "string" then label = label .. " (" .. (entryName --[[@as string]]) .. ")" end
    error(string.format("%s: %s: %s", Toml.where(entry), label, string.format(message, ...)), 0)
end

--- A value a TOML file can hold.
---@alias TomlValue number|string|boolean|table<string|integer, unknown>

--- A field as the TOML has it, unchecked.
---@param key string
---@return TomlValue|nil
function Fields:get(key)
    return self.entry[key] --[[@as TomlValue|nil]]
end

--- A whole number above zero (the permanent ids).
---@return integer
---@param key string|nil default "id"
function Fields:id(key)
    local v = self.entry[key or "id"]
    if type(v) ~= "number" or v < 1 or v % 1 ~= 0 then
        self:fail("needs `%s`, a whole number above 0", key or "id")
    end
    return math.floor(v --[[@as number]])
end

--- A non-empty string.
---@param key string
---@return string
function Fields:str(key)
    local v = self.entry[key]
    if type(v) ~= "string" or v == "" then self:fail("needs `%s`, a non-empty string", key) end
    return v --[[@as string]]
end

--- A non-empty string, or nil when there is none.
---@param key string
---@return string|nil
function Fields:optStr(key)
    if self.entry[key] == nil then return nil end
    return self:str(key)
end

--- A number, at least `min` when given.
---@param key string
---@param min number|nil
---@return number
function Fields:num(key, min)
    local v = self.entry[key]
    if type(v) ~= "number" or v ~= v then self:fail("needs `%s`, a number", key) end
    if min and v < min then self:fail("`%s` is %s; it must be at least %s", key, tostring(v), tostring(min)) end
    return v --[[@as number]]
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
    if v % 1 ~= 0 then self:fail("`%s` must be a whole number", key) end
    return math.floor(v)
end

--- One of a set of strings.
---@param key string
---@param choices table<string, TableVal> the allowed values as keys
---@return string
function Fields:oneOf(key, choices)
    local v = self.entry[key]
    if choices[v] == nil then
        ---@type string[]
        local names = {}
        for name in pairs(choices) do names[#names + 1] = name end
        table.sort(names)
        self:fail("`%s` is '%s'; it must be one of: %s", key, tostring(v), table.concat(names, ", "))
    end
    return v --[[@as string]]
end

--- One of a set of strings, or nil when there is none.
---@param key string
---@param choices table<string, TableVal>
---@return string|nil
function Fields:optOneOf(key, choices)
    if self.entry[key] == nil then return nil end
    return self:oneOf(key, choices)
end

--- A table (an inline table or a sub-table).
---@param key string
---@return table<string, TableVal>
function Fields:tbl(key)
    local v = self.entry[key]
    if type(v) ~= "table" then self:fail("needs `%s`, a table", key) end
    return v --[[@as table<string, TableVal>]]
end

--- A table, or nil when there is none.
---@param key string
---@return table<string, TableVal>|nil
function Fields:optTbl(key)
    if self.entry[key] == nil then return nil end
    return self:tbl(key)
end

--- Ids must not repeat across a file: `seen` collects them.
---@param seen table<integer, string>
---@param id integer
---@param what string|nil what the id is, for the message (default "id")
function Fields:unique(seen, id, what)
    if seen[id] then
        self:fail("uses the %s %s, already used by '%s'", what or "id", tostring(id), seen[id])
    end
    seen[id] = (self.entry.name --[[@as string|nil]]) or "another entry"
end

return Fields
