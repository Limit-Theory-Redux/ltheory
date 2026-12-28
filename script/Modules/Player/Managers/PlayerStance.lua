local Registry = require("Core.ECS.Registry")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")

---How a ship or a station stands to the player, in the words the map and the sensor HUD colour by.
---@class PlayerStance
local PlayerStance = {}

---@alias Stance "own"|"friendly"|"neutral"|"hostile"

-- The disposition above which a faction counts as a friend.
local FRIENDLY = 0.3

---The stance between two factions, as the player's side sees it: the realm the player serves is a friend, and its
---enemies are theirs.
---@param playerFaction Entity|nil The player's (nil: an independent)
---@param faction Entity|nil The other's (nil: an independent)
---@return Stance
function PlayerStance.between(playerFaction, faction)
    if playerFaction and faction and playerFaction.id == faction.id then return "own" end
    local served = FactionManager:served()
    if FactionManager:isHostile(playerFaction or served, faction) then return "hostile" end
    if served and faction and served.id == faction.id then return "friendly" end
    if playerFaction and faction and FactionManager:relation(playerFaction, faction) > FRIENDLY then
        return "friendly"
    end
    return "neutral"
end

---A faction's stance to the player in the ship they fly: one that hunts them is hostile, whatever its relations.
---@param faction Entity|nil (nil: an independent)
---@param playerShip Entity
---@return Stance
function PlayerStance.ofFaction(faction, playerShip)
    if faction and Registry:hasEntity(playerShip) and FactionManager:engages(faction, playerShip) then
        return "hostile"
    end
    return PlayerStance.between(FactionManager:factionOf(playerShip), faction)
end

---An entity's stance to the player in the ship they fly: their own, else its faction's.
---@param entity Entity
---@param playerShip Entity
---@return Stance
function PlayerStance.of(entity, playerShip)
    if Reputation:isPlayersOwn(entity) then return "own" end
    return PlayerStance.ofFaction(FactionManager:factionOf(entity), playerShip)
end

return PlayerStance
