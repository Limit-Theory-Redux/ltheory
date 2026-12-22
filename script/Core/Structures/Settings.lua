---@alias SettingsValue boolean|number|integer

---@class (exact) SettingsEntry
---@field key string
---@field name string
---@field value SettingsValue
---@field default SettingsValue
---@field type 'bool'|'enum'|'float'
---@field elems? string[]
---@field min? number
---@field max? number
---@field getter fun(): SettingsValue
---@field setter fun(v: SettingsValue)

---@class Settings
---@field [string] SettingsValue
local Settings = {}
---@type table<string, SettingsEntry>
local varMap   = {}
---@type SettingsEntry[]
local varList  = {}

--! We need to think about this, seems to me this is obsolete

---@param key string
---@param name string
---@param default boolean
function Settings.addBool(key, name, default)
    ---@type SettingsEntry
    local self
    self = {
        key = key,
        name = name,
        value = default,
        default = default,
        type = 'bool',
        getter = function() return self.value end,
        setter = function(v) self.value = v end,
    }

    varMap[key] = self
    table.insert(varList, self)
end

---@param key string
---@param name string
---@param default integer
---@param elems string[]
function Settings.addEnum(key, name, default, elems)
    ---@type SettingsEntry
    local self
    self = {
        key = key,
        name = name,
        value = default,
        default = default,
        elems = elems,
        type = 'enum',
        getter = function() return self.value end,
        setter = function(v) self.value = v end,
    }

    varMap[key] = self
    table.insert(varList, self)
end

---@param key string
---@param name string
---@param default number
---@param min number
---@param max number
function Settings.addFloat(key, name, default, min, max)
    ---@type SettingsEntry
    local self
    self = {
        key = key,
        name = name,
        value = default,
        default = default,
        type = 'float',
        min = min,
        max = max,
        getter = function() return self.value end,
        setter = function(v) self.value = v end,
    }

    varMap[key] = self
    table.insert(varList, self)
end

---@param key string
---@return boolean
function Settings.exists(key)
    return varMap[key] ~= nil
end

---@param key string
---@return SettingsValue
function Settings.get(key)
    local self = varMap[key]
    if not self then Log.Error('Attempting to get nonexistent setting <%s>', key) end
    return self.value
end

---@param key string
---@return fun(): SettingsValue
function Settings.getter(key)
    local self = varMap[key]
    if not self then Log.Error('Attempting to get nonexistent setting <%s>', key) end
    return self.getter
end

---@param key string
---@return SettingsEntry
function Settings.getEntry(key)
    local self = varMap[key]
    if not self then Log.Error('Attempting to get nonexistent setting <%s>', key) end
    return self
end

---@param key string
---@param val integer
---@return string
function Settings.getEnumValName(key, val)
    local self = varMap[key]
    if not self then Log.Error('Attempting to get nonexistent setting <%s>', key) end
    return self.elems[val]
end

---@return SettingsEntry[]
function Settings.getAll()
    return varList
end

---@param key string
---@param value SettingsValue
function Settings.set(key, value)
    local self = varMap[key]
    if not self then Log.Error('Attempting to set nonexistent setting <%s>', key) end
    self.value = value
end

setmetatable(Settings, { __index = function(_t, k) return Settings.get(k) end })

return Settings
