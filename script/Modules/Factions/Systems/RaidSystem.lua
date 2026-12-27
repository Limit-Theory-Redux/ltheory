local Registry = require("Core.ECS.Registry")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local FactionManager = require("Modules.Factions.Managers.FactionManager")
local Reputation = require("Modules.Factions.Managers.Reputation")
local SelfDefenceSystem = require("Modules.Factions.Systems.SelfDefenceSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local StandingDefs = require("Shared.Definitions.StandingDefs")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/factions.md ("Raids")

---The raids under way in the scene: a raider closing in on its prey (`CombatAgentSystem` tells of it),
---until it has the cargo, is driven off or destroyed, or lost its prey. A raid's start and end are world
---events (`RaidBegun`, `RaidEnded`).
---
---A raider within `alarmM` of its prey is as good as an attack: the prey defends itself as a ship under
---fire does (`SelfDefenceSystem:threaten`): it runs, and calls the patrols near it.
---
---Whoever drives the raider off saved the ship: security or an armed player who came close, or whoever hit
---the raider before it was destroyed. Its crew remembers them, and its realm thinks better of theirs
---(`thank`), once in `thanksS` for the same ship. Raids are not saved.
---
---The cost is the raids' own: nothing is done for a ship that is in none.
---@class RaidSystem
---@overload fun(self: RaidSystem): RaidSystem class internal
---@overload fun(): RaidSystem class external
local RaidSystem = Class("RaidSystem", function(self)
    self.alarmM = 12e3
    -- Seconds without the raider near its prey until the prey has got away.
    self.lostS = 20
    self.tickS = 1
    self.thanksS = 600
    self:clear()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker) self:onHit(victim, attacker) end)
end)

---@class Raid
---@field raider Entity
---@field victim Entity
---@field since number Economy seconds
---@field nearAt number When the raider was near its prey last
---@field hitBy Entity|nil Whose hit on the raider was the last

---@alias RaidOutcome "robbed"|"drivenOff"|"destroyed"|"escaped"|"lost"
---"robbed" the raider has the cargo, "drivenOff" it broke off from a guard, "destroyed" it is gone,
---"escaped" its prey got away, "lost" the prey is gone

---Forgets every raid, for a new world.
function RaidSystem:clear()
    ---@type table<integer, Raid> Raider id -> its raid
    self.raids = {}
    ---@type table<integer, number> Ship id -> when someone was thanked for saving it last
    self.thankedAt = {}
    self.untilTick = 0
    require("Modules.Factions.Managers.HoldUp"):clear()
end

---The raid on a ship, or nil.
---@param ship Entity
---@return Raid|nil
function RaidSystem:on(ship)
    for _, raid in pairs(self.raids) do
        if raid.victim.id == ship.id then return raid end
    end
    return nil
end

---A raider is within `alarmM` of its prey, told every scan while it is.
---@param raider Entity
---@param victim Entity
---@param now number
function RaidSystem:closing(raider, victim, now)
    local raid = self.raids[raider.id]
    if raid and raid.victim.id ~= victim.id then
        self:finish(raid, "escaped")
        raid = nil
    end
    if raid then
        raid.nearAt = now
    else
        self.raids[raider.id] = { raider = raider, victim = victim, since = now, nearAt = now }
        WorldEvents:report("RaidBegun", { ship = victim, by = raider })
    end
    SelfDefenceSystem:threaten(victim, raider, now)
end

---A raider breaks off because `guard` came close.
---@param raider Entity
---@param guard Entity
function RaidSystem:drivenOff(raider, guard)
    local raid = self.raids[raider.id]
    if raid then self:finish(raid, "drivenOff", guard) end
end

---A raider's prey got away.
---@param raider Entity
function RaidSystem:escaped(raider)
    local raid = self.raids[raider.id]
    if raid then self:finish(raid, "escaped") end
end

---A raider has what it came for.
---@param raider Entity
---@param taken { cargo: { item: integer, count: integer }[]|nil, credits: number|nil }|nil What it took
function RaidSystem:robbed(raider, taken)
    local raid = self.raids[raider.id]
    if raid then self:finish(raid, "robbed", nil, taken) end
end

---@param victim Entity
---@param attacker Entity|nil
function RaidSystem:onHit(victim, attacker)
    local raid = self.raids[victim.id]
    if raid and attacker and attacker.id ~= victim.id then raid.hitBy = attacker end
end

---@param raid Raid
---@param outcome RaidOutcome
---@param by Entity|nil Who saved the ship
---@param taken { cargo: { item: integer, count: integer }[]|nil, credits: number|nil }|nil
function RaidSystem:finish(raid, outcome, by, taken)
    self.raids[raid.raider.id] = nil
    local victim = Registry:alive(raid.victim.id)
    if not victim then return end
    by = by and Registry:alive(by.id) or nil
    if by then self:thank(victim, by) end
    WorldEvents:report("RaidEnded", { ship = victim, raider = Registry:alive(raid.raider.id), outcome = outcome,
        by = by, cargo = taken and taken.cargo, credits = taken and taken.credits })
end

---Someone saved a ship: its crew remembers it, and its realm thinks better of them: of the player
---(`Reputation:rescued`), or of another captain's faction.
---@param victim Entity
---@param by Entity
function RaidSystem:thank(victim, by)
    local now = MarketplaceSystem:now()
    if now - (self.thankedAt[victim.id] or -math.huge) < self.thanksS then return end
    self.thankedAt[victim.id] = now
    if Reputation:isPlayers(by) then
        Reputation:rescued(victim)
    else
        local own, theirs = FactionManager:factionOf(victim), FactionManager:factionOf(by)
        if own and theirs and own.id ~= theirs.id then FactionManager:adjust(own, theirs, StandingDefs.rescueGain) end
    end
    PeopleManager:experienceAll(victim, "Rescued", by.id)
    WorldEvents:report("ShipSaved", { ship = victim, by = by })
end

---Ends the raids whose raider or prey is gone, or whose prey got away.
---@param now number
function RaidSystem:update(now)
    local over = {}
    for _, raid in pairs(self.raids) do
        if not Registry:alive(raid.raider.id) then
            over[#over + 1] = { raid, "destroyed", raid.hitBy }
        elseif not Registry:alive(raid.victim.id) then
            over[#over + 1] = { raid, "lost" }
        elseif now - raid.nearAt > self.lostS or now < raid.nearAt then
            over[#over + 1] = { raid, "escaped" }
        end
    end
    table.sort(over, function(a, b) return a[1].raider.id < b[1].raider.id end)
    for _, o in ipairs(over) do self:finish(o[1], o[2], o[3]) end
end

---@param e EventData
function RaidSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.tickS
    if next(self.raids) then self:update(MarketplaceSystem:now()) end
end

return RaidSystem()
