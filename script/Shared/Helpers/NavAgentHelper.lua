-- Design: doc/script/flight.md
local Registry            = require("Core.ECS.Registry")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local NavConfig           = require("Config.Navigation.NavConfig")
local FlightProfileHelper = require("Shared.Helpers.FlightProfileHelper")
local EntityPosition      = require("Shared.Helpers.EntityPosition")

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
        FlightProfileHelper.steeredThrust(profile), profile.thrustRight, profile.thrustUp,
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

---Whether a ship's nose is on its order's facing. A ship without one has nothing to turn to, nor has one
---with the facing within its own radius, where the navigation world gives none.
---@param rb RigidBody The ship's
---@param facing FacingGoalComponent|nil
---@return boolean
function NavAgentHelper.onFacing(rb, facing)
    local point = facing and NavAgentHelper.facingPoint(facing)
    if not point or rb:getPos():distance(point) <= rb:getBoundingRadius() then return true end
    return NavAgentHelper.noseOff(rb, point) <= NavConfig.facingToleranceDeg
end

---@param rate number deg/s: the rate to turn at
---@param maxRate number deg/s: the rate of the full axis
---@return ControlAxis limit The axis that turns the ship at `rate`, the full one for a ship that can't
local function axisFor(rate, maxRate)
    return maxRate > rate and rate / maxRate or 1
end

---The largest axes a steered ship turns with: those that give its flight profile's `pilotTurnRate` and
---`pilotRollRate`, the rates of a player's full steering and roll. The controller only knows the torque,
---which turns a small hull many times faster. While the travel drive runs, pitch and yaw have the full
---axes: it steers with a share of the torque, and the corners of a plan's drive run count on a nose
---that turns at once. The roll takes no part in that and keeps its limit.
---@param shipEntity Entity
---@return ControlAxis pitch
---@return ControlAxis yaw
---@return ControlAxis roll
local function turnLimits(shipEntity)
    local profile = ConstructComponents.FlightProfile.ProfileOf(shipEntity)
    local maxPitchRate, maxYawRate, maxRollRate = ShipFlightSystem:maxTurnRates(shipEntity)
    local roll = axisFor(profile.pilotRollRate, maxRollRate)
    local drive = shipEntity:get(ConstructComponents.TravelDrive)
    if drive and drive:isActive() then return 1, 1, roll end
    return axisFor(profile.pilotTurnRate, maxPitchRate), axisFor(profile.pilotTurnRate, maxYawRate), roll
end

---Copy one agent's slice of the buffer that `NavWorld:copyAxes` filled into its ship's control input,
---the turn within `turnLimits`, and the forward axis as the share of the engines' or the thrusters' own
---thrust that gives the force the agent means (`FlightProfileHelper.steeredThrust`).
---@param axes ffi.cdata* The `copyAxes` buffer: `NavWorld.AxisCount()` doubles per agent
---@param agent integer The agent's id
---@param shipEntity Entity
---@param input ControlInputComponent The ship's
function NavAgentHelper.writeAxes(axes, agent, shipEntity, input)
    local base = agent * NavWorld.AxisCount()
    local maxPitch, maxYaw, maxRoll = turnLimits(shipEntity)
    input:setPitch(Math.Clamp(axes[base + AXIS_PITCH], -maxPitch, maxPitch))
    input:setYaw(Math.Clamp(axes[base + AXIS_YAW], -maxYaw, maxYaw))
    input:setRoll(Math.Clamp(axes[base + AXIS_ROLL], -maxRoll, maxRoll))
    local profile, forward = ConstructComponents.FlightProfile.ProfileOf(shipEntity), axes[base + AXIS_FORWARD]
    local own = forward > 0 and profile.thrustForward or profile.thrustReverse
    input:setThrustForward(forward * (FlightProfileHelper.steeredThrust(profile) / own))
    input:setThrustRight(axes[base + AXIS_RIGHT])
    input:setThrustUp(axes[base + AXIS_UP])
end

return NavAgentHelper
