local Registry               = require("Core.ECS.Registry")
local PhysicsComponents      = require("Modules.Physics.Components")
local ConstructComponents    = require("Modules.Constructs.Components")
local FlightProfileComponent = ConstructComponents.FlightProfile
local ShipPower              = require("Modules.Fitting.ShipPower")

-- A flight-model gain, from the legacy thrust controller.
local DRIVE_STEER_GAIN  = 0.1 -- torque while the travel drive is active (no thrust)

--- Ship flight system — direct port of Legacy ThrustController into ECS.
--- Turns each ship's ControlInput into forces and torques; physics does the rest.
---@class ShipFlightSystem
local ShipFlightSystem = {}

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

--- Tells the ship's power how hard its engines and its thrusters work: the engines by the forward
--- throttle, or all they can under the travel drive, which they push; the thrusters by the hardest of the
--- ways they push at once.
---@param shipEntity Entity
---@param forward number -1 to 1
---@param aside number The strafe and lift asked for, the harder one, 0 to 1
---@param turn number The share of its torque the ship turns with, 0 to 1
---@param boost number 0 to 1
local function reportWork(shipEntity, forward, aside, turn, boost)
    local power = ShipPower.of(shipEntity)
    if not power then return end
    power:ask("engine", isDriveActive(shipEntity) and 1 or math.max(forward, 0))
    power:ask("maneuvering-thrusters", math.max(-forward, aside, turn))
    power:askBoost(boost * math.abs(forward))
end

--- Apply one ship's control input as forces and torques.
---@param shipEntity Entity
---@param input ControlInputComponent
---@param rb RigidBody
local function actuate(shipEntity, input, rb)
    local profile = FlightProfileComponent.ProfileOf(shipEntity)

    local pitch = clampAxis(input:getPitch(), 1)
    local yaw   = clampAxis(input:getYaw(), 1)
    local roll  = clampAxis(input:getRoll(), 1)
    local rot   = rb:getRot()
    local forward, right, up, boost = 0, 0, 0, 0

    -- The drive provides the forward force: no thrust or boost on top of it.
    if not isDriveActive(shipEntity) then
        forward = clampAxis(input:getThrustForward(), 1)
        right   = clampAxis(input:getThrustRight(), 1)
        up      = clampAxis(input:getThrustUp(), 1)
        boost   = Math.Clamp(input:getBoost(), 0, 1)

        -- The engines push ahead, the thrusters astern.
        if math.abs(forward) > 1e-6 then
            local thrust = forward > 0 and profile.thrustForward or profile.thrustReverse
            rb:applyForce(rot:getForward():scale(forward * thrust * (1.0 + profile.boost * boost)))
        end
        if math.abs(right) > 1e-6 then
            rb:applyForce(rot:getRight():scale(right * profile.thrustRight))
        end
        if math.abs(up) > 1e-6 then
            rb:applyForce(rot:getUp():scale(up * profile.thrustUp))
        end
    end

    local turn, gain = math.max(math.abs(pitch), math.abs(yaw), math.abs(roll)), torqueGain(shipEntity)
    reportWork(shipEntity, forward, math.max(math.abs(right), math.abs(up)), turn * gain, boost)
    if turn > 1e-6 then
        local localTorque = Vec3f(
            pitch * profile.torquePitch * gain,
            -yaw  * profile.torqueYaw * gain,
            -roll * profile.torqueRoll * gain
        )
        rb:applyTorque(rot:mulV(localTorque))
    end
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
    local inertia = rb:getInertiaLocal()
    local function rate(torque, axisInertia)
        if axisInertia <= 0 or profile.angularDrag <= 0 then return 0 end
        return math.deg(torque * gain / (axisInertia * profile.angularDrag))
    end
    return rate(profile.torquePitch, inertia.x), rate(profile.torqueYaw, inertia.y),
        rate(profile.torqueRoll, inertia.z)
end

--- Actuate every ship that has a control input and a rigid body.
function ShipFlightSystem:update()
    for shipEntity, input in Registry:iterEntities(ConstructComponents.ControlInput) do
        local rbCmp = shipEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            actuate(shipEntity, input, rb)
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
    local v = rb:getVelocity()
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
