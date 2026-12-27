local CameraController = require("Modules.Cameras.Managers").CameraController
local PhysicsComponents = require("Modules.Physics.Components")

-- Seconds the eye takes to the ship's axis and back, how long one call of `toAxis` holds, and the most of it a slow
-- frame moves the eye by.
local AXIS_S, ASKED_S, FRAME_MOST_S = 3, 0.5, 0.05

---@class FirstPersonCameraController : CameraController
---@field target Entity|nil The entity to attach to
---@field eyeOffset Vec3f Offset from target position (eye height)
---@field mouseSensitivity number Mouse look sensitivity
---@field yaw number Current yaw angle in radians
---@field pitch number Current pitch angle in radians
---@field minPitch number Minimum pitch angle in radians
---@field maxPitch number Maximum pitch angle in radians
---@field smoothing number Camera smoothing factor
---@field currentYaw number Smoothed yaw
---@field currentPitch number Smoothed pitch
---@field mouseCaptured boolean Whether the mouse is currently captured
---@field lastMousePos Vec2f|nil Last mouse position when captured
---@field justCaptured boolean Whether the mouse was just captured this frame
---@field wasCapturedLastFrame boolean Whether the mouse was captured last frame
---@field followRotation boolean Whether to follow target's rotation
---@field onAxis number How far the eye is on its way from its place to the ship's axis (0..1)
---@field axisUntil number Until when it heads there (`Engine:getTime`)
---@overload fun(self: FirstPersonCameraController, entity: Entity, config?: table): FirstPersonCameraController
---@overload fun(entity: Entity, config?: table): FirstPersonCameraController
local FirstPersonCameraController = Subclass("FirstPersonCameraController", CameraController, function(self, entity, config)
    self:initController(entity)

    Input:setCursorVisible(false)

    config = config or {}

    -- Target settings
    self.target = nil                                     -- Set via setTarget()
    -- Eye height in ship radii: the ship's actual radius varies by hull
    -- class (a 50m fighter vs a 500m cruiser), so a fixed 1.8 GU offset
    -- would put the eye kilometers off the hull for a small ship - the
    -- "camera on a stick" effect. The default ~0.6x radius keeps the eye
    -- at cockpit height for any ship size.
    self.eyeOffset = config.eyeOffset or Vec3f(0, 0.6, 0)

    -- Rotation settings
    self.mouseSensitivity = config.mouseSensitivity or 0.003
    self.yaw = config.initialYaw or 0.0
    self.pitch = config.initialPitch or 0.0
    self.minPitch = config.minPitch or -math.pi / 2 + 0.1
    self.maxPitch = config.maxPitch or math.pi / 2 - 0.1

    -- Smoothing
    self.smoothing = config.smoothing or 0.05
    self.currentYaw = self.yaw
    self.currentPitch = self.pitch

    -- Follow target rotation
    self.followRotation = config.followRotation or false

    -- Mouse capture
    self.mouseCaptured = false
    self.lastMousePos = nil
    self.justCaptured = false
    self.wasCapturedLastFrame = false

    -- How far the eye is on its way to the ship's axis (0..1), and until when it heads there.
    self.onAxis, self.axisUntil = 0, 0
end)

---Set the target entity to attach to
---@param target Entity The entity to follow
function FirstPersonCameraController:setTarget(target)
    self.target = target
    self:updateCameraPosition(0)
end

---Set eye offset from target position
---@param offset Vec3f Offset vector (typically Y is eye height)
function FirstPersonCameraController:setEyeOffset(offset)
    self.eyeOffset = offset
end

---Enable or disable following target's rotation
---@param follow boolean Whether to follow target rotation
function FirstPersonCameraController:setFollowRotation(follow)
    self.followRotation = follow
end

---Has the eye come down to the ship's axis, and stay there as long as this is asked again: through an opening hardly
---wider than the ship it would pass over the edge.
function FirstPersonCameraController:toAxis()
    self.axisUntil = Engine:getTime() + ASKED_S
end

---Puts the eye where it belongs now at once, for a view that begins.
function FirstPersonCameraController:placeEye()
    self.onAxis = Engine:getTime() < self.axisUntil and 1 or 0
end

---@param dt number
function FirstPersonCameraController:onInput(dt)
    -- No mouse input here — the ship turns through its control input.
    -- This controller purely follows the ship's rigid body transform.
end

function FirstPersonCameraController:onPreRender(dt)
    if not self.enabled then return end
    -- Update camera position
    self:updateCameraPosition(dt)
end

---Update camera position to follow target's rigid body transform directly
---@param dt number Delta time
function FirstPersonCameraController:updateCameraPosition(dt)
    if not self.target then return end

    local rbCmp = self.target:get(PhysicsComponents.RigidBody)
    if not rbCmp then return end
    local rb = rbCmp:getRigidBody()
    if not rb then return end

    local targetPos = rb:getPos()
    local targetRot = rb:getRot()

    -- Rotate eye offset by ship's rotation. The offset is in SHIP RADII
    -- (see constructor), so scale it by the ship's bounding radius before
    -- transforming - a fixed GU offset would float the eye kilometers off
    -- a small hull.
    local shipRadius = math.max(rb:getBoundingRadius(), 1e-4)
    local fwd = targetRot:getForward()
    local up  = targetRot:getUp()
    local rt  = targetRot:getRight()
    local step = math.min(dt, FRAME_MOST_S) / AXIS_S
    self.onAxis = Math.Clamp01(self.onAxis + (Engine:getTime() < self.axisUntil and step or -step))
    local off = (1 - Math.SmoothStep3(self.onAxis)) * shipRadius
    local ox, oy, oz = self.eyeOffset.x * off, self.eyeOffset.y * off, self.eyeOffset.z * shipRadius
    local rotatedOffset = Vec3f(
        rt.x * ox + up.x * oy + fwd.x * oz,
        rt.y * ox + up.y * oy + fwd.y * oz,
        rt.z * ox + up.z * oy + fwd.z * oz
    )

    -- Position camera at ship + rotated offset
    self:setPosition(Position(
        targetPos.x + rotatedOffset.x,
        targetPos.y + rotatedOffset.y,
        targetPos.z + rotatedOffset.z
    ))

    -- Camera rotation matches ship rotation exactly
    self:setRotation(targetRot)
end

---Get current look angles
---@return number yaw, number pitch
function FirstPersonCameraController:getAngles()
    return self.yaw, self.pitch
end

---Set look angles directly
---@param yaw number Yaw angle in radians
---@param pitch number Pitch angle in radians
function FirstPersonCameraController:setAngles(yaw, pitch)
    self.yaw = yaw
    self.pitch = Math.Clamp(pitch, self.minPitch, self.maxPitch)
end

---Get the current look direction vector
---@return Vec3f Look direction (normalized)
function FirstPersonCameraController:getLookDirection()
    local rot = self:getRotation()
    return rot:getForward()
end

return FirstPersonCameraController
