-- Design: doc/script/law.md ("Reputation")

---The player's reputation where it matters (#884, step L2): their standing with a realm
---(`model.player.standing`, by history faction id) read as a level (`StandingDefs`), and their legal
---status there (`LawSystem`'s books), in prices, docking and contracts.
---
---A realm the history doesn't know (no lasting id) has no standing to read: it is Neutral there, and
---its contracts ask for none. Its books still count (a wanted player is refused).
---@class Reputation
local Reputation = {}

local Registry = require("Core.ECS.Registry")
local StandingDefs = require("Shared.Definitions.StandingDefs")
local LawLedger = require("Shared.Law.LawLedger")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Economy = require("Modules.Economy.Components")

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function law() return require("Modules.Factions.Systems.LawSystem") end
local function playerManager() return require("Modules.Player.Managers.PlayerManager") end

---The realm an entity belongs to (its faction's liege, or its faction), with its history id (nil for
---one the history doesn't know) and its key in the law's books.
---@param entity Entity|nil
---@return Entity|nil realm, integer|nil history, integer|string|nil key
function Reputation:realmOf(entity)
    local faction = entity and FactionManager:factionOf(entity)
    local realm = faction and (FactionManager:liegeOf(faction) or faction)
    if not realm then return nil, nil, nil end
    local history = liveHistory().factionOf[realm.id]
    if history and history > 0 then return realm, history, history end
    return realm, nil, "live:" .. realm.id
end

---The player's standing with a history faction (0 when none is kept).
---@param history integer|nil
---@return number
function Reputation:standing(history)
    local model = history and liveHistory():model()
    local player = model and model.player
    return player and player.standing and player.standing[history] or 0
end

---The player's standing level with the realm an entity belongs to, the standing, and the realm's
---history id (nil, and Neutral, for a realm the history doesn't know).
---@param entity Entity|nil
---@return table level, number standing, integer|nil history
function Reputation:levelAt(entity)
    local _, history = self:realmOf(entity)
    local value = self:standing(history)
    return StandingDefs.levelOf(value), value, history
end

---The player's legal status in the realm an entity belongs to (`LawLedger.status`), and its row.
---@param entity Entity|nil
---@return string status, LawRow|nil row
function Reputation:statusAt(entity)
    local _, _, key = self:realmOf(entity)
    if not key then return "clean", nil end
    local row = law():rowOf("player", key)
    return LawLedger.status(row, law():lawOfRealm(key)), row
end

---Whether an entity is the player, the ship they fly, or one of their fleet's.
---@param ship Entity|nil
---@return boolean
function Reputation:isPlayers(ship)
    if not ship then return false end
    local pm = playerManager()
    local player = pm:getPlayer()
    if ship == pm:getShip() or ship == player then return true end
    local ownership = player and ship.get and ship:get(Economy.Ownership)
    return ownership ~= nil and ownership:getOwner() == player.id
end

---Whether an entity is the player's own (`isPlayers`: the player, their ships, their stations) or their
---faction's (a chartered player's faction, its stations and ships).
---@param entity Entity|nil
---@return boolean
function Reputation:isPlayersOwn(entity)
    if not entity then return false end
    if self:isPlayers(entity) then return true end
    local mine = require("Modules.Player.Managers.PlayerFaction"):get()
    if not mine then return false end
    if entity.id == mine.id then return true end
    local faction = FactionManager:factionOf(entity)
    return faction ~= nil and faction.id == mine.id
end

---The factor on the market tax for a trader at a station: the standing level's for the player and
---their fleet, 1 for anyone else and at the player's own stations.
---@param station Entity
---@param trader Entity
---@return number
function Reputation:taxFactor(station, trader)
    if not self:isPlayers(trader) or self:isPlayersOwn(station) then return 1 end
    return (self:levelAt(station)).tax
end

---Why a station turns the player's ships away, or nil: at Hostile standing, or while wanted there.
---A black market (a den's fence) turns no one away, nor do the player's own stations.
---@param station Entity
---@return string|nil why
function Reputation:refusal(station)
    if not station or station:get(Economy.Fence) or self:isPlayersOwn(station) then return nil end
    local level = self:levelAt(station)
    if not level.dock then return "your standing is " .. level.name end
    local status, row = self:statusAt(station)
    if status == "wanted" or status == "hunted" then
        return string.format("you are wanted here (%d)", math.floor(row and row.bounty or 0))
    end
    return nil
end

---The level a contract calls for: its kind's (security work), or for a haul or recovery worth
---`valuableHaul` in fees on the units it still wants, `valuableLevel`; nil when it calls for none.
---@param contract table A project's `contract`
---@param units number|nil The units the contract still wants (`contractUnits`)
---@return string|nil
function Reputation:contractLevel(contract, units)
    if not contract then return nil end
    local level = StandingDefs.contractLevel[contract.kind]
    if level then return level end
    local cargo = contract.kind == "haul" or contract.kind == "recover"
    if cargo and (contract.fee or 0) * (units or 1) >= StandingDefs.valuableHaul then
        return StandingDefs.valuableLevel
    end
    return nil
end

---Whether the player stands well enough with a contract's issuer to see it. A realm the history doesn't
---know asks for no standing.
---@param contract table
---@param issuer Entity|nil
---@param units number|nil
---@return boolean
function Reputation:mayOffer(contract, issuer, units)
    local need = self:contractLevel(contract, units)
    if not need then return true end
    local _, value, history = self:levelAt(issuer)
    return history == nil or StandingDefs.reaches(value, need)
end

---The units a project's contract still wants, the same for every ship: a recovery's left to bring in,
---a capped haul's still wanted at its station; 1 for any other (an uncapped haul is judged by its fee).
---@param data ProjectComponent
---@param sold integer|nil Units just sold to the station, which a haul still wanted before
---@return number
function Reputation:contractUnits(data, sold)
    local contract, target = data.contract, data.target
    if not contract then return 1 end
    if contract.kind == "recover" then return math.max(0, (target.quantity or 0) - (target.recovered or 0)) end
    if contract.kind == "haul" and target.quantity then
        return require("Modules.Projects.Managers.ProjectMethods").stillWanted(data, sold)
    end
    return 1
end

---Whether the player stands well enough to serve a project's contract (`mayOffer`, on the units it still
---wants, or wanted before `sold`). The player's own contracts, and their faction's, ask for no standing.
---@param data ProjectComponent
---@param sold integer|nil Units just sold to the contract's station
---@return boolean
function Reputation:mayServe(data, sold)
    if not data.contract then return true end
    local owner = Registry:alive(data.ownerId)
    return self:isPlayersOwn(owner) or self:mayOffer(data.contract, owner, self:contractUnits(data, sold))
end

---Raises the player's standing with a payer's realm for work paid (a contract, a bounty): by
---`gainStep` a `gainPer` credits, at most `gainMax`, and half that with the realm's liege. A whole
---contract finished counts at least `jobGain`, a share of one (a bounty's, by damage) that share of
---`jobGain`; pay by the unit (goods sold) only its credits. The player's own money (their projects, their
---faction's) earns no standing.
---@param payer Entity|nil The project's owner
---@param credits number
---@param whole boolean|number|nil Whether it pays for a whole contract, finished; or for what share of it, 0 to 1
function Reputation:credit(payer, credits, whole)
    if credits <= 0 then return end
    local gain = math.min(StandingDefs.gainMax, StandingDefs.gainStep * credits / StandingDefs.gainPer)
    local share = whole == true and 1 or whole or 0
    self:raise(payer, math.max(StandingDefs.jobGain * share, gain))
end

---Raises the player's standing with the realm of a ship they saved from a raider, by `rescueGain`.
---@param ship Entity
function Reputation:rescued(ship)
    self:raise(ship, StandingDefs.rescueGain)
end

---Raises the player's standing with an entity's realm by `gain`, and with the realm's liege by half of
---it. Nothing for the player's own, or for a realm the history doesn't know.
---@param entity Entity|nil
---@param gain number
function Reputation:raise(entity, gain)
    if self:isPlayersOwn(entity) then return end
    local _, history = self:realmOf(entity)
    local model = history and liveHistory():model()
    if not model or not model.factions[history] then return end
    model.player = model.player or { standing = {} }
    local standing = model.player.standing
    standing[history] = math.min(1, (standing[history] or 0) + gain)
    local liege = model.factions[history].liege
    if liege and model.factions[liege] then standing[liege] = math.min(1, (standing[liege] or 0) + gain * 0.5) end
end

return Reputation
