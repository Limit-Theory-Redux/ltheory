local Registry               = require("Core.ECS.Registry")
local PhysicsComponents      = require("Modules.Physics.Components")
local ConstructComponents    = require("Modules.Constructs.Components")
local FlightProfileComponent = ConstructComponents.FlightProfile

-- Flight-model gains, from the legacy thrust controller.
local BOOST_GAIN        = 2.0 -- boost 1 triples forward thrust
local DRIVE_STEER_GAIN  = 0.1 -- torque while the travel drive is active (no thrust)

--- Ship flight system — direct port of Legacy ThrustController into ECS.
--- Turns each ship's ControlInput into forces and torques; physics does the rest.
---@class ShipFlightSystem
local ShipFlightSystem = {
    -- Boost 1 adds this share of the forward thrust.
    BOOST_GAIN = BOOST_GAIN,
}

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

    -- The drive provides the forward force: no thrust or boost on top of it.
    if not isDriveActive(shipEntity) then
        local forward = clampAxis(input:getThrustForward(), 1)
        local right   = clampAxis(input:getThrustRight(), 1)
        local up      = clampAxis(input:getThrustUp(), 1)
        local boost   = Math.Clamp(input:getBoost(), 0, 1)

        if math.abs(forward) > 1e-6 then
            rb:applyForce(rot:getForward():scale(forward * profile.thrustForward * (1.0 + BOOST_GAIN * boost)))
        end
        if math.abs(right) > 1e-6 then
            rb:applyForce(rot:getRight():scale(right * profile.thrustRight))
        end
        if math.abs(up) > 1e-6 then
            rb:applyForce(rot:getUp():scale(up * profile.thrustUp))
        end
    end

    if math.max(math.abs(pitch), math.abs(yaw), math.abs(roll)) > 1e-6 then
        local gain = torqueGain(shipEntity)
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
