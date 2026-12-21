--- Switchable post-processing looks (Config.render.looks).
--- Applying a look restores all overridden fields in Config.render.postFx
--- to their defaults and writes the chosen look's overrides in place.
local Looks = {}

-- Player-controlled settings that no look may overwrite
local PLAYER_FIELDS = {
    postFx = {
        ["tonemap.exposure"] = true,
        ["bloom.enable"]     = true,
        ["fxaa.enable"]      = true,
        ["film.enable"]      = true,
    },
}

---@type { [1]: table<string, TableVal>, [2]: string, [3]: TableVal }[]|nil
local defaults = nil
---@type string|nil
local current = nil

---@param section string
---@param config table<string, TableVal>
---@param values table<string, TableVal>
---@param fn fun(config: table<string, TableVal>, key: string, value: TableVal, path: string)
---@param prefix string?
local function eachField(section, config, values, fn, prefix)
    for key, value in pairs(values) do
        local path = prefix and (prefix .. "." .. key) or key
        local own = config[key]
        if own == nil then
            Log.Warn("Looks: %s.%s is not in the config, skipped", section, path)
        elseif PLAYER_FIELDS[section] and PLAYER_FIELDS[section][path] then
            Log.Warn("Looks: %s.%s is a player setting, skipped", section, path)
        elseif type(value) == "table" and (value --[[@as table<TableKey, TableVal>]])[1] == nil and type(own) == "table" then
            eachField(section, own --[[@as table<string, TableVal>]], value --[[@as table<string, TableVal>]], fn, path)
        else
            fn(config, key, value, path)
        end
    end
end

---@param look table<string, table<string, TableVal>>
---@param fn fun(config: table<string, TableVal>, key: string, value: TableVal, path: string)
local function eachLookField(look, fn)
    local renderCfg = Config.render --[[@as table<string, TableVal>]]
    for section, values in pairs(look) do
        local config = renderCfg[section]
        if type(config) == "table" then
            eachField(section, config --[[@as table<string, TableVal>]], values, fn)
        end
    end
end

---@return { [1]: table<string, TableVal>, [2]: string, [3]: TableVal }[]
local function readDefaults()
    ---@type { [1]: table<string, TableVal>, [2]: string, [3]: TableVal }[]
    local list = {}
    ---@type table<table<string, TableVal>, table<string, boolean>>
    local seen = {}
    local presets = Config.render.looks.presets --[[@as table<string, table<string, table<string, TableVal>>>]]
    for _, look in pairs(presets) do
        eachLookField(look, function(config, key)
            seen[config] = seen[config] or {}
            if not seen[config][key] then
                seen[config][key] = true
                list[#list + 1] = { config, key, config[key] }
            end
        end)
    end
    defaults = list
    return list
end

--- Apply a named look (Enums.Looks value) onto Config.render.postFx.
---@param name string|nil
function Looks.apply(name)
    local cfg = Config.render.looks
    local presets = cfg.presets --[[@as table<string, table<string, table<string, TableVal>>>]]
    if not name or not presets[name] then
        if name ~= nil then
            Log.Warn("Looks: no look '%s', using '%s'", tostring(name), cfg.default)
        end
        name = cfg.default
    end
    local defs = defaults or readDefaults()
    for _, d in ipairs(defs) do
        d[1][d[2]] = d[3]
    end
    eachLookField(presets[name], function(config, key, value)
        config[key] = value
    end)
    if name ~= current then
        Log.Info("Looks: %s", name)
    end
    current = name
end

---@return string
function Looks.current()
    return current or Config.render.looks.default
end

---@param name string
---@return string
function Looks.name(name)
    return Config.render.looks.names[name] or tostring(name)
end

---@param name string|nil
---@return integer
function Looks.index(name)
    for i, n in ipairs(Config.render.looks.order) do
        if n == name then return i end
    end
    return 1
end

---@param name string|nil
---@return string
function Looks.next(name)
    local order = Config.render.looks.order
    return order[Looks.index(name) % #order + 1]
end

return Looks
