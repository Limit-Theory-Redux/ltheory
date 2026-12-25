---How bright hits near the camera may be: a hit next to the camera must not blind.
---
---- A burst (`ImpactEffectEntity`) dims once it covers more than `COVER_SHARE` of the screen: past
---  that size its light on screen (its area times its brightness) stays what it is at that size, so a
---  hit next to the camera is no brighter on screen in all than one a little farther off.
---- Hits on the ship the camera follows (`CameraManager:getFollowed`) give far less light, over more of
---  its hull, which fills much of the picture; their bursts, a little smaller and brighter, show the hit.
---- A shield bubble (`ShieldSystem`) lights less of itself the nearer the eye is to it.
local CameraManager = require("Modules.Cameras.Managers.CameraManager")

local ImpactGlare = {}

-- A burst's half size on screen, as a share of the screen's half height, past which it dims.
local COVER_SHARE = 0.08
-- A hit on the ship the camera follows: its burst's brightness and size, and its light's intensity
-- and reach. Its light sits metres from the hull, and falls off as one over the distance: this little of
-- it, the plates near the hit are lit as by a star close by (`light/point.glsl` limits them), and those
-- across the ship take a glint.
ImpactGlare.OWN_BURST, ImpactGlare.OWN_SIZE = 2, 0.8
ImpactGlare.OWN_LIGHT, ImpactGlare.OWN_REACH = 1e-4, 1.5
-- A shield bubble at full brightness while the eye is this far out (its distance from the bubble's
-- centre, in the bubble's own radii along the way to the eye), dimming toward `BUBBLE_NEAR` at its
-- shell and inside.
local BUBBLE_FAR, BUBBLE_NEAR = 4, 0.15

---Whether `targetId` is the ship the camera follows.
---@param targetId integer|nil
---@return boolean
function ImpactGlare.isOwn(targetId)
    if not targetId then return false end
    local followed = CameraManager:getFollowed()
    return followed ~= nil and followed.id == targetId
end

---The brightness a burst keeps for how much of the screen it covers: 1 while small, past
---`COVER_SHARE` the square of how much smaller that share is.
---@param halfSize number The burst's half size (game units)
---@param distance number From the eye (game units)
---@return number
function ImpactGlare.burstDim(halfSize, distance)
    local tanHalfFov = math.tan(math.rad(CameraManager:getFov()) / 2)
    local share = halfSize / math.max(distance, 1e-6) / math.max(tanHalfFov, 1e-3)
    if share <= COVER_SHARE then return 1 end
    local k = COVER_SHARE / share
    return k * k
end

-- How wide a disc gives the light of a shield hit's patch, as a share of the patch: it is thin lines and
-- fading cells, dark between, not a burst's solid fire.
ImpactGlare.PATCH_LIT = 0.25

---The brightness a hit's patch on a shield keeps for how much of the screen it covers, as a burst does
---(`burstDim`), by the part of it that shines.
---@param radius number The patch's radius (game units)
---@param distance number From the eye (game units)
---@return number
function ImpactGlare.patchDim(radius, distance)
    return ImpactGlare.burstDim(radius * ImpactGlare.PATCH_LIT, distance)
end

---The brightness a shield bubble keeps with the eye `reaches` of its radii from its centre (1 at
---its shell): full far out, dimming to `BUBBLE_NEAR` at its shell and inside it.
---@param reaches number
---@return number
function ImpactGlare.bubbleDim(reaches)
    local t = math.max(0, math.min(1, (reaches - 1) / (BUBBLE_FAR - 1)))
    return BUBBLE_NEAR + (1 - BUBBLE_NEAR) * t * t
end

return ImpactGlare
