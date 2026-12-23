local CameraController = require("Modules.Cameras.Managers").CameraController
local PhysicsComponents = require("Modules.Physics.Components")
local FreeLook = require("Modules.Cameras.FreeLook")

---@class (exact) FirstPersonCameraConfig
---@field eyeOffset? Vec3f|number
---@field mouseSensitivity? number
---@field initialYaw? number
---@field initialPitch? number
---@field minPitch? number
---@field maxPitch? number
---@field smoothing? number
---@field followRotation? boolean

---@param self FirstPersonCameraController
---@param entity Entity
---@param config? FirstPersonCameraConfig
local function initFirstPersonCameraController(self, entity, config)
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
end

---@class (exact) FirstPersonCameraController : CameraController
---@field target Entity|nil The entity to attach to
---@field eyeOffset Vec3f|number Offset from target position (eye height)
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
---@overload fun(entity: Entity, config?: FirstPersonCameraConfig): FirstPersonCameraController
local FirstPersonCameraController = Subclass("FirstPersonCameraController", CameraController, initFirstPersonCameraController)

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

---@param _dt number
function FirstPersonCameraController:onInput(_dt)
    -- No mouse input here — ship rotation is handled by ShipFlightSystem.
    -- This controller purely follows the ship's rigid body transform.
end

---@param dt number
function FirstPersonCameraController:onPreRender(dt)
    if not self.enabled then return end
    -- Update camera position
    self:updateCameraPosition(dt)
end

---Update camera position to follow target's rigid body transform directly
---@param _dt number Delta time
function FirstPersonCameraController:updateCameraPosition(_dt)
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
    local ox, oy, oz = self.eyeOffset.x * shipRadius, self.eyeOffset.y * shipRadius, self.eyeOffset.z * shipRadius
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
    -- Free look (right button held): the view turns from the ship's nose
    if FreeLook.active() then
        local fx, fy, fz = FreeLook.apply(0, 0, 1)
        local ux, uy, uz = FreeLook.apply(0, 1, 0)
        local look = Vec3f(rt.x * fx + up.x * fy + fwd.x * fz, rt.y * fx + up.y * fy + fwd.y * fz,
            rt.z * fx + up.z * fy + fwd.z * fz)
        local lookUp = Vec3f(rt.x * ux + up.x * uy + fwd.x * uz, rt.y * ux + up.y * uy + fwd.y * uz,
            rt.z * ux + up.z * uy + fwd.z * uz)
        self:setRotation(Quat.FromLook(look, lookUp))
    else
        self:setRotation(targetRot)
    end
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
