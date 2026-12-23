local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")

--- Loads `res/data/salvage.toml` and `res/data/zones.toml` once on first use,
--- validating item names against `items.toml` and providing hostility/security
--- tier filtering (`min_hostility`, `max_hostility`).
---@class (exact) ExplorationData
---@field salvage fun(): SalvageConfig
---@field zones fun(): ZonesConfig
---@field filterByHostility fun<T>(list: T[], hostility?: integer|nil): T[]
---@field survey fun(seed: GameSeed, systemId: integer, hostility: integer): SurveyedZone[]
local ExplorationData = {}

---@alias SalvageWreckStyle "ship_wreck"|"derelict"|"abandoned_station"|"capital_ruin"
---@alias SalvageNamePool "wreck"|"derelict"|"station"|"capital"

---@class (exact) SalvageArchetype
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
---@class (exact) SalvageDropEntry
---@field item string item name (items.toml)
---@field chance number 0..1 base roll probability
---@field min integer minimum units dropped
---@field max integer maximum units dropped
---@field minTier integer minimum site tier required (default 1)
---@field scaleByTier boolean multiply rolled count by tier multiplier
---@field tierChance number extra chance added per site tier

---@class (exact) SalvageConfig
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
---@class (exact) ZoneType
---@field name string
---@field item string|nil the main yield's item name
---@field secondary string|nil the second yield's item name
---@field color number[] { r, g, b }
---@field accent number[]|nil { r, g, b }
---@field weight number
---@field minHostility integer
---@field maxHostility integer
---@field names string[]|nil proper names, in place of a number
---@field capacity integer[]|nil { min, max }, in place of its kind's own
---@field bounty number a rift: credits for closing it, before what is left in it
---@field relics number a rift: the chance, 0..1, of each thing a closed one leaves behind

---@class (exact) GasZonesConfig
---@field perSystem integer[] { min, max }
---@field radius number[] { min, max }
---@field capacity integer[] { min, max }
---@field moveSpeedBonus number
---@field types ZoneType[]

---@class (exact) RadiationZonesConfig
---@field perSystem integer[] { min, max }
---@field radius number[] { min, max }
---@field coreRadius number
---@field capacity integer[] { min, max }
---@field maxYieldMult number
---@field safeHeat number
---@field shieldDrain number
---@field hullBurn number
---@field types ZoneType[]

---@class (exact) RiftZonesConfig
---@field perSystem integer[] { min, max }
---@field extraFrom integer one more from this hostility up
---@field radius number[] { min, max }: how close a harrow reaches from
---@field clearance number how far from any planet one opens
---@field lifetime number[] { min, max } game seconds before one closes by itself
---@field depthYield number what raking at the tear itself adds, as a share of the edge's yield
---@field wakeShare number the share of its crust that, raked at the edge in one go, would wake it
---@field settleAfter number seconds after the last rake before it calms
---@field settleTime number seconds it takes to calm all the way
---@field closeTime number seconds a calm one takes to close (twice as long on the brink)
---@field closePay number credits for each unit left in one that is closed
---@field openHull number share of the hull lost inside one as it opens
---@field crumble number share of the raw remnant aboard lost each minute at the bottom of a gravity well
---@field spectrometerReach number how many times further a spectrometer charts one from
---@field types ZoneType[]

---@class (exact) ZonesConfig
---@field detectRange number
---@field identifyRange number
---@field streamRange number
---@field scanInterval number
---@field respawnAfter number[] { min, max } game seconds before a spent zone re-forms
---@field gas GasZonesConfig
---@field radiation RadiationZonesConfig
---@field rift RiftZonesConfig

--- A gas field or radiation vent a system has (ExplorationData.survey)
---@class (exact) SurveyedZone
---@field kind ZoneKind
---@field type ZoneType
---@field radius number
---@field coreRadius number
---@field capacity integer

---@type SalvageConfig|nil
local salvageCache = nil
---@type ZonesConfig|nil
local zonesCache = nil

--- An item's name as it is shown, checked against items.toml; nil for none
--- named.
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
    return def.displayName
end

--- An item's name that must be there (checkItem).
---@param file string
---@param where string
---@param name string|nil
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
    local raw = Fields.of(Toml.load(file), file)
    local s = raw:optSub("settings")
    local p = raw:optSub("pools")

    ---@param section string
    ---@param sec Fields|nil
    ---@return SalvageDropEntry[]
    local function parseDrops(section, sec)
        ---@type SalvageDropEntry[]
        local out = {}
        local list = sec and sec:optSubList("drops", section .. ".drops") or nil
        for i, d in ipairs(list or {}) do
            local where = string.format("[%s].drops[%d]", section, i)
            local itemName = needItem(file, where, d:optStr("item"))
            local minVal = d:optNum("min") or 1
            local maxVal = d:optNum("max") or minVal
            out[#out + 1] = {
                item        = itemName,
                chance      = d:optNum("chance") or 1.0,
                min         = math.floor(minVal),
                max         = math.floor(maxVal),
                minTier     = math.floor(d:optNum("min_tier") or 1),
                scaleByTier = d:optBool("scale_by_tier") == true,
                tierChance  = d:optNum("tier_chance") or 0,
            }
        end
        return out
    end

    local archetypes = {} ---@type table<string, SalvageArchetype>
    local archetypeOrder = {} ---@type string[]
    for key, a in pairs(raw:optSubMap("archetypes") or {}) do
        local prefix = string.format("[archetypes.%s]", key)
        local hostilityWeightScale = needNumber(file, prefix .. ".hostility_weight_scale", a:optNum("hostility_weight_scale"), 0, nil)
        local loudness = needNumber(file, prefix .. ".loudness", a:optNum("loudness"), 0.01, 1.0)
        local primaryScale = needNumber(file, prefix .. ".primary_scale", a:optNum("primary_scale"), 0.001, nil)
        local secondaryScale = needNumber(file, prefix .. ".secondary_scale", a:optNum("secondary_scale"), 0.001, nil)
        local wreckStyle = needEnum(file, prefix .. ".wreck_style", a:optStr("wreck_style"), VALID_WRECK_STYLES)
        local namePool = needEnum(file, prefix .. ".name_pool", a:optStr("name_pool"), VALID_NAME_POOLS)
        local guardRoles = needStringList(file, prefix .. ".guard_roles", a:optStrList("guard_roles"))
        local rareModuleChance = needNumber(file, prefix .. ".rare_module_chance", a:optNum("rare_module_chance"), 0.0, 1.0)

        archetypeOrder[#archetypeOrder + 1] = key
        archetypes[key] = {
            key                  = key,
            label                = a:optStr("label") or key,
            tier                 = a:optInt("tier") or 1,
            weight               = a:optNum("weight") or 1.0,
            hostilityWeightScale = hostilityWeightScale,
            minHostility         = a:optInt("min_hostility") or 0,
            maxHostility         = a:optInt("max_hostility") or 99,
            loudness             = loudness,
            primaryScale         = primaryScale,
            secondaryScale       = secondaryScale,
            wreckStyle           = wreckStyle,
            namePool             = namePool,
            hulks                = a:optIntList("hulks") or { 1, 2 },
            caches               = a:optIntList("caches") or { 1, 1 },
            charges              = a:optIntList("charges") or { 3, 5 },
            guardChance          = a:optNum("guard_chance") or 0.25,
            guardCount           = a:optIntList("guard_count") or { 1, 2 },
            guardRoles           = guardRoles,
            moduleChance         = a:optNum("module_chance") or 0.25,
            rareModuleChance     = rareModuleChance,
            bpcChance            = a:optNum("bpc_chance") or 0.15,
        }
    end
    table.sort(archetypeOrder)

    salvageCache = {
        sitesPerSystem   = (s and s:optIntList("sites_per_system")) or { 3, 5 },
        detectRange      = (s and s:optNum("detect_range")) or 3.74e7,
        identifyRange    = (s and s:optNum("identify_range")) or 2.0e5,
        streamRange      = (s and s:optNum("stream_range")) or 1.5e5,
        salvageRange     = (s and s:optNum("salvage_range")) or 2.5,
        cacheScanRange   = (s and s:optNum("cache_scan_range")) or 0.8,
        cacheScanTime    = (s and s:optNum("cache_scan_time")) or 3.0,
        scanInterval     = (s and s:optNum("scan_interval")) or 0.35,
        guardSpawnRange  = (s and s:optNum("guard_spawn_range")) or 1.2e4,
        respawnAfter     = (s and s:optNumList("respawn_after")) or { 3600, 7200 },
        battleChance     = (s and s:optNum("battle_chance")) or 0.6,
        battlesPerSystem = (s and s:optInt("battles_per_system")) or 2,
        battleLifetime   = (s and s:optNum("battle_lifetime")) or 10800,
        hulkDrops        = parseDrops("hulk_drops", raw:optSub("hulk_drops")),
        cacheDrops       = parseDrops("cache_drops", raw:optSub("cache_drops")),
        archetypes       = archetypes,
        archetypeOrder   = archetypeOrder,
        modulePool       = checkItemList(file, "[pools].modules", p and p:optStrList("modules") or nil),
        rareModulePool   = checkItemList(file, "[pools].rare_modules", p and p:optStrList("rare_modules") or nil),
    }
    return salvageCache
end

--- Load and validate `res/data/zones.toml`.
---@return ZonesConfig
function ExplorationData.zones()
    if zonesCache then return zonesCache end
    local file = "zones.toml"
    local raw = Fields.of(Toml.load(file), file)
    local s = raw:optSub("settings")
    local g = raw:optSub("gas")
    local r = raw:optSub("radiation")
    local rift = raw:optSub("rift")

    ---@param section string
    ---@param sec Fields|nil
    ---@return ZoneType[]
    local function parseTypes(section, sec)
        ---@type ZoneType[]
        local out = {}
        local list = sec and sec:optSubList("types", section .. ".types") or nil
        for i, t in ipairs(list or {}) do
            local where = string.format("[%s.types][%d]", section, i)
            local secondary = t:optRawStr("secondary")
            out[#out + 1] = {
                name         = t:optStr("name") or ("Zone " .. i),
                item         = checkItem(file, where .. ".item", t:optRawStr("item")),
                secondary    = secondary and checkItem(file, where .. ".secondary", secondary) or nil,
                color        = t:optNumList("color") or { 0.5, 0.8, 1.0 },
                accent       = t:optNumList("accent"),
                weight       = t:optNum("weight") or 1.0,
                minHostility = t:optInt("min_hostility") or 0,
                maxHostility = t:optInt("max_hostility") or 99,
                names        = t:optStrList("names"),
                capacity     = t:optIntList("capacity"),
                bounty       = t:optNum("bounty") or 0,
                relics       = t:optNum("relics") or 0,
            }
        end
        return out
    end

    zonesCache = {
        detectRange   = (s and s:optNum("detect_range")) or 3.74e7,
        identifyRange = (s and s:optNum("identify_range")) or 2.5e5,
        streamRange   = (s and s:optNum("stream_range")) or 1.8e5,
        scanInterval  = (s and s:optNum("scan_interval")) or 0.35,
        respawnAfter  = (s and s:optNumList("respawn_after")) or { 2400, 5400 },
        gas = {
            perSystem      = (g and g:optIntList("per_system")) or { 2, 4 },
            radius         = (g and g:optNumList("radius")) or { 1.8, 3.2 },
            capacity       = (g and g:optIntList("capacity")) or { 60, 140 },
            moveSpeedBonus = (g and g:optNum("move_speed_bonus")) or 0.45,
            types          = parseTypes("gas", g),
        },
        radiation = {
            perSystem    = (r and r:optIntList("per_system")) or { 1, 2 },
            radius       = (r and r:optNumList("radius")) or { 2.4, 3.8 },
            coreRadius   = (r and r:optNum("core_radius")) or 0.55,
            capacity     = (r and r:optIntList("capacity")) or { 35, 80 },
            maxYieldMult = (r and r:optNum("max_yield_mult")) or 2.6,
            safeHeat     = (r and r:optNum("safe_heat")) or 0.45,
            shieldDrain  = (r and r:optNum("shield_drain")) or 14.0,
            hullBurn     = (r and r:optNum("hull_burn")) or 5.0,
            types        = parseTypes("radiation", r),
        },
        rift = {
            perSystem   = (rift and rift:optIntList("per_system")) or { 1, 2 },
            extraFrom   = (rift and rift:optInt("extra_from")) or 3,
            radius      = (rift and rift:optNumList("radius")) or { 2.0, 3.6 },
            clearance   = (rift and rift:optNum("clearance")) or 1.5e6,
            lifetime    = (rift and rift:optNumList("lifetime")) or { 5400, 10800 },
            depthYield  = (rift and rift:optNum("depth_yield")) or 1.5,
            wakeShare   = (rift and rift:optNum("wake_share")) or 1.1,
            settleAfter = (rift and rift:optNum("settle_after")) or 6,
            settleTime  = (rift and rift:optNum("settle_time")) or 240,
            closeTime   = (rift and rift:optNum("close_time")) or 12,
            closePay    = (rift and rift:optNum("close_pay")) or 260,
            openHull    = (rift and rift:optNum("open_hull")) or 0.35,
            crumble     = (rift and rift:optNum("crumble")) or 0.15,
            spectrometerReach = (rift and rift:optNum("spectrometer_reach")) or 5,
            types       = parseTypes("rift", rift),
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

--- What gas fields, radiation vents and rifts a star system has, from its seed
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
    local riftTypes = ExplorationData.filterByHostility(c.rift.types, hostility)
    if #riftTypes > 0 then
        local n = rng:getInt(c.rift.perSystem[1], c.rift.perSystem[2]) + (hostility >= c.rift.extraFrom and 1 or 0)
        for _ = 1, n do
            local td = pick(riftTypes)
            local cap = td.capacity or { 8, 16 }
            out[#out + 1] = { kind = "rift", type = td, coreRadius = 0.3, capacity = rng:getInt(cap[1], cap[2]),
                radius = c.rift.radius[1] + rng:getUniform() * (c.rift.radius[2] - c.rift.radius[1]) }
        end
    end
    return out
end

return ExplorationData
