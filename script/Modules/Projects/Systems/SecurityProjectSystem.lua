local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")

-- Design: doc/script/projects.md

---@param id integer|nil
---@return Entity|nil
local function alive(id)
    if not id then return nil end
    local entity = Entity(id)
    return Registry:hasEntity(entity) and entity or nil
end

---@param entity Entity
---@return Position|nil
local function positionOf(entity)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    local body = rbCmp and rbCmp:getRigidBody()
    return body and body:getPos() or nil
end

---Opens the security projects (doc/script/projects.md) every `checkS`, so the job board's security
---work is their contracts:
---
--- - a **Secure** project for each station whose threat (`ThreatSystem`) is at least `minThreat`,
---   funded with `securityShare` of what the station earns over `stationBudgetS`; and for each danger
---   hotspot of at least `sweepDanger`, funded by whom it hurt (`payer`) with `sweepBudgetShare` of
---   its balance. Done once calm for `calmS`, given up after `giveUpS`; any captain not hostile to
---   the owner may take its contracts (the player too);
--- - a standing **Guard** project at each faction's best earning station (not the marauders');
--- - an **Escort** project for each unarmed ship that carries, or is loading, cargo through danger
---   (`escortDanger` along its way; a miner's way runs by its rock), funded by the ship: `escortShare` of the cargo's value by the
---   danger, at most `escortMax` and `escortBudgetShare` of its balance, at least `escortMinPayout`;
--- - a **Destroy** project (a bounty) on each attacker seen at a hotspot within `bountyWindowS`,
---   funded by its payer with `bountyShare` of its balance, at most `bountyMax`; given up after
---   `bountyS`.
---
---It also keeps who hit each bounty's target last (`DamageEvents`), for the bounty. Runs at PreSim.
---@class SecurityProjectSystem
local SecurityProjectSystem = Class("SecurityProjectSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

function SecurityProjectSystem:registerVars()
    self.profiler = QuickProfiler("SecurityProjectSystem", false, false)
    self.checkS = 2
    self.untilCheck = 0
    self.minThreat = 1
    self.securityShare = 0.25
    self.stationBudgetS = 600
    self.sweepDanger = 1
    self.sweepBudgetShare = 0.06
    self.calmS = 30
    self.giveUpS = 1800
    self.escortDanger = 0.5
    self.escortShare = 0.15
    self.escortMax = 1500
    self.escortBudgetShare = 0.05
    self.escortMinPayout = 50
    self.escortGiveUpS = 600
    self.bountyWindowS = 30
    self.bountyShare = 0.01
    self.bountyMax = 600
    self.bountyMin = 50
    self.bountyS = 900
    -- Bounty target id -> the id of whom hit it last.
    self.lastHit = {}
end

function SecurityProjectSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker)
        if victim and attacker and self.lastHit[victim.id] ~= nil then self.lastHit[victim.id] = attacker.id end
    end)
end

---Who hit a bounty's target last (its id), or nil.
---@param targetId integer
---@return integer|nil
function SecurityProjectSystem:lastHitOn(targetId)
    local id = self.lastHit[targetId]
    return id ~= false and id or nil
end

---@param e EventData
function SecurityProjectSystem:onPreSim(e)
    self.untilCheck = self.untilCheck - e:deltaTime()
    if self.untilCheck > 0 then return end
    self.untilCheck = self.checkS
    self.profiler:start()
    self:check()
    self.profiler:stop()
end

---What the open projects of a kind cover: the target field's values.
---@param kind string
---@param field string
---@return table<any, boolean>
local function covered(kind, field)
    local set = {}
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == kind and data:isOpen() and data.target[field] ~= nil then set[data.target[field]] = true end
    end
    return set
end

function SecurityProjectSystem:check()
    local now = MarketplaceSystem:now()
    local threats = require("Modules.Factions.Systems.ThreatSystem")
    local FactionManager = require("Modules.Factions.Managers.FactionManager")
    local securedStations, securedSpots = covered("Secure", "station"), covered("Secure", "spot")

    local stations = {}
    for station in Registry:view(Economy.Marketplace) do
        if positionOf(station) then stations[#stations + 1] = station end
    end
    table.sort(stations, function(a, b) return a.id < b.id end)

    for _, station in ipairs(stations) do
        if not securedStations[station.id] and threats:threatOf(station) >= self.minThreat then
            local budget = math.floor(self.securityShare * AccountManager:earningRate(station) * self.stationBudgetS)
            if budget > 0 then
                ProjectManager:create({ kind = "Secure", ownerId = station.id, budget = budget,
                    takers = ProjectDefs.Takers.Anyone,
                    target = { station = station.id, level = self.minThreat, calmS = self.calmS },
                    failIf = { "After", time = now + self.giveUpS } })
            end
        end
    end

    -- The guards: one standing project a faction, at its best earning station.
    local guarded, best = covered("Guard", "station"), {}
    for _, station in ipairs(stations) do
        local faction = FactionManager:factionOf(station)
        if faction and not FactionManager:isMarauders(faction) then
            local rate = AccountManager:earningRate(station)
            if not best[faction.id] or rate > best[faction.id].rate then best[faction.id] = { station = station, rate = rate } end
        end
    end
    local guardedFactions = {}
    for stationId in pairs(guarded) do
        local station = alive(stationId)
        local faction = station and FactionManager:factionOf(station)
        if faction then guardedFactions[faction.id] = true end
    end
    for factionId, entry in pairs(best) do
        if not guardedFactions[factionId] then
            ProjectManager:create({ kind = "Guard", ownerId = entry.station.id, takers = ProjectDefs.Takers.Allied,
                target = { station = entry.station.id } })
        end
    end

    -- Every open Destroy project's target is followed, whoever opened it (the player's too), so its
    -- bounty finds who hit it last.
    local bountied = covered("Destroy", "entity")
    for id in pairs(bountied) do
        if self.lastHit[id] == nil then self.lastHit[id] = false end
    end
    for _, spot in ipairs(threats:getHotspots()) do
        local payer = spot.payer
        if payer and Registry:hasEntity(payer) and spot.faction and Registry:hasEntity(spot.faction) then
            if not securedSpots[spot.id] and spot.danger >= self.sweepDanger then
                local budget = math.floor(AccountManager:balanceOf(payer) * self.sweepBudgetShare)
                if budget > 0 then
                    ProjectManager:create({ kind = "Secure", ownerId = payer.id, budget = budget,
                        takers = ProjectDefs.Takers.Anyone,
                        target = { spot = spot.id, level = self.sweepDanger, calmS = self.calmS },
                        failIf = { "After", time = now + self.giveUpS } })
                end
            end
            for attackerId, seen in pairs(spot.attackers) do
                local attacker = alive(attackerId)
                if attacker and not bountied[attackerId] and now - seen.at <= self.bountyWindowS then
                    local budget = math.floor(math.min(self.bountyMax, AccountManager:balanceOf(payer) * self.bountyShare))
                    if budget >= self.bountyMin then
                        bountied[attackerId] = true
                        self.lastHit[attackerId] = false
                        ProjectManager:create({ kind = "Destroy", ownerId = payer.id, budget = budget,
                            target = { entity = attackerId }, failIf = { "After", time = now + self.bountyS } })
                    end
                end
            end
        end
    end

    self:openEscorts(now, threats)

    -- Bounty targets no open Destroy project covers any more are not followed.
    for id in pairs(self.lastHit) do
        if not bountied[id] then self.lastHit[id] = nil end
    end
end

---An Escort project for each unarmed ship that carries, or is loading, cargo to sell through
---danger: opened while it still loads or leaves port, so an escort can meet it there.
---@param now number
---@param threats ThreatSystem
function SecurityProjectSystem:openEscorts(now, threats)
    local PeopleManager = require("Modules.People.Managers.PeopleManager")
    local WeaponControl = require("Modules.Constructs.Components").WeaponControl
    local EconomyAgentSystem = require("Modules.Economy.Systems.EconomyAgentSystem")
    local escorted = covered("Escort", "ward")
    for commander, agent in Registry:iterEntities(Economy.EconomyAgent) do
        local job = agent.job
        local ship = job and job.sellPrice and job.destination and PeopleManager:postOf(commander)
        if ship and not escorted[ship.id] and Registry:hasEntity(ship) and not ship:get(WeaponControl)
            and EconomyAgentSystem:escortable(ship, agent) then
            local buyer = alive(job.destination)
            local from, to = positionOf(ship), buyer and positionOf(buyer)
            local danger = from and to and threats:dangerAlong(from, to) or 0
            -- A miner goes by its rock: out to it, and from it to the buyer.
            local rock = job.stage == "mine" and alive(job.source)
            local at = rock and positionOf(rock)
            if at and from and to then danger = math.max(threats:dangerAlong(from, at), threats:dangerAlong(at, to)) end
            if danger >= self.escortDanger then
                local value = (job.quantity or 0) * (job.sellPrice or 0)
                local budget = math.floor(math.min(self.escortMax, value * self.escortShare * math.min(danger, 3),
                    AccountManager:balanceOf(ship) * self.escortBudgetShare))
                if budget >= self.escortMinPayout then
                    ProjectManager:create({ kind = "Escort", ownerId = ship.id, budget = budget,
                        takers = ProjectDefs.Takers.Anyone, target = { ward = ship.id },
                        failIf = { "Any", { "Gone", entity = ship.id }, { "After", time = now + self.escortGiveUpS } } })
                end
            end
        end
    end
end

return SecurityProjectSystem()
