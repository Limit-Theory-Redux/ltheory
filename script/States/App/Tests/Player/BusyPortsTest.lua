-- Docks the player at a station whose ports are all taken: starts the default scenario with its
-- economy, puts the player's ship by the first station and fills its ports with the economy's ships.
--   1. Every port is held by a ship still flying in: the dock key docks the player at once, and the
--      ship farthest off gives up its port.
--   2. Every port holds a docked ship that won't leave: the dock key waits, and the HUD says so.
--      When a port frees, the player docks without pressing again.
--   3. The undock key calls the wait off.
--   4. A hauler that can't get a port to sell at gives the job up after `maxLegS`, also when it got
--      one on the way and lost it.
-- The economy's ships stay in the scene for the whole test (no dormancy).
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr Tests/Player/BusyPortsTest
-- Design: doc/script/player.md

local PhysicsComponents   = require('Modules.Physics.Components')
local Constructs          = require('Modules.Constructs.Components')
local Docking             = require('Modules.Docking.Components')
local DockingSystem       = require('Modules.Docking.Systems.DockingSystem')
local Scenarios           = require('Config.Scenarios')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local Registry            = require('Core.ECS.Registry')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Game                = require('States.App.LTheoryRedux')
local DormantShipSystem   = require('Modules.Presence.Systems.DormantShipSystem')
local Presence            = require('Modules.Presence.Components')
local Economy             = require('Modules.Economy.Components')
local EconomyAgentSystem  = require('Modules.Economy.Systems.EconomyAgentSystem')
local PeopleManager       = require('Modules.People.Managers.PeopleManager')
local Items               = require('Shared.Registries.Items')

---@class BusyPortsTest: LimitTheoryRedux
local BusyPortsTest = Subclass("BusyPortsTest", Game)

-- Frames each step may take: the dock key's station is looked for four times a second.
local STEP_FRAMES = 600

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
BusyPortsTest.autostartScenario = scenario
BusyPortsTest.autostartSeed = 1

function BusyPortsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("BusyPortsTest: FAILED: " .. what, ...)
    end
    return ok
end

function BusyPortsTest:finish()
    -- The economy's ships give their ports up again.
    DockingSystem:setYieldRule(self.yieldRule)
    Log.Info("BusyPortsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---@param step string
function BusyPortsTest:go(step)
    self.step, self.stepFrames = step, 0
end

---The station's ports for ships of the player's size (its large berths aside).
---@return DockingPort[]
function BusyPortsTest:ports()
    local out = {}
    for _, port in ipairs(self.station:get(Docking.DockingPorts):getPorts()) do
        if not port.berth then out[#out + 1] = port end
    end
    return out
end

---Empties the station's ports and has as many of the economy's ships (not docking anywhere) ask for
---them as there are ports. The ships asking.
---@return Entity[]
function BusyPortsTest:fillPorts()
    for _, port in ipairs(self:ports()) do
        local holder = port.occupant and require('Core.ECS.Entity')(port.occupant)
        if holder and Registry:hasEntity(holder) then DockingSystem:release(holder) end
    end
    local ships = {}
    for ship in Registry:view(Constructs.ControlInput) do
        if #ships == #self:ports() then break end
        if ship ~= self.playerShip and not ship:get(Docking.Docking) and DockingSystem:requestDock(ship, self.station) then
            ships[#ships + 1] = ship
        end
    end
    return ships
end

---Puts `ship`, asking for a port, straight into it: its order ends, its body is held, and it is docked.
---@param ship Entity
function BusyPortsTest:putInPort(ship)
    local docking = ship:get(Docking.Docking)
    DockingSystem:dropOrder(docking)
    DockingSystem:holdBody(ship)
    docking:setPhase(Enums.DockingPhase.Docked)
end

---A hauler with a sell leg to the station, in `state`.
---@param agent EconomyAgentComponent
---@param state EconomyAgentState
function BusyPortsTest:sellLeg(agent, state)
    EconomyAgentSystem:endJob(agent)
    agent.job = { kind = "haul", stage = "sell", destination = self.station.id, source = self.station.id,
        itemId = Items.RefinedMaterials.Iron.id, claims = {} }
    agent.state, agent.activity, agent.resume, agent.waitUntil = state, "flying to sell", true, 0
end

---A hauler that can't get a port: its leg's time runs through its waits and retries.
function BusyPortsTest:checkHauler()
    local State = Enums.EconomyAgentState
    local hauler, agent
    for ship in Registry:view(Constructs.ControlInput) do
        if ship ~= self.playerShip and not ship:get(Docking.Docking) and ship:get(Economy.Inventory)
            and DockingSystem:canTake(ship, self.station) then
            local command = PeopleManager:commandOf(ship, Economy.EconomyAgent)
            if command and not command.command then
                -- One that gets no port now (a size another free port takes would dock).
                if DockingSystem:requestDock(ship, self.station) then
                    DockingSystem:release(ship)
                else
                    hauler, agent = ship, command
                    break
                end
            end
        end
    end
    if not self:check(hauler ~= nil, "a hauler is out in space") then return end
    local limit = EconomyAgentSystem.maxLegS
    local now = require('Modules.Economy.Systems.MarketplaceSystem'):now()

    self:sellLeg(agent, State.Waiting)
    EconomyAgentSystem:step(hauler, agent, now, 0)
    self:check(agent.state == State.Waiting and agent.job ~= nil, "with every port taken it waits")
    local why = agent.job and agent.job.setback
    self:check(why ~= nil and why:find("no free port") ~= nil, "and keeps why (%s)", tostring(why))
    EconomyAgentSystem:step(hauler, agent, now + limit + 1, 0)
    self:check(agent.job == nil, "it gives the job up once the leg's time is over")

    -- Its docking lost (as when the flight to the port fails): it retries, and the leg's time runs on.
    self:sellLeg(agent, State.DockingToSell)
    EconomyAgentSystem:step(hauler, agent, now, 0)
    for _, port in ipairs(self:ports()) do
        local holder = port.occupant and require('Core.ECS.Entity')(port.occupant)
        if holder and Registry:hasEntity(holder) then DockingSystem:release(holder) end
    end
    EconomyAgentSystem:step(hauler, agent, now + 100, 0)
    self:check(agent.state == State.DockingToSell, "a port free, it flies to it (%s)", tostring(agent.activity))
    DockingSystem:release(hauler)
    EconomyAgentSystem:step(hauler, agent, now + 200, 0)
    self:check(agent.job ~= nil and agent.job.setback == "its docking ended", "a docking lost is kept as why (%s)",
        tostring(agent.job and agent.job.setback))
    self:check(agent.job ~= nil and agent.job.legSince == now, "a retry doesn't start the leg's time again")
    EconomyAgentSystem:step(hauler, agent, now + limit + 1, 0)
    self:check(agent.job == nil, "it gives the job up all the same")

    -- An escort's line names the ship it guards (the station stands in for one).
    agent.job = { kind = "escort", stage = "fight", wardId = self.station.id, follow = true, payout = 0, duration = 600,
        claims = {} }
    EconomyAgentSystem:beginFight(hauler, agent, nil, now)
    local name = self.station:get(require("Modules.Core.Components.NameComponent")):getName()
    self:check(agent.activity == "escorting " .. name, "an escort names its ward: '%s'", tostring(agent.activity))
    EconomyAgentSystem:endJob(agent)
end

---@param data EventData
function BusyPortsTest:onPreSim(data)
    if not self.awake then
        -- The test's ships are the economy's and stay in the scene: none goes virtual (far from the
        -- camera at the start, they would), and any that did already wakes.
        self.awake = true
        DormantShipSystem.enabled = false
        local dormant = {}
        for ship in Registry:view(Presence.Dormant) do dormant[#dormant + 1] = ship end
        for _, ship in ipairs(dormant) do DormantShipSystem:wake(ship) end
    end
    Game.onPreSim(self, data)
    if self.done or not self.playerShip then return end
    self.stepFrames = (self.stepFrames or 0) + 1
    if self.stepFrames > STEP_FRAMES then
        self:check(false, "step '%s' in time", tostring(self.step))
        return self:finish()
    end
    local step = self.step or "place"
    if step == "place" then
        local station = SpawnerSystem:getStations()[1]
        if not station then return end
        self.station = station.entity
        self.yieldRule = DockingSystem.yieldRule
        local body = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        self:go("reach")
    elseif step == "reach" then
        if PlayerDockingSystem.inReach ~= self.station then return end
        -- 1. Every port is held by a ship on its way in.
        local ships = self:fillPorts()
        self:check(#ships == #self:ports() and #ships > 0, "%d ships hold the station's %d ports", #ships, #self:ports())
        self:check(DockingSystem:countPorts(self.station) == 0, "no port is free")
        self:check(PlayerDockingSystem:dock(), "the dock key is taken")
        self:check(DockingSystem:phaseOf(self.playerShip) == Enums.DockingPhase.Approaching,
            "the player docks at once, before ships still flying in")
        local bumped = 0
        for _, ship in ipairs(ships) do
            if not ship:get(Docking.Docking) then bumped = bumped + 1 end
        end
        self:check(bumped == 1, "one ship gave its port up (%d did)", bumped)

        -- 2. Every port holds a docked ship that won't leave.
        DockingSystem:release(self.playerShip)
        ships = self:fillPorts()
        DockingSystem:setYieldRule(function() return false end)
        for _, ship in ipairs(ships) do self:putInPort(ship) end
        self:check(PlayerDockingSystem:dock(), "the dock key is taken with every port docked")
        self:check(DockingSystem:phaseOf(self.playerShip) == nil, "the player waits for a port")
        local status = (PlayerDockingSystem:action(self.playerShip) or {}).text or ""
        self:check(status:find("Waiting for a free port") ~= nil, "the HUD says the player waits: '%s'", status)
        -- A port frees: the ship in it flies off (its glide out is skipped).
        DockingSystem:release(ships[1])
        self:go("waiting")
    elseif step == "waiting" then
        if DockingSystem:phaseOf(self.playerShip) == nil then return end
        self:check(DockingSystem:phaseOf(self.playerShip) == Enums.DockingPhase.Approaching,
            "the player docks when a port frees, without asking again")
        self:check(PlayerDockingSystem.waitingAt == nil, "and waits no more")

        -- 3. The undock key calls the wait off.
        DockingSystem:release(self.playerShip)
        local free = DockingSystem:countPorts(self.station)
        for _ = 1, free do
            for ship in Registry:view(Constructs.ControlInput) do
                if ship ~= self.playerShip and not ship:get(Docking.Docking) and DockingSystem:requestDock(ship, self.station) then
                    self:putInPort(ship)
                    break
                end
            end
        end
        self:check(DockingSystem:countPorts(self.station) == 0, "every port is taken again")
        PlayerDockingSystem:dock()
        self:check(PlayerDockingSystem.waitingAt == self.station, "the player waits again")
        self:check(PlayerDockingSystem:undock(), "the undock key is taken")
        self:check(PlayerDockingSystem.waitingAt == nil and (PlayerDockingSystem:action(self.playerShip) or {}).verb ~= "call off",
            "the undock key calls the wait off")

        -- 4. A hauler that can't get a port.
        self:checkHauler()
        self:finish()
    end
end

return BusyPortsTest
