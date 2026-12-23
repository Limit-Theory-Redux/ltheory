local EconomyComponents = require("Modules.Economy.Components")
local ProductionDefinition = require("Shared.Types.ProductionDefinition")

--- Deterministic procedural names for stations and revealed pirate hideouts.
---
--- Names are derived from a system's seed (or id) and the station's index so
--- provisional stations seeded by `GalaxyEconomy` and live stations built when
--- the player enters a system receive the same name, with no duplicates within
--- a star system.
---@class (exact) StationNames
---@field forStation fun(system: GalaxySystem|nil, index: integer, opts?: { station?: Entity|VirtualStation, role?: string, fallbackSeed?: GameSeed, used?: table<string, boolean> }|nil): string
---@field forHideout fun(system: GalaxySystem|nil, keyOrIndex?: string|integer|nil): string
local StationNames = {}

local TRADE_CORPS = {
    "Concord", "Meridian", "Vanguard", "Aegis", "Helios", "Solstice",
    "Orion", "Zenith", "Horizon", "Frontier", "Starlight", "Astral",
    "Covenant", "Trident", "Sovereign", "Halcyon", "Polaris", "Paragon",
    "Atlas", "Echelon", "Commonwealth", "Freehold",
}

local INDUSTRIAL_CORPS = {
    "Ironclad", "Crucible", "Deepcore", "Titan", "Anvil", "Kestrel",
    "Vulcan", "Redline", "Cobalt", "Stratos", "Caldera", "Aether",
    "Borealis", "Hyperion", "Monolith", "Bastion",
}

local PURPOSES = {
    trade = {
        "Trading Station", "Commerce Hub", "Exchange", "Freeport",
        "Haven", "Waystation", "Trade Post", "Concourse",
        "Terminus", "Anchorage", "Emporium", "Market", "Outpost",
    },
    refinery = {
        "Ore Refinery", "Refinery", "Smelting Works", "Processing Hub",
        "Extraction Depot", "Mineral Exchange", "Ore Terminal",
    },
    factory = {
        "Industrial Hub", "Foundry", "Fabrication Plant", "Assembly Complex",
        "Orbital Foundry", "Tech Works", "Manufacturing Ring",
    },
    hullworks = {
        "Shipyard", "Hullworks", "Orbital Works", "Fleet Yard",
        "Spacedock", "Naval Yard", "Keelworks",
    },
}

local HIDEOUT_PREFIXES = {
    "Blackwater", "Corsair's", "Cinder", "Rusthook", "Wreckers'",
    "Bloodmoon", "Hollow", "Ashen", "Viper's", "Smugglers'",
    "Redjack", "Driftwood", "Deadman's", "Ironfang", "Outlaw's",
    "Shattered",
}

local HIDEOUT_SUFFIXES = {
    "Den", "Roost", "Haven", "Anchorage", "Reach", "Refuge",
    "Cove", "Hold", "Shadowport", "Bazaar", "Spire",
}

--- Deterministic 31-bit hash of a string (safe for numbers, uint64_t cdata, nil).
---@param str string
---@return integer
local function hash31(str)
    local h = 2166136261
    for i = 1, #str do
        h = (h * 16777619 + str:byte(i)) % 2147483647
    end
    if h == 0 then h = 1 end
    return h
end

--- Inspect a station entity's Production component (if any) to determine its
--- primary economic role.
---@param station Entity|VirtualStation|nil
---@return string|nil
local function detectRole(station)
    if not station or not station.get then return nil end
    local prod = station:get(EconomyComponents.Production)
    if not prod or not prod.lines then return nil end
    local hasRefinery, hasFactory = false, false
    local Class = ProductionDefinition.Class
    for _, line in ipairs(prod.lines) do
        local cls = line.recipe and line.recipe.class
        if cls == Class.Hullworks then
            return "hullworks"
        elseif cls == Class.Factory then
            hasFactory = true
        elseif cls == Class.Refinery then
            hasRefinery = true
        end
    end
    if hasFactory then return "factory" end
    if hasRefinery then return "refinery" end
    return "trade"
end

---@param system GalaxySystem|nil
---@param index integer
---@param role string
---@param attempt integer
---@param fallbackSeed GameSeed|nil
---@return string
local function generateCandidate(system, index, role, attempt, fallbackSeed)
    local sysKey = system and (tostring(system.seed or system.id or system.name or 1))
        or tostring(fallbackSeed or 1)
    local rng = RNG.Create(hash31(sysKey .. ":" .. tostring(index) .. ":" .. tostring(attempt)))

    local purposes = PURPOSES[role] or PURPOSES.trade
    local purpose = purposes[rng:getInt(1, #purposes)]

    local sysName = system and system.name
    -- ~30% chance to name after the star system (higher for station 1 so the
    -- primary hub often carries the system's name, e.g. "Vega Exchange").
    local useSystemName = sysName and sysName ~= ""
        and ((index == 1 and attempt == 0 and rng:getUniform() < 0.45)
            or rng:getUniform() < 0.25)

    if useSystemName then
        return sysName .. " " .. purpose
    end

    local corps = (role == "refinery" or role == "factory" or role == "hullworks")
        and (rng:getUniform() < 0.7 and INDUSTRIAL_CORPS or TRADE_CORPS)
        or TRADE_CORPS
    local corp = corps[rng:getInt(1, #corps)]
    return corp .. " " .. purpose
end

--- Deterministic procedural name for station `index` in `system`.
--- Guarantees uniqueness across indices `1..index` within the same system.
---@param system GalaxySystem|nil GalaxySystem { id, name, seed }
---@param index integer 1-based station index in the system
---@param opts { station?: Entity|VirtualStation, role?: string, fallbackSeed?: GameSeed, used?: table<string, boolean> }|nil { station = StationEntity, role = string, fallbackSeed = GameSeed }
---@return string
function StationNames.forStation(system, index, opts)
    opts = opts or {}
    index = math.max(1, tonumber(index) or 1)

    -- Avoid colliding with earlier station names in the same system
    local used = opts.used
    if not used then
        used = {}
        local roles = { "trade", "refinery", "factory", "hullworks" }
        for prev = 1, index - 1 do
            for _, r in ipairs(roles) do
                used[generateCandidate(system, prev, r, 0, opts.fallbackSeed)] = true
            end
        end
    end

    local role = opts.role or detectRole(opts.station)
    if not role then
        -- Fallback role distribution when no station entity is available
        local rHash = hash31((system and tostring(system.seed or system.id) or tostring(opts.fallbackSeed or 1))
            .. ":role:" .. tostring(index))
        local mod = rHash % 10
        if mod < 5 then role = "trade"
        elseif mod < 8 then role = "refinery"
        elseif mod < 9 then role = "factory"
        else role = "hullworks" end
    end

    -- Keep index 1 trade-flavoured ~50% of the time unless it's a hullworks,
    -- so every system tends to have a recognisable trade/commerce hub.
    if index == 1 and role ~= "hullworks" then
        local h = hash31((system and tostring(system.seed or system.id) or "1") .. ":hub")
        if h % 2 == 0 then role = "trade" end
    end

    for attempt = 0, 8 do
        local candidate = generateCandidate(system, index, role, attempt, opts.fallbackSeed)
        if not used[candidate] then
            if opts.used then opts.used[candidate] = true end
            return candidate
        end
    end
    local fallback = generateCandidate(system, index, role, 9, opts.fallbackSeed)
    if opts.used then opts.used[fallback] = true end
    return fallback
end

--- Deterministic evocative name for a revealed pirate hideout.
---@param system GalaxySystem|nil GalaxySystem
---@param keyOrIndex string|integer|nil
---@return string
function StationNames.forHideout(system, keyOrIndex)
    local sysKey = system and tostring(system.seed or system.id or system.name or 1) or "1"
    local rng = RNG.Create(hash31("hideout:" .. sysKey .. ":" .. tostring(keyOrIndex or 1)))
    local prefix = HIDEOUT_PREFIXES[rng:getInt(1, #HIDEOUT_PREFIXES)]
    local suffix = HIDEOUT_SUFFIXES[rng:getInt(1, #HIDEOUT_SUFFIXES)]
    return prefix .. " " .. suffix
end

return StationNames
