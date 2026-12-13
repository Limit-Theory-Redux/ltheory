local CameraController = require("Modules.Cameras.Managers").CameraController
local CameraActions    = require("Input.ActionBindings.CameraActions")
local CursorManager    = require("Input.CursorManager")
local UserSettings     = require("Shared.UserSettings")

---@class FreeCameraController : CameraController
---@overload fun(entity: Entity, config?: table): FreeCameraController
local FreeCameraController = Subclass("FreeCameraController", CameraController, function(self, entity, config)
    self:initController(entity)

    config = config or {}

    self.moveSpeed = config.moveSpeed or 20.0
    self.fastMultiplier = config.fastMultiplier or 5.0
    self.slowMultiplier = config.slowMultiplier or 0.1
    self.mouseSensitivity = config.mouseSensitivity or 1
    self.rollSpeed = config.rollSpeed or 2.0
    -- The speed binding (Ctrl + wheel) multiplies `moveSpeed` by `speedStep` per notch, within
    -- `minSpeed` and `maxSpeed` (world units per second)
    self.speedStep = config.speedStep or math.sqrt(2)
    self.minSpeed = config.minSpeed or 1e-6
    self.maxSpeed = config.maxSpeed or 1e12
    -- While the speed binding's modifier is held: how long, and whether the wheel turned meanwhile
    -- (the modifier also flies down: see `verticalInput`)
    self.modifierHeld = 0
    self.speedChanged = false
    -- Set by the owner while the wheel is someone else's (a panel under the mouse)
    self.wheelBlocked = false

    self.yaw = 0.0
    self.pitch = 0.0
    self.roll = 0.0
    self.allowRoll = config.allowRoll ~= false

    self.smoothing = config.smoothing or 0.1
    self.velocity = Vec3f(0, 0, 0)
    self.moveInput = Vec3f(0, 0, 0)

    self.mouseCaptured = false

    local rot = self:getRotation()
    local euler = rot:toEuler()
    self.yaw = euler.y
    self.pitch = euler.x
    self.roll = euler.z
end)

---@param dt number
function FreeCameraController:onInput(dt)
    if not self.enabled or not Window:isFocused() then return end

    -- Update action bindings
    CameraActions.MouseCapture:update(dt)
    CameraActions.Yaw:update(dt)
    CameraActions.Pitch:update(dt)
    CameraActions.Roll:update(dt)
    CameraActions.TranslateX:update(dt)
    CameraActions.TranslateY:update(dt)
    CameraActions.TranslateZ:update(dt)
    CameraActions.FastMove:update(dt)
    CameraActions.SlowMove:update(dt)
    CameraActions.Speed:update(dt)

    local invertX = -1
    local invertY = GameState.input.invertPitch and 1 or -1 -- Invert Vertical Look setting

    -- Toggle mouse capture
    if CameraActions.MouseCapture:isPressed() then
        self.mouseCaptured = not self.mouseCaptured
    end

    if self.mouseCaptured then
        CursorManager:locked()

        local delta = Input:mouse():delta()
        if delta:length() > 0.001 then
            local sensitivity = self.mouseSensitivity * UserSettings.mouseSensitivityFactor()
            -- The delta is the frame's whole motion: it turns the view as far, however long the frame.
            local yawDelta   = delta.x * invertX * sensitivity
            local pitchDelta = delta.y * invertY * sensitivity
            self:rotate(yawDelta, pitchDelta, 0)
        end
    else
        CursorManager:free()
    end

    -- Roll
    if self.allowRoll then
        local roll = CameraActions.Roll:get()
        if math.abs(roll) > 0.001 then
            self:rotate(0, 0, roll * self.rollSpeed * dt)
        end
    end

    -- Flying speed (Ctrl + wheel)
    local notches = CameraActions.Speed:get()
    if math.abs(notches) > 0.01 and not self.wheelBlocked then
        self:changeSpeed(notches)
        self.speedChanged = true
    end

    -- Movement
    local moveX = CameraActions.TranslateX:get()
    local moveY = self:verticalInput(dt)
    local moveZ = CameraActions.TranslateZ:get()
    local moveDir = Vec3f(moveX, moveY, moveZ)

    if moveDir:length() > 0.001 then
        moveDir = moveDir:normalize()
    end

    local speed = self.moveSpeed
    if CameraActions.FastMove:isDown() then speed = speed * self.fastMultiplier end
    if CameraActions.SlowMove:isDown() then speed = speed * self.slowMultiplier end

    if moveDir:length() > 0.001 then
        self:move(moveDir, speed, dt)
    else
        self.velocity:ilerp(Vec3f(0, 0, 0), 1.0 - math.exp(-10.0 * dt))
        local pos = self:getPosition()
        pos = pos + Position(self.velocity.x * dt, self.velocity.y * dt, self.velocity.z * dt)
        self:setPosition(pos)
    end
end

-- Seconds the speed binding's modifier (Ctrl) is held before it flies the camera down: a turn of
-- the wheel in that time makes it the speed's modifier for the rest of the hold instead.
local MODIFIER_GRACE = 0.2

--- The up / down input. The left Ctrl both flies down and is the speed binding's modifier: held for
--- the speed (the wheel turned while it is down, or not yet `MODIFIER_GRACE` seconds down) it
--- doesn't fly down, so Ctrl + wheel changes the speed without the camera sinking.
---@param dt number
---@return number
function FreeCameraController:verticalInput(dt)
    local moveY = CameraActions.TranslateY:get()
    if CameraActions.Speed:modifiersDown() then
        self.modifierHeld = self.modifierHeld + dt
        if moveY < 0 and (self.speedChanged or self.modifierHeld < MODIFIER_GRACE) then moveY = 0 end
    else
        self.modifierHeld, self.speedChanged = 0, false
    end
    return moveY
end

--- Whether the speed binding's modifier (Ctrl) is held: the wheel is the speed's then.
---@return boolean
function FreeCameraController:speedModifierDown()
    return CameraActions.Speed:modifiersDown()
end

--- Multiplies the flying speed by `speedStep` per notch (negative: slower).
---@param notches number
function FreeCameraController:changeSpeed(notches)
    self.moveSpeed = Math.Clamp(self.moveSpeed * self.speedStep ^ notches, self.minSpeed, self.maxSpeed)
end

function FreeCameraController:rotate(yawDelta, pitchDelta, rollDelta)
    local currentRot = self:getRotation()
    local right = currentRot:getRight()
    local up = currentRot:getUp()
    local forward = currentRot:getForward()

    local yawRot = Quat.FromAxisAngle(up, yawDelta)
    local pitchRot = Quat.FromAxisAngle(right, pitchDelta)
    local rollRot = Quat.FromAxisAngle(forward, rollDelta)

    local newRot = currentRot
    newRot = yawRot:mul(newRot)
    newRot = pitchRot:mul(newRot)
    newRot = rollRot:mul(newRot)

    self:setRotation(newRot)

    local euler = newRot:toEuler()
    self.yaw = euler.y
    self.pitch = euler.x
    self.roll = euler.z
end

function FreeCameraController:move(direction, speed, dt)
    local pos      = self:getPosition()
    local rot      = self:getRotation()
    local forward  = rot:getForward()
    local right    = rot:getRight()
    local up       = rot:getUp()

    local worldDir = Vec3f(0, 0, 0)
    worldDir       = worldDir + forward:muls(direction.z)
    worldDir       = worldDir + right:muls(direction.x)
    worldDir       = worldDir + up:muls(direction.y)

    if worldDir:length() > 0.001 then
        worldDir = worldDir:normalize()
    end

    local targetVelocity = worldDir:muls(speed)
    self.velocity:ilerp(targetVelocity, 1.0 - math.exp(-10.0 * dt * (1.0 / self.smoothing)))

    pos = pos + Position(self.velocity.x * dt, self.velocity.y * dt, self.velocity.z * dt)
    self:setPosition(pos)
end

--- Places the camera at `pos` turned as `rot`, at rest.
---@param pos Position
---@param rot Quat
function FreeCameraController:place(pos, rot)
    self:setPosition(pos)
    self:setRotation(rot)
    local euler = rot:toEuler()
    self.yaw, self.pitch, self.roll = euler.y, euler.x, euler.z
    self.velocity = Vec3f(0, 0, 0)
end

--- Levels the roll, keeping the heading: the camera's up turns back toward the world's up.
function FreeCameraController:level()
    local forward = self:getRotation():getForward()
    if math.abs(forward.y) > 0.999 then return end
    self:setRotation(Quat.FromLook(forward, Vec3f(0, 1, 0)))
    local euler = self:getRotation():toEuler()
    self.yaw, self.pitch, self.roll = euler.y, euler.x, euler.z
end

--- The roll from level, radians: how far the camera's up is turned about its forward from the up
--- `level` would give it (0 when looking straight up or down).
---@return number
function FreeCameraController:getRoll()
    local rot = self:getRotation()
    local forward = rot:getForward()
    if math.abs(forward.y) > 0.999 then return 0 end
    local level = Quat.FromLook(forward, Vec3f(0, 1, 0))
    local up, levelUp, levelRight = rot:getUp(), level:getUp(), level:getRight()
    return math.atan2(up:dot(levelRight), up:dot(levelUp))
end

--- Rolls the camera to `angle` radians from level (see `getRoll`), keeping its heading.
---@param angle number
function FreeCameraController:setRoll(angle)
    self:level()
    if angle ~= 0 then self:rotate(0, 0, angle) end
end

function FreeCameraController:setAngles(yaw, pitch, roll)
    self.yaw = yaw
    self.pitch = pitch
    self.roll = roll or 0.0
    self:setRotation(Quat.FromEuler(self.pitch, self.yaw, self.roll))
end

function FreeCameraController:getAngles()
    return self.yaw, self.pitch, self.roll
end

function FreeCameraController:resetRoll()
    self.roll = 0.0
    self:setRotation(Quat.FromEuler(self.pitch, self.yaw, self.roll))
end

function FreeCameraController:setRollEnabled(enabled)
    self.allowRoll = enabled
end

function FreeCameraController:onPreRender(dt)
end

return FreeCameraController
