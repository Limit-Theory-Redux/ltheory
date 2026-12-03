-- Player security testbed: starts the game into the default scenario with its economy, makes the
-- first faction station threatened so its Secure project posts a patrol contract, takes that contract
-- for the player (`PlayerContracts:accept`), keeps the player's ship on post by the station, and
-- checks: the contract is open to the player, taking it holds its slot, the time on post counts, and
-- once served the player is paid. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Testbeds/PlayerSecurity
--
-- Design: doc/script/player.md

local PhysicsComponents  = require('Modules.Physics.Components')
local Scenarios          = require('Config.Scenarios')
local SpawnerSystem      = require('Modules.Spawning.Systems.SpawnerSystem')
local PlayerManager      = require('Modules.Player.Managers.PlayerManager')
local PlayerContracts    = require('Modules.Player.Managers.PlayerContracts')
local EconomyAgentSystem = require('Modules.Economy.Systems.EconomyAgentSystem')
local Game               = require('States.App.LTheoryRedux')

---@class PlayerSecurityTestbed: LimitTheoryRedux
local PlayerSecurity = Subclass("PlayerSecurityTestbed", Game)

-- Simulated seconds each step may take; the sim runs this many times fast.
local STEP_S = 600
local TIME_SCALE = 4

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
-- The planned economy as it is, unless a history is asked for (LTHEORY_GENESIS_YEARS).
scenario.historyYears = tonumber(os.getenv('LTHEORY_GENESIS_YEARS')) or 0
PlayerSecurity.autostartScenario = scenario
PlayerSecurity.autostartSeed = 1

function PlayerSecurity:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlayerSecurity: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("PlayerSecurity: %s failed", what)
    end
end

function PlayerSecurity:finishTest()
    Log.Info("PlayerSecurity: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PlayerSecurity:go(step)
    self.step = step
    self.stepStart = require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

---Keeps the player's ship by the station, inside its patrol round.
function PlayerSecurity:holdOnPost()
    local body = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
    local p, r = body:getPos(), body:getBoundingRadius()
    local ship = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    ship:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
end

---@param data EventData
function PlayerSecurity:onPreSim(data)
    Game.onPreSim(self, data)
    if self.testDone or not self.playerShip then return end
    local now = require('Modules.Economy.Systems.MarketplaceSystem'):now()
    self.stepStart = self.stepStart or now
    if now - self.stepStart > STEP_S then
        self:check(false, "step '" .. tostring(self.step) .. "' in time")
        return self:finishTest()
    end
    local step = self.step or "threaten"
    if step == "threaten" then
        local entry = SpawnerSystem:getStations()[1]
        if not entry then return end
        self.station = entry.entity
        EventBus:setTimeScale(TIME_SCALE)
        self:holdOnPost()
        self:go("contract")
    elseif step == "contract" then
        -- Threat keeps up while the Secure project opens and posts its patrol; a station that earns
        -- too little yet to fund one gets one from the test.
        require('Modules.Factions.Systems.ThreatSystem').threat[self.station.id] = 6
        self:holdOnPost()
        if not self.posted and now - self.stepStart > 30 then
            self.posted = true
            local ProjectManager = require('Modules.Projects.Managers.ProjectManager')
            if #ProjectManager:openOf(self.station.id, "Secure") == 0 then
                require('Modules.Economy.Managers.AccountManager'):deposit(
                    require('Modules.Economy.Managers.AccountManager'):accountOf(self.station), 5000, "test")
                ProjectManager:create({ kind = "Secure", ownerId = self.station.id, budget = 3000, takers = "anyone",
                    target = { station = self.station.id, level = 1, calmS = 30 } })
            end
        end
        for _, row in ipairs(PlayerContracts:open()) do
            if row.kind == "patrol" and row.text:find(" at ") then
                local c = row.project:get(require('Modules.Projects.Components.ProjectComponent')).contract
                if c and c.station == self.station.id and c.payout > 0 then
                    self:check(row.playable, "the station's patrol contract is open to the player")
                    self.before = PlayerManager:credits()
                    self:check(PlayerContracts:accept(row), "the player takes it")
                    self:check(PlayerContracts:current() ~= nil, "the ship carries the contract")
                    self:check(EconomyAgentSystem:claimed(PlayerContracts:current().key) >= 0, "its slot is held")
                    self.payout = c.payout
                    return self:go("onPost")
                end
            end
        end
    elseif step == "onPost" then
        require('Modules.Factions.Systems.ThreatSystem').threat[self.station.id] = 6
        self:holdOnPost()
        local contract = PlayerContracts:current()
        if contract then
            self.lastOnPost = contract.onPost
            return
        end
        self:check((self.lastOnPost or 0) > 0, "the time on post counts")
        self:check(PlayerManager:credits() > self.before, "the served contract pays the player")
        self:finishTest()
    end
end

return PlayerSecurity
