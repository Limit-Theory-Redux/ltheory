local Registry = require("Core.ECS.Registry")
local Items = require("Shared.Registries.Items")
local StartPrices = require("Shared.Economy.StartPrices")
local HullClasses = require("Shared.Economy.HullClasses")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")
local IntelDefs = require("Shared.Definitions.IntelDefs")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local QueryKinds = require("Shared.Query.QueryKinds")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local ThreatSystem = require("Modules.Factions.Systems.ThreatSystem")
local Atlas = require("Modules.Discovery.Managers.Atlas")
local DiscoveryThings = require("Modules.Discovery.Managers.DiscoveryThings")
local DiscoverySystem = require("Modules.Discovery.Systems.DiscoverySystem")
local WreckLogs = require("Modules.Salvage.Managers.WreckLogs")
local IntelStore = require("Modules.Intel.Managers.IntelStore")

-- Design: doc/script/intel.md

---Where intel comes from: the logs of lost ships, and what the player's ship sees. Nothing is written for
---it: each piece copies what the game recorded, as names.
---@class IntelSources
local IntelSources = {}

local function now()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

---@param faction Entity|nil
---@return string|nil
local function factionName(faction)
    faction = Registry:alive(faction)
    local data = faction and faction:get(Factions.Faction)
    return data and data:getName()
end

---What a hull of a kind costs at the start prices.
---@param kind string
---@return number
local function hullPrice(kind)
    return ShipKinds[kind] and StartPrices:of(HullClasses:itemOf(kind)) or 0
end

---The thing the player knows by name that is nearest a place.
---@param at Position
---@param but Entity|nil Left out
---@return string|nil
local function placeOf(at, but)
    local best, bestD
    for _, thing in ipairs(DiscoverySystem.things) do
        local entity = thing.entity
        if entity and entity ~= but and thing.what ~= "signal" and thing.what ~= "zone" then
            local own = DiscoveryThings.ownName(entity)
            local p = own and DiscoveryThings.shownName(entity, own) == own and DiscoveryThings.positionOf(thing)
            local d = p and p:distance(at)
            if d and (not bestD or d < bestD) then best, bestD = own, d end
        end
    end
    return best
end

-- Losses ----------------------------------------------------------------------------------------------

-- What a captain's job was, in words: with the item it carried or mined, and without.
local JOBS = {
    sale = { "selling %s", "selling" }, trade = { "trading %s", "trading" }, haul = { "hauling %s", "hauling" },
    mining = { "mining %s", "mining" }, patrol = { nil, "on patrol" }, raid = { nil, "raiding" },
    salvage = { nil, "salvaging" },
}

---@param log WreckLogComponent
---@return string|nil
local function jobOf(log)
    local words = JOBS[log.jobKind or ""]
    if not words then return nil end
    return log.jobItem and words[1] and string.format(words[1], Items:displayName(log.jobItem)) or words[2]
end

---The piece a wreck's log makes, read in passing ("log") or out of its black box ("box").
---@param wreck Entity
---@param how "log"|"box"
---@return IntelPiece|nil learned Nil without a log, or when the player knew it already
function IntelSources.fromWreck(wreck, how)
    local log = WreckLogs.of(wreck)
    if not log then return nil end
    local hull, cargo = hullPrice(log.kind), 0
    for itemId, units in pairs(log.cargo) do cargo = cargo + StartPrices:of(itemId) * units end
    local worth, decrypt = IntelDefs.Worth, IntelDefs.Decrypt
    return IntelStore:add({
        key = WreckLogs.keyOf(log), what = "loss", how = how, name = log.name, kind = log.kind,
        faction = factionName(log.faction), other = factionName(log.killerFaction),
        otherName = require("Modules.Core.Components.NameComponent").plain(log.killerName),
        job = jobOf(log), system = Atlas.here, place = placeOf(QueryKinds.positionOf(wreck)), at = log.lostAt,
        worth = math.max(worth.least, hull * worth.hulls + cargo * worth.cargo),
        fee = math.floor(math.max(decrypt.least, hull * decrypt.hull)),
        locked = WreckLogs.isLocked(wreck), story = log.history and log.history.line or nil,
    })
end

---Whether a wreck still holds a black box the player has not taken.
---@param wreck Entity
---@return boolean
function IntelSources.holdsBox(wreck)
    if not WreckLogs.hasBox(wreck) then return false end
    local piece = IntelStore:find(WreckLogs.keyOf(WreckLogs.of(wreck)))
    return piece == nil or piece.how ~= "box"
end

---Whether a wreck's log is still shut to the player: locked in its black box, and no broker has
---decrypted a box they took from it.
---@param wreck Entity
---@return boolean
function IntelSources.stillLocked(wreck)
    if not WreckLogs.isLocked(wreck) then return false end
    local piece = IntelStore:find(WreckLogs.keyOf(WreckLogs.of(wreck)))
    return piece == nil or piece.how ~= "box" or piece.locked
end

-- Sightings --------------------------------------------------------------------------------------------

---A station found that is the player's enemy: its faction is hostile to theirs, or it turns them away.
---@param station Entity
---@param ship Entity The player's
---@return IntelPiece|nil learned
function IntelSources.fromStation(station, ship)
    local faction = FactionManager:factionOf(station)
    local name = DiscoveryThings.ownName(station)
    if not faction or not name then return nil end
    if not FactionManager:isHostile(FactionManager:factionOf(ship), faction) and not Reputation:refusal(station) then
        return nil
    end
    return IntelStore:add({
        key = IntelStore.stationKey(Atlas.here, name), what = "station", how = "sighting", name = name,
        faction = factionName(faction),
        system = Atlas.here, place = placeOf(QueryKinds.positionOf(station), station), at = now(),
        worth = IntelDefs.Worth.station, fee = 0,
    })
end

---A wormhole that opened by itself, seen from near: a realm can learn from it while it is open.
---@param passing PassingWormhole
---@return IntelPiece|nil learned
function IntelSources.fromWormhole(passing)
    local names = require("Modules.Player.Managers.FarAssets")
    return IntelStore:add({
        key = "wormhole " .. passing.id, what = "wormhole", how = "sighting",
        name = string.format("Wormhole from %s to %s", names:systemName(passing.a), names:systemName(passing.b)),
        system = Atlas.here, at = now(), worth = IntelDefs.Worth.wormhole, fee = 0, passing = passing.id,
    })
end

---@class SightedShips
---@field faction Entity
---@field name string
---@field ships { kind: string, at: Position }[]

---The warships the player's ship sees (as the map does, within `DiscoveryDefs.ContactRange`), by faction, in
---the order the first of each was found.
---@param ship Entity
---@return SightedShips[]
local function warshipsSeen(ship)
    local here = QueryKinds.positionOf(ship)
    local range = DiscoveryDefs.ContactRange * DiscoverySystem.reach
    local groups, byId = {}, {}
    for _, agent in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        local entity, kind = agent.entity, ShipKinds[agent.kind]
        if kind and kind.armed and entity:isValid() then
            local at = QueryKinds.positionOf(entity)
            local faction = at and at:distance(here) <= range and FactionManager:factionOf(entity)
            if faction and not Reputation:isPlayersOwn(entity) then
                local group = byId[faction.id]
                if not group then
                    group = { faction = faction, name = factionName(faction) or "?", ships = {} }
                    byId[faction.id] = group
                    groups[#groups + 1] = group
                end
                group.ships[#group.ships + 1] = { kind = agent.kind, at = at }
            end
        end
    end
    return groups
end

---How many of a group's ships are near a place, and what their hulls cost.
---@param group SightedShips
---@param at Position
---@param range number
---@return integer count, number hulls
local function near(group, at, range)
    local count, hulls = 0, 0
    for _, other in ipairs(group.ships) do
        if other.at:distance(at) <= range then
            count, hulls = count + 1, hulls + hullPrice(other.kind)
        end
    end
    return count, hulls
end

---Keeps a sighting, or brings the one of the same ships up to date when it was not long ago.
---@param piece IntelPiece Its `key` says who; when they were seen is added to it
---@param at Position
---@return IntelPiece|nil seen Nil when the one held has been sold: the buyer knows
local function sighted(piece, at)
    piece.how, piece.at, piece.system, piece.fee = "sighting", now(), Atlas.here, 0
    piece.who, piece.place = piece.key, placeOf(at)
    for i = #IntelStore.pieces, 1, -1 do
        local held = IntelStore.pieces[i]
        if held.who == piece.who and held.system == piece.system and piece.at - held.at < IntelDefs.Sighting.renewS then
            if IntelStore:isSold(held) then return nil end
            held.at, held.place = piece.at, piece.place
            held.ships, held.worth = math.max(held.ships, piece.ships), math.max(held.worth, piece.worth)
            return held
        end
    end
    piece.key = string.format("%s@%d", piece.who, math.floor(piece.at))
    return IntelStore:add(piece)
end

---A battle between two factions' ships, where both have enough of them together and ships were attacked.
---@param a SightedShips
---@param b SightedShips
---@param range number
---@return boolean seen
local function battleOf(a, b, range)
    local least = IntelDefs.Sighting.battleMin
    if #a.ships < least or #b.ships < least or not FactionManager:isHostile(a.faction, b.faction) then return false end
    for _, ship in ipairs(a.ships) do
        local ours, oursHulls = near(a, ship.at, range)
        local theirs, theirHulls = near(b, ship.at, range)
        if ours >= least and theirs >= least and ThreatSystem:dangerAt(ship.at) >= IntelDefs.Sighting.danger then
            local first, second = a.name, b.name
            if second < first then first, second = second, first end
            sighted({ key = string.format("battle %s, %s", first, second), what = "battle",
                name = string.format("%s and %s", first, second), faction = first, other = second,
                ships = ours + theirs,
                worth = math.max(IntelDefs.Worth.least, (oursHulls + theirHulls) * IntelDefs.Worth.hulls) }, ship.at)
            return true
        end
    end
    return false
end

---A group's fleet: the most of its ships together.
---@param group SightedShips
---@param range number
local function fleetOf(group, range)
    if #group.ships < IntelDefs.Sighting.fleetMin then return end
    local most, mostHulls, at = 0, 0, nil
    for _, ship in ipairs(group.ships) do
        local count, hulls = near(group, ship.at, range)
        if count > most then most, mostHulls, at = count, hulls, ship.at end
    end
    if most < IntelDefs.Sighting.fleetMin or not at then return end
    sighted({ key = "fleet " .. group.name, what = "fleet", name = group.name, faction = group.name, ships = most,
        worth = math.max(IntelDefs.Worth.least, mostHulls * IntelDefs.Worth.hulls) }, at)
end

---Looks for battles and fleets among the ships the player's ship sees. The ships of a battle are no fleet
---besides.
---@param ship Entity The player's
function IntelSources.look(ship)
    local groups = warshipsSeen(ship)
    if #groups == 0 then return end
    local range = ScaleConfig:toGameUnits(IntelDefs.Sighting.rangeM, "starSystem")
    local fighting = {}
    for i = 1, #groups do
        for j = i + 1, #groups do
            if battleOf(groups[i], groups[j], range) then fighting[i], fighting[j] = true, true end
        end
    end
    for i, group in ipairs(groups) do
        if not fighting[i] then fleetOf(group, range) end
    end
end

return IntelSources
