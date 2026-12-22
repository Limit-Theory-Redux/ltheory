local Toml = require("Shared.Data.Toml")
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")

--- Loads `res/data/salvage.toml` and `res/data/zones.toml` once on first use,
--- validating item names against `items.toml` and providing hostility/security
--- tier filtering (`min_hostility`, `max_hostility`).
---@class ExplorationData
local ExplorationData = {}

---@alias SalvageWreckStyle "ship_wreck"|"derelict"|"abandoned_station"|"capital_ruin"
---@alias SalvageNamePool "wreck"|"derelict"|"station"|"capital"

---@class SalvageArchetype
---@field key string
---@field label string
---@field tier integer
---@field weight number
---@field hostilityWeightScale number
---@field minHostility integer
---@field maxHostility integer
---@field loudness number
---@field primaryScale number
---@field secondaryScale number
---@field wreckStyle SalvageWreckStyle
---@field namePool SalvageNamePool
---@field hulks integer[] { min, max }
---@field caches integer[] { min, max }
---@field charges integer[] { min, max }
---@field guardChance number
---@field guardCount integer[] { min, max }
---@field guardRoles string[]
---@field moduleChance number
---@field rareModuleChance number
---@field bpcChance number

--- One entry in a salvage hulk or cache drop table.
---@class SalvageDropEntry
---@field item string item name (items.toml)
---@field chance number 0..1 base roll probability
---@field min integer minimum units dropped
---@field max integer maximum units dropped
---@field minTier integer minimum site tier required (default 1)
---@field scaleByTier boolean multiply rolled count by tier multiplier
---@field tierChance number extra chance added per site tier

---@class SalvageConfig
---@field sitesPerSystem integer[] { min, max }
---@field detectRange number
---@field identifyRange number
---@field streamRange number
---@field salvageRange number
---@field cacheScanRange number
---@field cacheScanTime number
---@field scanInterval number
---@field guardSpawnRange number
---@field respawnAfter number[] { min, max } game seconds before a cleared site's place holds a new one
---@field battleChance number chance a strike in the border war leaves wreckage
---@field battlesPerSystem integer wreckage sites a system keeps at most
---@field battleLifetime number game seconds unvisited wreckage drifts before it is gone
---@field hulkDrops SalvageDropEntry[]
---@field cacheDrops SalvageDropEntry[]
---@field archetypes table<string, SalvageArchetype>
---@field archetypeOrder string[] the archetypes' keys, sorted
---@field modulePool string[] item names
---@field rareModulePool string[] item names

--- A kind of gas field or radiation vent. Its yields are item NAMES
--- (items.toml): look them up with Items:getByName.
---@class ZoneType
---@field name string
---@field item string|nil the main yield's item name
---@field secondary string|nil the second yield's item name
---@field color number[] { r, g, b }
---@field accent number[]|nil { r, g, b }
---@field weight number
---@field minHostility integer
---@field maxHostility integer

---@class GasZonesConfig
---@field perSystem integer[] { min, max }
---@field radius number[] { min, max }
---@field capacity integer[] { min, max }
---@field moveSpeedBonus number
---@field types ZoneType[]

---@class RadiationZonesConfig
---@field perSystem integer[] { min, max }
---@field radius number[] { min, max }
---@field coreRadius number
---@field capacity integer[] { min, max }
---@field maxYieldMult number
---@field safeHeat number
---@field shieldDrain number
---@field hullBurn number
---@field types ZoneType[]

---@class ZonesConfig
---@field detectRange number
---@field identifyRange number
---@field streamRange number
---@field scanInterval number
---@field respawnAfter number[] { min, max } game seconds before a spent zone re-forms
---@field gas GasZonesConfig
---@field radiation RadiationZonesConfig

--- A gas field or radiation vent a system has (ExplorationData.survey)
---@class SurveyedZone
---@field kind "gas"|"radiation"
---@field type ZoneType
---@field radius number
---@field coreRadius number
---@field capacity integer

---@type SalvageConfig|nil
local salvageCache = nil
---@type ZonesConfig|nil
local zonesCache = nil

--- An item's name, checked against items.toml; nil for none named.
---@param file string
---@param where string
---@param name string|nil
---@return string|nil
local function checkItem(file, where, name)
    if not name or name == "" then return nil end
    local def = Items:getByName(name)
    if not def then
        error(string.format("res/data/%s: %s names no item '%s' (see items.toml)",
            file, where, tostring(name)), 0)
    end
    return def.name
end

--- An item's name that must be there (checkItem).
---@param file string
---@param where string
---@param name string
---@return string
local function needItem(file, where, name)
    return checkItem(file, where, name) or error(string.format("res/data/%s: %s names no item", file, where), 0)
end

---@param file string
---@param where string
---@param list string[]|nil
---@return string[]
local function checkItemList(file, where, list)
    ---@type string[]
    local out = {}
    for i, name in ipairs(list or {}) do
        out[#out + 1] = checkItem(file, string.format("%s[%d]", where, i), name)
    end
    return out
end

---@type table<string, SalvageWreckStyle>
local VALID_WRECK_STYLES = {
    ship_wreck = "ship_wreck",
    derelict = "derelict",
    abandoned_station = "abandoned_station",
    capital_ruin = "capital_ruin",
}

---@type table<string, SalvageNamePool>
local VALID_NAME_POOLS = {
    wreck = "wreck",
    derelict = "derelict",
    station = "station",
    capital = "capital",
}

---@param file string
---@param where string
---@param val number|nil
---@param minVal number
---@param maxVal number|nil
---@return number
local function needNumber(file, where, val, minVal, maxVal)
    if type(val) ~= "number" or val ~= val then
        error(string.format("res/data/%s: %s must be a number", file, where), 0)
    end
    if val < minVal or (maxVal ~= nil and val > maxVal) then
        if maxVal ~= nil then
            error(string.format("res/data/%s: %s (%s) must be in [%s, %s]",
                file, where, tostring(val), tostring(minVal), tostring(maxVal)), 0)
        end
        error(string.format("res/data/%s: %s (%s) must be >= %s",
            file, where, tostring(val), tostring(minVal)), 0)
    end
    return val
end

---@generic T: string
---@param file string
---@param where string
---@param val string|nil
---@param allowed table<string, T>
---@return T
local function needEnum(file, where, val, allowed)
    local matched = type(val) == "string" and allowed[val] or nil
    if not matched then
        error(string.format("res/data/%s: %s has invalid value '%s'", file, where, tostring(val)), 0)
    end
    return matched
end

---@param file string
---@param where string
---@param list string[]|nil
---@return string[]
local function needStringList(file, where, list)
    if type(list) ~= "table" or #list == 0 then
        error(string.format("res/data/%s: %s must be a non-empty string array", file, where), 0)
    end
    ---@type string[]
    local out = {}
    for i, entry in ipairs(list) do
        if type(entry) ~= "string" or entry == "" then
            error(string.format("res/data/%s: %s[%d] must be a non-empty string", file, where, i), 0)
        end
        out[#out + 1] = entry
    end
    return out
end

--- Load and validate `res/data/salvage.toml`.
---@return SalvageConfig
function ExplorationData.salvage()
    if salvageCache then return salvageCache end
    local file = "salvage.toml"
    local raw = Toml.load(file)
    local s = (raw.settings or {}) --[[@as { sites_per_system?: integer[], detect_range?: number, identify_range?: number, stream_range?: number, salvage_range?: number, cache_scan_range?: number, cache_scan_time?: number, scan_interval?: number, guard_spawn_range?: number, respawn_after?: number[], battle_chance?: number, battles_per_system?: integer, battle_lifetime?: number }]]
    local p = (raw.pools or {}) --[[@as { modules?: string[], rare_modules?: string[] }]]

    ---@param section string
    ---@param list { item?: string, chance?: number, min?: number, max?: number, min_tier?: number, scale_by_tier?: boolean, tier_chance?: number }[]|nil
    ---@return SalvageDropEntry[]
    local function parseDrops(section, list)
        ---@type SalvageDropEntry[]
        local out = {}
        for i, d in ipairs(list or {}) do
            local where = string.format("[%s].drops[%d]", section, i)
            local itemName = needItem(file, where, d.item)
            out[#out + 1] = {
                item        = itemName,
                chance      = tonumber(d.chance) or 1.0,
                min         = math.floor(tonumber(d.min) or 1),
                max         = math.floor(tonumber(d.max) or tonumber(d.min) or 1),
                minTier     = math.floor(tonumber(d.min_tier) or 1),
                scaleByTier = d.scale_by_tier == true,
                tierChance  = tonumber(d.tier_chance) or 0,
            }
        end
        return out
    end

    local archetypes = {} ---@type table<string, SalvageArchetype>
    local archetypeOrder = {} ---@type string[]
    for key, a in pairs((raw.archetypes or {}) --[[@as table<string, { label?: string, tier?: integer, weight?: number, hostility_weight_scale?: number, min_hostility?: integer, max_hostility?: integer, loudness?: number, primary_scale?: number, secondary_scale?: number, wreck_style?: string, name_pool?: string, hulks?: integer[], caches?: integer[], charges?: integer[], guard_chance?: number, guard_count?: integer[], guard_roles?: string[], module_chance?: number, rare_module_chance?: number, bpc_chance?: number }>]]) do
        local prefix = string.format("[archetypes.%s]", key)
        local hostilityWeightScale = needNumber(file, prefix .. ".hostility_weight_scale", a.hostility_weight_scale, 0, nil)
        local loudness = needNumber(file, prefix .. ".loudness", a.loudness, 0.01, 1.0)
        local primaryScale = needNumber(file, prefix .. ".primary_scale", a.primary_scale, 0.001, nil)
        local secondaryScale = needNumber(file, prefix .. ".secondary_scale", a.secondary_scale, 0.001, nil)
        local wreckStyle = needEnum(file, prefix .. ".wreck_style", a.wreck_style, VALID_WRECK_STYLES)
        local namePool = needEnum(file, prefix .. ".name_pool", a.name_pool, VALID_NAME_POOLS)
        local guardRoles = needStringList(file, prefix .. ".guard_roles", a.guard_roles)
        local rareModuleChance = needNumber(file, prefix .. ".rare_module_chance", a.rare_module_chance, 0.0, 1.0)

        archetypeOrder[#archetypeOrder + 1] = key
        archetypes[key] = {
            key                  = key,
            label                = a.label or key,
            tier                 = a.tier or 1,
            weight               = a.weight or 1.0,
            hostilityWeightScale = hostilityWeightScale,
            minHostility         = a.min_hostility or 0,
            maxHostility         = a.max_hostility or 99,
            loudness             = loudness,
            primaryScale         = primaryScale,
            secondaryScale       = secondaryScale,
            wreckStyle           = wreckStyle,
            namePool             = namePool,
            hulks                = a.hulks or { 1, 2 },
            caches               = a.caches or { 1, 1 },
            charges              = a.charges or { 3, 5 },
            guardChance          = a.guard_chance or 0.25,
            guardCount           = a.guard_count or { 1, 2 },
            guardRoles           = guardRoles,
            moduleChance         = a.module_chance or 0.25,
            rareModuleChance     = rareModuleChance,
            bpcChance            = a.bpc_chance or 0.15,
        }
    end
    table.sort(archetypeOrder)

    salvageCache = {
        sitesPerSystem  = s.sites_per_system or { 3, 5 },
        detectRange     = s.detect_range or 3.74e7,
        identifyRange   = s.identify_range or 2.0e5,
        streamRange     = s.stream_range or 1.5e5,
        salvageRange    = s.salvage_range or 2.5,
        cacheScanRange  = s.cache_scan_range or 0.8,
        cacheScanTime   = s.cache_scan_time or 3.0,
        scanInterval    = s.scan_interval or 0.35,
        guardSpawnRange = s.guard_spawn_range or 1.2e4,
        respawnAfter    = s.respawn_after or { 3600, 7200 },
        battleChance    = s.battle_chance or 0.6,
        battlesPerSystem = s.battles_per_system or 2,
        battleLifetime  = s.battle_lifetime or 10800,
        hulkDrops       = parseDrops("hulk_drops", type(raw.hulk_drops) == "table" and (raw.hulk_drops --[[@as { drops?: { item?: string, chance?: number, min?: number, max?: number, min_tier?: number, scale_by_tier?: boolean, tier_chance?: number }[] }]]).drops or nil),
        cacheDrops      = parseDrops("cache_drops", type(raw.cache_drops) == "table" and (raw.cache_drops --[[@as { drops?: { item?: string, chance?: number, min?: number, max?: number, min_tier?: number, scale_by_tier?: boolean, tier_chance?: number }[] }]]).drops or nil),
        archetypes      = archetypes,
        archetypeOrder  = archetypeOrder,
        modulePool      = checkItemList(file, "[pools].modules", p.modules),
        rareModulePool  = checkItemList(file, "[pools].rare_modules", p.rare_modules),
    }
    return salvageCache
end

--- Load and validate `res/data/zones.toml`.
---@return ZonesConfig
function ExplorationData.zones()
    if zonesCache then return zonesCache end
    local file = "zones.toml"
    local raw = Toml.load(file)
    local s = (raw.settings or {}) --[[@as { detect_range?: number, identify_range?: number, stream_range?: number, scan_interval?: number, respawn_after?: number[] }]]
    local g = (raw.gas or {}) --[[@as { per_system?: integer[], radius?: number[], capacity?: number[], move_speed_bonus?: number, types?: { name?: string, item?: string, secondary?: string, color?: number[], accent?: number[], weight?: number, min_hostility?: integer, max_hostility?: integer }[] }]]
    local r = (raw.radiation or {}) --[[@as { per_system?: integer[], radius?: number[], core_radius?: number, capacity?: number[], max_yield_mult?: number, safe_heat?: number, shield_drain?: number, hull_burn?: number, types?: { name?: string, item?: string, secondary?: string, color?: number[], accent?: number[], weight?: number, min_hostility?: integer, max_hostility?: integer }[] }]]

    ---@param section string
    ---@param list { name?: string, item?: string, secondary?: string, color?: number[], accent?: number[], weight?: number, min_hostility?: integer, max_hostility?: integer }[]|nil the TOML's types
    ---@return ZoneType[]
    local function parseTypes(section, list)
        ---@type ZoneType[]
        local out = {}
        for i, t in ipairs(list or {}) do
            local where = string.format("[%s.types][%d]", section, i)
            out[#out + 1] = {
                name         = t.name or ("Zone " .. i),
                item         = checkItem(file, where .. ".item", t.item),
                secondary    = t.secondary and checkItem(file, where .. ".secondary", t.secondary) or nil,
                color        = t.color or { 0.5, 0.8, 1.0 },
                accent       = t.accent,
                weight       = t.weight or 1.0,
                minHostility = t.min_hostility or 0,
                maxHostility = t.max_hostility or 99,
            }
        end
        return out
    end

    zonesCache = {
        detectRange   = s.detect_range or 3.74e7,
        identifyRange = s.identify_range or 2.5e5,
        streamRange   = s.stream_range or 1.8e5,
        scanInterval  = s.scan_interval or 0.35,
        respawnAfter  = s.respawn_after or { 2400, 5400 },
        gas = {
            perSystem      = g.per_system or { 2, 4 },
            radius         = g.radius or { 1.8, 3.2 },
            capacity       = g.capacity or { 60, 140 },
            moveSpeedBonus = g.move_speed_bonus or 0.45,
            types          = parseTypes("gas", g.types),
        },
        radiation = {
            perSystem    = r.per_system or { 1, 2 },
            radius       = r.radius or { 2.4, 3.8 },
            coreRadius   = r.core_radius or 0.55,
            capacity     = r.capacity or { 35, 80 },
            maxYieldMult = r.max_yield_mult or 2.6,
            safeHeat     = r.safe_heat or 0.45,
            shieldDrain  = r.shield_drain or 14.0,
            hullBurn     = r.hull_burn or 5.0,
            types        = parseTypes("radiation", r.types),
        },
    }
    return zonesCache
end

--- Filter a list of entries with `{ minHostility, maxHostility }` for a system's
--- hostility level (0..4). Returns empty table if none qualify (so e.g. Peaceful
--- systems can legitimately have zero Pulsar anomalies).
---@generic T: ZoneType|SalvageArchetype
---@param list T[]
---@param hostility integer|nil
---@return T[]
function ExplorationData.filterByHostility(list, hostility)
    local h = tonumber(hostility) or 0
    ---@type (ZoneType|SalvageArchetype)[]
    local out = {}
    if not list then return out end
    for i = 1, #list do
        local entry = list[i]
        local minH = entry.minHostility or 0
        local maxH = entry.maxHostility or 99
        if h >= minH and h <= maxH then
            out[#out + 1] = entry
        end
    end
    return out
end

--- What gas fields and radiation vents a star system has, from its seed
--- alone: the same answer whether or not the system is loaded, so crews and
--- planners elsewhere know what is there (ResourceZones places them).
---@param seed GameSeed the system's seed
---@param systemId integer
---@param hostility integer
---@return SurveyedZone[]
function ExplorationData.survey(seed, systemId, hostility)
    local c = ExplorationData.zones()
    -- A uint64 seed stays cdata through + and *, which RNG.Create takes
    local rng = RNG.Create(seed + 441299 + systemId * 6133 + 77)
    ---@param list ZoneType[]
    ---@return ZoneType
    local function pick(list)
        local total = 0
        for _, entry in ipairs(list) do total = total + (entry.weight or 1) end
        local roll = rng:getUniform() * total
        for _, entry in ipairs(list) do
            roll = roll - (entry.weight or 1)
            if roll <= 0 then return entry end
        end
        return list[#list]
    end
    local out = {} ---@type SurveyedZone[]
    local gasTypes = ExplorationData.filterByHostility(c.gas.types, hostility)
    if #gasTypes > 0 then
        for _ = 1, rng:getInt(c.gas.perSystem[1], c.gas.perSystem[2]) do
            local td = pick(gasTypes)
            local rad = c.gas.radius[1] + rng:getUniform() * (c.gas.radius[2] - c.gas.radius[1])
            out[#out + 1] = { kind = "gas", type = td, radius = rad, coreRadius = rad * 0.35,
                capacity = rng:getInt(c.gas.capacity[1], c.gas.capacity[2]) }
        end
    end
    local radTypes = ExplorationData.filterByHostility(c.radiation.types, hostility)
    if #radTypes > 0 then
        for _ = 1, rng:getInt(c.radiation.perSystem[1], c.radiation.perSystem[2]) do
            local td = pick(radTypes)
            local rad = c.radiation.radius[1] + rng:getUniform() * (c.radiation.radius[2] - c.radiation.radius[1])
            out[#out + 1] = { kind = "radiation", type = td, radius = rad, coreRadius = c.radiation.coreRadius,
                capacity = rng:getInt(c.radiation.capacity[1], c.radiation.capacity[2]) }
        end
    end
    return out
end

return ExplorationData
