local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local DamageEvents = require("Shared.Helpers.DamageEvents")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local Economy = require("Modules.Economy.Components")
local AccountManager = require("Modules.Economy.Managers.AccountManager")
local MarketplaceSystem = require("Modules.Economy.Systems.MarketplaceSystem")
local ProjectManager = require("Modules.Projects.Managers.ProjectManager")
local ProjectDefs = require("Shared.Definitions.ProjectDefs")
local ProjectComponent = require("Modules.Projects.Components.ProjectComponent")
local WorldEvents = require("Shared.Helpers.WorldEvents")

-- Design: doc/script/projects.md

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
---   a station told to hire no guards (`setHiring`) opens neither of these two;
--- - an **Escort** project for each unarmed ship that carries, or is loading, cargo through danger
---   (`escortDanger` along its way; a miner's way runs by its rock), funded by the ship: `escortShare` of the cargo's value by the
---   danger, at most `escortMax` and `escortBudgetShare` of its balance, at least `escortMinPayout`;
--- - a **Destroy** project (a bounty) on each attacker seen at a hotspot within `bountyWindowS`,
---   funded by its payer with `bountyShare` of its balance, at most `bountyMax`; given up after
---   `bountyS`;
--- - an **owner-keyed Destroy** project (a bounty on an offender, doc/script/law.md) for each owner a
---   realm here wants (`LawSystem:wantedHere`), on the ship it flies here: funded by the realm with the
---   bounty (as far as it has it), with no time limit. It follows the offender's ship, and ends when the
---   bounty is paid off, decays or is given up, or the offender is gone from the system.
---
---It also keeps who hit each bounty's target, and how hard, in the last `shareS` (`DamageEvents`): a
---bounty is split by those shares. Runs at PreSim.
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
    -- A bounty is split by the damage each ship did its target in this many economy seconds before
    -- the kill (a run of hits with no longer pause counts whole).
    self.shareS = 60
    -- Bounty target id -> { last = id of whom hit it last or false, by = { [attacker id] = { damage, at } } }
    self.shares = {}
end

function SecurityProjectSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    DamageEvents:subscribe(function(victim, attacker, amount)
        local shares = victim and attacker and self.shares[victim.id]
        if not shares then return end
        local now = MarketplaceSystem:now()
        local share = shares.by[attacker.id]
        if not share or now - share.at > self.shareS then
            share = { damage = 0, at = now }
            shares.by[attacker.id] = share
        end
        share.damage, share.at = share.damage + amount, now
        shares.last = attacker.id
    end)
    WorldEvents:subscribe("Captured", function(e) self:onCaptured(e.ship, e.by) end)
end

---A ship with a bounty on it was taken over: the bounties are done, and go to who took it.
---@param ship Entity
---@param by Entity
function SecurityProjectSystem:onCaptured(ship, by)
    local bounties = {}
    for project, data in Registry:view(ProjectComponent) do
        if data.kind == "Destroy" and data:isOpen() and data.target.entity == ship.id then
            bounties[#bounties + 1] = { project = project, data = data }
        end
    end
    table.sort(bounties, function(a, b) return a.project.id < b.project.id end)
    for _, bounty in ipairs(bounties) do
        bounty.data.target.takenBy = by.id
        require("Modules.Projects.Systems.ProjectSystem"):complete(bounty.project, bounty.data)
    end
end

---Follows a bounty's target: its hits are counted from now on.
---@param targetId integer
function SecurityProjectSystem:follow(targetId)
    if not self.shares[targetId] then self.shares[targetId] = { last = false, by = {} } end
end

---Who hit a bounty's target last (its id), or nil.
---@param targetId integer
---@return integer|nil
function SecurityProjectSystem:lastHitOn(targetId)
    local shares = self.shares[targetId]
    return shares and shares.last or nil
end

---Who earns a bounty on a target: each ship that hit it in the last `shareS`, with the damage it did
---then, most first.
---@param targetId integer
---@return { id: integer, damage: number }[]
function SecurityProjectSystem:sharesOf(targetId)
    local list = {}
    local shares = self.shares[targetId]
    if not shares then return list end
    local now = MarketplaceSystem:now()
    for id, share in pairs(shares.by) do
        if now - share.at <= self.shareS and share.damage > 0 then list[#list + 1] = { id = id, damage = share.damage } end
    end
    table.sort(list, function(a, b) return a.damage > b.damage or (a.damage == b.damage and a.id < b.id) end)
    return list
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

---Whether a station hires guards out of its takings.
---@param station Entity
---@return boolean
local function hires(station)
    local data = station:get(ConstructComponents.SpaceStation)
    return not (data and data.noGuards)
end

---Has a station hire guards out of its takings, or stop: then its open Secure and Guard projects end, and what they
---hold goes back to it.
---@param station Entity
---@param hire boolean
function SecurityProjectSystem:setHiring(station, hire)
    local data = station:get(ConstructComponents.SpaceStation)
    if not data then return end
    data.noGuards = not hire or nil
    if hire then return end
    for _, kind in ipairs({ "Secure", "Guard" }) do
        for _, project in ipairs(ProjectManager:openOf(station.id, kind)) do ProjectManager:finish(project, "cancelled") end
    end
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
        if not securedStations[station.id] and hires(station) and threats:threatOf(station) >= self.minThreat then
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
        if faction and hires(station) and not FactionManager:isMarauders(faction) then
            local rate = AccountManager:earningRate(station)
            if not best[faction.id] or rate > best[faction.id].rate then best[faction.id] = { station = station, rate = rate } end
        end
    end
    local guardedFactions = {}
    for stationId in pairs(guarded) do
        local station = Registry:alive(stationId)
        local faction = station and FactionManager:factionOf(station)
        if faction then guardedFactions[faction.id] = true end
    end
    for factionId, entry in pairs(best) do
        if not guardedFactions[factionId] then
            ProjectManager:create({ kind = "Guard", ownerId = entry.station.id, takers = ProjectDefs.Takers.Allied,
                target = { station = entry.station.id } })
        end
    end

    -- The offenders the realms here want: a bounty on each, on the ship it flies.
    self:openWanted(now)
    -- Every open Destroy project's target is followed, whoever opened it (the player's too), so its
    -- bounty finds who hit it.
    local bountied = covered("Destroy", "entity")
    for id in pairs(bountied) do self:follow(id) end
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
                local attacker = Registry:alive(attackerId)
                if attacker and not bountied[attackerId] and now - seen.at <= self.bountyWindowS then
                    if self:postBounty(payer, attackerId) then bountied[attackerId] = true end
                end
            end
        end
    end

    self:openEscorts(now, threats)

    -- Bounty targets no open Destroy project covers any more are not followed.
    for id in pairs(self.shares) do
        if not bountied[id] then self.shares[id] = nil end
    end
end

---Opens a bounty on a ship: a Destroy project of `payer`, funded with `bountyShare` of its balance, at most
---`bountyMax`, and given up after `bountyS`. Nil when that comes to less than `bountyMin`.
---@param payer Entity
---@param targetId integer
---@return Entity|nil project
function SecurityProjectSystem:postBounty(payer, targetId)
    local budget = math.floor(math.min(self.bountyMax, AccountManager:balanceOf(payer) * self.bountyShare))
    if budget < self.bountyMin then return nil end
    self:follow(targetId)
    return ProjectManager:create({ kind = "Destroy", ownerId = payer.id, budget = budget,
        target = { entity = targetId }, failIf = { "After", time = MarketplaceSystem:now() + self.bountyS } })
end

---Whether an open project pays for a ship's destruction.
---@param targetId integer
---@return boolean
function SecurityProjectSystem:hasBounty(targetId)
    return covered("Destroy", "entity")[targetId] == true
end

---What a realm's leader may still set aside for a bounty that holds `held`: never more than stays in the
---account, which pays for the realm's new ships too.
---@param payer Entity
---@param held number
---@return number
local function bountyMeans(payer, held)
    return math.max(0, math.floor((AccountManager:balanceOf(payer) - held) / 2))
end

---Opens a bounty on each offender a realm here wants and that flies a ship here (`LawSystem:wantedHere`),
---funded by the realm with the bounty, as far as its means go (`bountyMeans`); tops an open one up as the
---bounty grows and moves it to the ship the offender flies now; and ends those whose offender is no longer
---wanted here or is gone. One whose target was just destroyed is left as it is until it has paid.
---@param now number
function SecurityProjectSystem:openWanted(now)
    local LawSystem = require("Modules.Factions.Systems.LawSystem")
    local open = {}
    for _, project in ipairs(ProjectManager:all()) do
        local data = ProjectManager:dataOf(project)
        if data.kind == "Destroy" and data:isOpen() and data.target.offender then
            open[data.target.offender .. "@" .. tostring(data.target.realm)] = project
        end
    end
    local def = ProjectDefs.get("Destroy")
    for _, wanted in ipairs(LawSystem:wantedHere()) do
        local key = wanted.owner .. "@" .. tostring(wanted.realm)
        local project = open[key]
        open[key] = nil
        if project then
            local data = ProjectManager:dataOf(project)
            if Registry:alive(data.target.entity) then
                if data.target.entity ~= wanted.ship.id then
                    data.target.entity = wanted.ship.id
                    data.condition = def.done(data.target)
                    if data.contract then data.contract.entity = wanted.ship.id end
                end
                local short = math.min(math.floor(wanted.bounty) - data.escrow,
                    bountyMeans(wanted.payer, data.escrow))
                if short > 0 then ProjectManager:fund(project, short) end
            end
        else
            ProjectManager:create({ kind = "Destroy", ownerId = wanted.payer.id,
                budget = math.min(math.floor(wanted.bounty), bountyMeans(wanted.payer, 0)),
                target = { entity = wanted.ship.id, offender = wanted.owner, realm = wanted.realm, name = wanted.name } })
        end
    end
    -- Offenders no longer wanted here, or no longer here: their bounties end, the escrow goes back. A
    -- target just destroyed is left to its project, which pays for it.
    for _, project in pairs(open) do
        if Registry:alive(ProjectManager:dataOf(project).target.entity) then ProjectManager:finish(project, "cancelled") end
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
            local buyer = Registry:alive(job.destination)
            local from, to = positionOf(ship), buyer and positionOf(buyer)
            local danger = from and to and threats:dangerAlong(from, to) or 0
            -- A miner goes by its rock: out to it, and from it to the buyer.
            local rock = job.stage == "mine" and Registry:alive(job.source)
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
