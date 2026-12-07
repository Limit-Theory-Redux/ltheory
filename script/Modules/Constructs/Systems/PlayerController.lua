local CameraEntity                = require("Modules.Cameras.Entities").Camera
local CameraManager               = require("Modules.Cameras.Managers.CameraManager")
local _                           = require("Modules.Cameras.Systems.CameraSystem") -- subscribes to Input + PreRender
local CameraDataComponent         = require("Modules.Cameras.Components.CameraDataComponent")
local ChaseCameraController       = require("Modules.Cameras.Managers.CameraControllers.ChaseCameraController")
local OrbitCameraController       = require("Modules.Cameras.Managers.CameraControllers.OrbitCameraController")
local FirstPersonCameraController = require("Modules.Cameras.Managers.CameraControllers.FirstPersonCameraController")
local FreeCameraController        = require("Modules.Cameras.Managers.CameraControllers.FreeCameraController")
local RTSCameraController         = require("Modules.Cameras.Managers.CameraControllers.RTSCameraController")
local PhysicsComponents           = require("Modules.Physics.Components")
local ConstructComponents         = require("Modules.Constructs.Components")
local RenderComp                  = require("Modules.Rendering.Components").Render
local AutoPilotSystem             = require("Modules.Constructs.Systems.AutoPilotSystem")
local ControlOwnerSystem          = require("Modules.Constructs.Systems.ControlOwnerSystem")
local CursorManager               = require("Input.CursorManager")
local GeneralActions              = require("Input.ActionBindings.GeneralActions")
local ShipActions                 = require("Input.ActionBindings.ShipActions")
local UserSettings                = require("Shared.UserSettings")

-- Fire input above this stops the travel drive.
local FIRE_THRESHOLD           = 0.5
-- Thrust, roll and boost input beyond this takes the controls from the autopilot: a key gives 1,
-- and the margin keeps a stick that rests off centre from taking them.
local TAKEOVER_THRESHOLD       = 0.3
-- Aiming dead zones, as fractions of the full axis.
local AIM_DEAD_ZONE_YAW        = 0.004
local AIM_DEAD_ZONE_PITCH      = 0.008
-- First person: cursor movement as a fraction of the window accumulates into the aim
-- target (limited to FPS_AIM_LIMIT), which decays toward centre at FPS_AIM_DECAY_RATE per second.
local FPS_AIM_SENSITIVITY      = 1.0
local FPS_AIM_LIMIT            = 0.8
local FPS_AIM_DECAY_RATE       = 6.0
-- Steering while the travel drive is active: window fraction moved to full axis.
local DRIVE_STEER_SENSITIVITY  = 4.0
local DRIVE_STEER_DEAD_ZONE    = 0.0001

---@class PlayerController
---@overload fun(shipEntity: Entity, config?: table): PlayerController
local PlayerController = Class("PlayerController", function(self, shipEntity, config)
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
        Enums.CameraMode.Free,
    }

    -- The piloted ship is the player's: orders given to it wait.
    ControlOwnerSystem:setManual(shipEntity, true)

    self:_createCameras(config)
    self:setMode(self.mode)
end)

--- Create all camera entities and controllers
---@param config table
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
    self.controllers[Enums.CameraMode.Chase] = ChaseCameraController(camChase, {
        posRel    = cc.posRel or Vec3f(0, 2.5, -10),
        lookAtRel = cc.lookAtRel or Vec3f(0, 0, 1000),
        radius    = chaseCfg.defaultRadius or 1.0,
        minRadius = chaseCfg.minRadius or 0.5,
        maxRadius = chaseCfg.maxRadius or 8.0,
        zoomSpeed = chaseCfg.zoomSpeed or 0.15,
        maxLag    = chaseCfg.maxLag,
        trailReferenceRatio = chaseCfg.trailReferenceRatio,
        trailTopSpeedRatio  = Config.game.travelDrive.maxSpeedByZone[Enums.GravityWellZone.OpenSpace],
    })
    camChase:get(CameraDataComponent):setController(self.controllers[Enums.CameraMode.Chase])
    self.controllers[Enums.CameraMode.Chase]:setTarget(self.ship)
    self.cameraEntities[Enums.CameraMode.Chase] = camChase

    -- First person camera (cockpit)
    local camFP = CameraEntity()
    CameraManager:registerCamera("PlayerFirstPerson", camFP)
    self.controllers[Enums.CameraMode.FirstPerson] = FirstPersonCameraController(camFP, {
        eyeOffset        = fp.eyeOffset or Vec3f(0, 0.5, 1.5),
        mouseSensitivity = fp.mouseSensitivity or 0.003,
        followRotation   = true,
        smoothing        = fp.smoothing or 0.05,
    })
    camFP:get(CameraDataComponent):setController(self.controllers[Enums.CameraMode.FirstPerson])
    self.controllers[Enums.CameraMode.FirstPerson]:setTarget(self.ship)
    self.cameraEntities[Enums.CameraMode.FirstPerson] = camFP

    -- Orbit camera (free orbit, wider range)
    local camOrbit = CameraEntity()
    CameraManager:registerCamera("PlayerOrbit", camOrbit)
    self.controllers[Enums.CameraMode.Orbit] = OrbitCameraController(camOrbit, {
        distance       = orb.distance or 50,
        minDistance     = orb.minDistance or 5,
        maxDistance     = orb.maxDistance or 500,
        zoomSpeed      = orb.zoomSpeed or 10.0,
        smoothing      = orb.smoothing or 0.1,
        mouseSensitivity = orb.mouseSensitivity or 0.0015,
    })
    camOrbit:get(CameraDataComponent):setController(self.controllers[Enums.CameraMode.Orbit])
    self.controllers[Enums.CameraMode.Orbit]:setTarget(self.ship)
    self.cameraEntities[Enums.CameraMode.Orbit] = camOrbit
    -- The ship's zoom range, restored when the orbit camera goes back to it
    self.shipOrbitDistances = self.controllers[Enums.CameraMode.Orbit]:getDistances()

    -- Free camera (detached)
    local camFree = CameraEntity()
    CameraManager:registerCamera("PlayerFree", camFree)
    self.controllers[Enums.CameraMode.Free] = FreeCameraController(camFree, {
        moveSpeed        = free.moveSpeed or 100.0,
        fastMultiplier   = free.fastMultiplier or 10.0,
        mouseSensitivity = free.mouseSensitivity or 0.0015,
    })
    camFree:get(CameraDataComponent):setController(self.controllers[Enums.CameraMode.Free])
    self.cameraEntities[Enums.CameraMode.Free] = camFree

    -- RTS camera (strategy view)
    local camRTS = CameraEntity()
    CameraManager:registerCamera("PlayerRTS", camRTS)
    self.controllers[Enums.CameraMode.RTS] = RTSCameraController(camRTS, {
        height     = rts.height or 500,
        minHeight  = rts.minHeight or 10,
        maxHeight  = rts.maxHeight or 100000,
        moveSpeed  = rts.moveSpeed or 50.0,
        smoothing  = rts.smoothing or 0.12,
    })
    camRTS:get(CameraDataComponent):setController(self.controllers[Enums.CameraMode.RTS])
    self.cameraEntities[Enums.CameraMode.RTS] = camRTS
end

local modeToCamera = {
    [Enums.CameraMode.Chase]       = "PlayerChase",
    [Enums.CameraMode.FirstPerson] = "PlayerFirstPerson",
    [Enums.CameraMode.Orbit]       = "PlayerOrbit",
    [Enums.CameraMode.Free]        = "PlayerFree",
    [Enums.CameraMode.RTS]         = "PlayerRTS",
}

--- Switch to a camera mode
---@param mode integer Enums.CameraMode value
---Ends the controller with the game it controlled: its cameras are unregistered and destroyed.
function PlayerController:destroy()
    for _, name in ipairs({ "PlayerChase", "PlayerFirstPerson", "PlayerOrbit", "PlayerFree", "PlayerRTS" }) do
        local camera = CameraManager:getCamera(name)
        for _, own in pairs(self.cameraEntities) do
            if camera and camera.id == own.id then CameraManager:destroyCamera(name) end
        end
    end
    self.cameraEntities, self.controllers = {}, {}
end

function PlayerController:setMode(mode)
    -- Disable all controllers
    for _, controller in pairs(self.controllers) do
        controller:disable()
    end

    -- Transfer position context when switching
    local oldController = self.controllers[self.mode]
    local newController = self.controllers[mode]

    if oldController and newController and mode == Enums.CameraMode.Free then
        newController:setPosition(oldController:getPosition())
        newController:setRotation(oldController:getRotation())
    end

    if mode == Enums.CameraMode.RTS then
        local rbCmp = self.ship:get(PhysicsComponents.RigidBody)
        if rbCmp and rbCmp:getRigidBody() then
            local pos = rbCmp:getRigidBody():getPos()
            newController:setFocusPoint(Vec3f(pos.x, pos.y, pos.z))
        end
    end

    self.mode = mode
    newController:enable()
    CameraManager:setActiveCamera(modeToCamera[mode])

    -- Manage cursor and ship visibility based on mode
    local renderCmp = self.ship:get(RenderComp)
    if mode == Enums.CameraMode.FirstPerson then
        CursorManager:locked()
        if renderCmp then renderCmp:setVisible(false) end
    elseif mode == Enums.CameraMode.Chase then
        -- The cursor's place steers: it starts at the centre (no turn), and the HUD draws the aim
        -- marker where it is, in the same frame as the view, instead of the system cursor.
        CursorManager:hiddenConfined()
        Window:setCursorPosition(Vec2f(Window:width() / 2, Window:height() / 2))
        if renderCmp then renderCmp:setVisible(true) end
    else
        CursorManager:free()
        if renderCmp then renderCmp:setVisible(true) end
    end

    Log.Info("Camera mode: %s", Enums.CameraModeNames[mode])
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
end

--- The keyboard is typing somewhere else (the map's search): no key reaches the ship, not even the
--- travel drive's, which is otherwise read while input is blocked.
---@param typing boolean
function PlayerController:setTyping(typing)
    self.typing = typing
end

--- Request the travel drive: the toggle key engages an idle drive and stops a running
--- one, and firing stops it. Applied by the drive system on its next update.
---@param input ControlInputComponent
function PlayerController:requestDrive(input)
    local drive = self.ship:get(ConstructComponents.TravelDrive)
    if not drive then return end

    if ShipActions.TravelDrive:isPressed() then
        input:setDriveRequest(drive:getState() == "idle"
            and Enums.TravelDriveRequest.Engage
            or Enums.TravelDriveRequest.Disengage)
    end
    if ShipActions.Fire:get() > FIRE_THRESHOLD then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
end

--- Mouse steering while the drive is active: by cursor movement in every camera mode.
---@return ControlAxis yaw, ControlAxis pitch
local function driveSteerAxes()
    local delta = Input:mouse():delta()
    local yaw   = Math.Clamp(delta.x / Window:width() * DRIVE_STEER_SENSITIVITY, -1.0, 1.0)
    local pitch = Math.Clamp(-delta.y / Window:height() * DRIVE_STEER_SENSITIVITY, -1.0, 1.0)
    if math.abs(yaw)   < DRIVE_STEER_DEAD_ZONE then yaw   = 0 end
    if math.abs(pitch) < DRIVE_STEER_DEAD_ZONE then pitch = 0 end
    return yaw, pitch
end

--- First-person aiming: cursor movement accumulates into a target that decays back
--- to centre when the mouse stops.
---@param dt number
---@param flightCtrl ShipFlightControlComponent|nil
---@return ControlAxis yaw, ControlAxis pitch
local function firstPersonAxes(dt, flightCtrl)
    if not flightCtrl then return 0, 0 end

    local delta = Input:mouse():delta()
    local sensitivity = FPS_AIM_SENSITIVITY * UserSettings.mouseSensitivityFactor() -- Mouse Sensitivity setting
    local yaw = Math.Clamp(
        flightCtrl:getTargetYaw() + delta.x / Window:width() * sensitivity,
        -FPS_AIM_LIMIT, FPS_AIM_LIMIT)
    local pitch = Math.Clamp(
        flightCtrl:getTargetPitch() - delta.y / Window:height() * sensitivity,
        -FPS_AIM_LIMIT, FPS_AIM_LIMIT)

    local decay = math.exp(-FPS_AIM_DECAY_RATE * dt)
    flightCtrl:setTargetYaw(yaw * decay)
    flightCtrl:setTargetPitch(pitch * decay)
    return yaw, pitch
end

--- Write the manual flight axes from the player's input devices.
---@param dt number
---@param input ControlInputComponent
function PlayerController:writeAxes(dt, input)
    local drive = self.ship:get(ConstructComponents.TravelDrive)
    local yaw, pitch
    if drive and drive:isActive() then
        yaw, pitch = driveSteerAxes()
    else
        if self.mode == Enums.CameraMode.FirstPerson then
            yaw, pitch = firstPersonAxes(dt, self.ship:get(ConstructComponents.ShipFlightControl))
        else
            -- Chase: the cursor's position on screen steers.
            yaw, pitch = ShipActions.Yaw:get(), ShipActions.Pitch:get()
        end
        if math.abs(yaw)   < AIM_DEAD_ZONE_YAW   then yaw   = 0 end
        if math.abs(pitch) < AIM_DEAD_ZONE_PITCH then pitch = 0 end

        local cfg = Config.game.playerFlight
        if cfg.invertYaw   then yaw   = -yaw end
        -- The Invert Vertical Look setting is read every frame, so changing it applies straight away.
        if cfg.invertPitch or GameState.input.invertPitch then pitch = -pitch end
    end

    input:setThrustForward(ShipActions.ThrustZ:get())
    input:setThrustRight(ShipActions.ThrustX:get())
    input:setThrustUp(ShipActions.ThrustY:get())
    input:setRoll(ShipActions.Roll:get())
    input:setBoost(ShipActions.Boost:get())
    input:setYaw(yaw)
    input:setPitch(pitch)
end

--- Whether the player asks for the controls this frame: a thrust, roll, boost, fire or travel-drive
--- key. The cursor doesn't count, since in the chase mode its position steers.
---@return boolean
local function takesTheControls()
    for _, action in ipairs({ ShipActions.ThrustX, ShipActions.ThrustY, ShipActions.ThrustZ,
                              ShipActions.Roll, ShipActions.Boost }) do
        if math.abs(action:get()) > TAKEOVER_THRESHOLD then return true end
    end
    return ShipActions.Fire:get() > FIRE_THRESHOLD or ShipActions.TravelDrive:isPressed()
end

--- Where the HUD draws the aim marker: the cursor's place while the chase camera's flight steers by
--- it (piloting by hand, the keys not blocked); nil when there is none to draw.
---@return number|nil x, number|nil y Logical window pixels
function PlayerController:aimMarker()
    if self.mode ~= Enums.CameraMode.Chase or self.inputBlocked or not self:isPiloting() then return nil end
    if ControlOwnerSystem:ownerOf(self.ship) ~= Enums.ControlOwner.Manual then return nil end
    -- The mouse's position is in physical pixels; the HUD draws in logical ones.
    local pos, scale = Input:mouse():position(), Window:scaleFactor()
    return pos.x / scale, pos.y / scale
end

--- Whether the player's flight keys (thrust, roll, boost, fire, the drive) take the controls this
--- frame: what calls off the autopilot, or a docking on its way in.
---@return boolean
function PlayerController:takesTheControls()
    return self:isPiloting() and not self.inputBlocked and takesTheControls()
end

--- Update the player controller: writes the ship's control input while the player owns it (call
--- each frame at PreSim, before the actuation systems)
---@param dt number Delta time
function PlayerController:update(dt)
    for _, binding in pairs(ShipActions) do
        binding:update(dt)
    end

    -- The autopilot's order flies the ship while it owns the controls (even with the map open);
    -- the player's keys cancel it, and then fly the ship in this same frame.
    AutoPilotSystem:update()
    if AutoPilotSystem:isActive(self.ship) and self:isPiloting() and not self.inputBlocked
        and takesTheControls() then
        AutoPilotSystem:disengage(self.ship)
    end
    local input = self.ship:get(ConstructComponents.ControlInput)
    local manual = input ~= nil and ControlOwnerSystem:ownerOf(self.ship) == Enums.ControlOwner.Manual

    -- The drive is requested even with the map open (the ship keeps moving), but only from a camera
    -- that flies the ship: an orbit camera's ship is not controlled.
    if manual and self:isPiloting() and not self.typing then self:requestDrive(input) end

    -- Don't process other input when blocked (map open, menu, etc.)
    if self.inputBlocked then
        if manual then input:clearAxes() end
        return
    end

    -- Handle camera mode cycling
    GeneralActions.CycleCamera:update(dt)
    if GeneralActions.CycleCamera:isPressed() then
        self:cycleMode()
    end

    -- Manual flight only when piloting AND the player owns the controls (not the autopilot)
    if manual then
        if self:isPiloting() then
            self:writeAxes(dt, input)
        else
            input:clearAxes()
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
    -- The old ship must not keep flying on its last input: giving up its controls resets them.
    if self.ship and self.ship:isValid() then
        AutoPilotSystem:disengage(self.ship)
        ControlOwnerSystem:setManual(self.ship, false)
    end

    self.ship = shipEntity
    ControlOwnerSystem:setManual(shipEntity, true)

    local chase = self.controllers[Enums.CameraMode.Chase]
    if chase then chase:setTarget(shipEntity) end

    local fp = self.controllers[Enums.CameraMode.FirstPerson]
    if fp then fp:setTarget(shipEntity) end

    -- The orbit camera follows the ship unless it was given something else
    local orbit = self.controllers[Enums.CameraMode.Orbit]
    if orbit and not self.orbitTarget then orbit:setTarget(shipEntity) end
end

--- Point the orbit camera at something other than the ship (a scenario's
--- planet or station, say), with a zoom range that suits it. nil points it
--- back at the ship with the ship's zoom range.
---@param entity Entity|nil
---@param distances table|nil { distance, minDistance, maxDistance, zoomSpeed?, zoomRatio? }; nil keeps the current ones
function PlayerController:setOrbitTarget(entity, distances)
    self.orbitTarget = entity
    local orbit = self.controllers[Enums.CameraMode.Orbit]
    if entity then
        if distances then orbit:setDistances(distances) end
        orbit:setTarget(entity)
    else
        orbit:setDistances(self.shipOrbitDistances)
        orbit:setTarget(self.ship)
    end
end

--- Turn the orbit camera to these angles around its target.
---@param yaw number radians around the vertical axis (0 = on the target's +Z side)
---@param pitch number radians above the horizontal plane
function PlayerController:setOrbitAngles(yaw, pitch)
    self.controllers[Enums.CameraMode.Orbit]:setAngles(yaw, pitch)
end

--- What the orbit camera follows: the ship, or what `setOrbitTarget` gave it.
---@return Entity
function PlayerController:getOrbitTarget()
    return self.orbitTarget or self.ship
end

return PlayerController
