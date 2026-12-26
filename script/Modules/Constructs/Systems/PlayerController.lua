local CameraEntity                = require("Modules.Cameras.Entities").Camera
local CoreComponents              = require("Modules.Core.Components")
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
local ShipFlightSystem            = require("Modules.Constructs.Systems.ShipFlightSystem")
local ControlOwnerSystem          = require("Modules.Constructs.Systems.ControlOwnerSystem")
local SetSpeed                    = require("Modules.Constructs.Managers.SetSpeed")
local CursorManager               = require("Input.CursorManager")
local GeneralActions              = require("Input.ActionBindings.GeneralActions")
local ShipActions                 = require("Input.ActionBindings.ShipActions")
local SteeringResponse            = require("Input.SteeringResponse")
local UserSettings                = require("Shared.UserSettings")
local PlayerWeaponGroups          = require("Modules.Player.Managers.PlayerWeaponGroups")

-- Fire input above this stops the travel drive.
local FIRE_THRESHOLD           = 0.5
-- Thrust, roll and boost input beyond this takes the controls from the autopilot: a key gives 1,
-- and the margin keeps a stick that rests off centre from taking them.
local TAKEOVER_THRESHOLD       = 0.3
-- The travel drive's throttle (`ShipActions.DriveSpeed`): a wheel notch moves it this much, a held key
-- this many notches a second; it never goes below the least (where the drive still gives a little).
local THROTTLE_STEP            = 0.05
local THROTTLE_KEY_NOTCHES_S   = 8
local THROTTLE_MIN             = 0.1

---@class PlayerController
---@overload fun(shipEntity: Entity, config?: table): PlayerController
local PlayerController = Class("PlayerController", function(self, shipEntity, config)
    config = config or {}
    self.ship = shipEntity
    self.mode = Enums.CameraMode.Chase
    -- The flight's cursor (chase and first person): its offset from the screen's centre, as shares of the half-width
    -- and half-height (-1..1, y down). Mouse movement moves it (`moveCursor`), so it works whatever
    -- the system cursor's grab allows (a locked cursor stays put on every platform).
    self.cursorX, self.cursorY = 0, 0
    -- Whether the cursor is free of the steering (`freeCursor`): the system cursor points at things and
    -- the HUD, the ship holds its heading and the trigger doesn't fire.
    self.cursorFree = false
    -- Whether the held Fire is a press that doesn't count, and whether the ship had the controls at the
    -- last update (`latchFire`).
    self.fireLatched, self.hadControls = false, false
    -- The travel drive's throttle, 0..1 (`ControlInputComponent:setDriveThrottle`), kept between
    -- engagements, and when the player last changed it (wall-clock seconds), for the HUD.
    self.driveThrottle = 1
    self.throttleChangedAt = -math.huge
    -- The speed the ship holds with the Throttle setting on Hold speed; kept across camera modes, zero
    -- again once anything else has had the controls (`update`) or the ship changes (`setShip`).
    self.setSpeed = SetSpeed()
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
        posRel    = cc.posRel or Vec3f(0, 0, -10),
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
    self.fixedOrbitDistances = self.controllers[Enums.CameraMode.Orbit]:getDistances()
    self.shipOrbitDistances = self.fixedOrbitDistances
    self:fitOrbit()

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
    self.cursorFree = false
    newController:enable()
    CameraManager:setActiveCamera(modeToCamera[mode])

    -- Manage cursor and ship visibility based on mode
    local renderCmp = self.ship:get(RenderComp)
    if mode == Enums.CameraMode.FirstPerson or mode == Enums.CameraMode.Chase then
        -- The flight's own cursor steers (`cursorX`, `cursorY`): it starts at the centre (no turn),
        -- and the HUD draws the aim marker where it is, in the same frame as the view. The system
        -- cursor is hidden and locked: only its movement is read. In first person the hull isn't drawn.
        CursorManager:locked()
        self.cursorX, self.cursorY = 0, 0
        if renderCmp then renderCmp:setVisible(mode == Enums.CameraMode.Chase) end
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

--- The travel drive's state ("idle", "charging", "active", ...), and whether the player can engage
--- or stop it now (the player flies the ship, not the autopilot). Nil without a drive.
---@return string|nil state
---@return boolean canToggle
function PlayerController:driveState()
    local drive = self.ship:get(ConstructComponents.TravelDrive)
    if not drive then return nil, false end
    local input = self.ship:get(ConstructComponents.ControlInput)
    local manual = input ~= nil and ControlOwnerSystem:ownerOf(self.ship) == Enums.ControlOwner.Manual
    return drive:getState(), manual and self:isPiloting()
end

--- Engages an idle travel drive or stops a running one, when the player flies the ship. Applied by
--- the drive system on its next update.
function PlayerController:toggleDrive()
    local state, canToggle = self:driveState()
    if not state or not canToggle then return end
    self.ship:get(ConstructComponents.ControlInput):setDriveRequest(state == "idle"
        and Enums.TravelDriveRequest.Engage
        or Enums.TravelDriveRequest.Disengage)
    if state == "idle" then require("Shared.Helpers.WorldEvents"):report("PlayerUsed", { action = "drive" }) end
end

--- The travel drive's throttle the player set: the share of the drive's local top speed on a log
--- scale (1: full speed).
---@return number
function PlayerController:getDriveThrottle()
    return self.driveThrottle
end

--- When the player last changed the throttle, in wall-clock seconds (`Engine:getTime`).
---@return number
function PlayerController:getThrottleChangedAt()
    return self.throttleChangedAt
end

--- Sets the travel drive's throttle (clamped to its range).
---@param throttle number
function PlayerController:setDriveThrottle(throttle)
    self.driveThrottle = Math.Clamp(throttle, THROTTLE_MIN, 1)
    self.throttleChangedAt = Engine:getTime()
end

--- The speed the ship holds, as a share of its top speed (below zero: backwards); nil when it holds
--- none: the Throttle setting is Hold to thrust, or the player doesn't have the controls.
---@return number|nil
function PlayerController:getSetSpeed()
    if not SetSpeed.isOn() or ControlOwnerSystem:ownerOf(self.ship) ~= Enums.ControlOwner.Manual then
        return nil
    end
    return self.setSpeed:get()
end

--- The forward thrust the ship is asked for: the held input's (Hold to thrust), or what holds the set
--- speed, which the input moves (`SetSpeed`).
---@param dt number
---@param key number the thrust input, -1 to 1 (0: none, or the ship isn't flown from this camera)
---@param boost number the boost input, 0 to 1
---@return ControlAxis
function PlayerController:forwardThrust(dt, key, boost)
    if not SetSpeed.isOn() then
        self.setSpeed:set(0)
        return key
    end
    -- A destroyed ship holds no speed: its wreck drifts.
    local health = self.ship:get(CoreComponents.Health)
    if health and health:isDestroyed() then
        self.setSpeed:set(0)
        return 0
    end
    return self.setSpeed:fly(self.ship, dt, key, boost)
end

--- Takes the ship's forward speed, up to its top speed, as the set speed: a ship that arrives or is taken
--- over moving goes on as it is.
function PlayerController:keepSpeed()
    self.setSpeed:set(SetSpeed.forwardShare(self.ship))
end

--- Flips the Throttle setting between Hold speed and Hold to thrust. Turned to Hold speed, the ship keeps the
--- forward speed it has.
function PlayerController:toggleThrottle()
    local on = not SetSpeed.isOn()
    GameState.input.holdSpeed = on
    if on then self:keepSpeed() else self.setSpeed:set(0) end
    require("UI.HmGui.Views.Gameplay.InGame"):noticef("Throttle: %s", on and "hold speed" or "hold to thrust")
end

--- A ship nobody is steering from this camera keeps no input but the one that holds its set speed.
---@param dt number
---@param input ControlInputComponent
function PlayerController:holdSpeed(dt, input)
    input:clearAxes()
    input:setThrustForward(self:forwardThrust(dt, 0, 0))
end

--- Who has the wheel: the travel drive's throttle while the drive runs (`driving`); else, while the
--- player steers, the weapon groups (`PlayerWeaponGroups:turn`) when the ship has more than one; else
--- (the cursor freed) the chase camera's zoom.
---@param driving boolean
function PlayerController:takeWheel(driving)
    local picks = not driving and not self.cursorFree and not self.inputBlocked and PlayerWeaponGroups:count() > 1
    self.controllers[Enums.CameraMode.Chase].wheelTaken = driving or picks
    if picks then PlayerWeaponGroups:turn(ShipActions.WeaponGroup:get(), Engine:getTime()) end
end

--- The travel drive's throttle: while the drive runs, the throttle binding (the wheel, or keys held)
--- moves it (`takeWheel`). The ship's input carries it every frame, so the drive takes it at once and
--- keeps it after the player lets go.
---@param input ControlInputComponent
---@param dt number
function PlayerController:throttleDrive(input, dt)
    local drive = self.ship:get(ConstructComponents.TravelDrive)
    local state = drive and drive:getState()
    local running = (state == "active" or state == "charging") and not self.inputBlocked
    self:takeWheel(running)
    if running then
        local binding = ShipActions.DriveSpeed
        local def = binding.deviceBindings
        local notches = binding:readDeviceBindings(def.mouse)
            + binding:readDeviceBindings(def.keyboard) * THROTTLE_KEY_NOTCHES_S * dt
        if math.abs(notches) > 1e-4 then self:setDriveThrottle(self.driveThrottle + notches * THROTTLE_STEP) end
    end
    input:setDriveThrottle(self.driveThrottle < 1 and self.driveThrottle or nil)
end

--- Fire counts only for a press that starts while the ship has the controls. One held since a menu, a
--- map, the docked view, the free cursor or a pause had them (the click that closes a menu) is consumed
--- until it is released.
function PlayerController:latchFire()
    local controls = not (self.inputBlocked or self.cursorFree or GameState.paused)
    if ShipActions.Fire:get() <= FIRE_THRESHOLD then
        self.fireLatched = false
    elseif not (controls and self.hadControls) then
        self.fireLatched = true
    end
    self.hadControls = controls
    if self.fireLatched then ShipActions.Fire:consume() end
end

--- Whether the player holds the fire key (not while input is blocked: a click on the map is not a shot).
---@return boolean
function PlayerController:fireHeld()
    return not self.inputBlocked and not self.cursorFree and ShipActions.Fire:get() > FIRE_THRESHOLD
end

--- Request the travel drive: the toggle key engages an idle drive and stops a running
--- one, and firing stops it (not while input is blocked: a click on the map is not a shot).
---@param input ControlInputComponent
function PlayerController:requestDrive(input)
    if not self.ship:get(ConstructComponents.TravelDrive) then return end

    if ShipActions.TravelDrive:isPressed() then self:toggleDrive() end
    if self:fireHeld() then
        input:setDriveRequest(Enums.TravelDriveRequest.Disengage)
    end
end

--- Mouse aiming under the travel drive (in every camera mode): mouse movement moves an aim target that
--- drifts back to centre when the mouse stops.
---@param dt number
---@param flightCtrl ShipFlightControlComponent
---@return number yaw, number pitch The aim, -1..1
local function mouseAim(dt, flightCtrl)
    local cfg = Config.game.playerFlight
    local delta = Input:mouse():delta()
    -- The Mouse Sensitivity setting scales how far a movement aims.
    local sensitivity = cfg.aimSensitivity * UserSettings.mouseSensitivityFactor()
    -- The aim decays toward centre at `aimDecay` while the frame's movement adds to it through the
    -- frame: the exact step of that, so a steady movement holds the same aim at any frame rate.
    local k = cfg.aimDecay
    local decay = math.exp(-k * dt)
    local spread = k * dt > 1e-9 and (1 - decay) / (k * dt) or 1
    local gain = sensitivity * spread
    local yaw = Math.Clamp(flightCtrl:getTargetYaw() * decay + delta.x / Window:width() * gain, -1, 1)
    local pitch = Math.Clamp(flightCtrl:getTargetPitch() * decay - delta.y / Window:height() * gain, -1, 1)
    flightCtrl:setTargetYaw(yaw)
    flightCtrl:setTargetPitch(pitch)
    return yaw, pitch
end

--- What a binding reads from the gamepad alone.
---@param binding ActionBinding
---@return number
local function gamepadOnly(binding)
    local pad = binding.deviceBindings and binding.deviceBindings.gamepad
    return pad and binding:readDeviceBindings(pad) or 0
end

--- The yaw and pitch the player asks for, through the steering response (dead zone, the Steering
--- Curve and Steering Sensitivity settings) but not yet slewed.
---@param dt number
---@param flightCtrl ShipFlightControlComponent
---@return number yaw, number pitch -1..1
function PlayerController:steeringTargets(dt, flightCtrl)
    local cfg = Config.game.playerFlight
    -- The cursor free of the steering, the ship holds its heading.
    if self.cursorFree then return 0, 0 end
    local yaw, pitch
    if self:aimsByMovement() then
        local aimYaw, aimPitch = mouseAim(dt, flightCtrl)
        yaw = SteeringResponse.target(aimYaw, cfg.aimDeadZone)
        pitch = SteeringResponse.target(aimPitch, cfg.aimDeadZone)
    else
        -- Chase and first person: the cursor's offset from the screen's centre steers (the axes are
        -- shares of the half-width and the half-height); the dead zone is as wide on screen for both.
        local yawDeadZone = cfg.chaseDeadZone * Window:height() / Window:width()
        local yawIn = Math.Clamp(self.cursorX + gamepadOnly(ShipActions.Yaw), -1, 1)
        local pitchIn = Math.Clamp(gamepadOnly(ShipActions.Pitch) - self.cursorY, -1, 1)
        yaw = SteeringResponse.target(yawIn, yawDeadZone)
        pitch = SteeringResponse.target(pitchIn, cfg.chaseDeadZone)
    end

    if cfg.invertYaw then yaw = -yaw end
    -- The Invert Vertical Look setting is read every frame, so changing it applies straight away.
    if cfg.invertPitch or GameState.input.invertPitch then pitch = -pitch end
    return yaw, pitch
end

--- Write the manual flight axes from the player's input devices.
---@param dt number
---@param input ControlInputComponent
function PlayerController:writeAxes(dt, input)
    local yaw, pitch, roll = 0, 0, 0
    local flightCtrl = self.ship:get(ConstructComponents.ShipFlightControl)
    if flightCtrl then
        -- The steering, as shares of the turn rate full steering asks for, follows its target at a
        -- limited rate, so the turn builds up over a moment.
        local cfg = Config.game.playerFlight
        local rate, returnRate = cfg.slewRate, cfg.slewReturnRate
        local targetYaw, targetPitch = self:steeringTargets(dt, flightCtrl)
        local yawShare = SteeringResponse.slew(flightCtrl:getYaw(), targetYaw, rate, returnRate, dt)
        local pitchShare = SteeringResponse.slew(flightCtrl:getPitch(), targetPitch, rate, returnRate, dt)
        -- Roll builds up slower, so a tap of a roll key rolls the ship only a little.
        local rollTarget = SteeringResponse.rollTarget(ShipActions.Roll:get())
        local rollShare = SteeringResponse.slew(flightCtrl:getRoll(), rollTarget, cfg.rollSlewRate,
            returnRate, dt)
        flightCtrl:setYaw(yawShare)
        flightCtrl:setPitch(pitchShare)
        flightCtrl:setRoll(rollShare)
        yaw, pitch, roll = self:turnAxes(yawShare, pitchShare, rollShare)
    end

    if ShipActions.FullStop:isPressed() and SetSpeed.isOn() then self.setSpeed:set(0) end
    input:setThrustForward(self:forwardThrust(dt, ShipActions.ThrustZ:get(), ShipActions.Boost:get()))
    input:setThrustRight(ShipActions.ThrustX:get())
    input:setThrustUp(ShipActions.ThrustY:get())
    input:setRoll(roll)
    input:setBoost(ShipActions.Boost:get())
    input:setYaw(yaw)
    input:setPitch(pitch)
end

--- The yaw, pitch and roll axes that turn the ship at shares of the rates full steering asks for:
--- the ship's flight profile's pilot turn rate (or `driveTurnRate` under the travel drive) for yaw and
--- pitch, and `rollRate` for roll. The torque could turn the ship far faster; the axes ask for only
--- the share of it that gives those rates.
---@param yawShare number
---@param pitchShare number
---@param rollShare number
---@return ControlAxis yaw, ControlAxis pitch, ControlAxis roll
function PlayerController:turnAxes(yawShare, pitchShare, rollShare)
    local cfg = Config.game.playerFlight
    local drive = self.ship:get(ConstructComponents.TravelDrive)
    local turnRate = (drive and drive:isActive()) and cfg.driveTurnRate
        or ConstructComponents.FlightProfile.ProfileOf(self.ship).pilotTurnRate
    local maxPitchRate, maxYawRate, maxRollRate = ShipFlightSystem:maxTurnRates(self.ship)
    local function axis(share, rate, maxRate)
        if maxRate <= 0 then return 0 end
        return Math.Clamp(share * rate / maxRate, -1, 1)
    end
    return axis(yawShare, turnRate, maxYawRate), axis(pitchShare, turnRate, maxPitchRate),
        axis(rollShare, cfg.rollRate, maxRollRate)
end

--- Centre the player's steering state on the ship, so steering by hand starts from rest.
function PlayerController:resetSteering()
    local flightCtrl = self.ship:get(ConstructComponents.ShipFlightControl)
    if flightCtrl then flightCtrl:reset() end
end

--- Whether the player asks for the controls this frame: a thrust, roll, boost, stop (Hold speed),
--- fire or travel-drive key. The cursor doesn't count, since its position steers; nor does a click while it is free.
---@param cursorFree boolean
---@return boolean
local function takesTheControls(cursorFree)
    for _, action in ipairs({ ShipActions.ThrustX, ShipActions.ThrustY, ShipActions.ThrustZ,
                              ShipActions.Roll, ShipActions.Boost }) do
        if math.abs(action:get()) > TAKEOVER_THRESHOLD then return true end
    end
    if ShipActions.FullStop:isPressed() and SetSpeed.isOn() then return true end
    return (not cursorFree and ShipActions.Fire:get() > FIRE_THRESHOLD) or ShipActions.TravelDrive:isPressed()
end

--- Moves the flight's cursor by the mouse's movement this frame, as the system cursor would
--- move across the window (the Mouse Sensitivity setting scales it), within the window.
function PlayerController:moveCursor()
    local delta = Input:mouse():delta()
    local gain = UserSettings.mouseSensitivityFactor()
    self.cursorX = Math.Clamp(self.cursorX + 2 * delta.x / Window:physicalWidth() * gain, -1, 1)
    self.cursorY = Math.Clamp(self.cursorY + 2 * delta.y / Window:physicalHeight() * gain, -1, 1)
end

--- Whether the mouse steers by moving an aim target that drifts back (`mouseAim`): under the travel
--- drive; else (the chase and first-person flight) by its cursor's place, which stays where the mouse
--- put it, so the ship keeps turning toward it.
---@return boolean
function PlayerController:aimsByMovement()
    local drive = self.ship:get(ConstructComponents.TravelDrive)
    return drive ~= nil and drive:isActive()
end

--- Whether the camera mode steers by the flight's cursor (`cursorX`, `cursorY`).
---@return boolean
function PlayerController:steersByCursor()
    return self.mode == Enums.CameraMode.Chase or self.mode == Enums.CameraMode.FirstPerson
end

--- Where the HUD draws the aim marker while the player steers by hand (piloting, the keys not
--- blocked): in the chase and first-person flight the cursor's place ("cursor"); when the mouse moves an aim target
--- (`aimsByMovement`), where that target points, as legacy's flight cursor did ("stick"); nil when
--- there is none to draw.
---@return number|nil x Logical window pixels
---@return number|nil y
---@return "cursor"|"stick"|nil kind
function PlayerController:aimMarker()
    if self.inputBlocked or self.cursorFree or not self:isPiloting() then return nil end
    if ControlOwnerSystem:ownerOf(self.ship) ~= Enums.ControlOwner.Manual then return nil end
    local hw, hh = Window:width() / 2, Window:height() / 2
    if self:aimsByMovement() then
        local flightCtrl = self.ship:get(ConstructComponents.ShipFlightControl)
        if not flightCtrl then return nil end
        return hw + flightCtrl:getTargetYaw() * hw, hh - flightCtrl:getTargetPitch() * hh, "stick"
    end
    if not self:steersByCursor() then return nil end
    return hw + self.cursorX * hw, hh + self.cursorY * hh, "cursor"
end

--- Frees the cursor from the steering, where the aim marker was (the chase and first-person flight,
--- by hand): the system cursor shows there for pointing at things and the HUD (`FlightPointer`), the
--- ship holds its heading and the trigger doesn't fire. Whether it is free now.
---@return boolean
function PlayerController:freeCursor()
    if self.cursorFree then return true end
    local x, y = self:aimMarker()
    if not x or not self:steersByCursor() then return false end
    self.cursorFree = true
    -- Hidden, kept in the window: the HUD draws its own pointer where it is (`FlightPointer`).
    CursorManager:hiddenConfined()
    Window:setCursorPosition(Vec2f(x, y))
    return true
end

--- The cursor steers again, from the screen's centre and the ship at rest, so it doesn't turn
--- toward where the pointer was.
function PlayerController:captureCursor()
    if not self.cursorFree then return end
    self.cursorFree = false
    self.cursorX, self.cursorY = 0, 0
    self:resetSteering()
    CursorManager:locked()
end

--- Whether the cursor is free of the steering (`freeCursor`).
---@return boolean
function PlayerController:isCursorFree()
    return self.cursorFree
end

--- The radius round the screen's centre within which the flight's cursor doesn't turn the
--- ship, for the HUD.
---@return number radius Logical window pixels
function PlayerController:aimDeadZoneRadius()
    return Config.game.playerFlight.chaseDeadZone * Window:height() / 2
end

--- Whether the player's flight keys (thrust, roll, boost, fire, the drive) take the controls this
--- frame: what calls off the autopilot, or a docking on its way in.
---@return boolean
function PlayerController:takesTheControls()
    return self:isPiloting() and not self.inputBlocked and takesTheControls(self.cursorFree)
end

--- Update the player controller: writes the ship's control input while the player owns it (call
--- each frame at PreSim, before the actuation systems)
---@param dt number Delta time
function PlayerController:update(dt)
    for _, binding in pairs(ShipActions) do
        binding:update(dt)
    end
    self:latchFire()
    if self:steersByCursor() and not self.inputBlocked and not self:aimsByMovement() and not self.cursorFree then
        self:moveCursor()
    end

    -- The autopilot's order flies the ship while it owns the controls (even with the map open);
    -- the player's keys cancel it, and then fly the ship in this same frame.
    AutoPilotSystem:update()
    if AutoPilotSystem:isActive(self.ship) and self:isPiloting() and not self.inputBlocked
        and takesTheControls(self.cursorFree) then
        AutoPilotSystem:disengage(self.ship)
        -- Taken over mid-flight, the ship keeps the speed it has.
        self:keepSpeed()
    end
    local input = self.ship:get(ConstructComponents.ControlInput)
    local manual = input ~= nil and ControlOwnerSystem:ownerOf(self.ship) == Enums.ControlOwner.Manual
    -- The autopilot, a docking or anything else that had the controls leaves the set speed at zero.
    if not manual then self.setSpeed:set(0) end

    -- The drive is requested even with the map open (the ship keeps moving), but only from a camera
    -- that flies the ship: an orbit camera's ship is not controlled.
    if manual and self:isPiloting() and not self.typing then
        self:requestDrive(input)
        self:throttleDrive(input, dt)
    else
        self.controllers[Enums.CameraMode.Chase].wheelTaken = false
    end

    -- Don't process other input when blocked (map open, menu, etc.)
    if self.inputBlocked then
        if manual then self:holdSpeed(dt, input) end
        self:resetSteering()
        return
    end

    -- Handle camera mode cycling
    GeneralActions.CycleCamera:update(dt)
    if GeneralActions.CycleCamera:isPressed() then
        self:cycleMode()
    end

    if ShipActions.ThrottleMode:isPressed() then self:toggleThrottle() end

    -- Manual flight only when piloting AND the player owns the controls (not the autopilot)
    if manual and self:isPiloting() then
        self:writeAxes(dt, input)
    else
        if manual then self:holdSpeed(dt, input) end
        self:resetSteering()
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
        -- Left behind, it is drawn again (in first person the flown hull isn't).
        local left = self.ship:get(RenderComp)
        if left then left:setVisible(true) end
    end

    self.ship = shipEntity
    ControlOwnerSystem:setManual(shipEntity, true)
    local boarded = shipEntity:get(RenderComp)
    if boarded then boarded:setVisible(self.mode ~= Enums.CameraMode.FirstPerson) end

    local chase = self.controllers[Enums.CameraMode.Chase]
    if chase then chase:setTarget(shipEntity) end

    local fp = self.controllers[Enums.CameraMode.FirstPerson]
    if fp then fp:setTarget(shipEntity) end

    -- The orbit camera follows the ship unless it was given something else
    local orbit = self.controllers[Enums.CameraMode.Orbit]
    if orbit then
        if not self.orbitTarget then orbit:setTarget(shipEntity) end
        self:fitOrbit()
    end

    -- A new ship, or the same one after a jump, holds no speed.
    self.setSpeed:set(0)
end

-- The orbit camera's distance, nearest and furthest from the middle of a ship, in its radii, where that is
-- more than the camera's own.
local ORBIT_RADII = { distance = 3.0, minDistance = 1.2, maxDistance = 40.0 }

--- Fits the orbit camera's zoom range to the ship's size: a small ship keeps the camera's own, a large one is
--- wholly in the picture. The zoom stays as it is for a ship of the same size.
function PlayerController:fitOrbit()
    local body = self.ship and self.ship:get(PhysicsComponents.RigidBody)
    local rb = body and body:getRigidBody()
    local radius = rb and rb:getBoundingRadiusCompound() or 0
    local distances, same = {}, true
    for key, value in pairs(self.fixedOrbitDistances) do
        distances[key] = ORBIT_RADII[key] and math.max(value, radius * ORBIT_RADII[key]) or value
        same = same and distances[key] == self.shipOrbitDistances[key]
    end
    if same then return end
    self.shipOrbitDistances = distances
    if not self.orbitTarget then self.controllers[Enums.CameraMode.Orbit]:setDistances(distances) end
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
