local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local CoreEntities = require("Modules.Core.Entities")
local ConstructComponents = require("Modules.Constructs.Components")
local Factions = require("Modules.Factions.Components")
local FactionEntity = require("Modules.Factions.Entities.FactionEntity")
local clearTable = require("table.clear")

-- Design: doc/script/factions.md

-- Distinct colours for the factions, in turn.
local COLORS = {
    Color(0.35, 0.65, 1.0, 1), Color(1.0, 0.75, 0.25, 1), Color(0.45, 0.9, 0.45, 1), Color(0.85, 0.45, 1.0, 1),
    Color(0.3, 0.9, 0.85, 1), Color(1.0, 0.5, 0.65, 1), Color(0.8, 0.8, 0.6, 1),
}
local MARAUDER_COLOR = Color(1.0, 0.2, 0.15, 1)
---Creates factions and their members, and answers who belongs where and who is whose enemy. A
---faction is an entity (`FactionEntity`); a player belongs to one through its
---`FactionMembershipComponent`; a ship or a station belongs to its owner's faction. Relations are
---per pair of factions, kept the same both ways: a disposition from -1 to 1 and a baseline it drifts
---back to (`FactionSystem`). Two factions are hostile at or below `Config.game.dispoHostileThreshold`.
---Marauders are everyone's enemy: their baseline with every faction is -1.
---
---An independent (a ship its own captain owns, who belongs to no faction) has no faction: it is
---neutral to the factions and hostile to marauders, and its weapons' team is `INDEPENDENT_TEAM`. The
---independent player's ships have teams of their own, so the law can single them out: the ship they
---fly `PLAYER_TEAM` (no one's target but those hunting the player: `teamsEngage`), the rest
---`PLAYER_FLEET_TEAM` (an independent's), and that ship's missiles `PLAYER_SHOT_TEAM` (any faction's
---point defense takes them).
---
---**Hunts** (`setHunts`, by `LawSystem`): an owner a realm wants is its ships' enemy, whatever the
---factions' relations: an owner-level override of `teamsHostile`, one table lookup per team pair.
---
---**Defences** (`setDefences`, by `SelfDefenceSystem`): a ship under fire, and those that stand by it,
---take the attacker as an enemy, ship by ship (`defends`), and no one else of their factions does. Whom
---a ship's guns take for it (`attackersOf`) differs for two: the ship the player flies picks its own
---targets, and an attacker fired at by the player's ships fires back, with no right to.
---
---**Service** (`setService`, by `PlayerCommission`): while the player serves a realm, its enemies are theirs, and
---they are its enemies': of the independent player's ships, or of their own faction's. No relation is changed.
---
---**Truces** (`setTruce`, by `SurrenderSystem`): a ship that gave up is no one's enemy and has none, whatever
---its owner's: its team is `TRUCE_TEAM`.
---@class FactionManager
---@overload fun(self: FactionManager): FactionManager class internal
---@overload fun(): FactionManager class external
local FactionManager = Class("FactionManager", function(self) end)

-- The weapons' team of everything owned outside the factions (a constant of the class, so code in
-- this file and the instance's users read the same).
FactionManager.INDEPENDENT_TEAM = "independent"
-- The independent player's flown ship, and their other ships.
FactionManager.PLAYER_TEAM = "player"
FactionManager.PLAYER_FLEET_TEAM = "player-fleet"
-- The missiles of the independent player's flown ship.
FactionManager.PLAYER_SHOT_TEAM = "player-shot"
-- A ship under truce.
FactionManager.TRUCE_TEAM = "truce"
---@type table<integer, boolean> The ids of the ships under truce
FactionManager.truces = {}
---@type table<string, table<string, boolean>> A weapons' team -> the teams it is at peace with (`setPeace`)
FactionManager.peace = {}
---@type table<string, table<string, table<string, boolean>>> The same, by who set it
FactionManager.peaceSources = {}
---@type table<string, table<integer, boolean>> An offender's team -> the ids of the factions hunting it
FactionManager.hunts = {}
---@type table<integer, table<integer, boolean>> A ship defending itself -> the ids of its attackers
FactionManager.defences = {}
---@type table<integer, table<integer, boolean>> A ship -> the ids its guns take besides its team's enemies
FactionManager.defenceTargets = {}
---@type { realm: integer, own: integer|nil }|nil The faction the player serves, and the player's own faction
FactionManager.service = nil

---@return Entity[] factions Every faction there is
function FactionManager:all()
    local list = {}
    for entity in Registry:view(Factions.Faction) do list[#list + 1] = entity end
    table.sort(list, function(a, b) return a.id < b.id end)
    return list
end

---A faction's name of its kind: "Vexa Combine", "Kingdom of Orsa".
---@param factionType integer
---@param rng RNG
---@return string
function FactionManager:nameFor(factionType, rng)
    local NameCulture = require("Shared.History.NameCulture")
    for kind, value in pairs(Enums.FactionType) do
        if value == factionType then return NameCulture.nameOfKind(rng, kind) end
    end
    return NameCulture(rng):placeName(rng)
end

---Makes a faction, with its team and its relations to the factions there are (neutral, or hostile
---when either is marauders).
---@param spec { type: integer, name: string|nil, color: Color|nil, treasury: number|nil, seed: integer|nil }
---@return Entity faction
function FactionManager:create(spec)
    local rng = RNG.Create(spec.seed or require("Shared.Helpers.SimRandom").get("FactionManager"):get31())
    local existing = FactionManager:all()
    local marauders = spec.type == Enums.FactionType.Marauders
    local color = spec.color or (marauders and MARAUDER_COLOR) or COLORS[#existing % #COLORS + 1]
    local faction = FactionEntity(spec.name or FactionManager:nameFor(spec.type, rng), spec.type, color, spec.treasury)
    faction:get(Factions.Faction):setTeam("faction:" .. faction.id)
    for _, other in ipairs(existing) do
        local otherMarauders = other:get(Factions.Faction):getType() == Enums.FactionType.Marauders
        local baseline = (marauders or otherMarauders) and -1 or 0
        FactionManager:setBaseline(faction, other, baseline)
        FactionManager:setRelation(faction, other, baseline)
    end
    return faction
end

---A player (an AI captain) of the faction, with an account of `credits`.
---@param faction Entity
---@param name string
---@param credits number|nil
---@return Entity player
function FactionManager:createMember(faction, name, credits)
    local player = CoreEntities.Player(name, true)
    player:get(Economy.PlayerBankAccount):setAccountBalance(credits or 0)
    player:add(Factions.FactionMembership(faction.id))
    return player
end

---The faction `entity` tells of itself (it is one, or is a member of one), else its owner.
---@param entity Entity
---@return Entity|nil faction
---@return Entity|nil owner
local function factionOrOwner(entity)
    if entity:get(Factions.Faction) then return entity, nil end
    local membership = entity:get(Factions.FactionMembership)
    if membership then return (Registry:alive(membership:getFaction())), nil end
    local ownership = entity:get(Economy.Ownership)
    return nil, ownership and Registry:alive(ownership:getOwner()) or nil
end

-- The factions found so far, by the entity's id (false: it has none), and what they were found in: the registry's
-- stores and their counts of changes. Whatever moves an entity to another faction changes one of the counts: a
-- faction, a membership or an ownership added, replaced or removed (with its entity too), or set (`setOwner`,
-- `setFaction`).
---@type table<integer, Entity|false>
local found = {}
local foundIn, owned, members, factions

---@return table<integer, Entity|false> found What still holds of it
local function foundNow()
    local _, ownedNow = Registry:changesOf(Economy.Ownership)
    local _, membersNow = Registry:changesOf(Factions.FactionMembership)
    local _, factionsNow = Registry:changesOf(Factions.Faction)
    if ownedNow ~= owned or membersNow ~= members or factionsNow ~= factions or Registry.components ~= foundIn then
        clearTable(found)
        foundIn, owned, members, factions = Registry.components, ownedNow, membersNow, factionsNow
    end
    return found
end

---The faction an entity belongs to: itself for a faction, its membership's for a player, its owner's
---for an owned ship or station.
---@param entityOrId Entity|integer|nil
---@return Entity|nil faction
function FactionManager:factionOf(entityOrId)
    local entity = Registry:alive(entityOrId)
    if not entity then return nil end
    local known = foundNow()
    local before = known[entity.id]
    if before == false then return nil end
    if before and Registry:hasEntity(before) then return before end
    -- JIT note: a ship's player and the player's faction, step by step. A loop over so few steps never compiles,
    -- and keeps what calls it from compiling.
    local faction, owner = factionOrOwner(entity)
    if owner then faction, owner = factionOrOwner(owner) end
    if owner then faction = factionOrOwner(owner) end
    known[entity.id] = faction or false
    return faction
end

---The faction a faction is sworn to (`AllegianceComponent`), when it has one here.
---@param faction Entity|nil
---@return Entity|nil liege
function FactionManager:liegeOf(faction)
    local allegiance = faction and faction:get(Factions.Allegiance)
    local liege = allegiance and Registry:alive(allegiance:getLiege())
    -- A faction still (an id of a system left behind may be another entity's now).
    return liege and liege:get(Factions.Faction) and liege or nil
end

---Whether two factions are of one realm: the same, one sworn to the other, or both sworn to the same
---liege. A realm's traders pay its markets the domestic rate.
---@param a Entity|nil
---@param b Entity|nil
---@return boolean
function FactionManager:sameRealm(a, b)
    if not (a and b) then return false end
    if a == b then return true end
    local la, lb = self:liegeOf(a), self:liegeOf(b)
    return la == b or lb == a or (la ~= nil and la == lb)
end

---@param a Entity
---@param b Entity
---@return number disposition Of `a` toward `b`; 1 for a faction toward itself
function FactionManager:relation(a, b)
    if a.id == b.id then return 1 end
    return a:get(Factions.FactionRelations):getDisposition(b.id)
end

---@param a Entity
---@param b Entity
---@param disposition number
function FactionManager:setRelation(a, b, disposition)
    if a.id == b.id then return end
    a:get(Factions.FactionRelations):setDisposition(b.id, disposition)
    b:get(Factions.FactionRelations):setDisposition(a.id, disposition)
end

---Moves the relation of two factions by `delta`, both ways.
---@param a Entity
---@param b Entity
---@param delta number
function FactionManager:adjust(a, b, delta)
    FactionManager:setRelation(a, b, FactionManager:relation(a, b) + delta)
end

---@param a Entity
---@param b Entity
---@param baseline number
function FactionManager:setBaseline(a, b, baseline)
    if a.id == b.id then return end
    a:get(Factions.FactionRelations):setBaseline(b.id, baseline)
    b:get(Factions.FactionRelations):setBaseline(a.id, baseline)
end

---@param a Entity|nil
---@param b Entity|nil
---@return boolean
function FactionManager:isHostile(a, b)
    -- Without a faction (an independent): only marauders are enemies.
    if not a or not b then
        local other = a or b
        return other ~= nil and FactionManager:isMarauders(other)
    end
    if a.id == b.id then return false end
    if FactionManager:relation(a, b) <= Config.game.dispoHostileThreshold then return true end
    -- The enemies of the realm the player serves are their own faction's too.
    local own = self.service and self.service.own
    if own ~= a.id and own ~= b.id then return false end
    local realm, other = self:served(), own == a.id and b or a
    return realm ~= nil and realm.id ~= other.id
        and FactionManager:relation(realm, other) <= Config.game.dispoHostileThreshold
end

---Sets whom the player serves (`PlayerCommission`); nil: no one.
---@param realm Entity|nil
---@param own Entity|nil The player's own faction
function FactionManager:setService(realm, own)
    FactionManager.service = realm and { realm = realm.id, own = own and own.id or nil } or nil
end

---The faction the player serves here, or nil.
---@return Entity|nil
function FactionManager:served()
    local realm = self.service and Registry:alive(self.service.realm)
    return realm and realm:get(Factions.Faction) and realm or nil
end

---The faction whose enemies an entity's are: its own, or, for the independent player's ships, the one they serve.
---@param entity Entity|nil
---@return Entity|nil
function FactionManager:sideOf(entity)
    local faction = self:factionOf(entity)
    if faction or not entity or not self.service then return faction end
    return self:servedBy(self:teamOf(entity))
end

---The faction a weapons' team serves: the independent player's ships', in service.
---@param team string|nil
---@return Entity|nil
function FactionManager:servedBy(team)
    if team ~= FactionManager.PLAYER_TEAM and team ~= FactionManager.PLAYER_FLEET_TEAM then return nil end
    return self:served()
end

---@param faction Entity|nil
---@return boolean
function FactionManager:isMarauders(faction)
    local component = faction and faction:get(Factions.Faction)
    return component ~= nil and component:getType() == Enums.FactionType.Marauders
end

---@param entityOrId Entity|integer|nil
---@return string|nil team The weapons' team of the entity's faction; for one owned outside the
---factions `INDEPENDENT_TEAM`, or the independent player's (`PLAYER_TEAM` for the ship they fly, else
---`PLAYER_FLEET_TEAM`); nil for an unowned one; `TRUCE_TEAM` for a ship under truce
function FactionManager:teamOf(entityOrId)
    if entityOrId and next(self.truces) ~= nil
        and self:inTruce(rawtype(entityOrId) == "table" and entityOrId.id or entityOrId) then
        return FactionManager.TRUCE_TEAM
    end
    local faction = FactionManager:factionOf(entityOrId)
    if faction then return faction:get(Factions.Faction):getTeam() end
    local entity = Registry:alive(entityOrId)
    if not entity then return nil end
    local players = require("Modules.Player.Managers.PlayerManager")
    local player = players:getPlayer()
    if player and entity == player then return FactionManager.PLAYER_FLEET_TEAM end
    local ownership = entity:get(Economy.Ownership)
    local owner = ownership and Registry:alive(ownership:getOwner())
    if not owner then return nil end
    if player and owner == player then
        return entity == players:getShip() and FactionManager.PLAYER_TEAM or FactionManager.PLAYER_FLEET_TEAM
    end
    return FactionManager.INDEPENDENT_TEAM
end

---Makes the ship (or station) a target the weapons know by its faction's team, and its own weapons
---fire for that team.
---@param entity Entity
function FactionManager:enlist(entity)
    local team = FactionManager:teamOf(entity)
    if not team then return end
    local targetable = entity:get(ConstructComponents.Targetable)
    if targetable then targetable:setTeam(team) else entity:add(ConstructComponents.Targetable(team, "small")) end
    local Presence = require("Modules.Presence")
    local dormant = entity:get(Presence.Components.Dormant)
    local battery = dormant and dormant.battery or Presence.DormantShips:batteryOf(entity)
    if battery then battery.team = team end
end

---Enlists every ship and station an owner has; a warehouse is no target.
---@param owner Entity
function FactionManager:enlistAll(owner)
    local Warehouse = require("Modules.Player.Components").Warehouse
    for entity, ownership in Registry:view(Economy.Ownership) do
        if ownership:getOwner() == owner.id and not entity:get(Warehouse) then FactionManager:enlist(entity) end
    end
end

---The team of a missile fired by a ship of a team (its `Targetable`'s).
---@param team string|nil
---@return string
function FactionManager:shotTeam(team)
    return team == FactionManager.PLAYER_TEAM and FactionManager.PLAYER_SHOT_TEAM or team or "neutral"
end

---Whether two teams are enemies, for the weapons: a faction team is one of the factions it is hostile
---to; independents and marauders are each other's, and independents no one else's; a team that is no
---faction's is any other team's. Whom a weapon picks as its target is `teamsEngage`.
---@param own string|nil
---@param other string|nil
---@return boolean
function FactionManager:teamsHostile(own, other)
    if own == FactionManager.TRUCE_TEAM or other == FactionManager.TRUCE_TEAM then return false end
    local ownId = own and tonumber(own:match("^faction:(%d+)$"))
    local otherId = other and tonumber(other:match("^faction:(%d+)$"))
    -- A realm hunting an owner, and the hunted fighting back.
    local hunted = self.hunts[other]
    if hunted and ownId and hunted[ownId] then return true end
    hunted = self.hunts[own]
    if hunted and otherId and hunted[otherId] then return true end
    local peace = self.peace[own]
    if peace and peace[other] then return false end
    -- The player's missiles are any faction's to shoot down.
    if other == FactionManager.PLAYER_SHOT_TEAM then return own == nil or ownId ~= nil end
    local fleet, flown = FactionManager.PLAYER_FLEET_TEAM, FactionManager.PLAYER_TEAM
    -- In a realm's service the player's ships have its enemies.
    if self.service and (ownId or otherId) then
        local realm = self:servedBy(ownId and other or own)
        if realm then return self:isHostile(realm, Registry:alive(ownId or otherId)) end
    end
    return self:baseHostile(own == fleet and FactionManager.INDEPENDENT_TEAM or own,
        (other == fleet or other == flown) and FactionManager.INDEPENDENT_TEAM or other, ownId, otherId)
end

---Whether a team's weapons pick a ship of another as their target: an enemy's (`teamsHostile`), but the
---ship the independent player flies only for those hunting them and, marauders aside, the enemies of the
---realm they serve.
---@param own string|nil
---@param other string|nil
---@return boolean
function FactionManager:teamsEngage(own, other)
    if other == FactionManager.PLAYER_TEAM then
        local ownId, hunted = own and tonumber(own:match("^faction:(%d+)$")), self.hunts[other]
        if hunted ~= nil and ownId ~= nil and hunted[ownId] == true then return true end
        return self.service ~= nil and ownId ~= nil and not self:isMarauders(Registry:alive(ownId))
            and self:teamsHostile(own, other)
    end
    return self:teamsHostile(own, other)
end

---@param own string|nil
---@param other string|nil
---@param ownId integer|nil
---@param otherId integer|nil
---@return boolean
function FactionManager:baseHostile(own, other, ownId, otherId)
    if ownId and otherId then return FactionManager:isHostile(Registry:alive(ownId), Registry:alive(otherId)) end
    local independent = FactionManager.INDEPENDENT_TEAM
    if own == independent or other == independent then
        if own == other then return false end
        local factionId = ownId or otherId
        return factionId ~= nil and FactionManager:isMarauders(Registry:alive(factionId))
    end
    return own == nil or other ~= own
end

---Whether the faction hunts the team's owner (`hunts`).
---@param faction Entity|nil
---@param team string|nil
---@return boolean
function FactionManager:hunting(faction, team)
    local hunted = faction and team and self.hunts[team]
    return hunted ~= nil and hunted[faction.id] == true
end

---Sets who hunts whom (`LawSystem`, when a row's status changes).
---@param hunts table<string, table<integer, boolean>>
function FactionManager:setHunts(hunts)
    FactionManager.hunts = hunts
end

---Whether a ship is defending itself (or a ship it stands by) against another. A drone does what its
---carrier does.
---@param ship Entity
---@param other Entity
---@return boolean
function FactionManager:defends(ship, other)
    if next(self.defences) == nil then return false end
    local foes = self.defences[ship.id]
    if not foes then
        local drone = ship:get(require("Modules.Drones.Components").Drone)
        foes = drone and self.defences[drone.carrierId]
    end
    return foes ~= nil and foes[other.id] == true
end

---The ids a ship's guns, pilot and drones take as enemies in its fights, or nil. None for the ship the
---player flies: whom it fires at is the player's choice.
---@param shipId integer
---@return table<integer, boolean>|nil
function FactionManager:attackersOf(shipId)
    local targets = self.defenceTargets[shipId]
    if not targets then return nil end
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    return not (flown and flown.id == shipId) and targets or nil
end

---Sets who defends themselves against whom (`SelfDefenceSystem`, when a fight begins, changes or ends).
---@param defences table<integer, table<integer, boolean>> A ship -> whom it may fire at (`defends`)
---@param targets table<integer, table<integer, boolean>> A ship -> whom it fires at (`attackersOf`)
function FactionManager:setDefences(defences, targets)
    FactionManager.defences, FactionManager.defenceTargets = defences, targets
end

---@param shipId integer
---@return boolean
function FactionManager:inTruce(shipId)
    return self.truces[shipId] == true
end

---Puts a ship under truce, or ends it: it is a target, and its guns fire, by its team then.
---@param shipId integer
---@param on boolean
function FactionManager:setTruce(shipId, on)
    FactionManager.truces[shipId] = on or nil
    local ship = Registry:alive(shipId)
    if ship then self:enlist(ship) end
end

---Ends every truce, where the world is left or made anew: each ship still there is on its own team again.
function FactionManager:clearTruces()
    local truces = FactionManager.truces
    FactionManager.truces = {}
    for shipId in pairs(truces) do
        local ship = Registry:alive(shipId)
        if ship then self:enlist(ship) end
    end
end

---Sets which teams hold their fire at each other whatever their factions' relations, save where one
---hunts the other (`PirateRealmSystem`: a realm and the sides that hold its pass).
---@param peace table<string, table<string, boolean>>
---@param source string|nil Whose peace it is: each source's stands beside the others'
function FactionManager:setPeace(peace, source)
    FactionManager.peaceSources[source or "pass"] = peace
    local all = {}
    for _, one in pairs(FactionManager.peaceSources) do
        for team, others in pairs(one) do
            all[team] = all[team] or {}
            for other in pairs(others) do all[team][other] = true end
        end
    end
    FactionManager.peace = all
end

---Whether a side is at peace with an entity's side (`setPeace`).
---@param own Entity|nil A faction, or a ship of the side: the independent player's ships have no faction
---@param other Entity
---@return boolean
function FactionManager:atPeace(own, other)
    if not own or next(self.peace) == nil then return false end
    local peace = self.peace[self:teamOf(own)]
    local team = peace and self:teamOf(other)
    return team ~= nil and peace[team] == true
end

---Whether a faction's ships fight an entity (`CombatAgentSystem`, `DormantShipSystem`): its side is the
---faction's enemy and not at peace with it (`atPeace`), or the faction hunts its owner. The ship the
---independent player flies is a target of its hunters only, and of the enemies of the realm they serve.
---@param own Entity|nil
---@param other Entity
---@param ship Entity|nil The ship that fights: a factionless one's side is its own, and may hold a peace
---@return boolean
function FactionManager:engages(own, other, ship)
    if self:inTruce(other.id) then return false end
    local faction = self:factionOf(other)
    if faction then
        if self:hunting(own, faction:get(Factions.Faction):getTeam()) then return true end
        return self:isHostile(own or self:sideOf(ship), faction) and not self:atPeace(own or ship, other)
    end
    -- Factionless: an independent's (an enemy of marauders), or the player's.
    local team = self:teamOf(other)
    if self:hunting(own, team) then return true end
    local realm = self:servedBy(team)
    if realm then
        return self:isHostile(own, realm) and not self:atPeace(own or ship, other)
            and not (team == FactionManager.PLAYER_TEAM and self:isMarauders(own))
    end
    return team ~= FactionManager.PLAYER_TEAM and self:isHostile(own, nil) and not self:atPeace(own or ship, other)
end

return FactionManager()
