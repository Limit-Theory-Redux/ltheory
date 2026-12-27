local Registry = require("Core.ECS.Registry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local StartPrices = require("Shared.Economy.StartPrices")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local Economy = require("Modules.Economy.Components")
local ConstructComponents = require("Modules.Constructs.Components")
local CoreComponents = require("Modules.Core.Components")
local Factions = require("Modules.Factions.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local InventoryManager = require("Modules.Economy.Managers.InventoryManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local Reputation = require("Modules.Factions.Managers.Reputation")
local RaidSystem = require("Modules.Factions.Systems.RaidSystem")
local SelfDefenceSystem = require("Modules.Factions.Systems.SelfDefenceSystem")
local PeopleManager = require("Modules.People.Managers.PeopleManager")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectMethods = require("Modules.Projects.Managers.ProjectMethods")
local EntityPosition = require("Shared.Helpers.EntityPosition")

-- Design: doc/script/projects.md, doc/script/factions.md ("Rescues")

---Paid help for a ship under attack: when a raider closes in on an unarmed captain's ship, or it is
---fired on (`RaidBegun`, `HelpCalled`), it opens a Rescue project if its owner can pay. The budget is
---`share` of its cargo's worth, between `minBudget` and `maxBudget`, and at most `balanceShare` of the
---owner's money. Its contract is on the job board for the player and for security captains alike.
---
---The ship is saved once no raid and no fight has been on it for `calmS`, or at once when its raider is
---driven off or destroyed. Whoever did that saved it: the guard the raider broke off from, else the last
---to hit the attacker within `hitS`, else a rescuer that came within `nearM`. With none of them the
---ship got away by itself, and the owner has the money back. It fails with the cargo robbed, the ship
---lost, or after `giveUpS`.
---
---Rescuers (`helpersOf`) join the ship's defenders, so their fire at its attacker is no crime.
---
---The player's own ships open none: whom the player pays is the player's to say. The open rescues are
---looked at every `tickS`, and nothing is done for a ship that is in none.
---@class RescueProjectSystem
---@overload fun(self: RescueProjectSystem): RescueProjectSystem class internal
---@overload fun(): RescueProjectSystem class external
local RescueProjectSystem = Class("RescueProjectSystem", function(self)
    self:registerVars()
    self:clear()
    self:registerEvents()
end)

function RescueProjectSystem:registerVars()
    self.share = 0.3
    self.minBudget = 150
    self.maxBudget = 4000
    self.balanceShare = 0.1
    self.giveUpS = 600
    self.tickS = 1
    self.calmS = 10
    self.hitS = 60
    self.nearM = 10e3
    -- Seconds after a rescue has ended until the same ship pays for another.
    self.againS = 120
end

---Forgets who hit whom and which ships were helped lately, for a new world.
function RescueProjectSystem:clear()
    ---@type table<integer, { by: Entity|nil, at: number }> The attackers of the open rescues: who hit each last, and when
    self.attackers = {}
    ---@type table<integer, number> Ship id -> when its last rescue ended
    self.endedAt = {}
    self.untilTick = 0
end

function RescueProjectSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    WorldEvents:subscribe("RaidBegun", function(e) self:call(e.ship, e.by) end)
    WorldEvents:subscribe("HelpCalled", function(e) self:call(e.ship, e.by) end)
    WorldEvents:subscribe("RaidEnded", function(e) self:onRaidEnded(e) end)
    -- It gave up: no one can save it any more.
    WorldEvents:subscribe("Surrendered", function(e)
        local project, data = self:of(e.ship)
        if project and not data.target.safe then ProjectManager:finish(project, "failed") end
    end)
    WorldEvents:subscribe("ProjectEnded", function(e) self:onProjectEnded(e.project) end)
    DamageEvents:subscribe(function(victim, attacker)
        local hit = attacker and self.attackers[victim.id]
        if hit then hit.by, hit.at = attacker, MarketplaceSystem:now() end
    end)
end

---The open Rescue projects, in the order they were made.
---@return { project: Entity, data: ProjectComponent }[]
function RescueProjectSystem:open()
    local list = {}
    for project, data in Registry:view(ProjectComponent) do
        if data.kind == "Rescue" and data:isOpen() then list[#list + 1] = { project = project, data = data } end
    end
    table.sort(list, function(a, b) return a.project.id < b.project.id end)
    return list
end

---The open rescue of a ship, or nil.
---@param ship Entity
---@return Entity|nil project, ProjectComponent|nil data
function RescueProjectSystem:of(ship)
    for project, data in Registry:view(ProjectComponent) do
        if data.kind == "Rescue" and data:isOpen() and data.target.ward == ship.id then return project, data end
    end
    return nil, nil
end

---What the ship's owner pays for its rescue; 0 when they can't pay enough.
---@param ship Entity
---@return integer
function RescueProjectSystem:budgetFor(ship)
    local inventory, worth = ship:get(Economy.Inventory), 0
    for itemId in pairs(inventory and inventory:getInventory() or {}) do
        worth = worth + (StartPrices:of(itemId) or 0) * InventoryManager:count(inventory, itemId)
    end
    local pay = math.max(self.minBudget, math.min(self.maxBudget, worth * self.share))
    local budget = math.floor(math.min(pay, AccountManager:balanceOf(ship) * self.balanceShare))
    return budget >= self.minBudget and budget or 0
end

---Whether a rescue is called against one of the player's ships: the player is not offered it.
---@param data ProjectComponent
---@return boolean
function RescueProjectSystem:againstPlayer(data)
    local attacker = Registry:alive(data.target.attacker)
    return attacker ~= nil and Reputation:isPlayers(attacker)
end

---A ship calls for help against an attacker: it offers to pay for it, unless it does already.
---@param ship Entity
---@param attacker Entity
---@return Entity|nil project
function RescueProjectSystem:call(ship, attacker)
    if ship:get(ConstructComponents.WeaponControl) or Reputation:isPlayers(ship)
        or not PeopleManager:commandOf(ship, Economy.EconomyAgent) then
        return nil
    end
    local now = MarketplaceSystem:now()
    local project, data = self:of(ship)
    if project then
        data.target.attacker, data.target.calmAt = attacker.id, nil
        self.attackers[attacker.id] = self.attackers[attacker.id] or { at = now }
        return project
    end
    local ended = self.endedAt[ship.id]
    if ended and now >= ended and now - ended < self.againS then return nil end
    local budget = self:budgetFor(ship)
    if budget <= 0 then return nil end
    local untilTime = now + self.giveUpS
    project = ProjectManager:create({
        kind = "Rescue", ownerId = ship.id, budget = budget, takers = ProjectDefs.Takers.Anyone,
        target = { ward = ship.id, attacker = attacker.id, untilTime = untilTime },
        failIf = { "Any", { "Gone", entity = ship.id }, { "After", time = untilTime } },
    })
    if not project then return nil end
    self.attackers[attacker.id] = { at = now }
    -- On the board at once: a raid leaves no time to wait for the next look at the projects.
    ProjectMethods.plan(project, project:get(ProjectComponent))
    return project
end

---The rescuers of a ship: the armed ships escorting it (security that took the contract among them),
---and the ship the player flies while they follow the contract.
---@param project Entity
---@param ward Entity
---@return Entity[]
function RescueProjectSystem:helpersOf(project, ward)
    local list = {}
    for ship, combat in Registry:view(Factions.CombatAgent) do
        if combat.task == Enums.CombatTask.Escort and combat.ward == ward.id then list[#list + 1] = ship end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
    local flown = require("Modules.Player.Managers.PlayerManager"):getShip()
    if flown and require("Modules.Missions.Sources.ContractMissions").missionOf(project) then list[#list + 1] = flown end
    return list
end

---Whether a ship may be paid for a rescue: not the ship itself, another of its owner's or its attacker,
---and one that may take the contract.
---@param data ProjectComponent
---@param ward Entity
---@param ship Entity|nil
---@return boolean
function RescueProjectSystem:mayEarn(data, ward, ship)
    if not ship or ship.id == ward.id or ship.id == data.target.attacker or not Registry:hasEntity(ship) then
        return false
    end
    return ship:get(Economy.Ownership) ~= nil and ProjectMethods.ownerIdOf(ship) ~= ProjectMethods.ownerIdOf(ward)
        and ProjectMethods.mayTake(data, ship)
end

---Who saved a ship whose attacker is gone: the last to hit it, else the nearest rescuer beside the ship.
---@param project Entity
---@param data ProjectComponent
---@param ward Entity
---@return Entity|nil
function RescueProjectSystem:saverOf(project, data, ward)
    local hit = self.attackers[data.target.attacker]
    local by = hit and hit.by and MarketplaceSystem:now() - hit.at <= self.hitS and Registry:hasEntity(hit.by)
        and SelfDefenceSystem.launcherOf(hit.by) or nil
    if self:mayEarn(data, ward, by) then return by end
    local here, best = EntityPosition.Get(ward), nil
    local nearest = ScaleConfig:toGameUnits(self.nearM, "starSystem")
    for _, ship in ipairs(self:helpersOf(project, ward)) do
        local d = here:distance(EntityPosition.Get(ship))
        if d <= nearest and self:mayEarn(data, ward, ship) then best, nearest = ship, d end
    end
    return best
end

---The ship is out of danger: its project is done at its next look (`ProjectConditions` `Saved`), and
---pays whoever saved it. The crew thanks them.
---@param project Entity
---@param data ProjectComponent
---@param ward Entity
---@param by Entity|nil Who drove the attacker off, when it is known
function RescueProjectSystem:settle(project, data, ward, by)
    if data.target.safe then return end
    by = by and Registry:hasEntity(by) and SelfDefenceSystem.launcherOf(by) or nil
    local saver = self:mayEarn(data, ward, by) and by or self:saverOf(project, data, ward)
    data.target.safe, data.target.savedBy = true, saver and saver.id or nil
    if not saver then return end
    RaidSystem:thank(ward, saver)
    -- After a raid the ship thanks the guard itself (`RadioSystem:onRaidEnded`).
    if not by then
        require("Modules.Comms.Systems.RadioSystem"):ask { kind = "saved", sender = ward, other = saver }
    end
    Log.Info("[Rescue] %s was saved by %s", tostring(ward), tostring(saver))
end

---@param e { ship: Entity, outcome: RaidOutcome, by: Entity|nil }
function RescueProjectSystem:onRaidEnded(e)
    local project, data = self:of(e.ship)
    local health = e.ship:get(CoreComponents.Health)
    if not project or data.target.safe or (health and health:isDestroyed()) then return end
    if e.outcome == "robbed" then
        ProjectManager:finish(project, "failed")
    elseif (e.outcome == "drivenOff" or e.outcome == "destroyed") and not RaidSystem:on(e.ship) then
        self:settle(project, data, e.ship, e.by)
    end
end

---@param project Entity
function RescueProjectSystem:onProjectEnded(project)
    local data = ProjectManager:dataOf(project)
    if data and data.kind == "Rescue" then self.endedAt[data.target.ward] = MarketplaceSystem:now() end
end

---Looks at the open rescues: rescuers join the defence, and a ship calm for `calmS` is saved.
---@param now number
function RescueProjectSystem:update(now)
    local attackers = {}
    for _, rescue in ipairs(self:open()) do
        local project, data = rescue.project, rescue.data
        local t = data.target
        local ward = Registry:alive(t.ward)
        -- A rescue whose attacker is gone may have none left to name.
        if t.attacker then attackers[t.attacker] = self.attackers[t.attacker] or { at = now } end
        local health = ward and ward:get(CoreComponents.Health)
        if health and health:isDestroyed() then
            -- A wreck until it leaves the scene: it can't be saved any more.
            ProjectManager:finish(project, "failed")
        elseif ward and not t.safe then
            for _, ship in ipairs(self:helpersOf(project, ward)) do SelfDefenceSystem:join(ward, ship) end
            local hitAt = SelfDefenceSystem:lastAttackOn(ward)
            if RaidSystem:on(ward) or (hitAt and now - hitAt < self.calmS) then
                t.calmAt = nil
            else
                t.calmAt = t.calmAt or now
                -- A fight's last hit counts as the start of the calm already.
                if hitAt or now - t.calmAt >= self.calmS then self:settle(project, data, ward) end
            end
        end
    end
    self.attackers = attackers
    for id, at in pairs(self.endedAt) do
        if now - at >= self.againS or now < at then self.endedAt[id] = nil end
    end
end

---@param e EventData
function RescueProjectSystem:onPreSim(e)
    local dt = e:deltaTime()
    if dt <= 0 then return end
    self.untilTick = self.untilTick - dt
    if self.untilTick > 0 then return end
    self.untilTick = self.tickS
    self:update(MarketplaceSystem:now())
end

return RescueProjectSystem()
