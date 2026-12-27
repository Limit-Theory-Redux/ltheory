local Registry       = require("Core.ECS.Registry")
local Factions       = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation     = require("Modules.Factions.Managers.Reputation")

---The realms the developer tools work with: a friendly one, an enemy, pirates. One here is taken before one the
---history knows elsewhere, which then visits as a war front's does (`WarFrontSystem:entryOf`).
---@class DevRealms
local DevRealms = {}

-- The offence that makes a realm want the player: its bounty is enough for every realm's law, far from enough to
-- send hunters, and costs little standing.
local OFFENCE = "stationAttack"

local function law()
    return require("Modules.Factions.Systems.LawSystem")
end

local function historyModel()
    local last = require("Modules.History").Genesis.last
    return last and last.model
end

---@param entry SpawnedFaction
---@return string
function DevRealms.nameOf(entry)
    return entry.entity:get(Factions.Faction):getName()
end

---The player's own faction, when they have one.
---@return Entity|nil
local function ownFaction()
    return require("Modules.Player.Managers.PlayerFaction"):get()
end

---Whether a faction's ships attack the ship the player flies on sight: it hunts them by the law, or is at odds with
---their faction.
---@param faction Entity
---@return boolean
function DevRealms.attacksPlayer(faction)
    local own = ownFaction()
    if own and FactionManager:isHostile(faction, own) then return true end
    return FactionManager:hunting(faction, FactionManager.PLAYER_TEAM)
end

---The realms here with a leader, but marauders and the player's own; by id.
---@return SpawnedFaction[]
function DevRealms.here()
    local own, list = ownFaction(), {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getFactions()) do
        if Registry:hasEntity(entry.entity) and Registry:hasEntity(entry.leader)
            and not FactionManager:isMarauders(entry.entity)
            and not (own and FactionManager:sameRealm(own, entry.entity)) then
            list[#list + 1] = entry
        end
    end
    table.sort(list, function(a, b) return a.entity.id < b.entity.id end)
    return list
end

---The history's realm that holds no ground here and that `better` puts first, come to visit; nil without one.
---@param better fun(a: number, b: number): boolean Of two standings of the player's
---@return SpawnedFaction|nil
local function visitor(better)
    local model = historyModel()
    if not model then return nil end
    local present = {}
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getFactions()) do
        if entry.history then present[entry.history] = true end
    end
    local own = ownFaction()
    local ownId = own and require("Modules.Strategy.Systems.LiveHistorySystem").factionOf[own.id]
    local Seeder = require("Shared.History.Seeder")
    local best, bestStanding
    for id, faction in ipairs(model.factions) do
        if faction.alive and not faction.liege and not present[id] and id ~= ownId
            and Seeder.kindOf(faction) ~= Enums.FactionType.Marauders then
            local standing = Reputation:standing(id)
            if not best or better(standing, bestStanding) then best, bestStanding = id, standing end
        end
    end
    return best and require("Modules.Factions.Systems.WarFrontSystem"):entryOf(best) or nil
end

---The realm here that thinks best of the player and doesn't attack them, else one that visits.
---@return SpawnedFaction|nil
function DevRealms.friend()
    local best, bestStanding
    for _, entry in ipairs(DevRealms.here()) do
        if not DevRealms.attacksPlayer(entry.entity) then
            local _, standing = Reputation:levelAt(entry.entity)
            if not best or standing > bestStanding then best, bestStanding = entry, standing end
        end
    end
    return best or visitor(function(a, b) return a > b end)
end

---A realm to fight the player: one here that does already, else one from elsewhere, so the stations here stay open
---to them, else any here.
---@return SpawnedFaction|nil
function DevRealms.enemy()
    local here = DevRealms.here()
    for _, entry in ipairs(here) do
        if DevRealms.attacksPlayer(entry.entity) then return entry end
    end
    return visitor(function(a, b) return a < b end) or here[1]
end

---The marauders here; a gang of their own is made when there is none, as a system's layout makes it.
---@return SpawnedFaction
function DevRealms.pirates()
    local s = require("Modules.Spawning.Systems.SpawnerSystem")
    for _, entry in ipairs(s:getFactions()) do
        if Registry:hasEntity(entry.leader) and FactionManager:isMarauders(entry.entity) then return entry end
    end
    local _, boss = s:spawnFaction({ type = Enums.FactionType.Marauders, credits = 20000 })
    return assert(s:factionEntryOf(boss))
end

---Makes a leader's realm want the player, by the law's own books: its ships attack them until the bounty is paid.
---Nothing for one that attacks them already.
---@param leader Entity
function DevRealms.makeEnemy(leader)
    local faction = FactionManager:factionOf(leader)
    if not faction or DevRealms.attacksPlayer(faction) then return end
    local realm, _, key = law():realmOf(leader)
    if not realm then return end
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    law():commit({ owner = "player", lasting = type(key) == "number", realm = key, realmId = realm.id,
        crime = OFFENCE, at = law():now(),
        system = require("Modules.Strategy.Systems.LiveHistorySystem").system or 0, ship = ship and ship.id or nil })
end

return DevRealms
