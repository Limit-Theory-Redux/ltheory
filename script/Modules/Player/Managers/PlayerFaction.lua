local Registry = require("Core.ECS.Registry")
local Economy = require("Modules.Economy.Components")
local Factions = require("Modules.Factions.Components")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local TerritoryManager = require("Modules.Factions.Managers.TerritoryManager")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local PlayerManager = require("Modules.Player.Managers.PlayerManager")

-- Design: doc/script/player.md (player faction)

---The player's own faction. The player charters it at the station they are docked at (`charter`), for
---`charterFee` paid to the station: a faction of the player's kind (`Enums.FactionType.Player`), the
---player its member, so their ships and stations are its own.
---
---Chartered in space another faction governs (`TerritoryManager`), it swears to the governor, as a
---sub-faction of the history does (`AllegianceComponent`, loyalty `startLoyalty`):
--- - its traders pay the realm's markets the domestic tax (`FactionManager:sameRealm`);
--- - every `levyPeriodS` it pays the liege its levy (`TerritoryManager:levyOf`) of what the player
---   earned in that time;
--- - the liege takes the side of its sub-factions: whoever hits them, it turns against too
---   (`FactionSystem`).
---
---It may declare its independence (`declareIndependence`), by the history's rule: a faction at least
---`warRatio` of its liege's strength here (ships) goes to war with it, a weaker one splits coldly.
---
---Saved with the game (`Modules/Player/Save`).
---@class PlayerFaction
local PlayerFaction = Class("PlayerFaction", function(self)
    self.charterFee = 50000
    self.startLoyalty = 0.7
    self.levyPeriodS = 300
    self.warRatio = 0.5
    self.defaultName = "Free Company"
    self:clear()
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
end)

---Forgets the faction (the game ended).
function PlayerFaction:clear()
    ---@type integer|nil The faction entity
    self.faction = nil
    -- The player's balance when the last levy was paid, and when the next is due (economy seconds).
    self.lastBalance = nil
    self.nextLevyAt = nil
    -- The levies paid: the last one and in all.
    self.lastLevy, self.levyPaid = 0, 0
end

---@return Entity|nil faction The player's faction
function PlayerFaction:get()
    return Registry:alive(self.faction)
end

---Why the player can't charter a faction at `station` now, or nil when they can.
---@param station Entity|nil
---@return string|nil reason
function PlayerFaction:whyNot(station)
    local player = PlayerManager:getPlayer()
    if not player then return "no player" end
    if self:get() then return "you have a faction" end
    if not station or not FactionManager:factionOf(station) then return "no station to charter at" end
    if AccountManager:balanceOf(player) < self.charterFee then return "not enough credits" end
    return nil
end

---Gives every ship and station the player owns its faction's weapons team.
---@param player Entity
local function enlistAll(player)
    for entity, ownership in Registry:view(Economy.Ownership) do
        if ownership:getOwner() == player.id then FactionManager:enlist(entity) end
    end
end

---Charters the player's faction at `station`, named `name`. In space another faction governs, at peace
---with the player, it swears to the governor. Returns the faction, or nil and why not.
---@param station Entity
---@param name string|nil
---@return Entity|nil faction, string|nil reason
function PlayerFaction:charter(station, name)
    local why = self:whyNot(station)
    if why then return nil, why end
    local player = PlayerManager:getPlayer()
    if AccountManager:payUpTo(player, station, self.charterFee, "charter") < self.charterFee then
        return nil, "the fee could not be paid"
    end
    local faction = FactionManager:create({ type = Enums.FactionType.Player,
        name = name or self.defaultName })
    local membership = player:get(Factions.FactionMembership)
    if membership then membership:setFaction(faction.id) else player:add(Factions.FactionMembership(faction.id)) end
    self.faction = faction.id
    enlistAll(player)
    local governor = TerritoryManager:governorOf(station)
    if governor and governor ~= faction and not FactionManager:isHostile(faction, governor) then
        local liegeName = governor:get(Factions.Faction):getName()
        faction:add(Factions.Allegiance(governor.id, liegeName, self.startLoyalty))
        local d = 0.8 * self.startLoyalty
        FactionManager:setBaseline(faction, governor, d)
        FactionManager:setRelation(faction, governor, d)
    end
    self.lastBalance = AccountManager:balanceOf(player)
    self.nextLevyAt = MarketplaceSystem:now() + self.levyPeriodS
    Log.Info("[PlayerFaction] chartered %s%s", faction:get(Factions.Faction):getName(),
        FactionManager:liegeOf(faction) and " sworn to its governor" or "")
    return faction
end

---The player's liege, when sworn to one here.
---@return Entity|nil
function PlayerFaction:liege()
    return FactionManager:liegeOf(self:get())
end

---A faction's ships in the scene: the spawner's agents of it, and the player's own ship.
---@param faction Entity
---@return integer
local function shipsOf(faction)
    local n = 0
    for _, entry in ipairs(require("Modules.Spawning.Systems.SpawnerSystem"):getAgents()) do
        if Registry:hasEntity(entry.entity) and FactionManager:factionOf(entry.entity) == faction then n = n + 1 end
    end
    local ship = PlayerManager:getShip()
    if ship and FactionManager:factionOf(ship) == faction then n = n + 1 end
    return n
end

---Declares the player's faction independent of its liege: at war with it when the player has at least
---`warRatio` of its ships here, else a cold split. Returns whether it is at war, or nil and why not.
---@return boolean|nil war, string|nil reason
function PlayerFaction:declareIndependence()
    local faction = self:get()
    local liege = self:liege()
    if not faction or not liege then return nil, "sworn to no one" end
    local war = self:independenceOutlook()
    faction:remove(Factions.Allegiance)
    local d, baseline = -0.1, -0.1
    if war then d, baseline = -0.8, -0.6 end
    FactionManager:setBaseline(faction, liege, baseline)
    FactionManager:setRelation(faction, liege, d)
    Log.Info("[PlayerFaction] %s declares its independence of %s%s", faction:get(Factions.Faction):getName(),
        liege:get(Factions.Faction):getName(), war and ", at war" or "")
    return war
end

---Pays the liege its levy of what the player earned since the last.
---@param now number
function PlayerFaction:payLevy(now)
    local player = PlayerManager:getPlayer()
    local liege = self:liege()
    self.nextLevyAt = now + self.levyPeriodS
    if not player then return 0 end
    local balance = AccountManager:balanceOf(player)
    local earned = balance - (self.lastBalance or balance)
    local paid = 0
    if liege and earned > 0 and not FactionManager:isHostile(self:get(), liege) then
        paid = AccountManager:payUpTo(player, liege, earned * TerritoryManager:levyOf(liege), "levy")
    end
    self.lastBalance = AccountManager:balanceOf(player)
    self.lastLevy, self.levyPaid = paid, self.levyPaid + paid
    return paid
end

---What declaring independence would bring now: war (the faction has at least `warRatio` of its
---liege's ships here) or a cold split; nil when sworn to no one.
---@return boolean|nil war, integer ships, integer liegeShips
function PlayerFaction:independenceOutlook()
    local faction, liege = self:get(), self:liege()
    if not faction or not liege then return nil, 0, 0 end
    local own, theirs = shipsOf(faction), shipsOf(liege)
    return own >= self.warRatio * math.max(1, theirs), own, theirs
end

---@param e EventData
function PlayerFaction:onPostSim(e)
    if not self.faction or not self.nextLevyAt then return end
    local now = MarketplaceSystem:now()
    if now >= self.nextLevyAt then self:payLevy(now) end
end

return PlayerFaction()
