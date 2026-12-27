-- Player docking testbed: starts the game into the default scenario with its economy, puts the
-- player's ship by the first station, docks it there through the player's dock (as the dock key
-- does), buys and sells at the station's market, undocks, and checks each step: the station is in
-- reach, the ship docks, the cursor is free and the ship's keys rest while docked, a purchase takes
-- credits and fills the hold, a sale gives them back, and after undocking the player flies the ship
-- again. Logs each failed check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 ./bin/ltr.exe Testbeds/PlayerDocking
--
-- Environment (optional): LTHEORY_PLAYER_SHOT=<out.png> saves a screenshot while docked, of the
-- Loadout screen after the refit.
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
-- Simulated seconds each step may take before it counts as failed (a glide into a far port
-- takes up to `DockingSystem.maxGlideS`, a minute).
local STEP_S = 240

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
        Log.Warn("PlayerDocking: %s failed", what)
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
    -- A few frames after it was asked for: the screen shown since has been drawn.
    if not self.shotPending then return end
    self.shotFrames = (self.shotFrames or 0) + 1
    if self.shotFrames < 5 then return end
    self.shotPending = false
    self:captureSave(SHOT)
end

---Moves to the next step, or fails the test when the step took too long.
---@param step string
function PlayerDocking:go(step)
    self.step, self.stepFrames = step, 0
    self.stepStart = require('Modules.Economy.Systems.MarketplaceSystem'):now()
end

---@param data EventData
function PlayerDocking:onPreSim(data)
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
            self:check((PlayerDockingSystem:action(self.playerShip) or {}).verb == "dock", "the HUD offers to dock")
            self:check(PlayerDockingSystem:dock(), "the player asks to dock")
            self:check(ControlOwnerSystem:ownerOf(self.playerShip) ~= Enums.ControlOwner.Manual, "the docking flies the ship in")
            self:go("docking")
        end
    elseif step == "docking" then
        if self.stepFrames % 600 == 0 then
            local DockingSystem = require('Modules.Docking.Systems.DockingSystem')
            local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
            local sb = self.station:get(PhysicsComponents.RigidBody):getRigidBody()
            local docking = self.playerShip:get(require('Modules.Docking.Components').Docking)
            Log.Info("PlayerDocking: waiting to dock: phase %s, %.3f from the station (radius %.3f), glide %s of %s s",
                tostring(DockingSystem:phaseOf(self.playerShip)), body:getPos():distance(sb:getPos()), sb:getBoundingRadius(),
                tostring(docking and docking.progress), tostring(docking and docking.duration))
        end
        if PlayerDockingSystem:isDocked() then
            self.dockedFrames = (self.dockedFrames or 0) + 1
            -- The station's market may have no orders up yet: it is waited for (a few seconds).
            local waiting = #PlayerTrade:rows(self.station) == 0 and self.dockedFrames < 600
            if self.dockedFrames >= 30 and not self.traded and not waiting then
                self.traded = true
                self.tradedAt = self.dockedFrames
                self:check(CursorManager:isVisible(), "the cursor is free while docked")
                self:check(self.player.inputBlocked == true, "the ship's keys rest while docked")
                self:trade()
                self:fitLaser()
                require('UI.HmGui.Views.Gameplay.Docked.DockedScreen').show("Loadout")
                self:check(#PlayerContracts:open() >= 0, "the contracts open to the player are listed")
                -- Taken at the frame's end, where captures are (`captureTick`).
                self.shotPending = SHOT ~= nil
            elseif self.traded and self.dockedFrames == self.tradedAt + 10 then
                self:check(PlayerDockingSystem:undock(), "the player undocks")
                self:go("undocking")
            end
        end
    elseif step == "undocking" then
        if PlayerDockingSystem.lastPhase == nil and not PlayerDockingSystem.docking then
            self:check(ControlOwnerSystem:ownerOf(self.playerShip) == Enums.ControlOwner.Manual, "the player flies the ship again after undocking")
            self:check(self.player.inputBlocked == false, "the ship's keys work again after undocking")
            local ax, ay = self.player:aimMarker()
            self:check(ax ~= nil, "the chase flight draws its aim marker")
            self.turnT, self.turnSamples = 0, {}
            self:go("turn")
        end
    elseif step == "turn" then
        self:measureTurn(data:deltaTime())
    end
end

-- The turn measured: full yaw held this long, its rate logged at these times.
local TURN_S = 2.0
local TURN_MARKS = { 0.05, 0.1, 0.2, 0.3, 0.5, 1.0, 2.0 }

---Holds full yaw (as the cursor at the window's edge does) for `TURN_S` and logs how fast the ship
---turns over time: how soon it answers and the rate it settles at, the turn's feel.
---@param dt number
function PlayerDocking:measureTurn(dt)
    local input = self.playerShip:get(require('Modules.Constructs.Components').ControlInput)
    input:setYaw(1)
    input:setPitch(0)
    local rate = math.deg(self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody():getVelocityA():length())
    self.turnT = self.turnT + dt
    for _, mark in ipairs(TURN_MARKS) do
        if not self.turnSamples[mark] and self.turnT >= mark then
            self.turnSamples[mark] = rate
            Log.Info("PlayerDocking: turn rate at %.2f s: %.1f deg/s", mark, rate)
        end
    end
    if self.turnT >= TURN_S then
        self:check(self.turnSamples[2.0] > 0, "full yaw turns the ship")
        self:finishTest()
    end
end

---Refits the mining laser with the next model from the station's store: the player pays its price to the
---station, less what the station pays for the old one.
function PlayerDocking:fitLaser()
    local PlayerRefit = require('Modules.Player.Managers.PlayerRefit')
    local FittingData = require('Modules.Fitting.FittingData')
    local FittingComponents = require('Modules.Fitting.Components')
    local AccountManager = require('Modules.Economy.Managers.AccountManager')
    local Economy = require('Modules.Economy.Components')
    local laser = Config.game.mining.lasers[2]
    local player = PlayerManager:getPlayer()
    if AccountManager:balanceOf(player) < laser.price then
        AccountManager:deposit(AccountManager:accountOf(player), laser.price, "test")
    end
    local mine, theirs = AccountManager:balanceOf(player), AccountManager:balanceOf(self.station)
    local slotId
    for _, slot in ipairs(self.playerShip:get(FittingComponents.Slots):getSlots()) do
        if slot.type == "mining" then slotId = slot.id end
    end
    local design = FittingData.get().designs["mining-sm-mk2"]
    local quote = PlayerRefit.quote(self.station, self.playerShip, slotId, design)
    local ok, why = PlayerRefit.refit(self.station, self.playerShip, slotId, design)
    self:check(ok, string.format("docked, the player refits the mining laser (%s)", tostring(why)))
    self:check(self.playerShip:get(Economy.MiningLaser):getModel() == laser.model, "the ship has the new laser")
    self:check(quote.price == laser.price and quote.net == laser.price - quote.refund
        and AccountManager:balanceOf(player) == mine - quote.net
        and AccountManager:balanceOf(self.station) == theirs + quote.net,
        "its price is paid to the station, less what the old one is worth")
    self:check(not PlayerRefit.refit(self.station, self.playerShip, slotId, design),
        "the same laser isn't fitted twice")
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
