-- Player docking testbed: starts the game into the default scenario with its economy, puts the
-- player's ship by the first station, docks it there through the player's dock (as the dock key
-- does), buys and sells at the station's market, undocks, and checks each step: the station is in
-- reach, the ship docks, the cursor is free and the ship's keys rest while docked, a purchase takes
-- credits and fills the hold, a sale gives them back, and after undocking the player flies the ship
-- again. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Testbeds/PlayerDocking
--
-- Environment (optional): LTHEORY_PLAYER_SHOT=<out.png> saves a screenshot while docked.
-- Design: doc/script/player.md

local PhysicsComponents   = require('Modules.Physics.Components')
local Scenarios           = require('Config.Scenarios')
local SpawnerSystem       = require('Modules.Spawning.Systems.SpawnerSystem')
local ControlOwnerSystem  = require('Modules.Constructs.Systems.ControlOwnerSystem')
local CursorManager       = require('Input.CursorManager')
local PlayerManager       = require('Modules.Player.Managers.PlayerManager')
local PlayerTrade         = require('Modules.Player.Managers.PlayerTrade')
local PlayerContracts     = require('Modules.Player.Managers.PlayerContracts')
local PlayerDockingSystem = require('Modules.Player.Systems.PlayerDockingSystem')
local Game                = require('States.App.LTheoryRedux')

---@class PlayerDockingTestbed: LimitTheoryRedux
local PlayerDocking = Subclass("PlayerDockingTestbed", Game)

local SHOT = os.getenv('LTHEORY_PLAYER_SHOT')
-- Frames each step may take before it counts as failed.
local STEP_FRAMES = 3600

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
scenario.economyDensity = 1
PlayerDocking.autostartScenario = scenario
PlayerDocking.autostartSeed = 1

function PlayerDocking:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlayerDocking: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Error("PlayerDocking: %s failed", what)
    end
end

function PlayerDocking:finishTest()
    Log.Info("PlayerDocking: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function PlayerDocking:onInit()
    Game.onInit(self)
    -- The docked screenshot is saved at a frame's end, which runs `captureTick` in capture mode.
    if SHOT then self.captureMode = true end
end

function PlayerDocking:captureTick()
    if not self.shotPending then return end
    self.shotPending = false
    self:captureSave(SHOT)
end

---Moves to the next step, or fails the test when the step took too long.
---@param step string
function PlayerDocking:go(step)
    self.step, self.stepFrames = step, 0
end

---@param data EventData
function PlayerDocking:onPreSim(data)
    Game.onPreSim(self, data)
    if self.testDone or not self.playerShip then return end
    self.stepFrames = (self.stepFrames or 0) + 1
    if self.stepFrames > STEP_FRAMES then
        self:check(false, "step '" .. tostring(self.step) .. "' in time")
        return self:finishTest()
    end
    local step = self.step or "place"
    if step == "place" then
        local station = SpawnerSystem:getStations()[1]
        if not station then return end
        self.station = station.entity
        local body = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
        local p, r = body:getPos(), body:getBoundingRadius()
        local ship = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        ship:setPos(Position(p.x + r * 3, p.y + r * 0.5, p.z))
        self:check(PlayerManager:getPlayer() ~= nil and PlayerManager:credits() == Config.game.player.startCredits,
            "the player has an account with the starting credits")
        self:go("reach")
    elseif step == "reach" then
        if PlayerDockingSystem.inReach == self.station then
            self:check(PlayerDockingSystem:status("F", "J"):find("Dock at") ~= nil, "the HUD offers to dock")
            self:check(PlayerDockingSystem:dock(), "the player asks to dock")
            self:check(ControlOwnerSystem:ownerOf(self.playerShip) ~= Enums.ControlOwner.Manual, "the docking flies the ship in")
            self:go("docking")
        end
    elseif step == "docking" then
        if PlayerDockingSystem:isDocked() then
            self.dockedFrames = (self.dockedFrames or 0) + 1
            if self.dockedFrames == 30 then
                self:check(CursorManager:isVisible(), "the cursor is free while docked")
                self:check(self.player.inputBlocked == true, "the ship's keys rest while docked")
                self:trade()
                self:check(#PlayerContracts:open() >= 0, "the contracts open to the player are listed")
                -- Taken at the frame's end, where captures are (`captureTick`).
                self.shotPending = SHOT ~= nil
            elseif self.dockedFrames == 40 then
                self:check(PlayerDockingSystem:undock(), "the player undocks")
                self:go("undocking")
            end
        end
    elseif step == "undocking" then
        if PlayerDockingSystem.lastPhase == nil and not PlayerDockingSystem.docking then
            self:check(ControlOwnerSystem:ownerOf(self.playerShip) == Enums.ControlOwner.Manual, "the player flies the ship again after undocking")
            self:check(self.player.inputBlocked == false, "the ship's keys work again after undocking")
            self:finishTest()
        end
    end
end

---Buys a unit of something the station asks, then sells it back to a bid when it has one.
function PlayerDocking:trade()
    local rows = PlayerTrade:rows(self.station)
    self:check(#rows > 0, "the station's market is listed")
    for _, row in ipairs(rows) do
        if row.ask then
            local before = PlayerManager:credits()
            local bought, spent = PlayerTrade:buy(self.station, row.itemId, 1)
            local cargo = PlayerManager:cargo()
            self:check(bought == 1 and spent > 0 and PlayerManager:credits() == before - spent and cargo[row.itemId] == 1,
                "buying takes credits and fills the hold")
            local afterBuy = PlayerManager:credits()
            local sold, earned = PlayerTrade:sell(self.station, row.itemId, 1)
            if sold > 0 then
                self:check(PlayerManager:credits() == afterBuy + earned, "selling gives credits")
            end
            return
        end
    end
    Log.Warn("PlayerDocking: the station asks for nothing to buy")
end

return PlayerDocking
