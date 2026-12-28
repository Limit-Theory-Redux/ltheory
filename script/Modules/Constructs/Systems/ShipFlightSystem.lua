local Registry               = require("Core.ECS.Registry")
local PhysicsComponents      = require("Modules.Physics.Components")
local ConstructComponents    = require("Modules.Constructs.Components")
local FlightProfileComponent = ConstructComponents.FlightProfile
local BoostCharge            = require("Modules.Constructs.Managers.BoostCharge")
local ShipPower              = require("Modules.Fitting.ShipPower")

-- Flight-model gain, from the legacy thrust controller.
local DRIVE_STEER_GAIN  = 0.1 -- torque while the travel drive is active (no thrust)

-- rad/s: a ship that spins slower than this lies still.
local STILL_SPIN        = 1e-4
-- A thrust axis closer to 0 than this pushes nothing.
local NO_THRUST         = 1e-6

--- Ship flight system — direct port of Legacy ThrustController into ECS.
--- Turns each ship's ControlInput into forces and torques; physics does the rest.
---@class ShipFlightSystem
---@field EASED_RATES number A spin up to this many times the ship's own full rate eases out as a turn does; the drag
---alone slows a faster one (a collision's)
local ShipFlightSystem = { EASED_RATES = 1.2 }

-- Vectors a call works with and nobody keeps: every ship is flown every frame.
local scratchSpin, scratchTurned, scratchRot = Vec3f(), Vec3f(), Quat()
local scratchRight, scratchUp, scratchForward = Vec3f(), Vec3f(), Vec3f()
local scratchInertia, scratchTorque, scratchVel = Vec3f(), Vec3f(), Vec3f()

---@param v number
---@param limit number
---@return number
local function clampAxis(v, limit)
    return (Math.Clamp(v, -limit, limit))
end

---@param shipEntity Entity
---@return boolean
local function isDriveActive(shipEntity)
    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    return drive ~= nil and drive:isActive()
end

--- The share of its profile's torque a ship turns with: less while the travel drive is active.
---@param shipEntity Entity
---@return number
local function torqueGain(shipEntity)
    return isDriveActive(shipEntity) and DRIVE_STEER_GAIN or 1.0
end

--- The share of its profile's torque the ship turns with now: a full turn axis gives that much of it.
---@param shipEntity Entity
---@return number
function ShipFlightSystem:torqueShare(shipEntity)
    return torqueGain(shipEntity)
end

--- Tells the ship's power how hard its engines and its thrusters work: the engines by the forward
--- throttle, or all they can under the travel drive, which they push; the thrusters by the hardest of the
--- ways they push at once.
---@param shipEntity Entity
---@param driving boolean Whether its travel drive is active
---@param forward number -1 to 1
---@param aside number The strafe and lift asked for, the harder one, 0 to 1
---@param turn number The share of its torque the ship turns with, 0 to 1
---@param boost number 0 to 1
---@param stored boolean Whether the ship's capacitor feeds the boost
local function reportWork(shipEntity, driving, forward, aside, turn, boost, stored)
    local power = ShipPower.of(shipEntity)
    if not power then return end
    power:ask("engine", driving and 1 or math.max(forward, 0))
    power:ask("maneuvering-thrusters", math.max(-forward, aside, turn))
    power:askBoost(boost * math.abs(forward), stored)
end

--- The spin about each of the ship's axes, positive as a positive input on that axis turns it.
---@param rb RigidBody
---@return number pitch, number yaw, number roll rad/s
local function spinOf(rb)
    local w, rot = rb:getVelocityA(scratchSpin), rb:getRot(scratchRot)
    local right, up, forward = rot:getRight(scratchRight), rot:getUp(scratchUp), rot:getForward(scratchForward)
    return w.x * right.x + w.y * right.y + w.z * right.z,
        -(w.x * up.x + w.y * up.y + w.z * up.z),
        w.x * forward.x + w.y * forward.y + w.z * forward.z
end

--- The torque that lets a turn nobody steers any more ease out in its profile's time: it holds against
--- the angular drag, which alone would stop any hull at once. Never speeds the drag up, and leaves a
--- spin faster than the ship turns by itself (a collision's) to the drag.
---@param spin number rad/s
---@param rate number deg/s: the full rate of the turn
---@param profile FlightProfile
---@param inertia number
---@return number
local function easeTorque(spin, rate, profile, inertia)
    local full = math.rad(rate)
    local slowing, ease = profile.angularDrag * math.abs(spin), full / profile.turnEaseS
    if slowing <= ease or math.abs(spin) > ShipFlightSystem.EASED_RATES * full then return 0 end
    return (spin > 0 and 1 or -1) * inertia * (slowing - ease)
end

--- Eases out the turn about the axes that have no input.
---@param rb RigidBody
---@param profile FlightProfile
---@param pitch number
---@param yaw number
---@param roll number
---@return number share Of the ship's torque that takes, 0 to 1
local function easeOut(rb, profile, pitch, yaw, roll)
    local w = rb:getVelocityA(scratchSpin)
    if w.x * w.x + w.y * w.y + w.z * w.z < STILL_SPIN * STILL_SPIN then return 0 end
    local pitchSpin, yawSpin, rollSpin = spinOf(rb)
    local inertia, torque = rb:getInertiaLocal(scratchInertia), scratchTorque
    torque.x = pitch == 0 and easeTorque(pitchSpin, profile.pilotTurnRate, profile, inertia.x) or 0
    torque.y = yaw == 0 and -easeTorque(yawSpin, profile.pilotTurnRate, profile, inertia.y) or 0
    torque.z = roll == 0 and -easeTorque(rollSpin, profile.pilotRollRate, profile, inertia.z) or 0
    rb:applyTorque(rb:getRot(scratchRot):mulV(torque, scratchTurned))
    return math.min(1, math.max(math.abs(torque.x) / profile.torquePitch, math.abs(torque.y) / profile.torqueYaw,
        math.abs(torque.z) / profile.torqueRoll))
end

--- Pushes the ship along one of its axes.
---@param rb RigidBody
---@param axis Vec3f World, of length 1; scaled in place
---@param force number
local function push(rb, axis, force)
    axis.x, axis.y, axis.z = axis.x * force, axis.y * force, axis.z * force
    rb:applyForce(axis)
end

--- Apply one ship's control input as forces and torques.
---@param shipEntity Entity
---@param input ControlInputComponent
---@param rb RigidBody
---@param dt number Seconds in the step
local function actuate(shipEntity, input, rb, dt)
    local profile, driving = FlightProfileComponent.ProfileOf(shipEntity), isDriveActive(shipEntity)

    local pitch = clampAxis(input:getPitch(), 1)
    local yaw   = clampAxis(input:getYaw(), 1)
    local roll  = clampAxis(input:getRoll(), 1)
    local rot   = rb:getRot(scratchRot)
    local forward, right, up, boost, share, stored = 0, 0, 0, 0, 1, false

    -- The drive provides the forward force: no thrust or boost on top of it.
    if not driving then
        forward = clampAxis(input:getThrustForward(), 1)
        right   = clampAxis(input:getThrustRight(), 1)
        up      = clampAxis(input:getThrustUp(), 1)
        boost   = Math.Clamp(input:getBoost(), 0, 1)

        -- The engines push ahead, the thrusters astern.
        if math.abs(forward) > NO_THRUST then
            if boost > 0 then
                share, stored = BoostCharge.feed(shipEntity, boost, math.abs(forward), profile.boostGain, dt)
            end
            local thrust = forward > 0 and profile.thrustForward or profile.thrustReverse
            push(rb, rot:getForward(scratchForward), forward * thrust * (1.0 + profile.boostGain * boost * share))
        end
        if math.abs(right) > NO_THRUST then
            push(rb, rot:getRight(scratchRight), right * profile.thrustRight)
        end
        if math.abs(up) > NO_THRUST then
            push(rb, rot:getUp(scratchUp), up * profile.thrustUp)
        end
    end

    local turn, easing = math.max(math.abs(pitch), math.abs(yaw), math.abs(roll)), 0
    local gain = input:getTurnGain() or driving and DRIVE_STEER_GAIN or 1.0
    if (pitch == 0 or yaw == 0 or roll == 0) and not driving then
        easing = easeOut(rb, profile, pitch, yaw, roll)
    end
    reportWork(shipEntity, driving, forward, math.max(math.abs(right), math.abs(up)), math.max(turn * gain, easing),
        boost, stored)
    if turn > 1e-6 then
        local torque = scratchTorque
        torque.x, torque.y, torque.z = pitch * profile.torquePitch * gain, -yaw * profile.torqueYaw * gain,
            -roll * profile.torqueRoll * gain
        rb:applyTorque(rb:getRot(scratchRot):mulV(torque, scratchTurned))
    end
end

--- The share of its torque the ship turns with now. A writer of the turning axes that gives it along
--- (`ControlInput:setTurnGain`) gets the turn it asked for when the travel drive starts or stops before
--- the axes act.
---@param shipEntity Entity
---@return number
function ShipFlightSystem:turnGain(shipEntity)
    return torqueGain(shipEntity)
end

--- The rate a torque settles a hull at about one axis.
---@param torque number
---@param axisInertia number
---@param angularDrag number
---@return number Degrees per second
local function settledRate(torque, axisInertia, angularDrag)
    if axisInertia <= 0 or angularDrag <= 0 then return 0 end
    return (math.deg(torque / (axisInertia * angularDrag)))
end

--- The pitch, yaw and roll rates a full axis settles the ship at: the torque against the angular
--- drag at the hull's inertia (less while the travel drive is active). The steady rate grows in
--- proportion to the axis.
---@param shipEntity Entity
---@return number pitchRate, number yawRate, number rollRate Degrees per second; 0s without a rigid body
function ShipFlightSystem:maxTurnRates(shipEntity)
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 0, 0, 0 end
    local profile = FlightProfileComponent.ProfileOf(shipEntity)
    local gain = torqueGain(shipEntity)
    local inertia, drag = rb:getInertiaLocal(scratchInertia), profile.angularDrag
    return settledRate(profile.torquePitch * gain, inertia.x, drag),
        settledRate(profile.torqueYaw * gain, inertia.y, drag),
        settledRate(profile.torqueRoll * gain, inertia.z, drag)
end

--- How fast the ship turns about its own axes now, positive as a positive input on the axis turns it.
---@param shipEntity Entity
---@return number pitchRate, number yawRate, number rollRate Degrees per second; 0s without a rigid body
function ShipFlightSystem:getTurnRates(shipEntity)
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 0, 0, 0 end
    local pitch, yaw, roll = spinOf(rb)
    return math.deg(pitch), math.deg(yaw), math.deg(roll)
end

--- `maxTurnRates` and `getTurnRates` of a ship in one call.
---@param shipEntity Entity
---@param profile FlightProfile The ship's
---@return number maxPitch, number maxYaw, number maxRoll, number pitch, number yaw, number roll Degrees per second;
---0s without a rigid body
function ShipFlightSystem:turnState(shipEntity, profile)
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 0, 0, 0, 0, 0, 0 end
    local gain = torqueGain(shipEntity)
    local inertia, drag = rb:getInertiaLocal(scratchInertia), profile.angularDrag
    local pitch, yaw, roll = spinOf(rb)
    return settledRate(profile.torquePitch * gain, inertia.x, drag),
        settledRate(profile.torqueYaw * gain, inertia.y, drag),
        settledRate(profile.torqueRoll * gain, inertia.z, drag),
        math.deg(pitch), math.deg(yaw), math.deg(roll)
end

--- Actuate every ship that has a control input and a rigid body.
---@param dt number|nil Seconds in the step, for what boost takes from a ship's capacitor; without it, it takes nothing
function ShipFlightSystem:update(dt)
    for shipEntity, input in Registry:iterEntities(ConstructComponents.ControlInput) do
        local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            actuate(shipEntity, input, rb, dt or 0)
        end
    end
end

--- The ship's velocity relative to the body whose gravity well carries it (its world velocity in
--- open space). Zero for a ship without a rigid body.
---@param shipEntity Entity
---@return gameunit vx, gameunit vy, gameunit vz Game units per second
function ShipFlightSystem:getRelativeVelocity(shipEntity)
    local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 0, 0, 0 end
    local v = rb:getVelocity(scratchVel)
    local well = shipEntity:get(PhysicsComponents.GravityWell)
    if not well then return v.x, v.y, v.z end
    local cx, cy, cz = well:getCarriedVelocity()
    return v.x - cx, v.y - cy, v.z - cz
end

--- The length of `getRelativeVelocity`.
---@param shipEntity Entity
---@return number
function ShipFlightSystem:getSpeed(shipEntity)
    local vx, vy, vz = self:getRelativeVelocity(shipEntity)
    return (math.sqrt(vx * vx + vy * vy + vz * vz))
end

return ShipFlightSystem
