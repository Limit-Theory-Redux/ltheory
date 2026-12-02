-- Player fleet testbed: starts the game into the default scenario with its economy, puts the
-- player's ship by the shipyard with credits to spend, docks there, buys a hauler and a fighter (the
-- test stocks the yard's hulls),
-- gives the hauler trade orders and the fighter escort orders, and checks: the shipyard sells
-- ships, a bought ship is the player's and works (the hauler takes a trade job, the fighter escorts
-- the player's ship), it is listed in the fleet, the player's own-ships Supply contract is open
-- to the fleet, and the fighter, assigned to a Guard project of the player's, guards its station. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Testbeds/PlayerFleet
--
-- Design: doc/script/player.md

local PhysicsComponents   = require('Modules.Physics.Components')
local Scenarios           = require('Config.Scenarios')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local Economy             = require('Modules.Economy.Components')
local PeopleManager       = require('Modules.People.Managers.PeopleManager')
local ProjectMethods      = require('Modules.Projects.Managers.ProjectMethods')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerFleet         = require('Modules.Player.Managers.PlayerFleet')
local PlayerContracts     = require('Modules.Player.Managers.PlayerContracts')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Game                = require('States.App.LTheoryRedux')

---@class PlayerFleetTestbed: LimitTheoryRedux
local PlayerFleetTest = Subclass("PlayerFleetTestbed", Game)

-- Simulated seconds each step may take before it counts as failed (a glide into a far port
-- takes up to `DockingSystem.maxGlideS`, a minute).
local STEP_S = 900
local TIME_SCALE = 4

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
-- The planned economy as it is, unless a history is asked for (LTHEORY_GENESIS_YEARS).
scenario.historyYears = tonumber(os.getenv('LTHEORY_GENESIS_YEARS')) or 0
PlayerFleetTest.autostartScenario = scenario
PlayerFleetTest.autostartSeed = 1

function PlayerFleetTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlayerFleet: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerFleet: %s failed", what)
    end
end

function PlayerFleetTest:finishTest()
    Log.Info("PlayerFleet: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PlayerFleetTest:go(step)
    self.step, self.stepFrames = step, 0
    self.stepStart = require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

---@param ship Entity
---@return EconomyAgentComponent|nil
-- The yard's hulls take it a while (and their parts) to build, and the factions' fleet projects buy
-- what it holds: the test stocks a hull right before each purchase, in the same frame.
local function stockHull(yard)
    require("Modules.Economy.Managers.InventoryManager"):add(yard:get(Economy.Inventory),
        require("Shared.Registries.Items").Constructs["ShipHull,Solo"].id, 1)
end

local function agentOf(ship)
    return PeopleManager:commandOf(ship, Economy.EconomyAgent)
end

---@param data EventData
function PlayerFleetTest:onPreSim(data)
    Game.onPreSim(self, data)
    if self.testDone or not self.playerShip then return end
    self.stepFrames = (self.stepFrames or 0) + 1
    local now = require('Modules.Economy.Systems.MarketplaceSystem'):now()
    self.stepStart = self.stepStart or now
    if now - self.stepStart > STEP_S then
        self:check(false, "step '" .. tostring(self.step) .. "' in time")
        return self:finishTest()
    end
    local step = self.step or "place"
    if step == "place" then
        local yard
        for _, station in ipairs(SpawnerSystem:getStations()) do
            if station.kind == "Shipyard" then yard = station.entity end
        end
        if not yard then return end
        self.yard = yard
        EventBus:setTimeScale(TIME_SCALE)
        PlayerManager:getPlayer():get(Economy.PlayerBankAccount):setAccountBalance(100000)
        local body = yard:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        self:go("reach")
    elseif step == "reach" then
        if PlayerDockingSystem.inReach == self.yard then
            PlayerDockingSystem:dock()
            self:go("docking")
        end
    elseif step == "docking" then
        if not PlayerDockingSystem:isDocked() then return end
        local offers = PlayerFleet:offers(self.yard)
        if not self.offersChecked then
            self.offersChecked = true
            self:check(#offers == 3, "the shipyard sells haulers, miners and fighters")
        end
        local before = PlayerManager:credits()
        stockHull(self.yard)
        self.hauler = PlayerFleet:buy(self.yard, "Hauler")
        self:check(self.hauler ~= nil and PlayerManager:credits() < before, "a hauler is bought out of the player's credits")
        if not self.hauler then return self:finishTest() end
        local owner = self.hauler:get(Economy.Ownership)
        self:check(owner ~= nil and owner:getOwner() == PlayerManager:getPlayer().id, "the bought ship is the player's")
        self:go("fighter")
    elseif step == "fighter" then
        stockHull(self.yard)
        self.fighter = PlayerFleet:buy(self.yard, "Fighter")
        self:check(self.fighter ~= nil, "a fighter is bought")
        self:go("crewed")
    elseif step == "crewed" then
        -- The economy takes a bought ship on after a physics step.
        local haulerAgent = agentOf(self.hauler)
        local fighterAgent = self.fighter and agentOf(self.fighter)
        if not haulerAgent or (self.fighter and not fighterAgent) then return end
        self:check(PlayerFleet:setOrders(self.hauler, "trade") and haulerAgent.orders == "trade", "the hauler takes trade orders")
        if self.fighter then
            self:check(PlayerFleet:setOrders(self.fighter, "escort") and fighterAgent.escortWardId == self.playerShip.id,
                "the fighter takes orders to escort the player")
        end
        self:check(#PlayerFleet:ships() >= 1, "the fleet lists the player's ships")
        local project = PlayerContracts:create({ kind = "Supply", budget = 500, takers = "own",
            target = { station = self.yard.id, item = require("Shared.Registries.Items").RefinedMaterials.Steel.id, quantity = 1000 } })
        self:check(project ~= nil, "the player sets a Supply project for their own ships")
        self.project = project
        PlayerDockingSystem:undock()
        self:go("working")
    elseif step == "working" then
        local haulerAgent = agentOf(self.hauler)
        local job = haulerAgent and haulerAgent.job
        if job and (job.kind == "trade" or job.kind == "sale") and not self.haulerWorked then
            self.haulerWorked = true
            self:check(true, "the hauler takes a trade job (" .. tostring(haulerAgent.activity) .. ")")
        end
        local fighterAgent = self.fighter and agentOf(self.fighter)
        local fjob = fighterAgent and fighterAgent.job
        if fjob and fjob.kind == "escort" and fjob.wardId == self.playerShip.id and not self.fighterWorked then
            self.fighterWorked = true
            self:check(true, "the fighter escorts the player's ship")
        end
        if self.haulerWorked and (self.fighterWorked or not self.fighter) then
            local data = self.project and self.project:get(require("Modules.Projects.Components.ProjectComponent"))
            self:check(data ~= nil and ProjectMethods.mayTake(data, self.hauler), "the player's own ships may take their own-ships contracts")
            if not self.fighter then return self:finishTest() end
            -- The fighter, assigned to a Guard project of the player's, leaves its escort for it.
            self.guard = PlayerContracts:create({ kind = "Guard", budget = 2000, takers = "own",
                target = { station = self.yard.id } })
            self:check(self.guard ~= nil and PlayerFleet:assign(self.fighter, self.guard), "the fighter is assigned to a Guard project")
            self:go("assigned")
        end
    elseif step == "assigned" then
        local job = agentOf(self.fighter).job
        if job and job.kind == "patrol" and job.destination == self.yard.id then
            self:check(PlayerFleet:assignedTo(self.fighter) == self.guard.id, "the fleet lists the fighter's assignment")
            self:check(true, "the assigned fighter guards the project's station")
            self:finishTest()
        end
    end
end

return PlayerFleetTest
