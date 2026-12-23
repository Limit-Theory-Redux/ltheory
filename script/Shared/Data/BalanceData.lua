local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")

--- Loads gameplay balance tables from `res/data/npcs.toml` and
--- `res/data/missions.toml` for `Config.game` (hostility tiers, NPC roles,
--- bounties, and station contracts).
---@class (exact) BalanceData
---@field npcs fun(): NpcBalanceData
---@field missions fun(): MissionBalanceData
local BalanceData = {}

---@class (exact) NpcAvoidanceConfig
---@field bodyMargin number
---@field stationMargin number
---@field minClearance number

---@class (exact) NpcHostilityConfig
---@field homeLevel? integer
---@field levels table<integer, NpcHostilityLevel>

---@class (exact) NpcConfig
---@field roles table<string, NpcRoleStats>
---@field replenishInterval? number
---@field spawnSpread? number
---@field wreckTime? number
---@field warp? NpcWarpConfig
---@field avoidance? NpcAvoidanceConfig

---@class (exact) NpcBalanceData
---@field hostility NpcHostilityConfig
---@field npc NpcConfig

---@class (exact) MissionBalanceData
---@field bounties BountyBoardConfig
---@field contracts ContractBoardConfig

---@type NpcBalanceData|nil
local npcsCache = nil
---@type MissionBalanceData|nil
local missionsCache = nil

--- Convert a TOML table with numeric string keys ("0", "1", ...) into a
--- Lua table with integer keys ([0], [1], ...).
---@generic V
---@param tbl table<string, V>|nil
---@return table<integer, V>
local function intKeyMap(tbl)
    local out = {}
    if tbl then
        for k, v in pairs(tbl) do
            local n = tonumber(k)
            if n ~= nil then
                out[math.floor(n)] = v
            end
        end
    end
    return out
end

---@param f Fields
---@return NpcHostilityLevel
local function parseHostilityLevel(f)
    return {
        name = f:optStr("name"),
        description = f:optRawStr("description"),
        color = f:optNumList("color"),
        npcs = f:optIntMap("npcs"),
    }
end

---@param f Fields
---@return NpcRoleStats
local function parseNpcRole(f)
    local escortsSub = f:optSub("escorts")
    ---@type NpcRoleEscortSpec|nil
    local escorts = nil
    if escortsSub then
        escorts = {
            min = escortsSub:int("min", 0),
            max = escortsSub:int("max", 0),
            role = escortsSub:str("role"),
        }
    end
    return {
        faction = f:optStr("faction"),
        sizeClass = f:optStr("sizeClass"),
        maxHealth = f:optNum("maxHealth"),
        maxShield = f:optNum("maxShield"),
        shieldRegen = f:optNum("shieldRegen"),
        armor = f:optNum("armor"),
        archetype = f:optStr("archetype"),
        offenseTier = f:optInt("offenseTier"),
        hull = f:optInt("hull"),
        sensor = f:optNum("sensor"),
        maxSpeed = f:optNum("maxSpeed"),
        accel = f:optNum("accel"),
        turnRate = f:optNum("turnRate"),
        escorts = escorts,
        stops = f:optStr("stops"),
        armed = f:optBool("armed"),
        gunship = f:optBool("gunship"),
        job = f:optStr("job"),
        cargo = f:optInt("cargo"),
        cargoCapacity = f:optInt("cargoCapacity"),
        label = f:optStr("label"),
        weapon = f:optStr("weapon"),
        flee = f:optStrList("flee"),
        fleeFrom = f:optStrList("fleeFrom"),
        engage = f:optStrList("engage"),
        bounty = f:optNum("bounty"),
        range = f:optNum("range"),
        detectRange = f:optNum("detectRange"),
        leash = f:optNum("leash"),
        fireRange = f:optNum("fireRange"),
        orbitRange = f:optNum("orbitRange"),
        fleeRange = f:optNum("fleeRange"),
        speed = f:optNum("speed"),
        drag = f:optNum("drag"),
        patrol = f:optBool("patrol"),
        patrolRange = f:optNum("patrolRange"),
        mine = f:optBool("mine"),
        trade = f:optBool("trade"),
        work = f:optBool("work"),
        pirate = f:optBool("pirate"),
        security = f:optBool("security"),
        scale = f:optNum("scale"),
        thrusterScale = f:optNum("thrusterScale"),
        color = f:optNumList("color"),
        fleeThreshold = f:optNum("fleeThreshold"),
        aggroRange = f:optNum("aggroRange"),
        pursueRange = f:optNum("pursueRange"),
        idleMin = f:optNum("idleMin"),
        idleMax = f:optNum("idleMax"),
        dockTime = f:optNum("dockTime"),
    }
end

---@param f Fields
---@return BountyTierConfig
local function parseBountyTier(f)
    return {
        name = f:str("name"),
        role = f:optStr("role"),
        escorts = f:optInt("escorts"),
        escortRoles = f:optStrList("escortRoles"),
        escortRole = f:optStr("escortRole"),
        credits = f:int("credits", 0),
        standing = f:num("standing"),
        commendations = f:int("commendations", 0),
        xp = f:optInt("xp"),
        prize = f:optNum("prize"),
        weaponShare = f:optNum("weaponShare"),
        sizeClass = f:optStr("sizeClass"),
        armor = f:optNum("armor"),
        offenseTier = f:optNum("offenseTier"),
        flee = f:optNum("flee"),
        scale = f:optNum("scale"),
        health = f:optNum("health"),
        shield = f:optNum("shield"),
    }
end

---@param f Fields
---@return ContractTierConfig
local function parseContractTier(f)
    return {
        name = f:optStr("name"),
        minHostility = f:optInt("minHostility"),
        minRank = f:optInt("minRank"),
        rankAccessMinRank = f:optInt("rankAccessMinRank"),
        rankAccessMinHostility = f:optInt("rankAccessMinHostility"),
        creditMult = f:optNum("creditMult"),
        standing = f:optNum("standing"),
        meritBonus = f:optInt("meritBonus"),
        xp = f:optInt("xp"),
        deadlineMult = f:optNum("deadlineMult"),
        packageMult = f:optNum("packageMult"),
        procureUnitMult = f:optNum("procureUnitMult"),
        miningUnitMult = f:optNum("miningUnitMult"),
        miningPreferRare = f:optBool("miningPreferRare"),
        smuggleUnitMult = f:optNum("smuggleUnitMult"),
        scanCadenceMult = f:optNum("scanCadenceMult"),
        scanRangeMult = f:optNum("scanRangeMult"),
        courierInterceptorChance = f:optNum("courierInterceptorChance"),
        courierInterceptorRoles = f:optStrList("courierInterceptorRoles"),
        salvageMinSiteTier = f:optInt("salvageMinSiteTier"),
        salvageCycleMult = f:optNum("salvageCycleMult"),
        salvageDefenders = f:optInt("salvageDefenders"),
        salvageDefenderRoles = f:optStrList("salvageDefenderRoles"),
        surveySystems = f:optIntList("surveySystems"),
        surveyMinHostility = f:optInt("surveyMinHostility"),
        surveyMinJumps = f:optInt("surveyMinJumps"),
        surveyMinScans = f:optInt("surveyMinScans"),
        markHullMult = f:optNum("markHullMult"),
        markShieldMult = f:optNum("markShieldMult"),
        markArmor = f:optInt("markArmor"),
        markScale = f:optNum("markScale"),
        markOffenseTier = f:optInt("markOffenseTier"),
        markEscortStatMult = f:optNum("markEscortStatMult"),
        raidMarkRole = f:optStr("raidMarkRole"),
        hitMarkRole = f:optStr("hitMarkRole"),
        raidEscortRoles = f:optStrList("raidEscortRoles"),
        hitEscortRoles = f:optStrList("hitEscortRoles"),
        traderHealthMult = f:optNum("traderHealthMult"),
        escortWaves = f:optIntList("escortWaves"),
        escortWave1 = f:optStrList("escortWave1"),
        escortWaveMid = f:optStrList("escortWaveMid"),
        escortBoss = f:optStr("escortBoss"),
        escortBossScale = f:optNum("escortBossScale"),
        escortBossGuards = f:optStrList("escortBossGuards"),
        suppressWaves = f:optIntList("suppressWaves"),
        suppressRoles = f:optStrList("suppressRoles"),
    }
end

---@return NpcBalanceData
function BalanceData.npcs()
    if npcsCache then return npcsCache end
    local raw = Fields.of(Toml.load("npcs.toml"), "npcs.toml")

    local hostilitySub = raw:optSub("hostility")
    ---@type table<string, NpcHostilityLevel>
    local rawLevels = {}
    if hostilitySub then
        local levelSubs = hostilitySub:optSubMap("levels")
        if levelSubs then
            for k, lf in pairs(levelSubs) do
                rawLevels[k] = parseHostilityLevel(lf)
            end
        end
    end
    ---@type NpcHostilityConfig
    local hostility = {
        homeLevel = hostilitySub and hostilitySub:optInt("homeLevel") or nil,
        levels = intKeyMap(rawLevels),
    }

    local npcSub = raw:optSub("npc")
    ---@type table<string, NpcRoleStats>
    local roles = {}
    ---@type NpcWarpConfig|nil
    local warp = nil
    ---@type NpcAvoidanceConfig|nil
    local avoidance = nil
    if npcSub then
        local roleSubs = npcSub:optSubMap("roles")
        if roleSubs then
            for roleName, rf in pairs(roleSubs) do
                roles[roleName] = parseNpcRole(rf)
            end
        end
        local warpSub = npcSub:optSub("warp")
        if warpSub then
            warp = {
                minDistance = warpSub:num("minDistance"),
                dropOut = warpSub:num("dropOut"),
                brakeRate = warpSub:num("brakeRate"),
                rampRate = warpSub:num("rampRate"),
            }
        end
        local avoidSub = npcSub:optSub("avoidance")
        if avoidSub then
            avoidance = {
                bodyMargin = avoidSub:num("bodyMargin"),
                stationMargin = avoidSub:num("stationMargin"),
                minClearance = avoidSub:num("minClearance"),
            }
        end
    end
    ---@type NpcConfig
    local npc = {
        roles = roles,
        replenishInterval = npcSub and npcSub:optNum("replenishInterval") or nil,
        spawnSpread = npcSub and npcSub:optNum("spawnSpread") or nil,
        wreckTime = npcSub and npcSub:optNum("wreckTime") or nil,
        warp = warp,
        avoidance = avoidance,
    }

    npcsCache = {
        hostility = hostility,
        npc = npc,
    }
    return npcsCache
end

---@return MissionBalanceData
function BalanceData.missions()
    if missionsCache then return missionsCache end
    local raw = Fields.of(Toml.load("missions.toml"), "missions.toml")

    local b = raw:sub("bounties")
    local bTime = b:sub("time")
    local bWander = b:sub("wander")
    local bRevenge = b:sub("revenge")
    local bRevengeInterval = bRevenge:sub("interval")
    local bTiersByHostilityRaw = b:optSub("tiersByHostility")
    ---@type table<string, integer[]>
    local tiersByHostilityStr = {}
    if bTiersByHostilityRaw then
        for k in pairs(bTiersByHostilityRaw.entry) do
            tiersByHostilityStr[k] = bTiersByHostilityRaw:intList(k)
        end
    end
    ---@type BountyTierConfig[]
    local bTiers = {}
    for _, tf in ipairs(b:optSubList("tiers", "bounties.tiers") or {}) do
        bTiers[#bTiers + 1] = parseBountyTier(tf)
    end
    ---@type BountyBoardConfig
    local bounties = {
        maxOffers = b:int("maxOffers", 0),
        maxContracts = b:int("maxContracts", 0),
        refillDelay = b:num("refillDelay", 0),
        refresh = b:optNum("refresh", 0),
        chaseBonus = b:num("chaseBonus", 0),
        range = b:int("range", 0),
        postRange = b:int("postRange", 0),
        postHereChance = b:num("postHereChance", 0),
        warnAt = b:num("warnAt", 0),
        nemesisPostChance = b:num("nemesisPostChance", 0),
        time = {
            base = bTime:num("base", 0),
            perTier = bTime:num("perTier", 0),
        },
        wander = {
            interval = bWander:num("interval", 0),
            chance = bWander:num("chance", 0),
        },
        requisitionPrice = b:intMap("requisitionPrice"),
        revenge = {
            minHostility = bRevenge:int("minHostility", 0),
            interval = {
                min = bRevengeInterval:num("min", 0),
                max = bRevengeInterval:num("max", 0),
            },
            distance = bRevenge:num("distance", 0),
        },
        tiersByHostility = intKeyMap(tiersByHostilityStr),
        tiers = bTiers,
    }

    local c = raw:sub("contracts")
    local cCourier = c:sub("courier")
    local cCourierTime = cCourier:sub("time")
    local cProcure = c:sub("procure")
    local cMining = c:sub("mining")
    local cEscort = c:sub("escort")
    local cSuppress = c:optSub("suppress")
    local cSalvage = c:sub("salvage")
    local cSurvey = c:optSub("survey")
    ---@type ContractTierConfig[]|nil
    local cTiers = nil
    local cTierSubs = c:optSubList("tiers", "contracts.tiers")
    if cTierSubs then
        cTiers = {}
        for _, tf in ipairs(cTierSubs) do
            cTiers[#cTiers + 1] = parseContractTier(tf)
        end
    end
    ---@type ContractBoardConfig
    local contracts = {
        offersPerStation = c:int("offersPerStation", 0),
        refillDelay = c:num("refillDelay", 0),
        refresh = c:num("refresh", 0),
        maxActive = c:int("maxActive", 0),
        range = c:int("range", 0),
        standing = c:num("standing", 0),
        weights = c:numMap("weights"),
        courier = {
            packages = cCourier:intList("packages"),
            base = cCourier:num("base", 0),
            perJump = cCourier:num("perJump", 0),
            perTonne = cCourier:num("perTonne", 0),
            collateral = cCourier:num("collateral", 0),
            time = {
                base = cCourierTime:num("base", 0),
                perJump = cCourierTime:num("perJump", 0),
            },
        },
        procure = {
            value = cProcure:numList("value"),
            premium = cProcure:numList("premium"),
            time = cProcure:numList("time"),
            rebuildPremium = cProcure:numList("rebuildPremium"),
        },
        mining = {
            units = cMining:intList("units"),
            localPremium = cMining:numList("localPremium"),
            rarePremium = cMining:numList("rarePremium"),
            time = cMining:numList("time"),
        },
        escort = {
            base = cEscort:num("base", 0),
            perAmbush = cEscort:num("perAmbush", 0),
            hostilityBonus = cEscort:optNum("hostilityBonus", 0),
            ambushes = cEscort:intList("ambushes"),
            pirates = cEscort:intList("pirates"),
            traderHealth = cEscort:num("traderHealth", 0),
            cruiseSpeed = cEscort:num("cruiseSpeed", 0),
            maxDistance = cEscort:num("maxDistance", 0),
            leash = cEscort:num("leash", 0),
            leashSeconds = cEscort:num("leashSeconds", 0),
            time = cEscort:num("time", 0),
        },
        suppress = cSuppress and {
            minHostility = cSuppress:optInt("minHostility", 0),
            base = cSuppress:num("base", 0),
            perWave = cSuppress:num("perWave", 0),
            waves = cSuppress:intList("waves"),
            hostilityBonus = cSuppress:optNum("hostilityBonus", 0),
            time = cSuppress:num("time", 0),
            roleBonus = cSuppress:optNumMap("roleBonus"),
        } or nil,
        salvage = {
            base = cSalvage:num("base", 0),
            perSiteTier = cSalvage:num("perSiteTier", 0),
            cyclesPerSiteTier = cSalvage:num("cyclesPerSiteTier", 0),
            minCycles = cSalvage:num("minCycles", 0),
            time = cSalvage:num("time", 0),
        },
        survey = cSurvey and {
            systems = cSurvey:intList("systems"),
            base = cSurvey:num("base", 0),
            perSystem = cSurvey:num("perSystem", 0),
            perJump = cSurvey:num("perJump", 0),
            maxRange = cSurvey:num("maxRange", 0),
            offersPerStation = cSurvey:optInt("offersPerStation", 0),
            time = {
                base = cSurvey:sub("time"):num("base", 0),
                perSystem = cSurvey:sub("time"):num("perSystem", 0),
            },
            cartographics = cSurvey:numMap("cartographics"),
        } or nil,
        xpTracks = c:optStrMap("xpTracks"),
        xpMultByKind = c:optNumMap("xpMultByKind"),
        tiers = cTiers,
    }

    missionsCache = {
        bounties = bounties,
        contracts = contracts,
    }
    return missionsCache
end

return BalanceData
