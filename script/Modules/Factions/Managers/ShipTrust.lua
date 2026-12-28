local Registry = require("Core.ECS.Registry")
local StandingDefs = require("Shared.Definitions.StandingDefs")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local Reputation = require("Modules.Factions.Managers.Reputation")

-- Design: doc/script/law.md ("Reputation")

---Whom a realm sells its warships to (`StandingDefs.shipLevel`): the player as their standing with the realm
---allows, any other buyer unless its faction and the seller are enemies. A shipyard sells for its own realm; in a
---system without one, where ships come from afar, the realm that holds the system decides. Unclaimed space, a realm
---the history doesn't know and the player's own shipyards ask the player for nothing. The realm they serve sells
---them what their rank opens at any standing (`rankKinds`, `PlayerCommission`).
---
---It is asked as a ship is bought at the Shipyard screen (`PlayerShipyard`), as the player starts a task that orders
---ships (`PlayerOperations:problem`), and for each order of a project (`SpawnerSystem:offerShipyard`). An order of
---the player's that has begun stays good when their standing falls.
---@class ShipTrust
local ShipTrust = {}

-- What a rank in a realm's service opens.
ShipTrust.rankKinds = { WingLeader = { Frigate = true }, Admiral = { Frigate = true, Battleship = true } }

---Whether the player's rank in the realm they serve opens a kind at one of its sellers.
---@param kind string
---@param seller Entity
---@return boolean
local function opensByRank(kind, seller)
    local PlayerCommission = require("Modules.Player.Managers.PlayerCommission")
    if not PlayerCommission:servesUnder(FactionManager:factionOf(seller)) then return false end
    local kinds = ShipTrust.rankKinds[PlayerCommission:rankNow()]
    return kinds ~= nil and kinds[kind] == true
end

---@param buyer Entity|nil The ship's owner to be
---@param kind string A `ShipKindDefs` key
---@param seller Entity|nil A shipyard, or the faction that holds the system; nil for unclaimed space
---@return string|nil level The standing the buyer is short of; "Neutral" for an enemy. Nil when it is sold to them
function ShipTrust.short(buyer, kind, seller)
    local need = StandingDefs.shipLevel[kind]
    if not need or not seller or not buyer then return nil end
    if not Reputation:isPlayers(buyer) then
        local hostile = FactionManager:isHostile(FactionManager:factionOf(buyer), FactionManager:factionOf(seller))
        return hostile and "Neutral" or nil
    end
    if Reputation:isPlayersOwn(seller) then return nil end
    local _, standing, history = Reputation:levelAt(seller)
    if history == nil or StandingDefs.reaches(standing, need) or opensByRank(kind, seller) then return nil end
    return need
end

---The shipyards here that sell a kind to a buyer.
---@param buyer Entity|nil
---@param kind string
---@return Entity[] yards, Entity[] refusing
function ShipTrust.yards(buyer, kind)
    local open, refusing = {}, {}
    for _, station in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getStations()) do
        if station.kind == "Shipyard" and Registry:hasEntity(station.entity) then
            local list = ShipTrust.short(buyer, kind, station.entity) and refusing or open
            list[#list + 1] = station.entity
        end
    end
    return open, refusing
end

---What keeps a buyer from ordering a ship of a kind in this system: the standing they are short of, and with
---whom (of several shipyards, where theirs is best). Nil when one sells it to them.
---@param buyer Entity|nil
---@param kind string
---@return string|nil level, Entity|nil seller
function ShipTrust.shortHere(buyer, kind)
    local open, refusing = ShipTrust.yards(buyer, kind)
    if #open > 0 then return nil, nil end
    if #refusing == 0 then
        local holder = TerritoryManager:systemGovernor()
        local short = ShipTrust.short(buyer, kind, holder)
        return short, short and holder or nil
    end
    local best, most = refusing[1], -math.huge
    for _, yard in ipairs(refusing) do
        local _, standing = Reputation:levelAt(yard)
        if standing > most then best, most = yard, standing end
    end
    return ShipTrust.short(buyer, kind, best), best
end

---What the player is told when a realm doesn't sell them a kind: the standing it asks for, and theirs.
---@param level string
---@param seller Entity
---@return string
function ShipTrust.reason(level, seller)
    local realm = Reputation:realmOf(seller)
    return string.format("It takes %s standing with %s: yours is %s.", level,
        realm and realm:get(Factions.Faction):getName() or "its realm", (Reputation:levelAt(seller)).name)
end

return ShipTrust
