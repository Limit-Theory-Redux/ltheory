local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
-- The compositions name items, so the item registry has to be filled first
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")

--- What the asteroids hold, from `res/data/ores.toml`: the compositions the
--- rulesets give their belts and rings, and the fallback for a field without
--- one. Read once, on first use.
---@class (exact) OreData
---@field allowedAtHostility fun(itemId: integer|nil, hostility: integer|nil, entryMin?: integer|nil, entryMax?: integer|nil): boolean
---@field tier fun(itemId: integer|nil): string
---@field cutTime fun(itemId: integer|nil): number
---@field composition fun(key: string): OreEntry[]
---@field fallback fun(): OreEntry[]
---@field keys fun(): string[]
local OreData = {}

--- An ore a composition holds, and how often (ores.toml)
---@class (exact) OreEntry
---@field id integer the ore's item id
---@field weight number
---@field minHostility integer|nil this composition's own limit
---@field maxHostility integer|nil

---@class (exact) OreSecurityRule
---@field minHostility integer|nil
---@field maxHostility integer|nil

---@class (exact) OreTable
---@field compositions table<string, OreEntry[]>
---@field fallback OreEntry[]
---@field rarity table<integer, string> item id -> rarity tier name
---@field cutTime table<string, number> tier -> cut-time multiplier
---@field security table<integer, OreSecurityRule> by item id

local FILE = "ores.toml"
---@type OreTable|nil
local data

--- A list of `{ item, weight }` entries as `{ id, weight }`, checked.
---@param sec Fields|nil the TOML's section containing `ores`
---@param where string for errors
---@return OreEntry[]
local function resolve(sec, where)
    local list = sec and sec:optSubList("ores", where) or nil
    if not list or #list == 0 then
        error(string.format("res/data/%s: %s needs a non-empty `ores` list", FILE, where), 0)
    end
    local out = {} ---@type OreEntry[]
    for i, entry in ipairs(list) do
        local itemName = entry:optStr("item")
        local def = itemName and Items:getByName(itemName)
        if not def then
            error(string.format("res/data/%s: %s, ore %d names no item '%s' (see items.toml)",
                FILE, where, i, tostring(itemName)), 0)
        end
        local weight = entry:optNum("weight")
        if not weight or weight <= 0 then
            error(string.format("res/data/%s: %s, ore %d (%s) needs a positive weight",
                FILE, where, i, tostring(itemName)), 0)
        end
        out[#out + 1] = {
            id = def.id,
            weight = weight,
            minHostility = entry:optInt("min_hostility"),
            maxHostility = entry:optInt("max_hostility"),
        }
    end
    return out
end

---@return OreTable
local function load()
    if data then return data end
    local raw = Fields.of(Toml.load(FILE), FILE)
    ---@type OreTable
    local d = {
        compositions = {},
        fallback = resolve(raw:optSub("fallback"), "[fallback]"),
        rarity = {},
        cutTime = {},
        security = {},
    }
    data = d
    for key, comp in pairs(raw:optSubMap("composition") or {}) do
        d.compositions[key] = resolve(comp, "[composition." .. key .. "]")
    end
    -- [rarity]: tier name -> list of ore names, as itemId -> tier name
    -- (A tool may load the data without the game's config: then the tier
    -- names are not checked against it)
    local tiers = rawget(_G, "Config") and Config.game and Config.game.mining and Config.game.mining.rarity
    local raritySub = raw:optSub("rarity")
    if raritySub then
        for tier in pairs(raritySub.entry) do
            if tiers and not tiers[tier] then
                error(string.format("res/data/%s: [rarity] tier '%s' is not in Config.game.mining.rarity", FILE, tier), 0)
            end
            for i, name in ipairs(raritySub:strList(tier)) do
                local def = Items:getByName(name)
                if not def then
                    error(string.format("res/data/%s: [rarity] %s, ore %d names no item '%s' (see items.toml)",
                        FILE, tier, i, tostring(name)), 0)
                end
                if d.rarity[def.id] then
                    error(string.format("res/data/%s: [rarity] puts %s in two tiers", FILE, name), 0)
                end
                d.rarity[def.id] = tier
            end
        end
    end
    -- [cut_time]: optional tier -> cycle-time multiplier (overrides GameConfig)
    for tier, mult in pairs(raw:optNumMap("cut_time") or {}) do
        if mult > 0 then
            d.cutTime[tier] = mult
        end
    end
    -- [security]: ore name -> { min_hostility = n, max_hostility = n }
    for name, rule in pairs(raw:optSubMap("security") or {}) do
        local def = Items:getByName(name)
        if not def then
            error(string.format("res/data/%s: [security] names no item '%s' (see items.toml)", FILE, tostring(name)), 0)
        end
        d.security[def.id] = {
            minHostility = rule:optInt("min_hostility"),
            maxHostility = rule:optInt("max_hostility"),
        }
    end
    return d
end

--- Whether an ore is allowed to spawn in a star system of `hostility` (0..4).
---@param itemId integer|nil
---@param hostility integer|nil
---@param entryMin integer|nil per-composition override
---@param entryMax integer|nil per-composition override
---@return boolean
function OreData.allowedAtHostility(itemId, hostility, entryMin, entryMax)
    if hostility == nil then return true end
    local sec = itemId and load().security[itemId]
    local minH = entryMin ~= nil and entryMin or (sec and sec.minHostility) or 0
    local maxH = entryMax ~= nil and entryMax or (sec and sec.maxHostility) or 99
    return hostility >= minH and hostility <= maxH
end

--- An ore's rarity tier (ores.toml [rarity]): "common" when not listed.
---@param itemId integer|nil
---@return string
function OreData.tier(itemId)
    return itemId and load().rarity[itemId] or "common"
end

--- How long an ore takes to cut, as a multiple of the usual time
--- (Config.game.mining.rarity, by its tier).
---@param itemId integer|nil
---@return number
function OreData.cutTime(itemId)
    local d = load()
    local tier = itemId and d.rarity[itemId] or "common"
    if d.cutTime and d.cutTime[tier] then return d.cutTime[tier] end
    local tiers = rawget(_G, "Config") and Config.game and Config.game.mining and Config.game.mining.rarity or {}
    return tiers[tier] or 1.0
end

--- A composition by its key in ores.toml (a fresh copy: a ruleset may
--- keep it).
---@param key string
---@return OreEntry[]
function OreData.composition(key)
    local list = load().compositions[key]
    if not list then
        error(string.format("res/data/%s has no [composition.%s] (a ruleset asks for it)", FILE, key), 0)
    end
    local copy = {} ---@type OreEntry[]
    for i, e in ipairs(list) do
        copy[i] = { id = e.id, weight = e.weight, minHostility = e.minHostility, maxHostility = e.maxHostility }
    end
    return copy
end

--- The fallback ores, for a field with no composition.
---@return OreEntry[]
function OreData.fallback()
    return load().fallback
end

--- Every composition key, sorted (for tools).
---@return string[]
function OreData.keys()
    ---@type string[]
    local keys = {}
    for key in pairs(load().compositions) do keys[#keys + 1] = key end
    table.sort(keys)
    return keys
end

return OreData
