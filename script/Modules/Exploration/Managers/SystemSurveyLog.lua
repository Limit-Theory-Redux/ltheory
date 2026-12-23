--- Per-system exploration & resource survey log.
---
--- Automatically records what the player has discovered in each star system:
---   * Resources obtained or surveyed (ores mined/prospected, gas scooped,
---     solar/radiation plasma collected, salvage recovered)
---   * Stations & outposts observed in the system (name, archetype, owner)
---   * Factions observed controlling stations or space in the system
---
--- Persisted in `SaveGame.lua` and displayed on the Galaxy Map system card.

local Items = require("Shared.Registries.Items")

---@class (exact) SystemResourceEntry
---@field itemId integer
---@field kind string "ore"|"gas"|"solar"|"salvage"|"rift"
---@field count integer total units obtained (0 if surveyed only)
---@field firstSeen number simTime

---@class (exact) SystemStationEntry
---@field key string
---@field name string
---@field archetype string|nil
---@field faction string|nil
---@field hideout boolean|nil

---@class (exact) SystemAnomalyEntry
---@field key string
---@field destId integer|nil
---@field destName string
---@field destHostility string|nil
---@field firstSeen number simTime

---@class (exact) SystemSalvageSiteEntry
---@field key string
---@field siteId integer|nil
---@field name string
---@field archetype string|nil
---@field archetypeLabel string|nil
---@field tier integer
---@field cleared boolean
---@field firstSeen number simTime

---@class (exact) SystemSurveySaleRecord
---@field paidBase integer highest baseCredits already paid by this faction
---@field lastSoldAt number simTime of the most recent submission

---@class (exact) SystemSurveyRecord
---@field visited boolean
---@field firstVisited number
---@field resources table<integer, SystemResourceEntry>
---@field stations table<string, SystemStationEntry>
---@field factions table<string, boolean>
---@field anomalies table<string, SystemAnomalyEntry>
---@field salvageSites table<string, SystemSalvageSiteEntry>
---@field soldTo table<string, SystemSurveySaleRecord|number> factionId -> sale watermark record (or legacy simTime)

---@class (exact) SystemSurveyAppraisal
---@field systemId integer
---@field baseCredits integer
---@field totalBaseCredits integer
---@field paidBaseCredits integer
---@field isUpdate boolean
---@field credits integer
---@field jumps integer
---@field distanceMult number
---@field rivalryMult number
---@field rivalryReason string
---@field alreadySold boolean
---@field standing number
---@field merit integer
---@field resourceCount integer
---@field stationCount integer
---@field anomalyCount integer
---@field salvageSiteCount integer

---@alias SystemSurveySave table<integer, SystemSurveyRecord>

---@class (exact) SystemSurveyLog
---@field systems table<integer, SystemSurveyRecord>
---@field version integer
local SystemSurveyLog = {
    systems = {},
    version = 0,
}

---@type BountyBoard|false|nil
local cachedBountyBoard
---@type Factions|nil
local cachedFactions
---@type Polities|false|nil
local cachedPolities

---@return BountyBoard|nil
local function getBountyBoard()
    if cachedBountyBoard == nil then
        local ok, mod = pcall(require, "Modules.Economy.Managers.BountyBoard")
        cachedBountyBoard = (ok and mod) or false
    end
    return cachedBountyBoard or nil
end

---@return Factions
local function getFactions()
    if not cachedFactions then
        cachedFactions = require("Modules.NPC.Factions")
    end
    return cachedFactions
end

---@return Polities|nil
local function getPolities()
    if cachedPolities == nil then
        local ok, mod = pcall(require, "Modules.NPC.Polities")
        cachedPolities = (ok and mod) or false
    end
    return cachedPolities or nil
end

---@type { item: ItemDefinition, kind: string, count: integer }[]
local EMPTY_RESOURCES = {}
---@type SystemStationEntry[]
local EMPTY_STATIONS = {}
---@type string[]
local EMPTY_FACTIONS = {}
---@type SystemAnomalyEntry[]
local EMPTY_ANOMALIES = {}
---@type SystemSalvageSiteEntry[]
local EMPTY_SALVAGE_SITES = {}

local dossierCacheVersion = -1
---@type table<integer, { resources?: { item: ItemDefinition, kind: string, count: integer }[], stations?: SystemStationEntry[], factions?: string[], anomalies?: SystemAnomalyEntry[], salvageSites?: SystemSalvageSiteEntry[] }>
local dossierCache = {}

---@param self SystemSurveyLog
local function bumpVersion(self)
    self.version = (self.version or 0) + 1
end

---@param self SystemSurveyLog
---@param systemId integer
---@return { resources?: { item: ItemDefinition, kind: string, count: integer }[], stations?: SystemStationEntry[], factions?: string[], anomalies?: SystemAnomalyEntry[], salvageSites?: SystemSalvageSiteEntry[] }
local function getDossierCache(self, systemId)
    if dossierCacheVersion ~= self.version then
        dossierCache = {}
        dossierCacheVersion = self.version
    end
    local entry = dossierCache[systemId]
    if not entry then
        entry = {}
        dossierCache[systemId] = entry
    end
    return entry
end

---@param a { item: ItemDefinition, kind: string, count: integer }
---@param b { item: ItemDefinition, kind: string, count: integer }
---@return boolean
local function cmpResource(a, b)
    if a.kind ~= b.kind then return a.kind < b.kind end
    return (a.item.displayName or "") < (b.item.displayName or "")
end

---@param a SystemStationEntry
---@param b SystemStationEntry
---@return boolean
local function cmpStation(a, b)
    return (a.name or "") < (b.name or "")
end

---@param a SystemAnomalyEntry
---@param b SystemAnomalyEntry
---@return boolean
local function cmpAnomaly(a, b)
    return (a.destName or "") < (b.destName or "")
end

---@param a SystemSalvageSiteEntry
---@param b SystemSalvageSiteEntry
---@return boolean
local function cmpSalvageSite(a, b)
    return (a.name or "") < (b.name or "")
end

function SystemSurveyLog:reset()
    self.systems = {}
    bumpVersion(self)
end

---@param systemId integer
---@param simTime number|nil
---@return SystemSurveyRecord
function SystemSurveyLog:ensure(systemId, simTime)
    local id = systemId or 1
    local rec = self.systems[id]
    if not rec then
        rec = {
            visited = false,
            firstVisited = simTime or 0,
            resources = {},
            stations = {},
            factions = {},
            anomalies = {},
            salvageSites = {},
            soldTo = {},
        }
        self.systems[id] = rec
    else
        rec.anomalies = rec.anomalies or {}
        rec.salvageSites = rec.salvageSites or {}
        rec.soldTo = rec.soldTo or {}
    end
    return rec
end

---@param systemId integer
---@return SystemSurveyRecord|nil
function SystemSurveyLog:get(systemId)
    return systemId and self.systems[systemId] or nil
end

--- Mark a system as visited and record its visible stations and factions.
---@param game Meridian
function SystemSurveyLog:recordSystemVisit(game)
    if not game then return end
    local sysId = game.currentSystemId or 1
    local rec = self:ensure(sysId, game.simTime or 0)
    rec.visited = true
    local places = game.npcs and game.npcs.places
    for _, dock in ipairs(places and places.docks or {}) do
        if dock.key and (not dock.hideout or (game.revealedHideouts and game.revealedHideouts[dock.key])) then
            local station = dock.entity
            local archetype = station and station.stationArchetype or (dock.outpost and "outpost") or nil
            rec.stations[dock.key] = {
                key = dock.key,
                name = dock.label or "Station",
                archetype = archetype,
                faction = dock.faction,
                hideout = dock.hideout and true or nil,
            }
            if dock.faction then
                rec.factions[dock.faction] = true
            end
        end
    end
    bumpVersion(self)
    local okCb, ContractBoard = pcall(require, "Modules.Economy.Managers.ContractBoard")
    if okCb and ContractBoard and ContractBoard.onSystemSurveyed then
        ContractBoard:onSystemSurveyed(game, sysId)
    end
end

--- Record a discovered or cleared salvage site in `systemId`.
---@param systemId integer
---@param site { key?: string, id?: integer, name?: string, archetype?: string, archetypeLabel?: string, tier?: integer, cleared?: boolean, transient?: boolean }
---@param game Meridian|nil
---@return boolean isNew
function SystemSurveyLog:recordSalvageSite(systemId, site, game)
    if not systemId or not site or site.transient then return false end
    local rec = self:ensure(systemId, game and game.simTime or 0)
    rec.visited = true
    local key = tostring(site.key or (tostring(systemId) .. ":" .. tostring(site.id or site.name or "salvage")))
    local existing = rec.salvageSites[key]
    local isNew = (existing == nil)
    rec.salvageSites[key] = {
        key = key,
        siteId = site.id or (existing and existing.siteId) or nil,
        name = site.name or (existing and existing.name) or "Salvage Site",
        archetype = site.archetype or (existing and existing.archetype) or nil,
        archetypeLabel = site.archetypeLabel or (existing and existing.archetypeLabel) or nil,
        tier = site.tier or (existing and existing.tier) or 1,
        cleared = (site.cleared == true) or (existing ~= nil and existing.cleared == true) or false,
        firstSeen = (existing and existing.firstSeen) or (game and game.simTime or 0),
    }
    bumpVersion(self)
    local okCb, ContractBoard = pcall(require, "Modules.Economy.Managers.ContractBoard")
    if okCb and ContractBoard and ContractBoard.onSystemSurveyed then
        ContractBoard:onSystemSurveyed(game, systemId)
    end
    return isNew
end

--- Record a discovered unstable anomaly in `systemId`.
---@param systemId integer
---@param anom { key?: string, destId?: integer, destName?: string, destHostilityName?: string }
---@param game Meridian|nil
---@return boolean isNew
function SystemSurveyLog:recordAnomaly(systemId, anom, game)
    if not systemId or not anom then return false end
    local rec = self:ensure(systemId, game and game.simTime or 0)
    rec.visited = true
    local key = tostring(anom.key or (tostring(systemId) .. ":" .. tostring(anom.destId or anom.destName or "anom")))
    local isNew = (rec.anomalies[key] == nil)
    rec.anomalies[key] = {
        key = key,
        destId = anom.destId,
        destName = anom.destName or "Unknown",
        destHostility = anom.destHostilityName,
        firstSeen = (rec.anomalies[key] and rec.anomalies[key].firstSeen) or (game and game.simTime or 0),
    }
    bumpVersion(self)
    local okCb, ContractBoard = pcall(require, "Modules.Economy.Managers.ContractBoard")
    if okCb and ContractBoard and ContractBoard.onSystemSurveyed then
        ContractBoard:onSystemSurveyed(game, systemId)
    end
    return isNew
end

--- Record a resource obtained or surveyed in `systemId`.
--- Notifies the player log the first time a resource is logged in this system.
---@param systemId integer
---@param itemId integer
---@param kind string "ore"|"gas"|"solar"|"salvage"|"rift"
---@param units integer|nil
---@param game Meridian|nil
---@return boolean isNew
function SystemSurveyLog:recordResource(systemId, itemId, kind, units, game)
    if not systemId or not itemId then return false end
    local rec = self:ensure(systemId, game and game.simTime or 0)
    rec.visited = true
    local existing = rec.resources[itemId]
    local isNew = (existing == nil)
    if not existing then
        existing = {
            itemId = itemId,
            kind = kind or "ore",
            count = 0,
            firstSeen = game and game.simTime or 0,
        }
        rec.resources[itemId] = existing
    end
    if units and units > 0 then
        existing.count = existing.count + math.floor(units)
        if kind == "gas" or kind == "solar" or kind == "salvage" then
            require("Modules.Progression.Academy"):note(kind, units)
        end
    end
    bumpVersion(self)
    if isNew and game and game.notify then
        local def = Items:getDefinition(itemId)
        local sys = game.galaxy and game.galaxy.systems and game.galaxy.systems[systemId]
        if def then
            game:notify(string.format("Survey log: [%s] recorded in %s.",
                def.displayName, sys and sys.name or "this system"), { 0.45, 0.88, 0.92 })
        end
    end
    local okCb, ContractBoard = pcall(require, "Modules.Economy.Managers.ContractBoard")
    if okCb and ContractBoard and ContractBoard.onSystemSurveyed then
        ContractBoard:onSystemSurveyed(game, systemId)
    end
    return isNew
end

--- Sorted list of resources logged in `systemId` (cached per version; treat as read-only).
---@param systemId integer
---@return { item: ItemDefinition, kind: string, count: integer }[]
function SystemSurveyLog:resourcesIn(systemId)
    local rec = self.systems[systemId]
    if not rec then return EMPTY_RESOURCES end
    local cache = getDossierCache(self, systemId)
    if cache.resources then return cache.resources end
    ---@type { item: ItemDefinition, kind: string, count: integer }[]
    local out = {}
    for itemId, entry in pairs(rec.resources) do
        local def = Items:getDefinition(itemId)
        if def then
            out[#out + 1] = { item = def, kind = entry.kind or "ore", count = entry.count or 0 }
        end
    end
    table.sort(out, cmpResource)
    cache.resources = out
    return out
end

--- Sorted list of known stations in `systemId` (cached per version; treat as read-only).
---@param systemId integer
---@return SystemStationEntry[]
function SystemSurveyLog:stationsIn(systemId)
    local rec = self.systems[systemId]
    if not rec then return EMPTY_STATIONS end
    local cache = getDossierCache(self, systemId)
    if cache.stations then return cache.stations end
    ---@type SystemStationEntry[]
    local out = {}
    for _, st in pairs(rec.stations) do
        out[#out + 1] = st
    end
    table.sort(out, cmpStation)
    cache.stations = out
    return out
end

--- Sorted list of observed faction ids in `systemId` (cached per version; treat as read-only).
---@param systemId integer
---@return string[]
function SystemSurveyLog:factionsIn(systemId)
    local rec = self.systems[systemId]
    if not rec then return EMPTY_FACTIONS end
    local cache = getDossierCache(self, systemId)
    if cache.factions then return cache.factions end
    ---@type string[]
    local out = {}
    for fid in pairs(rec.factions) do
        out[#out + 1] = fid
    end
    table.sort(out)
    cache.factions = out
    return out
end

--- Sorted list of scanned anomalies in `systemId` (cached per version; treat as read-only).
---@param systemId integer
---@return SystemAnomalyEntry[]
function SystemSurveyLog:anomaliesIn(systemId)
    local rec = self.systems[systemId]
    if not rec or not rec.anomalies then return EMPTY_ANOMALIES end
    local cache = getDossierCache(self, systemId)
    if cache.anomalies then return cache.anomalies end
    ---@type SystemAnomalyEntry[]
    local out = {}
    for _, a in pairs(rec.anomalies) do
        out[#out + 1] = a
    end
    table.sort(out, cmpAnomaly)
    cache.anomalies = out
    return out
end

--- Sorted list of discovered salvage sites in `systemId` (cached per version; treat as read-only).
---@param systemId integer
---@return SystemSalvageSiteEntry[]
function SystemSurveyLog:salvageSitesIn(systemId)
    local rec = self.systems[systemId]
    if not rec or not rec.salvageSites then return EMPTY_SALVAGE_SITES end
    local cache = getDossierCache(self, systemId)
    if cache.salvageSites then return cache.salvageSites end
    ---@type SystemSalvageSiteEntry[]
    local out = {}
    for _, s in pairs(rec.salvageSites) do
        out[#out + 1] = s
    end
    table.sort(out, cmpSalvageSite)
    cache.salvageSites = out
    return out
end

local function cartoCfg()
    local c = Config and Config.game and Config.game.contracts
    return (c and c.survey and c.survey.cartographics) or {
        baseVisit = 100,
        perResource = 550,
        perStation = 75,
        perAnomaly = 1200,
        perSalvageSite = 750,
        perJumpBonus = 0.12,
        maxJumpBonus = 1.20,
        rivalBonus = 0.45,
        hostileBonus = 0.20,
        standingPerSale = 0.02,
        meritPerSale = 2,
    }
end

--- Compute total cumulative base telemetry credits and discovery counts for a system record.
---@param rec SystemSurveyRecord
---@return integer totalBaseCredits, integer resCount, integer stCount, integer anomCount, integer salvageCount
local function computeBaseTelemetry(rec)
    local cc = cartoCfg()
    ---@type integer
    local resCount = 0
    ---@type integer
    local stCount = 0
    ---@type integer
    local anomCount = 0
    ---@type integer
    local salvageCount = 0
    for _ in pairs(rec.resources or {}) do resCount = resCount + 1 end
    for _ in pairs(rec.stations or {}) do stCount = stCount + 1 end
    for _ in pairs(rec.anomalies or {}) do anomCount = anomCount + 1 end
    for _ in pairs(rec.salvageSites or {}) do salvageCount = salvageCount + 1 end

    local totalBase = (cc.baseVisit or 100)
        + resCount * (cc.perResource or 550)
        + stCount * (cc.perStation or 75)
        + anomCount * (cc.perAnomaly or 1200)
        + salvageCount * (cc.perSalvageSite or 750)
    return math.floor(totalBase), resCount, stCount, anomCount, salvageCount
end

---@param rec SystemSurveyRecord|nil
---@param factionId string|nil
---@param totalBase integer|nil
---@return integer
local function getPaidBase(rec, factionId, totalBase)
    if not rec or not factionId or not rec.soldTo then return 0 end
    local entry = rec.soldTo[factionId]
    if type(entry) == "table" then
        return math.max(0, math.floor(entry.paidBase or 0))
    elseif type(entry) == "number" then
        return totalBase or computeBaseTelemetry(rec)
    end
    return 0
end

--- Cumulative standing earned up to `baseCredits`, capped at the single-sale maximum.
---@param baseCredits integer
---@param maxStanding number
---@param fullBase integer
---@return number
local function earnedStanding(baseCredits, maxStanding, fullBase)
    if baseCredits <= 0 or maxStanding <= 0 then return 0 end
    if fullBase <= 0 then return maxStanding end
    return maxStanding * math.min(1.0, baseCredits / fullBase)
end

--- Cumulative merit earned up to `baseCredits`, capped at the single-sale maximum.
---@param baseCredits integer
---@param maxMerit integer
---@param fullBase integer
---@return integer
local function earnedMerit(baseCredits, maxMerit, fullBase)
    if baseCredits <= 0 or maxMerit <= 0 then return 0 end
    if fullBase <= 0 then return maxMerit end
    return math.floor(maxMerit * math.min(1.0, baseCredits / fullBase) + 1e-9)
end

--- Whether `systemId`'s current survey data has no unpaid delta for `factionId`.
---@param systemId integer
---@param factionId string|nil
---@return boolean
function SystemSurveyLog:isSoldTo(systemId, factionId)
    if not systemId or not factionId then return false end
    local rec = self.systems[systemId]
    if not rec or not rec.soldTo or rec.soldTo[factionId] == nil then
        return false
    end
    local totalBase = computeBaseTelemetry(rec)
    return getPaidBase(rec, factionId, totalBase) >= totalBase
end

--- Advance `systemId`'s paid telemetry watermark for `factionId`.
---@param systemId integer
---@param factionId string
---@param simTime number|nil
---@param paidBase integer|nil
function SystemSurveyLog:markSoldTo(systemId, factionId, simTime, paidBase)
    if not systemId or not factionId then return end
    local rec = self:ensure(systemId, simTime)
    local totalBase = computeBaseTelemetry(rec)
    local prevPaid = getPaidBase(rec, factionId, totalBase)
    local targetPaid = paidBase ~= nil and math.floor(paidBase) or totalBase
    rec.soldTo[factionId] = {
        paidBase = math.max(prevPaid, targetPaid),
        lastSoldAt = simTime or 0,
    }
    bumpVersion(self)
end

--- Compute the faction-specific cartographic payout for a visited system's unpaid telemetry delta.
---@param game Meridian|nil
---@param systemId integer
---@param buyerFaction string|nil
---@return SystemSurveyAppraisal|nil
function SystemSurveyLog:appraisal(game, systemId, buyerFaction)
    local rec = self.systems[systemId]
    if not rec or not rec.visited then return nil end
    local cc = cartoCfg()
    local totalBase, resCount, stCount, anomCount, salvageCount = computeBaseTelemetry(rec)
    local paidBase = getPaidBase(rec, buyerFaction, totalBase)
    local unpaidBase = math.max(0, totalBase - paidBase)

    local jumps = 0
    if game and game.galaxy and game.currentSystemId and game.currentSystemId ~= systemId then
        local BountyBoard = getBountyBoard()
        if BountyBoard and BountyBoard.jumpsBetween then
            jumps = BountyBoard.jumpsBetween(game.galaxy, game.currentSystemId, systemId) or 1
        end
    end
    local distanceMult = 1.0 + math.min(cc.maxJumpBonus or 1.20, jumps * (cc.perJumpBonus or 0.12))

    local rivalryMult = 1.0
    local rivalryReason = jumps == 0 and "Local sector" or "Frontier intel"
    local Factions = getFactions()
    local Polities = getPolities()
    local owner = (Polities and Polities.ownerOf) and Polities:ownerOf(systemId) or nil
    local ownerId = owner and owner.id or nil
    local sysHostility = (Polities and Polities.hostilityOf) and Polities:hostilityOf(systemId) or 0

    local hasRival = false
    if buyerFaction then
        if ownerId and ownerId ~= buyerFaction then
            if Factions.isHostile(buyerFaction, ownerId) or (Factions.isLawful(buyerFaction) and Factions.isLawful(ownerId)) then
                hasRival = true
            end
        end
        if not hasRival then
            for fid in pairs(rec.factions or {}) do
                if fid ~= buyerFaction and Factions.isHostile(buyerFaction, fid) then
                    hasRival = true
                    break
                end
            end
        end
    end

    if hasRival then
        rivalryMult = rivalryMult + (cc.rivalBonus or 0.45)
        rivalryReason = "Rival territory"
    end
    if (sysHostility or 0) >= 3 then
        rivalryMult = rivalryMult + (cc.hostileBonus or 0.20)
        rivalryReason = hasRival and "Rival hostile sector" or "Hostile frontier"
    end

    local alreadySold = buyerFaction ~= nil and unpaidBase <= 0
    local credits = 0
    if unpaidBase > 0 then
        local rawCredits = math.floor((unpaidBase * distanceMult * rivalryMult) / 50 + 0.5) * 50
        credits = math.max(50, rawCredits)
    end
    local maxStanding = cc.standingPerSale or 0.02
    local maxMerit = math.floor(cc.meritPerSale or 2)
    local fullBase = math.floor((cc.baseVisit or 100) + (cc.perResource or 550))
    local standingDelta = alreadySold and 0
        or math.max(0, earnedStanding(totalBase, maxStanding, fullBase) - earnedStanding(paidBase, maxStanding, fullBase))
    local meritDelta = alreadySold and 0
        or math.max(0, earnedMerit(totalBase, maxMerit, fullBase) - earnedMerit(paidBase, maxMerit, fullBase))
    ---@type SystemSurveyAppraisal
    local result = {
        systemId = systemId,
        baseCredits = unpaidBase,
        totalBaseCredits = totalBase,
        paidBaseCredits = paidBase,
        isUpdate = paidBase > 0 and not alreadySold,
        credits = credits,
        jumps = jumps,
        distanceMult = distanceMult,
        rivalryMult = rivalryMult,
        rivalryReason = rivalryReason,
        alreadySold = alreadySold,
        standing = standingDelta,
        merit = meritDelta,
        resourceCount = resCount,
        stationCount = stCount,
        anomalyCount = anomCount,
        salvageSiteCount = salvageCount,
    }
    return result
end

--- Sell a single system's unpaid survey delta to `buyerFaction`. Blocks when no unpaid delta remains.
---@param game Meridian|nil
---@param systemId integer
---@param buyerFaction string|nil
---@return boolean ok, SystemSurveyAppraisal|string resultOrReason
function SystemSurveyLog:sellTo(game, systemId, buyerFaction)
    if not buyerFaction or buyerFaction == "" then
        return false, "no buying faction here"
    end
    local info = self:appraisal(game, systemId, buyerFaction)
    if not info then
        return false, "system has not been surveyed"
    end
    if info.alreadySold or info.credits <= 0 then
        return false, "already submitted to this faction"
    end
    self:markSoldTo(systemId, buyerFaction, game and game.simTime or 0, info.totalBaseCredits)
    require("Modules.Economy.Managers.PlayerWallet"):add(info.credits, "Cartographic survey data")
    if info.standing > 0 then
        require("Modules.NPC.Reputation"):modify(buyerFaction, info.standing)
    end
    if info.merit > 0 then
        require("Modules.NPC.FactionRanks"):addMerit(buyerFaction, info.merit)
    end
    local okProf, ProfessionTracks = pcall(require, "Modules.Progression.ProfessionTracks")
    if okProf and ProfessionTracks and ProfessionTracks.addXp then
        ProfessionTracks:addXp("explorer", math.max(10, math.floor(info.credits / 150)), game)
    end
    return true, info
end

--- Sell all unsubmitted visited systems to `buyerFaction` in bulk.
---@param game Meridian|nil
---@param buyerFaction string|nil
---@return integer count, integer totalCredits, number totalStanding
function SystemSurveyLog:sellAllTo(game, buyerFaction)
    if not buyerFaction or buyerFaction == "" then return 0, 0, 0 end
    ---@type integer[]
    local ids = {}
    for sysId, rec in pairs(self.systems) do
        if rec.visited and not self:isSoldTo(sysId, buyerFaction) then
            ids[#ids + 1] = sysId
        end
    end
    table.sort(ids)
    local count, totalCredits, totalStanding = 0, 0, 0
    for _, sysId in ipairs(ids) do
        local ok, info = self:sellTo(game, sysId, buyerFaction)
        if ok and type(info) == "table" then
            count = count + 1
            totalCredits = totalCredits + (info.credits or 0)
            totalStanding = totalStanding + (info.standing or 0)
        end
    end
    return count, totalCredits, totalStanding
end

---@return SystemSurveySave
function SystemSurveyLog:snapshot()
    ---@type SystemSurveySave
    local out = {}
    for sysId, rec in pairs(self.systems) do
        ---@type table<integer, SystemResourceEntry>
        local res = {}
        ---@type table<string, SystemStationEntry>
        local sts = {}
        ---@type table<string, boolean>
        local facs = {}
        ---@type table<string, SystemAnomalyEntry>
        local anoms = {}
        ---@type table<string, SystemSalvageSiteEntry>
        local salv = {}
        ---@type table<string, SystemSurveySaleRecord>
        local sold = {}
        for itemId, e in pairs(rec.resources) do
            res[itemId] = { itemId = e.itemId, kind = e.kind, count = e.count, firstSeen = e.firstSeen }
        end
        for k, s in pairs(rec.stations) do
            sts[k] = { key = s.key, name = s.name, archetype = s.archetype, faction = s.faction, hideout = s.hideout }
        end
        for fid in pairs(rec.factions) do
            facs[fid] = true
        end
        for k, a in pairs(rec.anomalies or {}) do
            anoms[k] = {
                key = a.key, destId = a.destId, destName = a.destName,
                destHostility = a.destHostility, firstSeen = a.firstSeen,
            }
        end
        for k, s in pairs(rec.salvageSites or {}) do
            salv[k] = {
                key = s.key, siteId = s.siteId, name = s.name, archetype = s.archetype,
                archetypeLabel = s.archetypeLabel, tier = s.tier, cleared = s.cleared == true,
                firstSeen = s.firstSeen,
            }
        end
        local totalBase = computeBaseTelemetry(rec)
        for fid, entry in pairs(rec.soldTo or {}) do
            if type(entry) == "table" then
                sold[fid] = {
                    paidBase = math.max(0, math.floor(entry.paidBase or 0)),
                    lastSoldAt = entry.lastSoldAt or 0,
                }
            elseif type(entry) == "number" then
                sold[fid] = {
                    paidBase = totalBase,
                    lastSoldAt = entry,
                }
            end
        end
        out[sysId] = {
            visited = rec.visited,
            firstVisited = rec.firstVisited,
            resources = res,
            stations = sts,
            factions = facs,
            anomalies = anoms,
            salvageSites = salv,
            soldTo = sold,
        }
    end
    return out
end

---@param v integer|string|nil
---@return integer|nil
local function toOptInt(v)
    if v == nil then return nil end
    local n = tonumber(v)
    return n and math.floor(n) or nil
end

---@param data SystemSurveySave|nil
function SystemSurveyLog:restore(data)
    self.systems = {}
    bumpVersion(self)
    if type(data) ~= "table" then return end
    for sysId, rec in pairs(data) do
        local id = toOptInt(sysId)
        if id then
            ---@type table<integer, SystemResourceEntry>
            local res = {}
            ---@type table<string, SystemStationEntry>
            local sts = {}
            ---@type table<string, boolean>
            local facs = {}
            ---@type table<string, SystemAnomalyEntry>
            local anoms = {}
            ---@type table<string, SystemSalvageSiteEntry>
            local salv = {}
            ---@type table<string, SystemSurveySaleRecord>
            local sold = {}
            for itemId, e in pairs(rec.resources or {}) do
                local iid = toOptInt(itemId)
                if iid then
                    res[iid] = { itemId = e.itemId or iid, kind = e.kind or "ore", count = e.count or 0, firstSeen = e.firstSeen or 0 }
                end
            end
            for k, s in pairs(rec.stations or {}) do
                sts[k] = { key = s.key or k, name = s.name or "Station", archetype = s.archetype, faction = s.faction, hideout = s.hideout }
            end
            for fid in pairs(rec.factions or {}) do
                facs[fid] = true
            end
            for k, a in pairs(rec.anomalies or {}) do
                anoms[k] = {
                    key = a.key or k, destId = toOptInt(a.destId), destName = a.destName or "Unknown",
                    destHostility = a.destHostility, firstSeen = a.firstSeen or 0,
                }
            end
            for k, s in pairs(rec.salvageSites or {}) do
                salv[k] = {
                    key = s.key or k,
                    siteId = toOptInt(s.siteId),
                    name = s.name or "Salvage Site",
                    archetype = s.archetype,
                    archetypeLabel = s.archetypeLabel,
                    tier = toOptInt(s.tier) or 1,
                    cleared = s.cleared == true,
                    firstSeen = s.firstSeen or 0,
                }
            end
            ---@type SystemSurveyRecord
            local restoredRec = {
                visited = rec.visited == true,
                firstVisited = rec.firstVisited or 0,
                resources = res,
                stations = sts,
                factions = facs,
                anomalies = anoms,
                salvageSites = salv,
                soldTo = sold,
            }
            local totalBase = computeBaseTelemetry(restoredRec)
            for fid, entry in pairs(rec.soldTo or {}) do
                if type(entry) == "table" then
                    sold[fid] = {
                        paidBase = math.max(0, math.floor(tonumber(entry.paidBase) or 0)),
                        lastSoldAt = tonumber(entry.lastSoldAt) or 0,
                    }
                elseif type(entry) == "number" then
                    sold[fid] = {
                        paidBase = totalBase,
                        lastSoldAt = entry,
                    }
                end
            end
            self.systems[id] = restoredRec
        end
    end
end

return SystemSurveyLog
