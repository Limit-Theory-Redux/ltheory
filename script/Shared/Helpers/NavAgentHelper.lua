-- Design: doc/script/flight.md
local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local NavConfig           = require("Config.Navigation.NavConfig")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local SteeringResponse    = require("Input.SteeringResponse")

---Connects ships to a `NavWorld`: registers a ship by its flight profile, tells it the velocity
---the ship's gravity well carries it at, and writes an agent's control axes into the ship's
---control input, within the turn rate of its profile.
---@class NavAgentHelper
local NavAgentHelper = {}

-- Positions of the control axes in an agent's slice of the axes buffer, as Lua numbers.
local AXIS_PITCH, AXIS_YAW, AXIS_ROLL = tonumber(NavAxis.Pitch), tonumber(NavAxis.Yaw), tonumber(NavAxis.Roll)
local AXIS_FORWARD, AXIS_RIGHT, AXIS_UP =
    tonumber(NavAxis.ThrustForward), tonumber(NavAxis.ThrustRight), tonumber(NavAxis.ThrustUp)

---Register the ship's body as an agent of `nav`, with the drags, thrusts and torques of its flight
---profile. The body must stay in the `NavWorld`'s physics world while the `NavWorld` steps.
---@param nav NavWorld
---@param shipEntity Entity
---@param rb RigidBody
---@return integer agent The agent's id in `nav`
function NavAgentHelper.addShip(nav, shipEntity, rb)
    local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
    return nav:addAgent(
        rb,
        profile.linearDrag, profile.angularDrag,
        profile.thrustForward, profile.thrustRight, profile.thrustUp,
        profile.torquePitch, profile.torqueYaw, profile.torqueRoll
    )
end

---The velocity the ship's gravity well carries it at; zero for a ship without a well.
---@param shipEntity Entity
---@return number x
---@return number y
---@return number z
local function carriedVelocity(shipEntity)
    local well = shipEntity:get(PhysicsComponents.GravityWell)
    if not well then return 0, 0, 0 end
    return well:getCarriedVelocity()
end

NavAgentHelper.carriedVelocityOf = carriedVelocity

---Whether a gravity well carries the ship at a velocity: it moves with the well's body.
---@param shipEntity Entity
---@return boolean
function NavAgentHelper.isCarried(shipEntity)
    local cx, cy, cz = carriedVelocity(shipEntity)
    return cx ~= 0 or cy ~= 0 or cz ~= 0
end

---Tell `nav` the velocity the ship's gravity well carries it at, so that the agent is steered
---relative to the well (drag acts on that part of its velocity only). A ship without a well is
---carried at nothing. Call it before every `nav:step(dt)`.
---@param nav NavWorld
---@param agent integer The ship's agent id in `nav`
---@param shipEntity Entity
function NavAgentHelper.setFrameFromWell(nav, agent, shipEntity)
    local cx, cy, cz = carriedVelocity(shipEntity)
    nav:setFrameVelocity(agent, Vec3d(cx, cy, cz))
end

---The angle between a body's nose and the direction to a point; 0 for a point at the body's centre.
---@param rb RigidBody
---@param point Position
---@return number deg
function NavAgentHelper.noseOff(rb, point)
    local at, nose = rb:getPos(), rb:getRot():getForward()
    local dx, dy, dz = point.x - at.x, point.y - at.y, point.z - at.z
    local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
    if distance == 0 then return 0 end
    return math.deg(math.acos(Math.Clamp((dx * nose.x + dy * nose.y + dz * nose.z) / distance, -1, 1)))
end

---Where an order's facing is now: its entity's position, or its point.
---@param facing FacingGoalComponent
---@return Position|nil point Nil when the entity is gone
function NavAgentHelper.facingPoint(facing)
    local entityId = facing:getTargetEntityId()
    if not entityId then return facing:getTargetPos() end
    local target = Registry:getEntityById(entityId)
    return target and EntityPosition.Get(target) or nil
end

-- deg: a turn is over once the ship, let go, runs on for no more than this.
local TURN_REST = 0.25

---Whether a ship's turn is over: let go now, it would stay on its heading.
---@param shipEntity Entity
---@return boolean
function NavAgentHelper.turnOver(shipEntity)
    local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
    local pitch, yaw = ShipFlightSystem:getTurnRates(shipEntity)
    return (pitch * pitch + yaw * yaw) * profile.turnEaseS / (2 * profile.pilotTurnRate) <= TURN_REST
end

---Whether a ship's nose rests on its order's facing: it points there and its turn is over. A ship
---without one has nothing to turn to, nor has one with the facing within its own radius, where the
---navigation world gives none.
---@param shipEntity Entity
---@param rb RigidBody The ship's
---@param facing FacingGoalComponent|nil
---@return boolean
function NavAgentHelper.onFacing(shipEntity, rb, facing)
    local point = facing and NavAgentHelper.facingPoint(facing)
    if not point or rb:getPos():distance(point) <= rb:getBoundingRadius() then return true end
    return NavAgentHelper.noseOff(rb, point) <= NavConfig.facingToleranceDeg and NavAgentHelper.turnOver(shipEntity)
end

-- The navigation world's turn loop (engine/lib/nav/src/controller.rs), which its axes are read back
-- through: the heading error at which it asks for its full angular acceleration, and the bound of its
-- frequency.
local TURN_SATURATION_ANGLE = 0.5
local MAX_TURN_FREQUENCY = 10
-- The share of its easing out a turn plans its end with: the rest covers the lag of the spin.
local EASE_SHARE = 0.9

---The fastest a turn may go with `error` left, to ease out at `decel` and stop there: in proportion to
---the error near its end (`gain`), as the world steers, and by the braking distance before.
---@param error number deg
---@param gain number 1/s
---@param decel number deg/s²
---@return number deg/s
local function stoppingRate(error, gain, decel)
    local near = decel / (gain * gain)
    if error <= near then return gain * error end
    return math.sqrt(2 * decel * (error - near / 2))
end

---The axis that brings a ship's spin about one of its axes to what the world's axis asks for, at the
---pace of its flight profile: at most `rate`, building up over `buildS` and easing out over `easeS`,
---soon enough to stop on the heading. The world only knows the torque, which turns a small hull many
---times faster and stops a huge one at once.
---@param axis number The world's, -1..1
---@param spin number deg/s: the ship's now, about the same axis
---@param maxRate number deg/s: the rate of the full axis
---@param rate number deg/s
---@param buildS number
---@param easeS number
---@param drag number 1/s: the angular drag
---@param dt number Seconds the axis is held for
---@return ControlAxis
local function pacedAxis(axis, spin, maxRate, rate, buildS, easeS, drag, dt)
    if maxRate <= 0 then return 0 end
    rate = math.min(rate, maxRate)
    if dt <= 0 then return Math.Clamp(axis, -rate / maxRate, rate / maxRate) end
    local frequency = math.min(MAX_TURN_FREQUENCY, 1 / dt)
    local limit = math.rad(maxRate) * drag
    local gain = math.min(limit / TURN_SATURATION_ANGLE, frequency * frequency) / drag
    local asked = axis * maxRate
    local wanted = math.min(math.abs(asked), rate, stoppingRate(math.abs(asked) / gain, gain, EASE_SHARE * rate / easeS))
    if asked < 0 then wanted = -wanted end
    local target = SteeringResponse.slew(spin, wanted, rate / buildS, rate / easeS, dt)
    -- The drag settles the spin at the axis's rate, and a physics step leaves 1 / (1 + drag * dt) of the way
    -- there open: the axis leads the spin by as much.
    return Math.Clamp((spin + (target - spin) * (1 + 1 / (drag * dt))) / maxRate, -1, 1)
end

---Copy one agent's slice of the buffer that `NavWorld:copyAxes` filled into its ship's control input.
---The ship turns and rolls as a player's does: at most at its flight profile's `pilotTurnRate` and
---`pilotRollRate`, and starting and ending a turn in the profile's time. While the travel drive runs,
---pitch and yaw have the full axes: it steers with a share of the torque, and the corners of a plan's
---drive run count on a nose that turns at once. The roll takes no part in that and keeps its limits.
---@param axes ffi.cdata* The `copyAxes` buffer: `NavWorld.AxisCount()` doubles per agent
---@param agent integer The agent's id
---@param shipEntity Entity
---@param input ControlInputComponent The ship's
---@param dt number Seconds until the axes are written again
function NavAgentHelper.writeAxes(axes, agent, shipEntity, input, dt)
    local base = agent * NavWorld.AxisCount()
    local pitch, yaw, roll = axes[base + AXIS_PITCH], axes[base + AXIS_YAW], axes[base + AXIS_ROLL]
    local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
    local drag, turnRate = profile.angularDrag, profile.pilotTurnRate
    local maxPitch, maxYaw, maxRoll = ShipFlightSystem:maxTurnRates(shipEntity)
    local pitchSpin, yawSpin, rollSpin = ShipFlightSystem:getTurnRates(shipEntity)
    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    if not (drive and drive:isActive()) then
        pitch = pacedAxis(pitch, pitchSpin, maxPitch, turnRate, profile.turnBuildS, profile.turnEaseS, drag, dt)
        yaw = pacedAxis(yaw, yawSpin, maxYaw, turnRate, profile.turnBuildS, profile.turnEaseS, drag, dt)
    end
    input:setPitch(pitch)
    input:setYaw(yaw)
    input:setRoll(pacedAxis(roll, rollSpin, maxRoll, profile.pilotRollRate, profile.rollBuildS, profile.turnEaseS,
        drag, dt))
    input:setThrustForward(axes[base + AXIS_FORWARD])
    input:setThrustRight(axes[base + AXIS_RIGHT])
    input:setThrustUp(axes[base + AXIS_UP])
end

return NavAgentHelper
