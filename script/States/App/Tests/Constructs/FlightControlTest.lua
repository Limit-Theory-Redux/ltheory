-- Checks that ships fly from their ControlInput alone: thrust, boost, torque, the travel
-- drive requests and ramps, and frame-rate independence; that each flight profile gives its
-- response time, the turn rate an order steers at, and a drive engaged only once lined up; that
-- every profile answers its drive, and slows down after it, alike, from the drive's highest speed too; that
-- a collision's spin is soon gone, and a nose that follows a moving facing rests on it; that the set-speed
-- throttle (`SetSpeed`) reaches and holds its speed, stops, boosts and answers the keys as fast as
-- thrust held on the input; that a movement of the mouse steers alike in every window and at every DPI
-- (with the sensitivity to match); and that the travel drive leaves the cursor and the stick to steer, with
-- the ship a bit harder to turn. Logs each failed check and ends with a failure exit code.
local Application           = require("States.Application")
local Registry              = require("Core.ECS.Registry")
local PhysicsComponents     = require("Modules.Physics.Components")
local ConstructComponents   = require("Modules.Constructs.Components")
local ShipFlightSystem      = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem     = require("Modules.Constructs.Systems.TravelDriveSystem")
local SetSpeed              = require("Modules.Constructs.Managers.SetSpeed")
local FlightProfile         = require("Shared.Types.FlightProfile")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightProfileHelper   = require("Shared.Helpers.FlightProfileHelper")
local NavAgentHelper        = require("Shared.Helpers.NavAgentHelper")
local PlanFlight            = require("Shared.Helpers.PlanFlight")
local PlayerController      = require("Modules.Constructs.Systems.PlayerController")
local ShipActions           = require("Input.ActionBindings.ShipActions")
local CoreComponents        = require("Modules.Core.Components")
local DamageEvents          = require("Shared.Helpers.DamageEvents")
local Fitting               = require("Modules.Fitting")
local ShipKinds             = require("Shared.Definitions.ShipKindDefs")

---@class ConstructsFlightControlTest: Application
local FlightControlTest = Subclass("ConstructsFlightControlTest", Application)

local STEP            = 1 / 60
-- Distance between test ships along x; they fly along their own forward axis, so they never meet.
local SHIP_SPACING    = 1000
local HULL            = Enums.ShipHulls.Solo
local SOLO            = Enums.FlightProfile.Solo
-- A profile only this test registers: Solo with twice the thrust and torque.
local STRONG          = 1000
local STRONG_FACTOR   = 2
-- Strafing and vertical thrust relative to forward thrust, and roll torque relative to pitch,
-- as the player ship has always flown.
local LATERAL_RATIO   = 0.25
local ROLL_RATIO      = 0.3
-- Forward speed under full thrust is within this of the profile's speed once settled.
local SETTLED         = 0.99
local RELATIVE_TOLERANCE = 0.01
-- Velocities are single precision: directions agree to about this much.
local SINGLE_PRECISION = 1e-5
-- A bound that only turns a drive that never changes state into a failure.
local MAX_DRIVE_STEPS = 10000
-- A drive multiplier far above any cap used below.
local HIGH_MULT       = 20000
local LOW_CAP         = 100
-- Radians: how far a ship's nose is off the way it flies as its drive drops out.
local DROP_OUT_TURN   = 0.1
-- The same, far off.
local FAR_OFF_TURN    = math.rad(30)
-- A hard collision's spin, in full turn rates of the ship.
local COLLISION_RATES = 5
-- deg/s: how fast a facing sweeps round a battleship, well above the spin a turn of its own may end with.
local SWEEP_RATE      = 1.5
-- A multiplier a drive lets go at without a snap, as at the end of the autopilot's braking.
local RELEASE_MULT    = 3
-- Time constants of a drag after which a speed has settled.
local SETTLED_TAUS    = 8
-- Flight profiles at the size of a hull that flies them: the inertia, and so the turn, goes with it.
local SIZED_PROFILES  = {
    { profile = "Solo",      hull = "Solo" },
    { profile = "Freighter", hull = "Solo" },
    { profile = "Warship",   hull = "Medium" },
    { profile = "Capital",   hull = "VeryLarge" },
    { profile = "Bulk",      hull = "Large" },
}
-- Steps after which a turn that has built up has settled at its rate (the angular drag settles it in a few).
local TURN_STEPS      = 60
local TURN_TOLERANCE  = 0.03
-- Steering under the drive: a turn has settled after this many of the ship's times to build one up, and its
-- rate never changes by more than this share of the full one from one step to the next.
local SETTLE_BUILDS   = 3
local SMOOTH_STEP     = 0.03
-- Set speed: a held speed is within this share of the top speed, and a ship at rest below it.
local HELD            = 0.01
-- Seconds a ship has to reach a set speed from any speed flown here.
local SETTLE_S        = 8
-- A frame of a game running at 10 a second.
local SLOW_STEP       = 0.1
-- A fighter's average fire from afar at a small or narrow ship, damage a second, and how long a drive under fire
-- gets to charge before the fire counts as holding it.
local FIGHTER_FIRE    = 18
local HELD_S          = 60

local Engage    = Enums.TravelDriveRequest.Engage
local Disengage = Enums.TravelDriveRequest.Disengage

local function close(actual, expected, tolerance)
    return math.abs(actual - expected) <= tolerance * math.max(math.abs(expected), 1e-12)
end

local function dot(a, b)
    return a.x * b.x + a.y * b.y + a.z * b.z
end

local function length(v)
    return math.sqrt(dot(v, v))
end

function FlightControlTest:check(ok, what, detail)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("ConstructsFlightControlTest: %s failed%s", what, detail and (": " .. detail) or "")
    end
end

---A ship with a rigid body, a flight profile, a travel drive and a control input, set up like
---the player ship. `profileId` defaults to the Solo profile, `hull` to the Solo hull's size.
function FlightControlTest:spawnShip(profileId, hull)
    local profile = FlightProfileRegistry:get(profileId or SOLO)
    local entity = Registry:createEntity()
    local rbCmp = entity:add(PhysicsComponents.RigidBody())
    local rb = RigidBody.CreateSphere()
    rb:setScale(Config.game.shipHulls.scale[hull or HULL])
    FlightProfileHelper.applyToRigidBody(profile, rb)
    entity:add(ConstructComponents.FlightProfile(profile))
    rbCmp:setRigidBody(rb)
    self.world:addRigidBody(rb)
    rb:setPos(Position(self.nextX, 0, 0))
    self.nextX = self.nextX + SHIP_SPACING

    local drive = entity:add(ConstructComponents.TravelDrive())
    local input = entity:add(ConstructComponents.ControlInput())
    return { entity = entity, rb = rb, drive = drive, input = input, profile = profile }
end

function FlightControlTest:despawn(ship)
    self.world:removeRigidBody(ship.rb)
    Registry:destroyEntity(ship.entity)
end

---One simulation step in the order the apps use: drive, flight, physics.
function FlightControlTest:step(dt)
    TravelDriveSystem:update(dt)
    ShipFlightSystem:update()
    self.world:update(dt)
end

---Step until `done()` holds; false if it still doesn't after `MAX_DRIVE_STEPS`.
function FlightControlTest:stepUntil(done)
    for _ = 1, MAX_DRIVE_STEPS do
        if done() then return true end
        self:step(STEP)
    end
    return done()
end

---Flies `ship` for `seconds` with `throttle` writing its forward thrust from the held input, as the
---player's controller does, and returns the lowest and highest speed along the nose, as shares of
---the top speed.
---@return number lowest, number highest
function FlightControlTest:flyThrottle(ship, throttle, seconds, key, boost, dt)
    dt = dt or STEP
    local lowest, highest = math.huge, -math.huge
    for _ = 1, math.floor(seconds / dt + 0.5) do
        ship.input:setBoost(boost or 0)
        ship.input:setThrustForward(throttle:fly(ship.entity, dt, key or 0, boost or 0))
        self:step(dt)
        local share = SetSpeed.forwardShare(ship.entity)
        lowest, highest = math.min(lowest, share), math.max(highest, share)
    end
    return lowest, highest
end

---Checks that the ship flies at `share` of its top speed.
function FlightControlTest:checkSpeed(ship, share, what)
    local actual = SetSpeed.forwardShare(ship.entity)
    self:check(math.abs(actual - share) <= HELD, what, string.format("%.3f of %.3f", actual, share))
end

function FlightControlTest:checkSetSpeed()
    -- A set speed is reached without running past it, and held with no input.
    local ship, throttle = self:spawnShip(), SetSpeed()
    throttle:set(0.5)
    local _, highest = self:flyThrottle(ship, throttle, SETTLE_S)
    self:checkSpeed(ship, 0.5, "a set speed is reached with no input")
    self:check(highest <= 0.5 + HELD, "the ship does not run past its set speed", tostring(highest))
    self:flyThrottle(ship, throttle, SETTLE_S)
    self:checkSpeed(ship, 0.5, "a set speed is held")

    -- Boost adds speed past it, and the ship eases back after.
    _, highest = self:flyThrottle(ship, throttle, 3, 0, 1)
    self:check(highest > 1, "boost adds speed past the set speed", tostring(highest))
    self:check(throttle:get() == 0.5, "boost leaves the set speed", tostring(throttle:get()))
    local lowest = self:flyThrottle(ship, throttle, SETTLE_S)
    self:checkSpeed(ship, 0.5, "the ship eases back to its set speed after a boost")
    self:check(lowest >= 0.5 - HELD, "and does not fall below it", tostring(lowest))

    -- Stop: set to zero, the ship comes to rest and stays.
    throttle:set(0)
    lowest = self:flyThrottle(ship, throttle, SETTLE_S)
    self:checkSpeed(ship, 0, "stop brings the ship to rest")
    self:check(lowest >= -HELD, "stopping does not send it backwards", tostring(lowest))

    throttle:set(-0.5)
    self:flyThrottle(ship, throttle, SETTLE_S)
    self:checkSpeed(ship, -0.5, "a set speed below zero flies backwards")
    self:despawn(ship)

    -- A held key moves the set speed, and it stops at zero on the way through.
    ship, throttle = self:spawnShip(), SetSpeed()
    self:flyThrottle(ship, throttle, 0.5, 1)
    local rate = Config.game.playerFlight.setSpeedRate * FlightProfileRegistry:get(SOLO).linearDrag
    self:check(math.abs(throttle:get() - 0.5 * rate) <= HELD, "a held key moves the set speed",
        tostring(throttle:get()))
    self:flyThrottle(ship, throttle, 2, 1)
    self:check(throttle:get() == 1, "the set speed ends at the top speed", tostring(throttle:get()))
    self:flyThrottle(ship, throttle, SETTLE_S)
    self:flyThrottle(ship, throttle, 2, -1)
    self:check(throttle:get() == 0, "the set speed stops at zero on the way through", tostring(throttle:get()))
    self:checkSpeed(ship, 0, "the ship brakes to rest while the key is still held")
    self:flyThrottle(ship, throttle, STEP)
    self:flyThrottle(ship, throttle, 1, -1)
    self:check(throttle:get() < 0 and SetSpeed.forwardShare(ship.entity) < -HELD,
        "pressed again, it goes on into reverse", tostring(throttle:get()))

    -- A stick within its dead zone moves nothing.
    throttle:set(0.5)
    self:flyThrottle(ship, throttle, 1, 0.5 * Config.game.playerFlight.setSpeedDeadZone)
    self:check(throttle:get() == 0.5, "a stick at rest leaves the set speed", tostring(throttle:get()))
    self:despawn(ship)

    -- With a key held, the ship is never behind one with the thrust held on its input.
    local held, set = self:spawnShip(), self:spawnShip()
    throttle = SetSpeed()
    local slowest = 0
    for _ = 1, math.floor(1.5 / STEP) do
        held.input:setThrustForward(1)
        self:flyThrottle(set, throttle, STEP, 1)
        slowest = math.max(slowest, SetSpeed.forwardShare(held.entity) - SetSpeed.forwardShare(set.entity))
    end
    self:check(slowest <= HELD, "from rest, a held key answers as fast as held thrust", tostring(slowest))

    held.input:setThrustForward(1)
    throttle:set(1)
    self:flyThrottle(set, throttle, SETTLE_S)
    slowest = 0
    for _ = 1, MAX_DRIVE_STEPS do
        if SetSpeed.forwardShare(held.entity) <= 0 then break end
        held.input:setThrustForward(-1)
        self:flyThrottle(set, throttle, STEP, -1)
        slowest = math.max(slowest, SetSpeed.forwardShare(set.entity) - SetSpeed.forwardShare(held.entity))
    end
    self:check(slowest <= HELD, "from full speed, it brakes as fast as held thrust", tostring(slowest))
    self:despawn(held)
    self:despawn(set)

    -- Long frames don't make it swing round the set speed.
    ship, throttle = self:spawnShip(), SetSpeed()
    throttle:set(0.5)
    _, highest = self:flyThrottle(ship, throttle, SETTLE_S, 0, 0, SLOW_STEP)
    self:checkSpeed(ship, 0.5, "a set speed is held at a low frame rate")
    self:check(highest <= 0.5 + HELD, "without running past it", tostring(highest))
    self:despawn(ship)
end

function FlightControlTest:onInit()
    self.passed, self.failed = 0, 0
    self.nextX = 0

    local tuning = Config.game.physics
    self.world = Physics.Create()
    self.world:setLengthUnit(tuning.lengthUnit)
    self.world:setContactNaturalFrequency(tuning.contactNaturalFrequency)

    self:checkProfiles()
    self:checkThrust()
    self:checkTorque()
    self:checkDriveRequests()
    self:checkDriveHits()
    self:checkDriveUnderFire()
    self:checkDriveSpeedCap()
    self:checkDriveClimb()
    self:checkResponseTimes()
    self:checkDriveResponse()
    self:checkDriveRelease()
    self:checkDropOut()
    self:checkCollisionSpin()
    self:checkSweepingFacing()
    self:checkSteeredTurns()
    self:checkSteeredRolls()
    self:checkLineUp()
    self:checkSetSpeed()
    self:checkMouse()
    self:checkDriveSteering()

    Log.Info("ConstructsFlightControlTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The same movement of the hand steers the ship alike in every window, and one of a mouse with four times
---the counts does at a quarter of the sensitivity.
function FlightControlTest:checkMouse()
    local input, window, sensitivity = Input, Window, GameState.input.mouseSensitivity
    ---The yaw and pitch asked for after ten frames of the mouse moving `x` right and `y` down.
    local function steer(width, height, scale, x, y)
        local pilot = setmetatable({ cursorX = 0, cursorY = 0, cursorFree = false }, { __index = PlayerController })
        local yaw, pitch
        for _ = 1, 10 do
            Window = { width = function() return width / scale end, height = function() return height / scale end,
                physicalWidth = function() return width end, physicalHeight = function() return height end }
            Input = { mouse = function() return { delta = function() return { x = x, y = y } end } end }
            pilot:moveCursor()
            -- (the steering also reads the gamepad)
            Input = input
            yaw, pitch = pilot:steeringTargets()
        end
        return yaw, pitch
    end
    local ok, why = pcall(function()
        GameState.input.mouseSensitivity = 0.5
        local yaw, pitch = steer(1920, 1080, 1, 30, -20)
        self:check(yaw > 0.02 and yaw < 0.9 and pitch > 0.02 and pitch < 0.9, "the mouse steers",
            string.format("%.3f, %.3f", yaw, pitch))
        for _, size in ipairs({ { 1280, 720 }, { 1920, 1080 }, { 3840, 2160 } }) do
            for _, scale in ipairs({ 1, 2 }) do
                local yaw2, pitch2 = steer(size[1], size[2], scale, 30, -20)
                self:check(close(yaw2, yaw, 1e-9) and close(pitch2, pitch, 1e-9),
                    string.format("a movement steers alike at %dx%d, scale %d", size[1], size[2], scale),
                    string.format("%.4f, %.4f vs %.4f, %.4f", yaw2, pitch2, yaw, pitch))
            end
        end
        GameState.input.mouseSensitivity = 0.125
        local yaw4, pitch4 = steer(1920, 1080, 1, 120, -80)
        self:check(close(yaw4, yaw, 1e-9) and close(pitch4, pitch, 1e-9),
            "four times the counts at a quarter of the sensitivity steer alike",
            string.format("%.4f, %.4f vs %.4f, %.4f", yaw4, pitch4, yaw, pitch))
    end)
    Input, Window, GameState.input.mouseSensitivity = input, window, sensitivity
    self:check(ok, "the mouse's steering can be worked out", tostring(why))
end

---With the cursor left at the edge, a ship steered by hand turns on through the drive's whole run: a bit
---slower while it runs, as fast as before after it, and smoothly in between. The cursor stays where it is.
function FlightControlTest:checkDriveSteering()
    local share = Config.game.travelDrive.turnShare
    self:eachSizedShip(function(ship, profile, name)
        ship.entity:add(ConstructComponents.ShipFlightControl())
        ship.input:setDriveSpeedCap(2)
        local pilot = setmetatable({ cursorX = 1, cursorY = 0, cursorFree = false, ship = ship.entity,
            setSpeed = SetSpeed() }, { __index = PlayerController })
        local full = math.rad(profile.pilotTurnRate)
        local last, jump, moved = 0, 0, false
        ---Flies for as long as a turn takes to settle, and `seconds` more; returns the turn rate then.
        local function fly(seconds)
            for _ = 1, math.ceil((SETTLE_BUILDS * profile.turnBuildS + seconds) / STEP) do
                pilot:writeAxes(STEP, ship.input)
                self:step(STEP)
                local rate = length(ship.rb:getVelocityA())
                last, jump = rate, math.max(jump, math.abs(rate - last))
                moved = moved or pilot.cursorX ~= 1 or pilot.cursorY ~= 0
            end
            return last
        end
        local before = fly(0)
        jump = 0
        ship.input:setDriveRequest(Engage)
        local under = fly(Config.game.travelDrive.chargeRequired)
        self:check(ship.drive:isActive(), name .. ": the drive runs while the ship is steered")
        self:check(close(under / before, share, TURN_TOLERANCE), name .. ": the ship turns a bit slower under the drive",
            string.format("%.3f of its rate", under / before))
        ship.input:setDriveRequest(Disengage)
        local after = fly(Config.game.travelDrive.snapOutS)
        self:check(ship.drive:getState() == "idle" and close(after, before, TURN_TOLERANCE),
            name .. ": and as fast as before once it stops", string.format("%.3f of its rate", after / before))
        self:check(jump <= SMOOTH_STEP * full, name .. ": the turn rate changes smoothly",
            string.format("%.3f of the full rate in a step", jump / full))
        self:check(not moved, name .. ": the drive leaves the cursor where it is")
    end)

    -- The stick alone, and the free cursor, under a running drive.
    local ship = self:spawnShip()
    ship.drive:setState("active")
    local pilot = setmetatable({ cursorX = 0, cursorY = 0, cursorFree = false, ship = ship.entity },
        { __index = PlayerController })
    local binding = ShipActions.Yaw
    ShipActions.Yaw = { deviceBindings = { gamepad = {} }, readDeviceBindings = function() return 0.8 end }
    local ok, yaw = pcall(pilot.steeringTargets, pilot)
    pilot.cursorX, pilot.cursorFree = 1, true
    local _, free = pcall(pilot.steeringTargets, pilot)
    ShipActions.Yaw = binding
    self:check(ok and yaw > 0.1, "the stick steers under the drive", tostring(yaw))
    self:check(free == 0, "with the cursor free the ship holds its heading under the drive", tostring(free))
    self:despawn(ship)
end

---Register a profile like Solo, with thrust and torque scaled by `factor`.
local function registerStrongProfile(id, factor)
    local solo = FlightProfileRegistry:get(SOLO)
    local args = { id = id, name = "Strong" }
    for field, value in pairs(solo) do
        if field ~= "id" and field ~= "name" then args[field] = value end
    end
    for _, field in ipairs({ "thrustForward", "thrustReverse", "thrustRight", "thrustUp",
        "torquePitch", "torqueYaw", "torqueRoll" }) do
        args[field] = args[field] * factor
    end
    FlightProfile(args)
end

function FlightControlTest:checkProfiles()
    self:check(FlightProfileRegistry:has(SOLO), "the Solo profile is registered")
    self:check(not pcall(FlightProfileRegistry.get, FlightProfileRegistry, STRONG),
        "an unknown profile id is an error")
    self:check(FlightProfile({ id = STRONG + 1, name = "" }) == nil, "a profile without a name is refused")
    self:check(not pcall(FlightProfile, { id = STRONG + 1, name = "Broken", mass = -1 }),
        "a profile with a non-positive field is an error")

    registerStrongProfile(STRONG, STRONG_FACTOR)
    local solo, strong = self:spawnShip(SOLO), self:spawnShip(STRONG)
    for _, ship in ipairs({ solo, strong }) do
        ship.input:setThrustForward(1)
        ship.input:setPitch(1)
    end
    self:step(STEP)
    self:check(close(strong.rb:getSpeed() / solo.rb:getSpeed(), STRONG_FACTOR, RELATIVE_TOLERANCE),
        "a ship accelerates by its own profile's thrust")
    self:check(close(length(strong.rb:getVelocityA()) / length(solo.rb:getVelocityA()), STRONG_FACTOR,
        RELATIVE_TOLERANCE), "a ship turns by its own profile's torque")
    self:despawn(solo)
    self:despawn(strong)

    -- Full forward thrust settles at the profile's speed.
    local ship = self:spawnShip(SOLO)
    local maxSpeed = FlightProfileRegistry:get(SOLO).maxSpeed
    ship.input:setThrustForward(1)
    self:check(self:stepUntil(function() return ship.rb:getSpeed() >= SETTLED * maxSpeed end),
        "forward thrust reaches the profile's speed")
    self:check(ship.rb:getSpeed() <= maxSpeed * (1 + RELATIVE_TOLERANCE),
        "forward thrust does not exceed the profile's speed", tostring(ship.rb:getSpeed()))
    self:despawn(ship)

    -- The strafe and roll limits keep the proportions the player ship has always had.
    local strafing, rolling, pitching = self:spawnShip(), self:spawnShip(), self:spawnShip()
    local forwarding = self:spawnShip()
    forwarding.input:setThrustForward(1)
    strafing.input:setThrustRight(1)
    rolling.input:setRoll(1)
    pitching.input:setPitch(1)
    self:step(STEP)
    self:check(close(strafing.rb:getSpeed() / forwarding.rb:getSpeed(), LATERAL_RATIO, RELATIVE_TOLERANCE),
        "strafing thrust is a quarter of forward thrust")
    self:check(close(length(rolling.rb:getVelocityA()) / length(pitching.rb:getVelocityA()), ROLL_RATIO,
        RELATIVE_TOLERANCE), "roll torque is 0.3 of pitch torque")
    for _, s in ipairs({ strafing, rolling, pitching, forwarding }) do self:despawn(s) end
end

function FlightControlTest:checkThrust()
    local idle, flying, boosted, over = self:spawnShip(), self:spawnShip(), self:spawnShip(), self:spawnShip()
    flying.input:setThrustForward(1)
    boosted.input:setThrustForward(1)
    boosted.input:setBoost(1)
    over.input:setThrustForward(5) -- beyond the axis range
    self:step(STEP)

    local forward = flying.rb:getRot():getForward()
    local velocity = flying.rb:getVelocity()
    self:check(flying.rb:getSpeed() > 0, "a ship with forward input moves")
    self:check(dot(velocity, forward) > 0.999 * length(velocity), "forward input thrusts along the nose")
    self:check(idle.rb:getSpeed() == 0, "a ship without input stays still")
    self:check(close(boosted.rb:getSpeed() / flying.rb:getSpeed(), 2, RELATIVE_TOLERANCE),
        "full boost doubles forward thrust", tostring(boosted.rb:getSpeed() / flying.rb:getSpeed()))
    self:check(close(over.rb:getSpeed(), flying.rb:getSpeed(), RELATIVE_TOLERANCE),
        "axes are clamped to 1")

    -- The component is the only input: a pending request without axes moves nothing.
    flying.input:clearAxes()
    local before = flying.rb:getVelocity()
    self:step(STEP)
    local after = flying.rb:getVelocity()
    self:check(length(after) < length(before), "a ship without input only slows down")

    for _, ship in ipairs({ idle, flying, boosted, over }) do self:despawn(ship) end
end

function FlightControlTest:checkTorque()
    local turning, steering = self:spawnShip(), self:spawnShip()
    turning.input:setPitch(1)
    steering.input:setPitch(1)
    steering.drive:setState("active")
    self:step(STEP)

    local axis = turning.rb:getRot():mulV(Vec3f(1, 0, 0))
    local spin = turning.rb:getVelocityA()
    self:check(length(spin) > 0 and dot(spin, axis) > 0.999 * length(spin), "pitch input turns about the right axis")
    self:check(close(length(steering.rb:getVelocityA()) / length(spin), 0.1, RELATIVE_TOLERANCE),
        "an active drive steers with a tenth of the torque")

    self:despawn(turning)
    self:despawn(steering)
end

function FlightControlTest:checkDriveRequests()
    local cfg = Config.game.travelDrive

    -- Engage charges, the request is consumed, and charging ends in the active state.
    local ship = self:spawnShip()
    ship.input:setDriveRequest(Engage)
    self:step(STEP)
    self:check(ship.drive:getState() == "charging", "an engage request starts charging")
    self:check(ship.input:getDriveRequest() == Enums.TravelDriveRequest.None, "the request is consumed")
    self:check(self:stepUntil(function() return ship.drive:getState() == "active" end),
        "charging ends in the active state")
    self:check(ship.drive:getChargeTime() >= cfg.chargeRequired, "charging takes the configured time")

    -- Thrust is ignored while active; the drive pushes along the nose.
    ship.input:setThrustRight(1)
    self:step(STEP)
    local right = ship.rb:getRot():getRight()
    self:check(math.abs(dot(ship.rb:getVelocity(), right)) < SINGLE_PRECISION * ship.rb:getSpeed(),
        "lateral thrust is ignored while the drive is active")

    -- A fast drive takes several steps to slow down, and lets the ship go at its own top speed, also one
    -- that has turned off the way it flies.
    ship.drive:setCurrentMult(HIGH_MULT)
    ship.rb:setVelocity(ship.rb:getRot():getForward():scale(HIGH_MULT * ship.profile.maxSpeed), Vec3f(0, 0, 0))
    ship.rb:setRot(ship.rb:getRot():mul(Quat.FromAxisAngle(Vec3f(0, 1, 0), DROP_OUT_TURN)))
    ship.input:setDriveRequest(Disengage)
    self:step(STEP)
    self:check(ship.drive:getState() == "decelerating", "a disengage request stops an active drive")
    self:check(self:stepUntil(function() return ship.drive:getState() == "idle" end),
        "a stopping drive ends idle")
    self:check(ship.drive:getCurrentMult() == 1.0, "an idle drive has no multiplier")
    local left = ship.rb:getSpeed() / ship.profile.maxSpeed
    self:check(left <= 1 + RELATIVE_TOLERANCE, "a drop-out ends at the ship's top speed",
        string.format("%.3g times it", left))
    self:despawn(ship)

    -- Disengage while charging cancels the charge.
    ship = self:spawnShip()
    ship.input:setDriveRequest(Engage)
    self:step(STEP)
    ship.input:setDriveRequest(Disengage)
    self:step(STEP)
    self:check(ship.drive:getState() ~= "charging" and ship.drive:getState() ~= "active",
        "a disengage request cancels charging")
    self:despawn(ship)
end

---What a hit takes from a drive that charges or runs, and what the charge left does.
function FlightControlTest:checkDriveHits()
    local cfg = Config.game.travelDrive
    local ship = self:spawnShip()
    ship.entity:add(CoreComponents.Health(1000))
    local full = 1000 * cfg.hitShare.small
    local function hit(amount, absorbed, heat) DamageEvents:report(ship.entity.id, nil, amount, absorbed, heat) end

    hit(full)
    ship.input:setDriveRequest(Engage)
    self:step(STEP)
    self:check(ship.drive:getState() == "charging", "a hit before it charges costs a drive nothing")
    ship.drive:setChargeTime(cfg.chargeRequired * 0.6)
    hit(full * 0.2, full * 0.2)
    self:check(close(ship.drive:getChargeProgress(), 0.6 - 0.2 * cfg.shieldHitShare, RELATIVE_TOLERANCE),
        "a hit the shield takes knocks out a small piece of the charge", tostring(ship.drive:getChargeProgress()))
    ship.drive:setChargeTime(cfg.chargeRequired * 0.6)
    hit(full * 0.2)
    self:check(close(ship.drive:getChargeProgress(), 0.4, RELATIVE_TOLERANCE), "a hit on the hull a large one",
        tostring(ship.drive:getChargeProgress()))
    hit(full, 0, true)
    self:check(close(ship.drive:getChargeProgress(), 0.4, RELATIVE_TOLERANCE), "a star's heat none")

    -- Running: slower with less charge, filled again in time, stopped when empty.
    self:check(self:stepUntil(function() return ship.drive:isActive() end), "it charges on after hits")
    ship.drive:setCurrentMult(HIGH_MULT)
    ship.input:setDriveSpeedCap(HIGH_MULT)
    local whole = TravelDriveSystem:targetMultOf(ship.entity)
    ship.input:setDriveSpeedCap(nil)
    local open = TravelDriveSystem:targetMultOf(ship.entity)
    hit(full * 0.5)
    self:check(whole == HIGH_MULT and close(TravelDriveSystem:targetMultOf(ship.entity), open ^ 0.5, RELATIVE_TOLERANCE),
        "half its charge gives a drive half its speed on a log scale")
    for _ = 1, math.ceil(0.5 * cfg.chargeRequired / STEP) + 1 do self:step(STEP) end
    self:check(ship.drive:getChargeProgress() == 1, "the reactor fills it again", tostring(ship.drive:getChargeProgress()))
    hit(full * 1.1)
    self:step(STEP)
    self:check(not ship.drive:isActive(), "an empty drive stops", ship.drive:getState())
    self:despawn(ship)
end

---The shield a ship of `kind` is built with: what its loadout's shield generators hold.
---@param kind ShipKindDefinition
---@return number
local function shieldOf(kind)
    local designs, shield = Fitting.FittingData.get().designs, 0
    for _, id in ipairs(Fitting.Loadouts.get()[kind.name].internal) do
        shield = shield + (designs[id].stats.maxShield or 0)
    end
    return shield
end

---Seconds a ship of `kind` takes to charge its drive under steady fire, that starts `before` seconds earlier (as it
---does for a ship that leaves a station); nil when the fire holds it.
---@param kind ShipKindDefinition
---@param fire number Damage a second
---@param before number
---@return number|nil
function FlightControlTest:chargeUnderFire(kind, fire, before)
    local ship = self:spawnShip(Enums.FlightProfile[kind.flightProfile])
    ship.entity:add(CoreComponents.Health(kind.hullHealth))
    ship.entity:add(ConstructComponents.Targetable()):setSizeClass(kind.sizeClass or "small")
    ship.drive:setStrength(kind.driveStrength)
    local shield, seconds = shieldOf(kind), 0
    local function step()
        local absorbed = math.min(shield, fire * STEP)
        shield = shield - absorbed
        DamageEvents:report(ship.entity.id, nil, fire * STEP, absorbed)
        self:step(STEP)
    end
    for _ = 1, math.floor(before / STEP) do step() end
    ship.input:setDriveRequest(Engage)
    repeat
        step()
        seconds = seconds + STEP
    until ship.drive:isActive() or seconds > HELD_S
    local charged = ship.drive:isActive()
    self:despawn(ship)
    return charged and seconds or nil
end

---How many pirates hold a trader: one never does, two or three hold a hauler, a freighter takes a raid.
function FlightControlTest:checkDriveUnderFire()
    local leaving = Config.game.travelDrive.stationStretchS
    local function check(name, fighters, before, held)
        local kind = ShipKinds[name]
        local seconds = self:chargeUnderFire(kind, fighters * FIGHTER_FIRE, before)
        self:check((seconds == nil) == held, string.format("%d fighters %s a %s%s", fighters, held and "hold" or "don't hold",
            kind.name, before > 0 and " that leaves a station" or ""), seconds and string.format("%.1f s", seconds) or "held")
    end
    check("Miner", 1, 0, false)
    check("Miner", 2, 0, true)
    check("Hauler", 1, leaving, false)
    check("Hauler", 2, 0, false)
    check("Hauler", 2, leaving, true)
    check("Hauler", 3, 0, true)
    check("Freighter", 3, leaving, false)
    check("Freighter", 5, leaving, true)
    check("Freighter", 6, 0, false)
    check("Freighter", 9, 0, true)
end

---The multiplier of a drive that starts at `HIGH_MULT` under a cap, after `seconds` of
---simulation in steps of `dt`.
function FlightControlTest:multAfter(seconds, dt)
    local ship = self:spawnShip()
    ship.drive:setState("active")
    ship.drive:setCurrentMult(HIGH_MULT)
    ship.input:setDriveSpeedCap(LOW_CAP)
    for _ = 1, math.floor(seconds / dt + 0.5) do self:step(dt) end
    local mult = ship.drive:getCurrentMult()
    self:despawn(ship)
    return mult
end

function FlightControlTest:checkDriveSpeedCap()
    local cfg = Config.game.travelDrive
    local period = 1 / cfg.rampDownSpeed
    local expected = LOW_CAP + (HIGH_MULT - LOW_CAP) * math.exp(-1)

    local atPeriod = self:multAfter(period, STEP)
    self:check(close(atPeriod, expected, RELATIVE_TOLERANCE),
        "a capped drive approaches the cap exponentially", tostring(atPeriod))
    self:check(atPeriod > LOW_CAP, "a capped drive never undershoots the cap")

    local slow, fast = self:multAfter(period, 1 / 30), self:multAfter(period, 1 / 120)
    self:check(close(slow, fast, 1e-6), "the ramp does not depend on the step length",
        string.format("%.6f vs %.6f", slow, fast))
end

---A running drive doubles the speed every `driveDoubleS` seconds, a heavy ship's more slowly, whatever the
---cap ahead and the step length.
function FlightControlTest:checkDriveClimb()
    self:eachSizedShip(function(ship, profile, name)
        for _, case in ipairs({ { cap = HIGH_MULT, dt = STEP }, { cap = 1e6, dt = 1 / 30 } }) do
            ship.drive:setState("active")
            ship.drive:setCurrentMult(1)
            ship.input:setDriveSpeedCap(case.cap)
            local steps = math.floor(2 * profile.driveDoubleS / case.dt + 0.5)
            for _ = 1, steps do self:step(case.dt) end
            local mult, expected = ship.drive:getCurrentMult(), 2 ^ (steps * case.dt / profile.driveDoubleS)
            self:check(close(mult, math.min(case.cap, expected), RELATIVE_TOLERANCE),
                name .. ": the drive doubles the speed in the profile's time", string.format("%.3f, expected %.3f", mult,
                    expected))
        end
    end)
    local fighter = FlightProfileRegistry:get(Enums.FlightProfile.Solo)
    local battleship = FlightProfileRegistry:get(Enums.FlightProfile.Capital)
    self:check(battleship.driveDoubleS > fighter.driveDoubleS, "a battleship builds up speed more slowly than a fighter")
end

---Each sized profile's ship, with its profile and a name for the messages.
function FlightControlTest:eachSizedShip(visit)
    for _, case in ipairs(SIZED_PROFILES) do
        local id = Enums.FlightProfile[case.profile]
        local ship = self:spawnShip(id, Enums.ShipHulls[case.hull])
        visit(ship, FlightProfileRegistry:get(id), case.profile)
        self:despawn(ship)
    end
end

---Under full thrust a ship is at 1 - 1/e of its top speed after its response time.
function FlightControlTest:checkResponseTimes()
    self:eachSizedShip(function(ship, profile, name)
        ship.input:setThrustForward(1)
        for _ = 1, math.floor(1 / profile.linearDrag / STEP + 0.5) do self:step(STEP) end
        local share = ship.rb:getSpeed() / profile.maxSpeed
        self:check(close(share, 1 - math.exp(-1), 2 * RELATIVE_TOLERANCE),
            name .. ": the response time is 1 / linearDrag", string.format("%.3f of the top speed", share))
    end)
end

---Puts the ship under its running drive at multiplier `mult`, and flies it for `seconds`.
function FlightControlTest:flyDriven(ship, mult, seconds)
    ship.drive:setState("active")
    ship.drive:setCurrentMult(mult)
    ship.input:setDriveSpeedCap(mult)
    for _ = 1, math.floor(seconds / STEP + 0.5) do self:step(STEP) end
end

---A ship that drops out at the drive's highest speed, its nose well off the way it flies, is at its own top
---speed as the drive lets go, however heavy.
function FlightControlTest:checkDropOut()
    self:eachSizedShip(function(ship, profile, name)
        local mult = FlightProfileHelper.driveOpenCap(profile)
        ship.drive:setState("active")
        ship.drive:setCurrentMult(mult)
        ship.rb:setVelocity(ship.rb:getRot():getForward():scale(mult * profile.maxSpeed), Vec3f(0, 0, 0))
        ship.rb:setRot(ship.rb:getRot():mul(Quat.FromAxisAngle(Vec3f(0, 1, 0), FAR_OFF_TURN)))
        ship.input:setDriveRequest(Disengage)
        self:step(STEP)
        self:check(self:stepUntil(function() return ship.drive:getState() == "idle" end), name .. ": the drop-out ends")
        local left = ship.rb:getSpeed() / profile.maxSpeed
        self:check(left <= 1 + RELATIVE_TOLERANCE, name .. ": a drop-out from the highest speed ends at the top speed",
            string.format("%.3g times it", left))
    end)
end

---A ship steered by an order loses the spin of a collision to its drag, not in the time its turns take.
function FlightControlTest:checkCollisionSpin()
    local axes = ffi.new("double[?]", NavWorld.AxisCount())
    self:eachSizedShip(function(ship, profile, name)
        ship.rb:setVelocity(Vec3f(0, 0, 0), ship.rb:getRot():getUp():scale(math.rad(COLLISION_RATES * profile.pilotTurnRate)))
        for _ = 1, TURN_STEPS / 2 do
            NavAgentHelper.writeAxes(axes, 0, ship.entity, ship.input, STEP)
            self:step(STEP)
        end
        local rate = math.deg(length(ship.rb:getVelocityA())) / profile.pilotTurnRate
        self:check(rate <= ShipFlightSystem.EASED_RATES, name .. ": a collision's spin is soon gone",
            string.format("%.2f times its own rate", rate))
    end)
end

---A nose that follows a facing which sweeps round the ship rests on it; one that swings past a facing at
---rest doesn't.
function FlightControlTest:checkSweepingFacing()
    local ship, target = self:spawnShip(Enums.FlightProfile.Capital, Enums.ShipHulls.VeryLarge), self:spawnShip()
    local rot, at, away = ship.rb:getRot(), ship.rb:getPos(), 10 * ship.rb:getBoundingRadius()
    local forward, right = rot:getForward(), rot:getRight()
    target.rb:setPos(Position(at.x + forward.x * away, at.y + forward.y * away, at.z + forward.z * away))
    local facing = { getTargetEntityId = function() return target.entity.id end }
    -- The turn from the nose to the ship's right.
    local spin = math.rad(SWEEP_RATE)
    local turn = Vec3f((forward.y * right.z - forward.z * right.y) * spin, (forward.z * right.x - forward.x * right.z) * spin,
        (forward.x * right.y - forward.y * right.x) * spin)
    ship.rb:setVelocity(Vec3f(0, 0, 0), turn)
    self:check(not NavAgentHelper.onFacing(ship.entity, ship.rb, facing), "a ship that swings through its facing isn't on it")
    target.rb:setVelocity(right:scale(spin * away), Vec3f(0, 0, 0))
    self:check(NavAgentHelper.onFacing(ship.entity, ship.rb, facing), "a ship that turns with its facing is on it")
    self:despawn(target)
    self:despawn(ship)
end

---Under the drive every ship is at 1 - 1/e of the drive's speed after the drive's response time, however
---heavy it is.
function FlightControlTest:checkDriveResponse()
    self:eachSizedShip(function(ship, profile, name)
        self:flyDriven(ship, LOW_CAP, 1 / Config.game.travelDrive.drag)
        local share = ship.rb:getSpeed() / (LOW_CAP * profile.maxSpeed)
        self:check(close(share, 1 - math.exp(-1), 2 * RELATIVE_TOLERANCE),
            name .. ": the drive's response time is 1 / drag", string.format("%.3f of the drive's speed", share))
    end)
end

---A ship its drive lets go is down to its top speed as soon as the drive's drag brings it there; from
---then on boost takes it above that again.
function FlightControlTest:checkDriveRelease()
    local drag = Config.game.travelDrive.drag
    self:eachSizedShip(function(ship, profile, name)
        self:flyDriven(ship, RELEASE_MULT, SETTLED_TAUS / drag)
        self:check(close(ship.rb:getSpeed(), RELEASE_MULT * profile.maxSpeed, RELATIVE_TOLERANCE),
            name .. ": the drive settles at its multiplier", tostring(ship.rb:getSpeed() / profile.maxSpeed))
        ship.input:setDriveRequest(Disengage)
        for _ = 1, math.ceil(math.log(RELEASE_MULT) / drag / STEP) do self:step(STEP) end
        local speed = ship.rb:getSpeed() / profile.maxSpeed
        self:check(close(speed, 1, 2 * RELATIVE_TOLERANCE),
            name .. ": the ship is down to its top speed after the drive", tostring(speed))

        ship.input:setThrustForward(1)
        ship.input:setBoost(1)
        for _ = 1, math.floor(2 / profile.linearDrag / STEP) do self:step(STEP) end
        speed = ship.rb:getSpeed() / profile.maxSpeed
        self:check(speed > 1 + 0.8 * profile.boostGain, name .. ": boost goes above the top speed after the drive", tostring(speed))
    end)
end

---Steers a ship as an order does, each step, until a turn that builds up over `seconds` has settled.
function FlightControlTest:steer(ship, axes, seconds)
    for _ = 1, math.ceil(seconds / STEP) + TURN_STEPS do
        NavAgentHelper.writeAxes(axes, 0, ship.entity, ship.input, STEP)
        self:step(STEP)
    end
end

---An order's full steering turns a ship at its profile's pilot turn rate. Under the travel drive it
---keeps the full axis.
function FlightControlTest:checkSteeredTurns()
    local axes = ffi.new("double[?]", NavWorld.AxisCount())
    axes[tonumber(NavAxis.Yaw)] = 1
    self:eachSizedShip(function(ship, profile, name)
        self:steer(ship, axes, profile.turnBuildS)
        local rate = math.deg(length(ship.rb:getVelocityA()))
        self:check(close(rate, profile.pilotTurnRate, TURN_TOLERANCE),
            name .. ": full steering turns at the pilot turn rate",
            string.format("%.1f vs %.1f deg/s", rate, profile.pilotTurnRate))

        ship.drive:setState("active")
        NavAgentHelper.writeAxes(axes, 0, ship.entity, ship.input, STEP)
        self:check(ship.input:getYaw() == 1, name .. ": full steering keeps the full axis under the drive")
    end)
end

---An order's full roll rolls a ship at its profile's pilot roll rate, and no faster under the drive.
function FlightControlTest:checkSteeredRolls()
    local axes = ffi.new("double[?]", NavWorld.AxisCount())
    local function rollRate(ship)
        return math.deg(dot(ship.rb:getVelocityA(), ship.rb:getRot():getForward()))
    end
    self:eachSizedShip(function(ship, profile, name)
        for _, side in ipairs({ -1, 1 }) do
            axes[tonumber(NavAxis.Roll)] = side
            self:steer(ship, axes, profile.rollBuildS + profile.turnEaseS)
            local rate = rollRate(ship) * side
            self:check(close(rate, profile.pilotRollRate, TURN_TOLERANCE),
                string.format("%s: a full roll to side %d has the pilot roll rate", name, side),
                string.format("%.1f vs %.1f deg/s", rate, profile.pilotRollRate))
        end

        ship.drive:setState("active")
        NavAgentHelper.writeAxes(axes, 0, ship.entity, ship.input, STEP)
        self:flyDriven(ship, LOW_CAP, TURN_STEPS * STEP)
        local rate = rollRate(ship)
        self:check(rate > 0 and rate <= profile.pilotRollRate * (1 + TURN_TOLERANCE),
            name .. ": a full roll is no faster under the drive",
            string.format("%.1f vs %.1f deg/s", rate, profile.pilotRollRate))
    end)
end

---A flight engages the drive with the goal ahead, not with the goal behind a ship that needs longer
---than the charge to turn round.
function FlightControlTest:checkLineUp()
    local ship = self:spawnShip(Enums.FlightProfile.Bulk, Enums.ShipHulls.Large)
    local profile = FlightProfileRegistry:get(Enums.FlightProfile.Bulk)
    local at, forward = ship.rb:getPos(), ship.rb:getRot():getForward()
    local function engagesFor(ahead)
        local along = ahead * 2 * PlanFlight.driveMinLength(profile)
        local target = Position(at.x + forward.x * along, at.y + forward.y * along, at.z + forward.z * along)
        ship.input:setDriveRequest(Enums.TravelDriveRequest.None)
        PlanFlight.updateDrive(ship.drive, ship.input, ship.rb, { targetPos = target, safeRange = 0 }, profile, LOW_CAP)
        return ship.input:getDriveRequest() == Engage
    end
    self:check(engagesFor(1), "the drive is engaged for a goal ahead")
    self:check(not engagesFor(-1), "the drive waits for a slow ship to turn to a goal behind it")
    self:despawn(ship)
end

return FlightControlTest
