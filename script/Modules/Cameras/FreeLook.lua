local UIMouse = require("Input.UIMouse")
local UserSettings = require("Shared.UserSettings")

--- Free look: hold the right mouse button in the piloting cameras (chase,
--- first person) and the mouse turns the *camera* around the ship instead of
--- steering it; let go and the view eases back behind the ship.
---
--- The player controller updates it each frame and stops steering by mouse
--- while it is held; the cameras read the offsets. A right click on a panel
--- (the overview's context menu) is the panel's, not a look.
---
--- Drifting (the ship lost, the death screen up): let go and the view keeps
--- turning slowly round the wreck instead of easing back behind it, a little
--- from above; holding the button takes over from wherever it has got to.
---@class (exact) FreeLook
---@field yaw number radians, about the ship's up (positive: to the right)
---@field pitch number radians, about the ship's right (positive: up)
---@field held boolean
---@field drift number radians per second round the ship while not held (0: ease back)
---@field update fun(dt: number, enabled: boolean)
---@field apply fun(x: number, y: number, z: number): number, number, number
---@field active fun(): boolean
---@field reset fun()
---@field setDrift fun(rate: number)
local FreeLook = {
    yaw = 0,    -- radians, about the ship's up (positive: to the right)
    pitch = 0,  -- radians, about the ship's right (positive: up)
    held = false,
    drift = 0,  -- radians per second round the ship while not held (0: ease back)
}

local SENSITIVITY = 0.004 -- radians per pixel at the default Mouse Sensitivity
local RETURN_RATE = 6.0   -- how fast the view eases back, per second
local MAX_PITCH = 1.45
local DRIFT_PITCH = 0.3   -- the drifting view's height above the ship (radians)
local DRIFT_SETTLE = 0.6  -- how fast it settles to that height, per second

--- Each frame, from the player controller.
---@param dt number
---@param enabled boolean the camera is a piloting one, and the game is in flight
function FreeLook.update(dt, enabled)
    local mouse = Input:mouse()
    local held = enabled and Window:isFocused() and mouse:isDown(MouseControl.Right)
        and (FreeLook.held or not (UIMouse.overPanel or UIMouse.overMarker))
    FreeLook.held = held
    if held then
        local d = mouse:delta()
        local k = SENSITIVITY * UserSettings.mouseSensitivityFactor()
        local invert = GameState.input.invertPitch and -1 or 1
        FreeLook.yaw = FreeLook.yaw + d.x * k
        -- Kept within a turn either way, so the return takes the short way
        if FreeLook.yaw > math.pi then FreeLook.yaw = FreeLook.yaw - 2 * math.pi end
        if FreeLook.yaw < -math.pi then FreeLook.yaw = FreeLook.yaw + 2 * math.pi end
        FreeLook.pitch = Math.Clamp(FreeLook.pitch - d.y * k * invert, -MAX_PITCH, MAX_PITCH)
    elseif FreeLook.drift ~= 0 then
        FreeLook.yaw = FreeLook.yaw + FreeLook.drift * (dt or 0)
        if FreeLook.yaw > math.pi then FreeLook.yaw = FreeLook.yaw - 2 * math.pi end
        if FreeLook.yaw < -math.pi then FreeLook.yaw = FreeLook.yaw + 2 * math.pi end
        local settle = 1 - math.exp(-DRIFT_SETTLE * (dt or 0))
        FreeLook.pitch = FreeLook.pitch + (DRIFT_PITCH - FreeLook.pitch) * settle
    else
        local keep = math.exp(-RETURN_RATE * (dt or 0))
        FreeLook.yaw = FreeLook.yaw * keep
        FreeLook.pitch = FreeLook.pitch * keep
        if math.abs(FreeLook.yaw) < 1e-4 then FreeLook.yaw = 0 end
        if math.abs(FreeLook.pitch) < 1e-4 then FreeLook.pitch = 0 end
    end
end

--- Turn a direction given in the ship's frame (x right, y up, z forward) by
--- the look: pitch about right, then yaw about up (intrinsic yaw-then-pitch,
--- so vertical mouse motion always pitches cleanly regardless of yaw angle).
---@param x number
---@param y number
---@param z number
---@return number, number, number
function FreeLook.apply(x, y, z)
    local cp, sp = math.cos(FreeLook.pitch), math.sin(FreeLook.pitch)
    local y1 = y * cp + z * sp
    local z1 = -y * sp + z * cp
    local cy, sy = math.cos(FreeLook.yaw), math.sin(FreeLook.yaw)
    local x2 = x * cy + z1 * sy
    local z2 = -x * sy + z1 * cy
    return x2, y1, z2
end

--- Whether the view is turned at all.
---@return boolean
function FreeLook.active()
    return FreeLook.yaw ~= 0 or FreeLook.pitch ~= 0
end

--- Straight ahead again at once (a camera switch, a new ship).
function FreeLook.reset()
    FreeLook.yaw, FreeLook.pitch, FreeLook.held, FreeLook.drift = 0, 0, false, 0
end

--- Drift round the ship at `rate` radians per second while the button is
--- up (0: ease back behind it, as in flight).
---@param rate number
function FreeLook.setDrift(rate)
    FreeLook.drift = rate
end

return FreeLook
