--[[
How a steering input becomes the yaw or pitch axis a piloted ship turns by.

Every piloting mode goes through the same steps:

1. A dead zone around centre gives no turn; past its edge the response starts at
   0, so leaving it doesn't jerk the ship.
2. The Steering Curve setting bends the rest: a blend of the linear response and
   its cube. The curve keeps small offsets gentle, for fine aiming, and still
   reaches a full turn at full deflection.
3. The Steering Sensitivity setting scales the result (50% is 1x): the turn
   rate full steering asks for, and every turn short of it.
4. The steering the ship gets follows that target at a limited rate (`slew`), so a
   flick of the mouse builds the turn up over a moment instead of snapping it;
   letting go eases it back quicker, so the ship stops where it is aimed.

The defaults and the limits are in `Config.game.playerFlight`; the settings in
`GameState.input` (the Settings screen's Interface tab).
]]

local SteeringResponse = {}

---The response curve, with the dead zone taken out: 0 up to `deadZone`, rising from 0 at its edge
---to 1 at full deflection.
---@param x number The input axis, -1..1
---@param deadZone number Its part around centre that gives no turn, 0..1
---@param curve number 0 is linear; 1 is a cube (the gentlest centre)
---@return number
function SteeringResponse.shape(x, deadZone, curve)
    local a = math.abs(x)
    if a <= deadZone then return 0 end
    local t = math.min((a - deadZone) / (1 - deadZone), 1)
    local out = (1 - curve) * t + curve * t * t * t
    return x < 0 and -out or out
end

---The Steering Sensitivity setting as a multiplier: 50% (the default) is 1x, 100% is 2x.
---@return number
function SteeringResponse.sensitivityFactor()
    return 2 * (GameState.input.steeringSensitivity or Config.game.playerFlight.steeringSensitivity)
end

---The Roll Sensitivity setting as a multiplier: 50% (the default) is 1x, 100% is 2x.
---@return number
function SteeringResponse.rollSensitivityFactor()
    return 2 * (GameState.input.rollSensitivity or Config.game.playerFlight.rollSensitivity)
end

---The roll a roll input asks for, as a share of the ship's full roll rate: linear past its dead zone
---(a key gives all of it), times the Roll Sensitivity setting.
---@param x number The roll input, -1..1
---@return number
function SteeringResponse.rollTarget(x)
    local shaped = SteeringResponse.shape(Math.Clamp(x, -1, 1), Config.game.playerFlight.rollDeadZone, 0)
    return shaped * SteeringResponse.rollSensitivityFactor()
end

---The Steering Curve setting: 0 is linear, 1 the gentlest centre.
---@return number
function SteeringResponse.curve()
    return GameState.input.steeringCurve or Config.game.playerFlight.steeringCurve
end

---The steering an input asks for, as a share of the ship's full turn rate: the dead zone, the
---Steering Curve and the Steering Sensitivity settings (so above 1 at a sensitivity above 1x).
---@param x number The input axis, -1..1
---@param deadZone number
---@return number
function SteeringResponse.target(x, deadZone)
    local shaped = SteeringResponse.shape(Math.Clamp(x, -1, 1), deadZone, SteeringResponse.curve())
    return shaped * SteeringResponse.sensitivityFactor()
end

---Move the steering `current` toward `target` by at most `rate * dt`, or by `returnRate * dt` while
---it eases back toward centre (a turn is let go of quicker than it builds up).
---@param current number
---@param target number
---@param rate number Steering units (full turns) per second, away from centre
---@param returnRate number Steering units per second, toward centre
---@param dt number Seconds
---@return number
function SteeringResponse.slew(current, target, rate, returnRate, dt)
    local easing = math.abs(target) < math.abs(current) or target * current < 0
    local step = (easing and returnRate or rate) * dt
    if target > current + step then return current + step end
    if target < current - step then return current - step end
    return target
end

return SteeringResponse
