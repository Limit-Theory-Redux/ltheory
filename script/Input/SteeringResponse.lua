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
4. The steering the ship gets swings after that target in the ship's own time (`follow`, with the
   flight profile's `turnBuildS` and `turnEaseS`), a small turn as slowly as a full one, so a
   flick of the mouse builds the turn up over a moment instead of snapping it;
   letting go eases it back quicker, so the ship stops where it is aimed.

The defaults and the limits are in `Config.game.playerFlight`; the settings in
`GameState.input` (the Settings screen's Interface tab).
]]

local UserSettings = require("Shared.UserSettings")

local SteeringResponse = {}

-- A critically damped follow has covered 90% of a step once this many of its time constants have passed.
local TIME_CONSTANTS_TO_90 = 3.8897
-- Shares of a full turn (and per second) within which the steering has reached its target.
local REACHED = 1e-4
-- The mouse movement from the centre to full steering, across and down, at 1x mouse sensitivity: half of a
-- 1920 by 1080 screen. The unit is the one the platform reports movement in: on Windows and Linux the
-- mouse's own counts, before the system's pointer speed (so a mouse of four times the DPI sends four times
-- as much, which the Mouse Sensitivity setting takes out again); on macOS points, after it. It is never a
-- share of the window, so the same movement steers alike at any window size, resolution and scale.
local MOUSE_FULL_X, MOUSE_FULL_Y = 960, 540

---A sensitivity setting's gain (50% is 1x), within the Settings sliders' range: a hand-edited 0 in
---user.ini would otherwise stop the ship turning, with nothing to say why.
---@param setting number|nil
---@return number
local function gain(setting)
    return 2 * Math.Clamp(setting or 0.5, 0.05, 1)
end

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

---The pixels from the centre at which the cursor steers fully, across and down, in a window of `width` by
---`height`: a mouse count moves it as many pixels either way, and both fit in a window of any shape. At 16:9
---they are its edges.
---@param width number
---@param height number
---@return number across
---@return number down
function SteeringResponse.fullPixels(width, height)
    local pixels = math.min(math.max(1, width) / 2 / MOUSE_FULL_X, math.max(1, height) / 2 / MOUSE_FULL_Y)
    return MOUSE_FULL_X * pixels, MOUSE_FULL_Y * pixels
end

---The mouse's movement this frame, in full steerings: 1 is the way from the centre to a full turn. The
---Mouse Sensitivity setting scales it.
---@return number across to the right
---@return number down
function SteeringResponse.mouseMovement()
    local delta, factor = Input:mouse():delta(), UserSettings.mouseSensitivityFactor()
    return delta.x / MOUSE_FULL_X * factor, delta.y / MOUSE_FULL_Y * factor
end

---The roll a roll input asks for, as a share of the ship's full roll rate: linear past its dead zone
---(a key gives all of it), times the Roll Sensitivity setting (50%, the default, is 1x).
---@param x number The roll input, -1..1
---@return number
function SteeringResponse.rollTarget(x)
    local shaped = SteeringResponse.shape(Math.Clamp(x, -1, 1), Config.game.playerFlight.rollDeadZone, 0)
    return shaped * gain(GameState.input.rollSensitivity)
end

---The steering an input asks for, as a share of the ship's full turn rate: the dead zone, the
---Steering Curve setting and the Steering Sensitivity setting (50%, the default, is 1x; so above 1 at
---a sensitivity above 50%).
---@param x number The input axis, -1..1
---@param deadZone number
---@return number
function SteeringResponse.target(x, deadZone)
    local shaped = SteeringResponse.shape(Math.Clamp(x, -1, 1), deadZone, GameState.input.steeringCurve)
    return shaped * gain(GameState.input.steeringSensitivity)
end

---Swings the steering `current` toward `target`: it starts gently, and ends gently without running past
---a target that stays, whatever the size of the change. Exact for any step length.
---@param current number
---@param speed number How fast the steering changes now, per second (0 from rest)
---@param target number
---@param buildS number Seconds to 90% of a change away from centre
---@param easeS number Seconds to 90% of a change back toward centre
---@param dt number Seconds
---@return number current
---@return number speed To give back at the next step
function SteeringResponse.follow(current, speed, target, buildS, easeS, dt)
    local easing = math.abs(target) < math.abs(current) or target * current < 0
    local rate = TIME_CONSTANTS_TO_90 / (easing and easeS or buildS)
    local off = current - target
    local swing = speed + rate * off
    local decay = math.exp(-rate * dt)
    off, speed = (off + swing * dt) * decay, (speed - rate * swing * dt) * decay
    if math.abs(off) < REACHED and math.abs(speed) < REACHED then return target, 0 end
    return target + off, speed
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
