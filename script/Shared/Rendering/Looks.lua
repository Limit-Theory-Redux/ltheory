--[[
The game's looks (Config.render.looks): switching between them.

A look writes its values into the configs the renderer reads every frame (Config.render.postFx,
Config.render.spaceLight), so there is one path for the post chain's settings and switching costs nothing per
frame. Every field a look sets is read from the config before the first switch; a switch puts all of them back,
then writes the new look's. Photo mode's own look (RenderCoreSystem's `photoFx`) goes on top, as before.
]]

local Looks = {}

-- The player settings' fields (UserSettings writes them), which no look may set: section -> path -> true
local PLAYER_FIELDS = {
    postFx = { ["tonemap.exposure"] = true, ["bloom.enable"] = true, ["fxaa.enable"] = true,
        ["film.enable"] = true, ["autoExposure.localExposure.enable"] = true },
    spaceLight = { ["haze"] = true },
}

-- Fields that size render targets (the exposure meter's), set once at start, which no look may set
local FIXED_FIELDS = {
    postFx = { ["autoExposure.grid"] = true, ["autoExposure.bands"] = true },
}

-- The configs' own value of every field some look sets: { table, key, value } each
local defaults = nil
local current = nil

---Calls `fn(table, key, value, path)` for every field `values` sets in `config` (nested tables walked; a
---list is one value). Fields the config has not, or that are a player setting's, are warned about and skipped.
local function eachField(section, config, values, fn, prefix)
    for key, value in pairs(values) do
        local path = prefix and (prefix .. "." .. key) or key
        local own = config[key]
        if own == nil then
            Log.Warn("Looks: %s.%s is not in the config, skipped", section, path)
        elseif PLAYER_FIELDS[section] and PLAYER_FIELDS[section][path] then
            Log.Warn("Looks: %s.%s is a player setting, skipped", section, path)
        elseif FIXED_FIELDS[section] and FIXED_FIELDS[section][path] then
            Log.Warn("Looks: %s.%s sizes render targets, skipped", section, path)
        elseif type(value) == "table" and value[1] == nil and type(own) == "table" then
            eachField(section, own, value, fn, path)
        else
            fn(config, key, value, path)
        end
    end
end

local function eachLookField(look, fn)
    for section, values in pairs(look) do
        local config = Config.render[section]
        if type(config) == "table" then
            eachField(section, config, values, fn)
        else
            Log.Warn("Looks: no config Config.render.%s", tostring(section))
        end
    end
end

local function readDefaults()
    defaults = {}
    local seen = {}
    for _, look in pairs(Config.render.looks.presets) do
        eachLookField(look, function(config, key)
            seen[config] = seen[config] or {}
            if not seen[config][key] then
                seen[config][key] = true
                defaults[#defaults + 1] = { config, key, config[key] }
            end
        end)
    end
end

---The look `name` (an Enums.Looks value) onto the configs; an unknown one is the default look.
---@param name string|nil
function Looks.apply(name)
    local cfg = Config.render.looks
    if not cfg.presets[name] then
        if name ~= nil then Log.Warn("Looks: no look '%s', using '%s'", tostring(name), cfg.default) end
        name = cfg.default
    end
    if not defaults then readDefaults() end
    for _, d in ipairs(defaults) do d[1][d[2]] = d[3] end
    eachLookField(cfg.presets[name], function(config, key, value) config[key] = value end)
    if name ~= current then
        Log.Info("Looks: %s", name)
        -- The new look's exposure at once, not after the eye's adaptation
        if current ~= nil then require("Modules.Rendering.Managers.ExposureManager"):reset() end
    end
    current = name
end

---@return string the look on the configs (Enums.Looks), the default before any was applied
function Looks.current()
    return current or Config.render.looks.default
end

---@param name string an Enums.Looks value
---@return string the name the menus show
function Looks.name(name)
    return Config.render.looks.names[name] or tostring(name)
end

---@param name string|nil
---@return integer index of the look in `Config.render.looks.order` (1 when it is not there)
function Looks.index(name)
    for i, n in ipairs(Config.render.looks.order) do
        if n == name then return i end
    end
    return 1
end

---@param name string|nil
---@return string the look after `name` in `Config.render.looks.order`, round to the first
function Looks.next(name)
    local order = Config.render.looks.order
    return order[Looks.index(name) % #order + 1]
end

---@return string|nil the look LTHEORY_LOOK names (a short name or an Enums.Looks value), nil without one
function Looks.fromEnv()
    local env = os.getenv("LTHEORY_LOOK")
    if not env or env == "" then return nil end
    local cfg = Config.render.looks
    local name = cfg.aliases[env:lower()]
    if name then return name end
    for _, n in ipairs(cfg.order) do
        if n:lower() == env:lower() then return n end
    end
    Log.Warn("Looks: LTHEORY_LOOK=%s is no look", env)
    return nil
end

return Looks
