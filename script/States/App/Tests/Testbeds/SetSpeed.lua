-- Set-speed testbed: starts the game into the Galaxy scenario and flies the player's ship through
-- its controller, with the flight keys stood in for (`ShipActions`): W and S move the set speed, the
-- ship keeps it with no key held and in another camera, the stop key stops it, the autopilot's handover and a
-- ship change leave it at zero, and the Throttle setting on Hold to thrust flies from the held key
-- alone; the throttle key flips that setting in flight. Set flying at a working jump gate, the ship flies
-- through it with no key held and holds the speed it comes out with; destroyed, it gets no thrust. Saves
-- a screenshot of the HUD holding a speed forwards and backwards to LTHEORY_SET_SPEED_SHOTS (default: the
-- working folder), logs each failed check and ends with a failure exit code.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/SetSpeed
--
-- Design: doc/script/flight.md (Set speed)

local Scenarios           = require('Config.Scenarios')
local CoreComponents      = require('Modules.Core.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local AutoPilotSystem     = require('Modules.Constructs.Systems.AutoPilotSystem')
local ShipFlightSystem    = require('Modules.Constructs.Systems.ShipFlightSystem')
local SetSpeed            = require('Modules.Constructs.Managers.SetSpeed')
local PhysicsComponents   = require('Modules.Physics.Components')
local Travel              = require('Modules.Travel')
local ShipActions         = require('Input.ActionBindings.ShipActions')
local Game                = require('States.App.LTheoryRedux')

---@class SetSpeedTestbed: LimitTheoryRedux
local SetSpeedTest = Subclass("SetSpeedTestbed", Game)

local SHOTS = os.getenv('LTHEORY_SET_SPEED_SHOTS') or '.'
-- Wall-clock seconds a ship gets to reach a set speed.
local SETTLE_S = 5
-- A held speed is within this share of the top speed.
local HELD = 0.03
-- How far ahead the autopilot is sent, in game units.
local AHEAD = 5000
-- Where the ship starts its run at the gate, in mouth radii in front of it, the seconds it has to fly
-- through, and those the next system then has to load (minutes in a debug build).
local GATE_START, GATE_S, ARRIVE_S = 3, 90, 600

-- A galaxy has jump gates; with this seed the start system has a working one.
local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
scenario.historyYears = 100
SetSpeedTest.autostartScenario = scenario
SetSpeedTest.autostartSeed = 7

-- The stand-ins for the keys: an instance's field hides its class's reading until it is cleared.
local function holdThrust(value)
    ShipActions.ThrustZ.get = value and function() return value end or nil
end
local function pressStop(on)
    ShipActions.FullStop.isPressed = on and function() return true end or nil
end
-- One frame's press of the throttle mode key: it flips the setting, so it must not be read twice.
local function tapMode()
    ShipActions.ThrottleMode.isPressed = function()
        ShipActions.ThrottleMode.isPressed = nil
        return true
    end
end

function SetSpeedTest:check(ok, what, detail)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("SetSpeed: ok - %s (%s)", what, detail or "")
    else
        self.failed = self.failed + 1
        Log.Warn("SetSpeed: %s failed (%s)", what, detail or "")
    end
end

function SetSpeedTest:finishTest()
    GameState.input.holdSpeed = self.holdSpeedWas
    Log.Info("SetSpeed: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The set speed and the speed along the nose, as shares of the top speed, and both as text.
---@return number|nil set, number share, string text
function SetSpeedTest:speeds()
    local set, share = self.player:getSetSpeed(), SetSpeed.forwardShare(self.playerShip)
    return set, share, string.format("set %s, flying %.3f", set and string.format("%.3f", set) or "none", share)
end

function SetSpeedTest:checkHolding(what)
    local set, share, text = self:speeds()
    self:check(set ~= nil and math.abs(share - set) <= HELD, what, text)
end

---The working gate of the live system with the lowest system id it leads to (nil when none works).
---@return integer|nil toward
function SetSpeedTest:workingGate()
    local best
    for toward in pairs(self.gates or {}) do
        if not Travel.EntrySystem:closedWhy(toward) and (not best or toward < best) then best = toward end
    end
    return best
end

-- The steps, each when the last has had its time (wall-clock seconds).
local STEPS = {
    { wait = 2, run = function(self)
        self.holdSpeedWas = GameState.input.holdSpeed
        GameState.input.holdSpeed = true
        local set, share, text = self:speeds()
        self:check(set == 0 and math.abs(share) <= HELD, "a new game starts with no set speed", text)
        holdThrust(1)
    end },
    { wait = 0.6, run = function(self)
        holdThrust(nil)
        self.wanted = self.player:getSetSpeed()
        local _, _, text = self:speeds()
        self:check(self.wanted > 0.2 and self.wanted < 1, "W raises the set speed", text)
    end },
    { wait = SETTLE_S, run = function(self)
        self:check(self.player:getSetSpeed() == self.wanted, "the set speed stays with no key held",
            tostring(self.wanted))
        self:checkHolding("the ship keeps it")
        self.shot = "set-speed-forward"
    end },
    { wait = 0.5, run = function(self) self.player:setMode(Enums.CameraMode.Orbit) end },
    { wait = 2, run = function(self)
        self:check(self.player:getSetSpeed() == self.wanted, "the set speed survives another camera")
        self:checkHolding("and the ship keeps flying it")
        self.player:setMode(Enums.CameraMode.Chase)
    end },
    { wait = 0.3, run = function() pressStop(true) end },
    { wait = 0.2, run = function() pressStop(false) end },
    { wait = SETTLE_S, run = function(self)
        local set, share, text = self:speeds()
        self:check(set == 0 and math.abs(share) <= HELD, "the stop key stops the ship", text)
        holdThrust(-1)
    end },
    { wait = 0.5, run = function(self)
        holdThrust(nil)
        local set, _, text = self:speeds()
        self:check(set ~= nil and set < -0.2, "S from rest sets a speed backwards", text)
    end },
    { wait = SETTLE_S, run = function(self)
        self:checkHolding("the ship flies backwards at it")
        self.shot = "set-speed-reverse"
    end },
    { wait = 0.5, run = function(self)
        local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        local at, forward = body:getPos(), body:getRot():getForward()
        AutoPilotSystem:engage(self.playerShip, Position(at.x + forward.x * AHEAD, at.y + forward.y * AHEAD,
            at.z + forward.z * AHEAD))
    end },
    { wait = 3, run = function(self)
        self:check(AutoPilotSystem:isActive(self.playerShip), "the autopilot flies")
        self:check(self.player:getSetSpeed() == nil, "no set speed while the autopilot flies")
        self.before = SetSpeed.forwardShare(self.playerShip)
        holdThrust(1)
    end },
    { wait = 0.1, run = function(self)
        holdThrust(nil)
        local set, _, text = self:speeds()
        self:check(not AutoPilotSystem:isActive(self.playerShip), "W takes the controls from the autopilot")
        self:check(set ~= nil and set >= math.min(1, self.before) - HELD,
            "taken over, the set speed starts at the ship's speed", string.format("%s, was %.3f", text, self.before))
        local body = self.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
        local at, forward = body:getPos(), body:getRot():getForward()
        AutoPilotSystem:engage(self.playerShip, Position(at.x + forward.x * AHEAD, at.y + forward.y * AHEAD,
            at.z + forward.z * AHEAD))
    end },
    { wait = 1, run = function(self) AutoPilotSystem:disengage(self.playerShip) end },
    { wait = 0.3, run = function(self)
        local set, _, text = self:speeds()
        self:check(set == 0, "handed back by the autopilot, the set speed is zero", text)
        self.player.setSpeed:set(0.7)
        self.player:setShip(self.playerShip)
        self:check(self.player:getSetSpeed() == 0, "a ship change leaves it at zero")
        GameState.input.holdSpeed = false
        holdThrust(1)
    end },
    { wait = 1.5, run = function(self)
        holdThrust(nil)
        self.thrustSpeed = ShipFlightSystem:getSpeed(self.playerShip)
        local _, share, text = self:speeds()
        self:check(self.player:getSetSpeed() == nil, "Hold to thrust holds no set speed", text)
        self:check(share > 0.3, "and W thrusts while held", text)
    end },
    { wait = 2, run = function(self)
        local input = self.playerShip:get(ConstructComponents.ControlInput)
        self:check(input:getThrustForward() == 0, "let go, there is no thrust", tostring(input:getThrustForward()))
        local speed = ShipFlightSystem:getSpeed(self.playerShip)
        self:check(speed < 0.5 * self.thrustSpeed, "and the ship slows",
            string.format("%.1f from %.1f", speed, self.thrustSpeed))
        holdThrust(1)
    end },
    { wait = 1.5, run = function(self)
        holdThrust(nil)
        self.before = SetSpeed.forwardShare(self.playerShip)
        tapMode()
    end },
    { wait = 0.2, run = function(self)
        local set, _, text = self:speeds()
        self:check(GameState.input.holdSpeed, "the throttle key switches to Hold speed in flight")
        self:check(set ~= nil and math.abs(set - self.before) <= 5 * HELD, "at the speed the ship has",
            string.format("%s, was %.3f", text, self.before))
    end },
    { wait = SETTLE_S, run = function(self)
        self:checkHolding("and it keeps it")
        tapMode()
    end },
    { wait = 0.2, run = function(self)
        self:check(not GameState.input.holdSpeed and self.player:getSetSpeed() == nil,
            "the throttle key switches back to Hold to thrust")
        GameState.input.holdSpeed = true
        self.toward = self:workingGate()
        if not self.toward then
            self:check(false, "the start system has a working gate")
            return self:finishTest()
        end
        -- At rest before the gate, its nose at the mouth.
        local gate = self.gates[self.toward]
        local _, _, forward = Travel.GateManager:frameOf(gate)
        self:placeShip(self.playerShip, Travel.GateManager:pointOnAxis(gate, GATE_START),
            Vec3f(-forward.x, -forward.y, -forward.z))
        self.player.setSpeed:set(0)
        Log.Info("SetSpeed: flying at the gate to system %d from %d mouth radii away", self.toward, GATE_START)
        holdThrust(1)
    end },
    { wait = 1.5, run = function(self)
        holdThrust(nil)
        local set, _, text = self:speeds()
        self:check(set ~= nil and set > 0.5, "the ship is set flying at the gate", text)
    end },
    { wait = 1, ready = function(self, waited)
        local job = self.jumpJob
        if not job then return waited > GATE_S end
        return job.done == true or waited > GATE_S + ARRIVE_S
    end, run = function(self)
        local job = self.jumpJob
        self:check(job ~= nil and job.to == self.toward, "with no key held it flies through the gate and jumps")
        self:check(job ~= nil and job.ok == true and self.galaxySystem == self.toward, "the jump arrives",
            job and tostring(job.error) or "no jump")
        local set, share, text = self:speeds()
        self:check(set ~= nil and set > 0 and math.abs(set - math.min(1, share)) <= 5 * HELD,
            "out of a gate the ship holds the speed it came out with", text)
        self.wanted = set
    end },
    { wait = SETTLE_S, run = function(self)
        self:check(self.player:getSetSpeed() == self.wanted, "and keeps that set speed", tostring(self.wanted))
        self:checkHolding("flying at it")
        self.playerShip:get(CoreComponents.Health):setCurrentHealth(0)
    end },
    { wait = 0.5, run = function(self)
        local input = self.playerShip:get(ConstructComponents.ControlInput)
        self:check(self.player:getSetSpeed() == 0, "a destroyed ship holds no speed",
            tostring(self.player:getSetSpeed()))
        self:check(input:getThrustForward() == 0, "and its wreck gets no thrust",
            tostring(input:getThrustForward()))
        self:finishTest()
    end },
}

---@param data EventData
function SetSpeedTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.testDone or not self.playerShip or not self.player or self.historyTimelapse then return end
    local job = self.loadJob
    if job and job.kind == "jump" then self.jumpJob = job end
    -- The steps start once the new game has loaded.
    if not self.stepIndex and job and not job.done then return end
    if self.pendingShot then
        self:captureSave(self.pendingShot)
        Log.Info("SetSpeed: saved %s", self.pendingShot)
        self.pendingShot = nil
    end
    local t = Engine:getTime()
    self.stepAt = self.stepAt or t
    self.stepIndex = self.stepIndex or 1
    local step = STEPS[self.stepIndex]
    if step and t - self.stepAt >= step.wait and (not step.ready or step.ready(self, t - self.stepAt)) then
        self.stepIndex, self.stepAt = self.stepIndex + 1, t
        step.run(self)
        if self.shot then
            self.pendingShot = string.format("%s/%s.png", SHOTS, self.shot)
            self.shot = nil
        end
    end
end

return SetSpeedTest
