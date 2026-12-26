-- Checks that ships fly from their ControlInput alone: thrust, boost, torque, the travel
-- drive requests and ramps, and frame-rate independence; that the set-speed throttle
-- (`SetSpeed`) reaches and holds its speed, stops, boosts and answers the keys as fast as
-- thrust held on the input; and that a movement of the mouse steers alike in every window and at every DPI
-- (with the sensitivity to match). Logs each failed check and ends with a failure exit code.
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
local PlayerController      = require("Modules.Constructs.Systems.PlayerController")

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
-- Set speed: a held speed is within this share of the top speed, and a ship at rest below it.
local HELD            = 0.01
-- Seconds a ship has to reach a set speed from any speed flown here.
local SETTLE_S        = 8
-- A frame of a game running at 10 a second.
local SLOW_STEP       = 0.1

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
---the player ship. `profileId` defaults to the Solo profile.
function FlightControlTest:spawnShip(profileId)
    local profile = FlightProfileRegistry:get(profileId or SOLO)
    local entity = Registry:createEntity()
    local rbCmp = entity:add(PhysicsComponents.RigidBody())
    local rb = RigidBody.CreateSphere()
    rb:setScale(Config.game.shipHulls.scale[HULL])
    FlightProfileHelper.applyToRigidBody(profile, rb)
    entity:add(ConstructComponents.FlightProfile(profile))
    rbCmp:setRigidBody(rb)
    self.world:addRigidBody(rb)
    rb:setPos(Position(self.nextX, 0, 0))
    self.nextX = self.nextX + SHIP_SPACING

    local drive = entity:add(ConstructComponents.TravelDrive())
    local input = entity:add(ConstructComponents.ControlInput())
    return { entity = entity, rb = rb, drive = drive, input = input }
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
    self:checkDriveSpeedCap()
    self:checkSetSpeed()
    self:checkMouse()

    Log.Info("ConstructsFlightControlTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The same movement of the hand steers the ship alike in every window, and one of a mouse with four times
---the counts does at a quarter of the sensitivity: in the chase and first-person flight and by the aim of
---the travel drive.
function FlightControlTest:checkMouse()
    local input, window, sensitivity = Input, Window, GameState.input.mouseSensitivity
    ---The yaw and pitch asked for after ten frames of the mouse moving `x` right and `y` down.
    local function steer(width, height, scale, x, y, drive)
        local pilot = setmetatable({ cursorX = 0, cursorY = 0, cursorFree = false,
            aimsByMovement = function() return drive end }, { __index = PlayerController })
        local control = ConstructComponents.ShipFlightControl()
        local yaw, pitch
        for _ = 1, 10 do
            Window = { width = function() return width / scale end, height = function() return height / scale end,
                physicalWidth = function() return width end, physicalHeight = function() return height end }
            Input = { mouse = function() return { delta = function() return { x = x, y = y } end } end }
            pilot:moveCursor()
            -- (the cursor's flight also reads the gamepad)
            if not drive then Input = input end
            yaw, pitch = pilot:steeringTargets(STEP, control)
        end
        return yaw, pitch
    end
    local ok, why = pcall(function()
        for _, drive in ipairs({ false, true }) do
            local how = drive and "under the drive" or "by the cursor"
            GameState.input.mouseSensitivity = 0.5
            local yaw, pitch = steer(1920, 1080, 1, 30, -20, drive)
            self:check(yaw > 0.02 and yaw < 0.9 and pitch > 0.02 and pitch < 0.9, "the mouse steers " .. how,
                string.format("%.3f, %.3f", yaw, pitch))
            for _, size in ipairs({ { 1280, 720 }, { 1920, 1080 }, { 3840, 2160 } }) do
                for _, scale in ipairs({ 1, 2 }) do
                    local yaw2, pitch2 = steer(size[1], size[2], scale, 30, -20, drive)
                    self:check(close(yaw2, yaw, 1e-9) and close(pitch2, pitch, 1e-9),
                        string.format("a movement steers alike %s at %dx%d, scale %d", how, size[1], size[2], scale),
                        string.format("%.4f, %.4f vs %.4f, %.4f", yaw2, pitch2, yaw, pitch))
                end
            end
            GameState.input.mouseSensitivity = 0.125
            local yaw4, pitch4 = steer(1920, 1080, 1, 120, -80, drive)
            self:check(close(yaw4, yaw, 1e-9) and close(pitch4, pitch, 1e-9),
                "four times the counts at a quarter of the sensitivity steer alike " .. how,
                string.format("%.4f, %.4f vs %.4f, %.4f", yaw4, pitch4, yaw, pitch))
        end
    end)
    Input, Window, GameState.input.mouseSensitivity = input, window, sensitivity
    self:check(ok, "the mouse's steering can be worked out", tostring(why))
end

---Register a profile like Solo, with thrust and torque scaled by `factor`.
local function registerStrongProfile(id, factor)
    local solo = FlightProfileRegistry:get(SOLO)
    local args = { id = id, name = "Strong" }
    for field, value in pairs(solo) do
        if field ~= "id" and field ~= "name" then args[field] = value end
    end
    for _, field in ipairs({ "thrustForward", "thrustRight", "thrustUp",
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
    self:check(close(boosted.rb:getSpeed() / flying.rb:getSpeed(), 3, RELATIVE_TOLERANCE),
        "full boost triples forward thrust", tostring(boosted.rb:getSpeed() / flying.rb:getSpeed()))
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

    -- A fast drive takes several steps to slow down.
    ship.drive:setCurrentMult(HIGH_MULT)
    ship.input:setDriveRequest(Disengage)
    self:step(STEP)
    self:check(ship.drive:getState() == "decelerating", "a disengage request stops an active drive")
    self:check(self:stepUntil(function() return ship.drive:getState() == "idle" end),
        "a stopping drive ends idle")
    self:check(ship.drive:getCurrentMult() == 1.0, "an idle drive has no multiplier")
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

return FlightControlTest
