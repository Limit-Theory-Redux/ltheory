local ConstructComponents = require("Modules.Constructs.Components")
local ShipFlightSystem    = require("Modules.Constructs.Systems.ShipFlightSystem")
local PhysicsComponents   = require("Modules.Physics.Components")

-- Design: doc/script/flight.md (Set speed)

-- A key, or a stick at its end: its thrust is taken as it is while it is held.
local FULL_INPUT = 0.99
-- The ship holds its set speed once its forward speed is this close, as a share of its top speed: the
-- thrust is then the one that speed needs, with no correction, so it doesn't flicker round it.
local SETTLED    = 0.001
-- The shortest step the thrust is worked out for, in seconds.
local MIN_DT     = 1e-3

--- A throttle that holds a set speed: the speed the pilot asks for, as a share of the ship's top
--- speed (below zero: backwards), and the forward thrust that brings the ship to it and holds it.
--- With linear drag, thrust `share` settles a ship at `share` of its top speed, so holding a speed
--- is that thrust plus a correction for the gap.
---@class SetSpeed
---@overload fun(): SetSpeed
local SetSpeed = Class("SetSpeed", function(self)
    self.share = 0
    -- The direction (1 or -1) of the input that brought the set speed to zero and is still held; else 0.
    self.stopped = 0
end)

--- Whether the player's Throttle setting is Hold speed (else Hold to thrust).
---@return boolean
function SetSpeed.isOn()
    return GameState.input.holdSpeed ~= false
end

--- The set speed, as a share of the top speed, -1 to 1.
---@return number
function SetSpeed:get()
    return self.share
end

--- Sets the set speed (clamped to the top speed either way).
---@param share number
function SetSpeed:set(share)
    self.share = Math.Clamp(share, -1, 1)
    self.stopped = 0
end

--- The ship's speed along its nose, as a share of its top speed, relative to the body whose gravity
--- well carries it. Zero for a ship without a rigid body.
---@param ship Entity
---@return number
function SetSpeed.forwardShare(ship)
    local rbCmp = ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return 0 end
    local vx, vy, vz = ShipFlightSystem:getRelativeVelocity(ship)
    local forward = rb:getRot():getForward()
    local speed = vx * forward.x + vy * forward.y + vz * forward.z
    return speed / ConstructComponents.FlightProfile.ProfileOf(ship).maxSpeed
end

--- Moves the set speed by the held input, at the ship's own acceleration or faster, so a ship at full
--- thrust doesn't run past it. It stops at zero on the way through, until the input is let go.
---@param key number the thrust input, -1 to 1
---@param drag number the ship's linear drag (1/s): its acceleration in top speeds per second
---@param dt number
function SetSpeed:move(key, drag, dt)
    local cfg = Config.game.playerFlight
    if math.abs(key) <= cfg.setSpeedDeadZone then
        self.stopped = 0
        return
    end
    local direction = key > 0 and 1 or -1
    if self.stopped == direction then return end
    self.stopped = 0
    local share = self.share
    -- Towards zero the ship brakes against its drag as well, so the set speed moves faster.
    local rate = share * direction < 0 and cfg.setSpeedBrakeRate or cfg.setSpeedRate
    local moved = share + key * rate * drag * dt
    if share * direction < 0 and moved * direction >= 0 then
        moved, self.stopped = 0, direction
    end
    self.share = Math.Clamp(moved, -1, 1)
end

--- The forward thrust axis for a ship moving at `forward` (its share of the top speed): towards the
--- set speed, but never weaker than a held key asks, so the ship answers the keys as fast as with
--- the thrust held. Boost adds thrust in the set speed's direction (forward at zero), and full thrust goes
--- on while it is held with nothing left to feed it (`BoostCharge`).
---@param key number the thrust input, -1 to 1
---@param boost number the boost input, 0 to 1
---@param forward number
---@param drag number the ship's linear drag, 1/s
---@param dt number
---@param boostGain number the share of the thrust full boost adds (`FlightProfile.boostGain`)
---@return ControlAxis
function SetSpeed:thrust(key, boost, forward, drag, dt, boostGain)
    local cfg = Config.game.playerFlight
    dt = math.max(dt, MIN_DT)
    -- Held on at the stop: braked to rest in one step, or as hard as the engines can.
    if self.stopped ~= 0 then
        local gain = drag * dt * (1 + boostGain * boost)
        return (Math.Clamp(-forward / gain, -1, 1))
    end
    local share = self.share
    local axis = share
    if math.abs(share - forward) >= SETTLED then
        local gain = 1 / (drag * math.max(cfg.setSpeedResponseS, dt))
        axis = Math.Clamp(forward + (share - forward) * gain, -1, 1)
    end
    if boost > cfg.setSpeedDeadZone then
        local direction = share < 0 and -1 or 1
        axis = share + (direction - share) * math.min(1, boost)
    end
    if math.abs(key) > cfg.setSpeedDeadZone then
        local direction = key > 0 and 1 or -1
        if math.abs(key) >= FULL_INPUT or (share - forward) * direction > 0 then
            axis = direction > 0 and math.max(axis, key) or math.min(axis, key)
        end
    end
    return axis
end

--- A frame of the throttle for `ship`: moves the set speed by the input and returns the forward thrust
--- axis. Under the travel drive the flight ignores thrust, so the input is passed through.
---@param ship Entity
---@param dt number
---@param key number the thrust input, -1 to 1
---@param boost number the boost input, 0 to 1
---@return ControlAxis
function SetSpeed:fly(ship, dt, key, boost)
    local profile = ConstructComponents.FlightProfile.ProfileOf(ship)
    local drag = profile.linearDrag
    self:move(key, drag, dt)
    local drive = ship:get(ConstructComponents.TravelDrive)
    if drive and drive:isActive() then return key end
    return self:thrust(key, boost, SetSpeed.forwardShare(ship), drag, dt, profile.boostGain)
end

return SetSpeed
