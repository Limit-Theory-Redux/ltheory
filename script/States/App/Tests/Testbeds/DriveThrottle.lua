-- Travel drive throttle testbed: starts the game into the default scenario, engages the player's travel
-- drive by hand and, once it runs at full speed, turns the throttle down with the drive speed binding's
-- wheel (the test feeds notches through the binding, as the mouse wheel does) and back up. Checks that
-- the wheel moves the throttle only while the drive runs, that the drive settles slower at a lower
-- throttle and faster again at full, and that the chase camera leaves the wheel to the drive
-- meanwhile, then to the weapon groups while the player steers, and takes it back with the cursor
-- freed. Saves a screenshot of the HUD at each throttle to LTHEORY_THROTTLE_SHOTS (default: the
-- working folder), logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/DriveThrottle
--
-- Design: doc/script/flight.md (Writers)

local Scenarios           = require('Config.Scenarios')
local ConstructComponents = require('Modules.Constructs.Components')
local ShipFlightSystem    = require('Modules.Constructs.Systems.ShipFlightSystem')
local ShipActions         = require('Input.ActionBindings.ShipActions')
local clearOfStations     = require('States.App.Tests.Support.ClearOfStations')
local Game                = require('States.App.LTheoryRedux')

---@class DriveThrottleTestbed: LimitTheoryRedux
local DriveThrottleTest = Subclass("DriveThrottleTestbed", Game)

local SHOTS = os.getenv('LTHEORY_THROTTLE_SHOTS') or '.'
-- Wall-clock seconds the drive gets to settle at a throttle before its speed is read.
local SETTLE_S = 4
-- And how long it gets to charge and to build up its full speed.
local BUILD_UP_S = 25

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
DriveThrottleTest.autostartScenario = scenario
DriveThrottleTest.autostartSeed = 3

-- Notches the binding's wheel gives through the next frame (the test's stand-in for the mouse wheel:
-- like the real wheel, every read in that frame sees them; `onPostRender` clears them after it).
local feed = 0
local readDeviceBindings = ShipActions.DriveSpeed.readDeviceBindings
ShipActions.DriveSpeed.readDeviceBindings = function(binding, bindings)
    if bindings == binding.deviceBindings.mouse and feed ~= 0 then return feed end
    return readDeviceBindings(binding, bindings)
end

function DriveThrottleTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("DriveThrottle: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("DriveThrottle: %s failed", what)
    end
end

function DriveThrottleTest:finishTest()
    Log.Info("DriveThrottle: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

function DriveThrottleTest:driveState()
    local drive = self.playerShip:get(ConstructComponents.TravelDrive)
    return drive and drive:getState()
end

-- The steps, each when the last has had its time (wall-clock seconds).
local STEPS = {
    { wait = 2, run = function(self)
        feed = -4
        self.idleThrottle = self.player:getDriveThrottle()
    end },
    { wait = 0.3, run = function(self)
        self:check(self.player:getDriveThrottle() == self.idleThrottle,
            "the wheel leaves the throttle alone while the drive is off")
        clearOfStations(self.playerShip)
        self.player:toggleDrive()
    end },
    { wait = BUILD_UP_S, run = function(self)
        self:check(self:driveState() == "active", "the drive runs")
        self.fullSpeed = ShipFlightSystem:getSpeed(self.playerShip)
        self:check(self.player.controllers[Enums.CameraMode.Chase].wheelTaken == true,
            "the chase camera leaves the wheel to the drive")
        self.shot = "throttle-full"
    end },
    { wait = 0.3, run = function() feed = -10 end },
    { wait = 0.3, run = function(self)
        local t = self.player:getDriveThrottle()
        self:check(math.abs(t - 0.5) < 1e-6, string.format("ten notches down set the throttle to half (%.2f)", t))
    end },
    { wait = SETTLE_S, run = function(self)
        self.halfSpeed = ShipFlightSystem:getSpeed(self.playerShip)
        self:check(self.halfSpeed < self.fullSpeed * 0.5,
            string.format("the drive settles slower at half throttle (%.0f < %.0f)", self.halfSpeed, self.fullSpeed))
        self.shot = "throttle-half"
    end },
    { wait = 0.3, run = function() feed = 10 end },
    { wait = SETTLE_S, run = function(self)
        local speed = ShipFlightSystem:getSpeed(self.playerShip)
        self:check(speed > self.halfSpeed * 2, string.format("full throttle again speeds it up (%.0f)", speed))
        self.player:toggleDrive()
    end },
    { wait = 1.5, run = function(self)
        local groups = require('Modules.Player.Managers.PlayerWeaponGroups'):count()
        self:check(self.player.controllers[Enums.CameraMode.Chase].wheelTaken == (groups > 1), string.format(
            "once the drive stops the wheel picks the weapon groups (%d) while the player steers", groups))
        -- Freed as the right mouse button frees it, without moving the system cursor.
        self.player.cursorFree = true
    end },
    { wait = 0.3, run = function(self)
        self:check(self.player.controllers[Enums.CameraMode.Chase].wheelTaken == false,
            "with the cursor freed the wheel goes back to the camera")
        self.player.cursorFree = false
        self:finishTest()
    end },
}

---@param data EventData
function DriveThrottleTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.testDone or not self.playerShip or not self.player then return end
    -- A step's notches were read in the frame after it; they end there.
    if self.feedSetAt and self.feedSetAt <= self.frame then feed, self.feedSetAt = 0, nil end
    self.frame = (self.frame or 0) + 1
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("DriveThrottle: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
    local t = Engine:getTime()
    self.stepAt = self.stepAt or t
    self.stepIndex = self.stepIndex or 1
    local step = STEPS[self.stepIndex]
    if step and t - self.stepAt >= step.wait then
        self.stepIndex, self.stepAt = self.stepIndex + 1, t
        local before = feed
        step.run(self)
        if feed ~= before then self.feedSetAt = self.frame end
        if self.shot then
            self.pendingShot = string.format("%s/%s.png", SHOTS, self.shot)
            self.shot = nil
        end
    end
end

return DriveThrottleTest
