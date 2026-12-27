local IntelDefs = require("Shared.Definitions.IntelDefs")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local MissionManager = require("Modules.Missions.Managers.MissionManager")
local MissionSystem = require("Modules.Missions.Systems.MissionSystem")
local WreckMissions = require("Modules.Missions.Sources.WreckMissions")
local WreckSystem = require("Modules.Salvage.Systems.WreckSystem")
local WreckLogs = require("Modules.Salvage.Managers.WreckLogs")
local IntelStore = require("Modules.Intel.Managers.IntelStore")

-- Design: doc/script/intel.md

---The data broker of a faction, at each of its stations: what it pays for a piece of intel, the sale, and
---the decrypting of a black box; and following a piece instead, as the lead it holds. A piece sells once to
---a faction, and a lead that was sold is the buyer's: it is not the player's to follow any more.
---@class IntelBroker
local IntelBroker = {}

local function passingWormholes() return require("Modules.Travel.Systems.PassingWormholeSystem") end
local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

---The ledger's name for what intel earns and costs (`AccountManager`).
IntelBroker.CATEGORY = "intel"

---Whose broker a station has: its faction's; none at an independent one, nor at one of the player's own faction.
---@param station Entity|nil
---@return Entity|nil faction, string|nil name
function IntelBroker.at(station)
    local faction = station and FactionManager:factionOf(station)
    if not faction or faction == FactionManager:factionOf(PlayerManager:getPlayer()) then return nil end
    return faction, faction:get(Factions.Faction):getName()
end

---The live system's faction of a name: a piece may name one that is not here.
---@param name string|nil
---@return Entity|nil
local function factionCalled(name)
    if not name then return nil end
    for _, faction in ipairs(FactionManager:all()) do
        if faction:get(Factions.Faction):getName() == name then return faction end
    end
    return nil
end

---How much `buyer` cares about the affairs of the faction of a name, and why.
---@param buyer Entity
---@param name string|nil
---@return number care, string why
local function careAbout(buyer, name)
    local none, faction = IntelDefs.Care.none, factionCalled(name)
    local against = faction and math.max(0, -FactionManager:relation(buyer, faction)) or 0
    if against == 0 then return none, "Of little interest" end
    return none + (1 - none) * against, FactionManager:isHostile(buyer, faction) and "Their enemy" or "Their rival"
end

---How much a broker's faction cares about a piece (0: it knows already), and why, in a few words.
---@param piece IntelPiece
---@param buyer Entity
---@return number care, string why
function IntelBroker.careOf(piece, buyer)
    local own = buyer:get(Factions.Faction):getName()
    if piece.what == "wormhole" then
        local passing = passingWormholes():find(piece.passing)
        if not passing then return 0, "It has closed" end
        if passing.found[liveHistory():historyFaction(buyer)] then return 0, "They have seen it" end
        return 1, "Their scientists want to see it"
    end
    if piece.what == "loss" then
        if piece.faction == own then return IntelDefs.Care.own, "Their own lost ship" end
        -- Who killed it is locked in the box with the rest.
        if piece.locked then return careAbout(buyer, piece.faction) end
        if piece.other == own then return 0, "They were there" end
        local care, why = careAbout(buyer, piece.faction)
        local killer, killerWhy = careAbout(buyer, piece.other)
        killer = killer * IntelDefs.Care.killer
        if killer > care then return killer, killerWhy end
        return care, why
    end
    if piece.faction == own or piece.other == own then return 0, "They were there" end
    local care, why = careAbout(buyer, piece.faction)
    local other, otherWhy = careAbout(buyer, piece.other)
    if other > care then return other, otherWhy end
    return care, why
end

---@class IntelOffer
---@field price number Whole credits; 0 for what the faction does not buy
---@field why string How the faction sees it
---@field canPay boolean The station has the price

---What a station's broker offers for a piece.
---@param piece IntelPiece
---@param station Entity
---@return IntelOffer|nil offer Nil where there is no broker
function IntelBroker.offerFor(piece, station)
    local buyer, name = IntelBroker.at(station)
    if not buyer then return nil end
    if IntelStore:isSoldTo(piece, name) then return { price = 0, why = "Sold to them", canPay = true } end
    local care, why = IntelBroker.careOf(piece, buyer)
    local rarity = IntelDefs.Rarity[piece.story and "history" or piece.how]
        * IntelDefs.SoldFactor ^ IntelStore:timesSold(piece)
    if piece.locked and piece.faction ~= name then rarity = rarity * IntelDefs.LockedFactor end
    local price = math.floor(piece.worth * care * rarity * IntelStore:freshness(piece))
    return { price = price, why = why, canPay = AccountManager:balanceOf(station) >= price }
end

-- Leads -------------------------------------------------------------------------------------------------

---The wreck a loss tells of, while it lies in this system.
---@param piece IntelPiece
---@return Entity|nil
function IntelBroker.wreckOf(piece)
    if piece.what ~= "loss" then return nil end
    for _, wreck in ipairs(WreckSystem:getWrecks()) do
        local log = WreckLogs.of(wreck)
        if log and WreckLogs.keyOf(log) == piece.key then return wreck end
    end
    return nil
end

---The running lead from a piece's wreck. It goes by the log's key, as the piece does; one of a save from
---before leads did went by its wreck.
---@param piece IntelPiece
---@return Entity|nil mission
function IntelBroker.leadOf(piece)
    if piece.what ~= "loss" then return nil end
    local mission = MissionManager:find(piece.key, true)
    local wreck = not mission and IntelBroker.wreckOf(piece)
    mission = mission or wreck and MissionManager:find(wreck, true)
    return mission and MissionManager:dataOf(mission).kind == WreckMissions.KIND and mission or nil
end

-- Whether a wreck leads anywhere, by its id, asked again after a while: it looks through the system's
-- stations and ships.
local LEADS_S = 10
---@type table<integer, { at: number, leads: boolean }>
local leadsKnown = {}

---@param wreck Entity
---@return boolean
local function leads(wreck)
    local now, known = MarketplaceSystem:now(), leadsKnown[wreck.id]
    if not known or math.abs(now - known.at) >= LEADS_S then
        known = { at = now, leads = WreckMissions.leads(wreck) }
        leadsKnown[wreck.id] = known
    end
    return known.leads
end

---Whether a piece can be followed: a loss whose log is open, not sold, its wreck still here with a lead
---running or one to give.
---@param piece IntelPiece
---@return boolean
function IntelBroker.canFollow(piece)
    if piece.locked or IntelStore:isSold(piece) then return false end
    local wreck = IntelBroker.wreckOf(piece)
    return wreck ~= nil and (IntelBroker.leadOf(piece) ~= nil or leads(wreck))
end

---Follows a piece: the lead its wreck gives, offered (again, if it was let go) and tracked.
---@param piece IntelPiece
---@return Entity|nil mission Nil when it leads nowhere in this system
function IntelBroker.follow(piece)
    if not IntelBroker.canFollow(piece) then return nil end
    local mission = IntelBroker.leadOf(piece) or WreckMissions.lead(IntelBroker.wreckOf(piece), true)
    if mission then MissionSystem:track(mission) end
    return mission
end

-- Business ----------------------------------------------------------------------------------------------

---Sells a piece to a station's broker, for the price it offers, out of the station's account. The lead it
---holds ends with it.
---@param piece IntelPiece
---@param station Entity
---@return number paid 0 when the broker does not buy it or cannot pay
function IntelBroker.sell(piece, station)
    local offer = IntelBroker.offerFor(piece, station)
    if not offer or offer.price <= 0 or not offer.canPay then return 0 end
    local _, name = IntelBroker.at(station)
    local paid = AccountManager:payUpTo(station, PlayerManager:getPlayer(), offer.price, IntelBroker.CATEGORY)
    if paid <= 0 then return 0 end
    local lead = IntelBroker.leadOf(piece)
    IntelStore:markSold(piece, name)
    local passing = piece.passing and passingWormholes():find(piece.passing)
    if passing then passingWormholes():teach(passing, liveHistory():historyFaction((IntelBroker.at(station)))) end
    if lead then MissionSystem:drop(lead, "closed") end
    return paid
end

---Has a station's broker decrypt a black box, for its fee.
---@param piece IntelPiece
---@param station Entity
---@return boolean decrypted False without a broker, or when the player lacks the fee
function IntelBroker.decrypt(piece, station)
    if not piece.locked or not IntelBroker.at(station) or PlayerManager:credits() < piece.fee then return false end
    if AccountManager:payUpTo(PlayerManager:getPlayer(), station, piece.fee, IntelBroker.CATEGORY) < piece.fee then
        return false
    end
    piece.locked = false
    return true
end

return IntelBroker
