local CameraEntity            = require("Modules.Cameras.Entities").Camera
local CameraManager           = require("Modules.Cameras.Managers.CameraManager")
require("Modules.Cameras.Systems.CameraSystem") -- subscribes to Input + PreRender
local CameraDataComponent     = require("Modules.Cameras.Components.CameraDataComponent")
local ChaseCameraController   = require("Modules.Cameras.Managers.CameraControllers.ChaseCameraController")
local OrbitCameraController   = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local FirstPersonCameraController = require("Modules.Cameras.Managers.CameraControllers.FirstPersonCameraController")
local FreeCameraController    = require("Modules.Cameras.Managers.CameraControllers.FreeCameraController")
local RTSCameraController     = require("Modules.Cameras.Managers.CameraControllers.RTSCameraController")
local PhysicsComponents       = require("Modules.Physics.Components")
local ConstructComponents     = require("Modules.Constructs.Components")
local RenderComp              = require("Modules.Rendering.Components").Render
local ShipFlightSystem        = require("Modules.Constructs.Systems.ShipFlightSystem")
local TravelDriveSystem       = require("Modules.Constructs.Systems.TravelDriveSystem")
local AutoPilotSystem         = require("Modules.Constructs.Systems.AutoPilotSystem")
local CursorManager           = require("Input.CursorManager")
local GeneralActions           = require("Input.ActionBindings.GeneralActions")
local ShipFraming             = require("Modules.Cameras.ShipFraming")

---@class OrbitDistances
---@field distance number
---@field minDistance number
---@field maxDistance number
---@field zoomSpeed? number
---@field zoomRatio? number

---@class PlayerControllerConfig
---@field cycleModes? integer[]
---@field chase? { posRel?: Vec3f, lookAtRel?: Vec3f }
---@field firstPerson? table<string, number>
---@field orbit? table<string, number>
---@field free? table<string, number>
---@field rts? table<string, number>

---@class PlayerController
---@field public ship Entity
---@field public mode integer
---@field public controllers table<integer, CameraController> by Enums.CameraMode
---@field public chaseCamera ChaseCameraController
---@field public firstPersonCamera FirstPersonCameraController
---@field public orbitCamera OrbitCameraController
---@field public freeCamera FreeCameraController
---@field public rtsCamera RTSCameraController
---@field public cameraEntities table<integer, Entity>
---@field public pilotingModes table<integer, boolean>
---@field public dead boolean|nil
---@field public facing (fun(): Vec3f|nil)|nil the heading a lance holds the ship to (setFacing)
---@field public cycleModes integer[]
---@field public shipOrbitDistances OrbitDistances
---@field public orbitTarget Entity|nil
---@field public uiCursorHoldCheck (fun(): boolean)|nil
---@overload fun(shipEntity: Entity, config?: PlayerControllerConfig): PlayerController
local PlayerController = Class("PlayerController", function(self, shipEntity, config)
    ---@cast self PlayerController
    ---@cast shipEntity Entity
    ---@cast config PlayerControllerConfig|nil
    config = config or {}
    self.ship = shipEntity
    self.mode = Enums.CameraMode.Chase
    self.controllers = {}
    self.cameraEntities = {}

    -- Modes where the player is piloting the ship (flight input active)
    self.pilotingModes = {
        [Enums.CameraMode.FirstPerson] = true,
        [Enums.CameraMode.Chase]       = true,
    }

    -- Modes to cycle through with the mode switch key
    self.cycleModes = config.cycleModes or {
        Enums.CameraMode.Chase,
        Enums.CameraMode.FirstPerson,
        Enums.CameraMode.Orbit,
    }

    self:_createCameras(config)
    self:setMode(self.mode)
end)

--- Create all camera entities and controllers
---@param config PlayerControllerConfig
function PlayerController:_createCameras(config)
    local cc = config.chase or {}
    local fp = config.firstPerson or {}
    local orb = config.orbit or {}
    local free = config.free or {}
    local rts = config.rts or {}

    -- Chase camera (behind ship, legacy CameraChase style)
    local chaseCfg = Config.game.chaseCamera or {}
    local camChase = CameraEntity()
    CameraManager:registerCamera("PlayerChase", camChase)
    self.chaseCamera = ChaseCameraController(camChase, {
        posRel    = cc.posRel or Vec3f(0, 2.5, -10),
        lookAtRel = cc.lookAtRel or Vec3f(0, 0, 1000),
        radius    = chaseCfg.defaultRadius or 1.0,
        minRadius = chaseCfg.minRadius or 0.5,
        maxRadius = chaseCfg.maxRadius or 8.0,
        zoomSpeed = chaseCfg.zoomSpeed or 0.15,
    })
    camChase:get(CameraDataComponent):setController(self.chaseCamera)
    self.chaseCamera:setTarget(self.ship)
    self.cameraEntities[Enums.CameraMode.Chase] = camChase

    -- First person camera (cockpit)
    local camFP = CameraEntity()
    CameraManager:registerCamera("PlayerFirstPerson", camFP)
    self.firstPersonCamera = FirstPersonCameraController(camFP, {
        eyeOffset        = fp.eyeOffset or Vec3f(0, 0.5, 1.5),
        mouseSensitivity = fp.mouseSensitivity or 0.003,
        followRotation   = true,
        smoothing        = fp.smoothing or 0.05,
    })
    camFP:get(CameraDataComponent):setController(self.firstPersonCamera)
    self.firstPersonCamera:setTarget(self.ship)
    self.cameraEntities[Enums.CameraMode.FirstPerson] = camFP

    -- Orbit camera (free orbit, wider range)
    local camOrbit = CameraEntity()
    CameraManager:registerCamera("PlayerOrbit", camOrbit)
    self.orbitCamera = OrbitCameraController(camOrbit, {
        distance       = orb.distance or 50,
        minDistance     = orb.minDistance or 5,
        maxDistance     = orb.maxDistance or 500,
        zoomSpeed      = orb.zoomSpeed or 10.0,
        smoothing      = orb.smoothing or 0.1,
        mouseSensitivity = orb.mouseSensitivity or 0.003,
    })
    camOrbit:get(CameraDataComponent):setController(self.orbitCamera)
    self.orbitCamera:setTarget(self.ship)
    self.cameraEntities[Enums.CameraMode.Orbit] = camOrbit
    -- The ship's zoom range, restored when the orbit camera goes back to it
    self.shipOrbitDistances = self.orbitCamera:getDistances()
    self.orbitCamera:setDistances(self:shipOrbitRange())

    -- Free camera (detached)
    local camFree = CameraEntity()
    CameraManager:registerCamera("PlayerFree", camFree)
    self.freeCamera = FreeCameraController(camFree, {
        moveSpeed        = free.moveSpeed or 100.0,
        fastMultiplier   = free.fastMultiplier or 10.0,
        mouseSensitivity = free.mouseSensitivity or 0.003,
    })
    camFree:get(CameraDataComponent):setController(self.freeCamera)
    self.cameraEntities[Enums.CameraMode.Free] = camFree

    -- RTS camera (strategy view)
    local camRTS = CameraEntity()
    CameraManager:registerCamera("PlayerRTS", camRTS)
    self.rtsCamera = RTSCameraController(camRTS, {
        height     = rts.height or 500,
        minHeight  = rts.minHeight or 10,
        maxHeight  = rts.maxHeight or 100000,
        moveSpeed  = rts.moveSpeed or 50.0,
        smoothing  = rts.smoothing or 0.12,
    })
    camRTS:get(CameraDataComponent):setController(self.rtsCamera)
    self.cameraEntities[Enums.CameraMode.RTS] = camRTS

    self.controllers = {
        [Enums.CameraMode.Chase] = self.chaseCamera,
        [Enums.CameraMode.FirstPerson] = self.firstPersonCamera,
        [Enums.CameraMode.Orbit] = self.orbitCamera,
        [Enums.CameraMode.Free] = self.freeCamera,
        [Enums.CameraMode.RTS] = self.rtsCamera,
    }
end

local modeToCamera = {
    [Enums.CameraMode.Chase]       = "PlayerChase",
    [Enums.CameraMode.FirstPerson] = "PlayerFirstPerson",
    [Enums.CameraMode.Orbit]       = "PlayerOrbit",
    [Enums.CameraMode.Free]        = "PlayerFree",
    [Enums.CameraMode.RTS]         = "PlayerRTS",
}

--- Disable controllers and destroy all player camera entities
function PlayerController:destroy()
    for _, controller in pairs(self.controllers) do
        controller:disable()
    end
    for _, name in pairs(modeToCamera) do
        CameraManager:destroyCamera(name)
    end
    self.controllers = {}
    self.cameraEntities = {}
end

--- Switch to a camera mode
---@param mode integer Enums.CameraMode value
function PlayerController:setMode(mode)
    -- A new camera looks straight ahead
    require("Modules.Cameras.FreeLook").reset()
    -- Disable all controllers
    for _, controller in pairs(self.controllers) do
        controller:disable()
    end

    -- Transfer position context when switching
    local oldController = self.controllers[self.mode]
    local newController = self.controllers[mode]

    if oldController and newController and mode == Enums.CameraMode.Free then
        newController:setPosition(self:outsideShip(oldController:getPosition()))
        newController:setRotation(oldController:getRotation())
    end

    if mode == Enums.CameraMode.RTS then
        local rbCmp = self.ship:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            local pos = rbCmp:getRigidBody():getPos()
            self.rtsCamera:setFocusPoint(Vec3f(pos.x, pos.y, pos.z))
        end
    end

    local prevMode = self.mode
    self.mode = mode
    newController:enable()
    CameraManager:setActiveCamera(modeToCamera[mode])

    -- Manage cursor and ship visibility based on mode. A destroyed ship
    -- stays hidden whatever the camera does (the death view orbits where
    -- it was).
    local renderCmp = self.ship:get(RenderComp)
    self:applyCursorForMode()
    if renderCmp then renderCmp:setVisible(mode ~= Enums.CameraMode.FirstPerson and not self.dead) end

    if mode ~= prevMode then
        Log.Info("Camera mode: %s", Enums.CameraModeNames[mode])
    end
end

--- Register a callback returning true when the UI coordinator owns the cursor
--- (so camera mode switches and free-cursor release do not lock or hide it).
---@param fn (fun(): boolean)|nil
function PlayerController:setUiCursorHoldCheck(fn)
    self.uiCursorHoldCheck = fn
end

--- Apply the cursor state for the active camera mode unless the UI holds it.
function PlayerController:applyCursorForMode()
    if self.uiCursorHoldCheck and self.uiCursorHoldCheck() then
        CursorManager:free()
        return
    end
    if self.mode == Enums.CameraMode.FirstPerson then
        CursorManager:locked()
    elseif self.mode == Enums.CameraMode.Chase then
        CursorManager:flying()
    else
        CursorManager:free()
    end
end

--- A camera position moved out of the ship if it is inside it (the first
--- person eye, an orbit zoomed in on a big hull): pushed out along the line
--- from the ship's centre, or behind the ship from its very centre.
---@param pos Position
---@return Position
function PlayerController:outsideShip(pos)
    local rbCmp = self.ship and self.ship:get(PhysicsComponents.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb or not pos then return pos end
    local floor = ShipFraming.minDistance(self.ship)
    local c = rb:getPos()
    local dx, dy, dz = pos.x - c.x, pos.y - c.y, pos.z - c.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if d >= floor then return pos end
    if d < 1e-9 then
        local back = rb:getRot():getForward()
        dx, dy, dz, d = -back.x, -back.y, -back.z, 1
    end
    local k = floor / d
    return Position(c.x + dx * k, c.y + dy * k, c.z + dz * k)
end

--- Get the current camera mode
---@return integer mode Enums.CameraMode value
function PlayerController:getMode()
    return self.mode
end

--- Get the current mode name
---@return string
function PlayerController:getModeName()
    return Enums.CameraModeNames[self.mode] or "Unknown"
end

--- Cycle to the next camera mode
function PlayerController:cycleMode()
    local currentIdx = 1
    for i, mode in ipairs(self.cycleModes) do
        if mode == self.mode then
            currentIdx = i
            break
        end
    end
    local nextIdx = (currentIdx % #self.cycleModes) + 1
    self:setMode(self.cycleModes[nextIdx])
end

--- Returns true if the player is currently piloting (flight input should be active)
---@return boolean
function PlayerController:isPiloting()
    return self.pilotingModes[self.mode] == true
end

--- Get the active camera controller
---@return CameraController
function PlayerController:getActiveController()
    return self.controllers[self.mode]
end

--- Set whether input is blocked (e.g. when system map is open)
---@param blocked boolean
function PlayerController:setInputBlocked(blocked)
    self.inputBlocked = blocked
    if blocked then self.freeCursorHeld = false end
end

--- Hold the ship's nose on a heading (a lance anchored on a moon or a
--- planet): while `facing` is set, the pilot's stick and thrust do nothing
--- and the ship turns to face what it returns each frame (a unit vector;
--- nil: hold as it is). nil lets the pilot fly again.
---@param facing (fun(): Vec3f|nil)|nil
function PlayerController:setFacing(facing)
    self.facing = facing
    if not facing and self.ship then ShipFlightSystem:centreStick(self.ship) end
end

--- Whether the mouse steers the ship. Off while the cursor belongs to a
--- panel (the overview): moving the mouse to click a row should not turn the
--- ship on the way there. The keyboard still flies it.
---@param enabled boolean
function PlayerController:setMouseSteering(enabled)
    self.mouseSteeringOff = not enabled
end

--- Update the player controller (call each frame from onSim)
---@param dt number Delta time
function PlayerController:update(dt)
    -- The ship is lost: the camera only (its controller reads its own input)
    if self.dead then return end
    -- Travel drive always updates (even with map open — ship keeps moving)
    local ShipActions = require("Input.ActionBindings.ShipActions")
    for _, binding in pairs(ShipActions --[[@as table<string, { update: fun(self: unknown, dt: number) }>]]) do
        binding:update(dt)
    end
    TravelDriveSystem:update(dt, self.ship)

    -- AutoPilot always updates (even with map open — ship keeps navigating)
    AutoPilotSystem:update(dt, self.ship)

    -- Don't process other input when blocked (map open, menu, etc.)
    if self.inputBlocked then return end

    -- Handle camera mode cycling
    GeneralActions.CycleCamera:update(dt)
    if GeneralActions.CycleCamera:isPressed() then
        self:cycleMode()
    end

    -- Free look: the right button held turns the camera, not the ship
    local FreeLook = require("Modules.Cameras.FreeLook")
    FreeLook.update(dt, self:isPiloting())

    -- Free cursor (hold Space): releases the mouse for clicking HUD/menu
    -- buttons without turning the ship; releasing Space recentres the cursor
    -- and virtual stick back to flight control.
    local wantFreeCursor = self:isPiloting() and ShipActions.FreeCursor and ShipActions.FreeCursor:get() > 0.5
    if wantFreeCursor and not self.freeCursorHeld then
        self.freeCursorHeld = true
        CursorManager:free()
        ShipFlightSystem:centreStick(self.ship)
    elseif not wantFreeCursor and self.freeCursorHeld then
        self.freeCursorHeld = false
        ShipFlightSystem:centreStick(self.ship)
        if not (self.uiCursorHoldCheck and self.uiCursorHoldCheck()) then
            Window:setCursorPosition(Vec2f(Window:width() * 0.5, Window:height() * 0.5))
        end
        self:applyCursorForMode()
    end

    -- Manual flight only when piloting AND not on autopilot. The mouse
    -- steers in both piloting cameras: by its movement in first person, and
    -- toward the cursor in chase.
    if self.facing and not AutoPilotSystem:isActive(self.ship) then
        local course = self.facing()
        if course then ShipFlightSystem:steerToward(self.ship, course, dt) end
    elseif self:isPiloting() and not AutoPilotSystem:isActive(self.ship) then
        local isFPS = (self.mode == Enums.CameraMode.FirstPerson)
        local drive = self.ship:get(ConstructComponents.TravelDrive)
        local mouseAim = not self.mouseSteeringOff and not FreeLook.held and not self.freeCursorHeld
        -- Steering at the cursor in chase: it is the aim, so a crosshair
        if mouseAim and not isFPS then CursorManager:want("target") end
        if drive and drive:isActive() then
            ShipFlightSystem:updateSteeringOnly(dt, self.ship, mouseAim, isFPS)
        else
            ShipFlightSystem:update(dt, self.ship, mouseAim, isFPS)
        end
    end
end

--- Get the player ship entity
---@return Entity
function PlayerController:getShip()
    return self.ship
end

--- Set a new ship for the player to control
---@param shipEntity Entity
function PlayerController:setShip(shipEntity)
    self.ship = shipEntity

    local chase = self.chaseCamera
    if chase then chase:setTarget(shipEntity) end

    local fp = self.firstPersonCamera
    if fp then fp:setTarget(shipEntity) end

    -- The orbit camera follows the ship unless it was given something else
    local orbit = self.orbitCamera
    if orbit and not self.orbitTarget then
        orbit:setDistances(self:shipOrbitRange())
        orbit:setTarget(shipEntity)
    end

    -- The new hull is hidden from inside in first person, as the old was:
    -- a ship rebuilt while the player looked out of it (a swap, a dock)
    -- was drawn round the camera
    local renderCmp = shipEntity and shipEntity:get(RenderComp)
    if renderCmp then renderCmp:setVisible(self.mode ~= Enums.CameraMode.FirstPerson and not self.dead) end
end

--- Point the orbit camera at something other than the ship (a scenario's
--- planet or station, say), with a zoom range that suits it. nil points it
--- back at the ship with the ship's zoom range.
---@param entity Entity|nil
---@param distances OrbitDistances|nil nil keeps the current ones
function PlayerController:setOrbitTarget(entity, distances)
    self.orbitTarget = entity
    local orbit = self.orbitCamera
    if entity then
        if distances then orbit:setDistances(distances) end
        orbit:setTarget(entity)
    else
        orbit:setDistances(self:shipOrbitRange())
        orbit:setTarget(self.ship)
    end
end

--- The orbit camera's zoom range on the player's ship: the configured one,
--- grown for a hull too big for it (it frames a fighter; a capital is many
--- times that).
---@return OrbitDistances distances -- as OrbitCameraController:setDistances takes them
function PlayerController:shipOrbitRange()
    local base = self.shipOrbitDistances
    local r = ShipFraming.radius(self.ship)
    ---@type table<string, number>
    local range = {}
    for k, v in pairs(base --[[@as table<string, number>]]) do range[k] = v end
    range.minDistance = math.max(base.minDistance, r * ShipFraming.CLEARANCE)
    range.distance = math.max(base.distance, r * 3.0)
    range.maxDistance = math.max(base.maxDistance, r * 60.0)
    return range --[[@as OrbitDistances]]
end

--- Turn the orbit camera to these angles around its target.
---@param yaw number radians around the vertical axis (0 = on the target's +Z side)
---@param pitch number radians above the horizontal plane
function PlayerController:setOrbitAngles(yaw, pitch)
    self.orbitCamera:setAngles(yaw, pitch)
end

--- What the orbit camera follows: the ship, or what `setOrbitTarget` gave it.
---@return Entity
function PlayerController:getOrbitTarget()
    return self.orbitTarget or self.ship
end

return PlayerController
