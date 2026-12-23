local Registry           = require("Core.ECS.Registry")
local CameraManager      = require("Modules.Cameras.Managers.CameraManager")
local ConstructComponents = require("Modules.Constructs.Components")
local PhysicsComponents  = require("Modules.Physics.Components")
local ShipFlightSystem   = require("Modules.Constructs.Systems.ShipFlightSystem")
local RenderCoreSystem   = require("Modules.Rendering.Systems.RenderCoreSystem")
local SpaceDustEntity    = require("Modules.Rendering.Entities.SpaceDustEntity")
local ShipActions        = require("Input.ActionBindings.ShipActions")

--- Speed feel: turns the player ship's speed, boost and travel drive into
--- effects on the view, one cue at a time, tuned in Config.render.speedFeel:
---   fov         field of view widens with speed, kicks on boost / drive engage
---   shake       camera shake: rumble while boosting / charging / in travel,
---               kicks on boost / drive engage / drive drop
---   radialBlur  radial blur from where the ship is heading
---   aberration  chromatic aberration while boosting and in travel
---   vignette    darker edges at speed
---   travelDrive the travel drive overlay (ring + star streaks)
---   dust        space dust streaking past (SpaceDustEntity)
---
--- The game enables it for every game (Meridian:setupScenario) and
--- disables it when the game ends (destroyScene). Which cues run and how
--- strong comes from Settings > Graphics > Speed Effects (GameState.render,
--- see SETTING_KEYS), read every frame. It writes
--- only to the camera manager (field of view offset, shake) and to
--- RenderCoreSystem.motionFx, and puts everything back on `disable()`.
---@param self SpeedFeelSystem
local function initSpeedFeelSystem(self)
    self.settingsCues = {} -- reused: the cues as Settings has them this frame
    self.game = nil
    self.subscription = nil
    self.flightAudioActive = false
    self:resetState()
end

---@class (exact) SpeedFeelSystem
---@overload fun(): SpeedFeelSystem
---@field settingsCues table<string, boolean>
---@field game Meridian|nil
---@field subscription integer|nil
---@field dustEntity Entity|nil
---@field dust SpaceDustState|nil
---@field travelOverlaySmooth number
---@field flightAudioActive boolean
---@field lastBoosting number
---@field wellEase number
---@field lastDriveState string
---@field exitT number|nil
---@field exitOverlay number
---@field exitTravel number|nil
---@field drive { speed: number, maxSpeed: number, flight: number, boost: number, boosting: number, charge: number, travel: number, well: number, state: string, multiplier: number }
---@field fovOffset number
---@field fovRate number
---@field fovKick number
---@field boostEase number
---@field boostEaseRate number
---@field boostKickEnv number
---@field travelWasActive boolean
local SpeedFeelSystem = Class("SpeedFeelSystem", initSpeedFeelSystem)

function SpeedFeelSystem:resetState()
    self:resetEasing()
    self.lastBoosting = 0
    self.wellEase = 0      -- the gravity well's depth, eased (the vignette)
    self.lastDriveState = "idle"
    self.exitT = nil       -- seconds since the travel drive dropped out (its exit effect), nil when none
    self.exitOverlay = 0   -- the overlay's strength when it dropped out
    -- What drives the cues this frame (see Config.render.speedFeel)
    self.drive = { speed = 0, maxSpeed = 1, flight = 0, boost = 0, boosting = 0, charge = 0,
        travel = 0, well = 0, state = "idle", multiplier = 1 }
end

---@param game Meridian|nil
---@param paused boolean
---@return number
local function flightAudioVolume(game, paused)
    if paused or not game or game.windowFocused == false or game.playerDead then
        return 0
    end
    if not GameState or not GameState.audio or not GameState.audio.soundEnabled then
        return 0
    end
    local fx = GameState.audio.effectsVolume
    if fx == nil then fx = 1.0 end
    local master = GameState.audio.masterVolume
    if master == nil then master = 1.0 end
    return math.max(0, math.min(1.5, fx * master))
end

---Start driving the view from `game`'s player ship (the game state: its
---`playerShip` and `mapMode` are read every frame).
---@param game Meridian
function SpeedFeelSystem:enable(game)
    self.game = game
    local audio = game and game.audio
    if audio and audio.startFlightAudio then
        local vol = flightAudioVolume(game, GameState ~= nil and GameState.paused == true)
        self.flightAudioActive = audio:startFlightAudio(vol) == true
    else
        self.flightAudioActive = false
    end
    -- Subscribed once and never unsubscribed: a new scene disables and enables
    -- within one frame, and an event the bus already queued for a removed
    -- subscription would call a handler that is gone. Disabled, the handler
    -- returns at once.
    if not self.subscription then
        self.subscription = EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    end
end

---Stop, and put the view back as the settings have it.
function SpeedFeelSystem:disable()
    local audio = self.game and self.game.audio
    if audio and audio.stopFlightAudio then
        audio:stopFlightAudio()
    end
    self.flightAudioActive = false
    self:setDust(false)
    self:clearOutputs()
    self.game = nil
    self:resetState()
end

local HULL_TIMBRE = {
    S = 0.0,
    small = 0.0,
    M = 0.35,
    medium = 0.35,
    L = 0.70,
    large = 0.70,
    C = 1.0,
    capital = 1.0,
}

---@param ship Entity|nil
---@return number
local function shipHullTimbre(ship)
    if not ship or not ship:isValid() then return 0.35 end
    local loadout = ConstructComponents.Loadout and ship:get(ConstructComponents.Loadout)
    local hullClass = loadout and loadout.hullClass or nil
    if not hullClass and ConstructComponents.Targetable then
        local targetable = ship:get(ConstructComponents.Targetable)
        hullClass = targetable and targetable.getSizeClass and targetable:getSizeClass() or nil
    end
    return hullClass and HULL_TIMBRE[hullClass] or 0.35
end

---@param game Meridian
---@param drive { flight: number, boost: number, charge: number, travel: number, well: number }|nil
---@param boosting number
---@param paused boolean
function SpeedFeelSystem:updateFlightAudio(game, drive, boosting, paused)
    local audio = game and game.audio
    if not audio or not audio.setFlightAudioState then return end
    local vol = flightAudioVolume(game, paused)
    if not self.flightAudioActive then
        if audio.startFlightAudio and audio:startFlightAudio(vol) then
            self.flightAudioActive = true
        else
            return
        end
    end
    if audio.setFlightAudioVolume then
        audio:setFlightAudioVolume(vol)
    end
    if audio.setFlightAudioTimbre then
        audio:setFlightAudioTimbre(shipHullTimbre(game.playerShip))
    end
    local docked = game.docked ~= nil and 1.0 or 0.0
    if drive and docked < 0.5 then
        audio:setFlightAudioState(
            drive.flight or 0,
            math.max(drive.boost or 0, boosting or 0),
            drive.charge or 0,
            drive.travel or 0,
            drive.well or 0,
            0.0
        )
    else
        audio:setFlightAudioState(0.0, 0.0, 0.0, 0.0, 0.0, docked)
    end
end

-- The Settings value (GameState.render) of each cue
local SETTING_KEYS = {
    fov = "speedFov", shake = "speedShake", radialBlur = "speedBlur",
    aberration = "speedAberration", vignette = "speedVignette",
    travelDrive = "speedTravelDrive", dust = "speedDust",
}

---@return number every cue's strength (1 = as configured), from Settings
function SpeedFeelSystem:getIntensity()
    return GameState.render.speedIntensity or 1.0
end

---@return number camera shake strength (1 = as configured), independent of speedIntensity
function SpeedFeelSystem:getShakeIntensity()
    local intensity = GameState.render.shakeIntensity
    if intensity == nil then
        return 1.0
    end
    return math.max(0, intensity)
end

---@private
---@return table<string, boolean> the cues on this frame
function SpeedFeelSystem:currentCues()
    local cues = self.settingsCues
    for name, key in pairs(SETTING_KEYS) do cues[name] = GameState.render[key] == true end
    return cues
end

---@return string leaving travel mode: "expand" (the ring and bubble grow and
---fade, a blink as it drops) or "collapse" (they shrink to a point, then a blink)
function SpeedFeelSystem:getExitStyle()
    return Config.render.speedFeel.travelExit.style
end

---@private
---@param on boolean
function SpeedFeelSystem:setDust(on)
    if on and not self.dustEntity then
        local cfg = Config.render.speedFeel.dust
        ---@type { cell: number, count: integer, widthPx: number, color: Color }[]
        local layers = {}
        for i, layer in ipairs(cfg.layers) do
            layers[i] = {
                cell = layer.cell,
                count = layer.count,
                widthPx = layer.widthPx,
                color = Color.from(layer.color, 1),
            }
        end
        self.dustEntity, self.dust = SpaceDustEntity(1234, layers)
    elseif not on and self.dustEntity then
        if self.dustEntity:isValid() then Registry:destroyEntity(self.dustEntity) end
        self.dustEntity, self.dust = nil, nil
    end
end

-- The eased state: the field of view offset and its rate (a critically
-- damped spring), the kick it is pushed by, and the eased boost key.
---@private
function SpeedFeelSystem:resetEasing()
    self.fovOffset, self.fovRate = 0, 0
    self.fovKick = 0
    self.boostEase, self.boostEaseRate = 0, 0
    self.boostKickEnv = 0
    self.travelOverlaySmooth = 0
    self.travelWasActive = false
end

-- One step of a critically damped spring from `x` (moving at `v`) toward
-- `target`: no overshoot, and it starts and stops with zero speed, so a step
-- in the target eases in and out instead of jumping. `omega` is 1/s.
---@return number x, number v
---@param x number
---@param v number
---@param target number
---@param omega number
---@param dt number
local function springStep(x, v, target, omega, dt)
    local d = x - target
    local e = math.exp(-omega * dt)
    local t = (v + omega * d) * dt
    return target + (d + t) * e, (v - omega * t) * e
end

---@private
function SpeedFeelSystem:clearOutputs()
    self:resetEasing()
    CameraManager:setFovOffset(0)
    CameraManager:getShake():reset()
    local fx = RenderCoreSystem.motionFx
    fx.aberration, fx.vignette, fx.radialBlur, fx.travelDrive = 0, 0, 0, 0
    fx.travelFlash, fx.blurClearRadius = 0, 0
end

-- A point on screen (0..1, y down) from a camera-relative direction or
-- position, the way the drawn view projects it, and its depth along the view;
-- nil when behind the camera.
---@param x number
---@param y number
---@param z number
---@return number|nil u, number|nil v, number|nil depth
local function project(x, y, z)
    local rot = CameraManager:getViewRot()
    local fwd, right, up = rot:getForward(), rot:getRight(), rot:getUp()
    local depth = x * fwd.x + y * fwd.y + z * fwd.z
    if depth <= 1e-9 then return nil end
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
    local aspect = Window:width() / Window:height()
    local sx = (x * right.x + y * right.y + z * right.z) / (depth * tanHalf * aspect)
    local sy = (x * up.x + y * up.y + z * up.z) / (depth * tanHalf)
    return (sx + 1) * 0.5, (1 - sy) * 0.5, depth
end

---@param x number
---@return number
local function clamp01(x)
    return math.max(0, math.min(1, x))
end

-- 0 below a, 1 above b, smooth in between (b < a fades the other way)
---@param x number
---@param a number
---@param b number
---@return number
local function band(x, a, b)
    local t = clamp01((x - a) / (b - a))
    return t * t * (3 - 2 * t)
end

---@private
---Read the ship: speed, boost, travel drive (fills `self.drive`).
---@return boolean ok false when there is no ship to read
---@param ship Entity|nil
function SpeedFeelSystem:readShip(ship)
    if not ship or not ship:isValid() then return false end
    local d = self.drive
    -- The ship's max speed, as the HUD's speed tape has it: the ship's flight
    -- profile where there is one (the navigation work replaces
    -- Config.game.shipFlight with per-ship profiles), else the config
    ---@type { ProfileOf: fun(ship: Entity): { maxSpeed: number } }|nil
    local profile = rawget(ConstructComponents, "FlightProfile")
    d.maxSpeed = profile and profile.ProfileOf(ship).maxSpeed or Config.game.shipFlight.maxSpeedGame
    d.speed = ShipFlightSystem:getSpeed(ship)

    local driveCmp = ship:get(ConstructComponents.TravelDrive)
    d.state = driveCmp and driveCmp:getState() or "idle"
    d.multiplier = driveCmp and driveCmp:getCurrentMult() or 1
    d.charge = driveCmp and d.state == "charging" and clamp01(driveCmp:getChargeProgress()) or 0

    d.flight = clamp01(d.speed / d.maxSpeed)
    d.boost = clamp01((d.speed - d.maxSpeed) / (2 * d.maxSpeed))
    -- The boost key only counts while the drive is off and the ship is
    -- actually moving above a threshold speed (pressing Shift while
    -- stationary should not shake the camera).
    local AutoPilotSystem = require("Modules.Constructs.Systems.AutoPilotSystem")
    local autoActive = AutoPilotSystem:isActive(ship)
    local boostMove = band(d.flight, 0.15, 0.50)
    d.boosting = (d.state == "idle" and not autoActive) and (clamp01(ShipActions.Boost:get()) * boostMove) or 0
    local travelling = d.state == "active" or d.state == "decelerating"
    local cap = Config.game.travelDrive.maxSpeedByZone.openSpace
    d.travel = travelling and clamp01(math.log(math.max(1, d.multiplier)) / math.log(cap)) or 0
    d.well = require("Modules.Physics.Systems.GravityWellSystem").depth or 0
    return true
end

---@param e EventData
function SpeedFeelSystem:onPreRender(e)
    local game = self.game
    if not game then return end -- disabled: `disable()` put everything back
    local dt = e:deltaTime()
    local cfg = Config.render.speedFeel
    local I = self:getIntensity()
    local cues = self:currentCues()
    self:setDust(cues.dust)
    local fx = RenderCoreSystem.motionFx
    local shake = CameraManager:getShake()
    local d = self.drive

    -- Nothing in a map, or without a ship
    if (game.isMapOpen and game:isMapOpen()) or not self:readShip(game.playerShip) then
        self:clearOutputs()
        if self.dust then
            for _, layer in ipairs(self.dust.layers) do layer.opacity = 0 end
        end
        self:updateFlightAudio(game, nil, 0, GameState ~= nil and GameState.paused == true)
        return
    end
    local paused = GameState.paused

    -- Moments: boost starts, the drive engages, the drive drops out
    local boostStarted = d.boosting > 0.5 and self.lastBoosting <= 0.5
    local engaged = d.state == "active" and self.lastDriveState == "charging"
    local dropped = d.state == "decelerating" and self.lastDriveState == "active"
    self.lastBoosting, self.lastDriveState = d.boosting, d.state

    -- The boost key eased in and out (Shift is all or nothing), and a kick
    -- that rises and dies away when boost starts: both drive the view below,
    -- so pressing boost swells into the effect instead of cutting to it.
    local ease = cfg.boostEase
    local step = paused and 0 or dt
    self.boostEase, self.boostEaseRate = springStep(self.boostEase, self.boostEaseRate, d.boosting, ease.omega, step)
    self.boostEase = clamp01(self.boostEase)
    if boostStarted then self.boostKickEnv = 1 end
    self.boostKickEnv = self.boostKickEnv * math.exp(-cfg.fov.kickDecay * step)
    local boosting = self.boostEase
    self:updateFlightAudio(game, d, boosting, paused == true)

    -- Leaving travel mode (Config.render.speedFeel.travelExit): the ring and
    -- the bubble expand and fade with a blink as the drive drops, or collapse
    -- to a point and then blink. exitScale sizes them, exitFade (1 -> 0)
    -- holds what travel mode showed, flash is the blink.
    if dropped then
        self.exitT = 0
        self.exitOverlay = 0.7 + 0.3 * math.min(1, d.multiplier / 50)
        self.exitTravel = d.travel
    elseif d.state == "charging" or d.state == "active" then
        self.exitT = nil
    end
    local exitScale, exitFade = 1, 0
    if self.exitT then
        local ex = cfg.travelExit
        local t = self.exitT
        local k = clamp01(t / ex.duration)
        ---@type boolean
        local done
        if self:getExitStyle() == "collapse" then
            exitScale = (1 - k) ^ 2
            exitFade = t < ex.duration and 1 or 0
            done = t > ex.duration
        else
            exitScale = 1 + (ex.expandTo - 1) * (1 - (1 - k) ^ 2)
            exitFade = (1 - k) ^ 2
            done = t > ex.duration
        end
        self.exitT = (not done) and (t + (paused and 0 or dt)) or nil
    end
    -- What the dust and the bubble show of travel mode: fading out on exit
    local travelShown = math.max(d.travel, exitFade * (self.exitTravel or 0))

    -- Field of view: a spring follows the speed plus the kicks, so it never
    -- steps (a sudden change of FOV reads as the camera lurching)
    if cues.fov then
        local c = cfg.fov
        if engaged then self.fovKick = self.fovKick + I * c.travelKick end
        self.fovKick = self.fovKick * math.exp(-c.kickDecay * step)
        local target = I * (c.flight * d.flight + c.boost * d.boost + c.travel * d.travel)
            + I * c.boostKick * self.boostKickEnv + self.fovKick
        self.fovOffset, self.fovRate = springStep(self.fovOffset, self.fovRate, target, c.spring, dt)
        CameraManager:setFovOffset(self.fovOffset)
    else
        self.fovOffset, self.fovRate, self.fovKick = 0, 0, 0
        CameraManager:setFovOffset(0)
    end

    -- Shake: scaled by independent shakeIntensity; reset only on pause or
    -- disabled shake settings so event-driven trauma decays naturally.
    local shakeI = self:getShakeIntensity()
    if cues.shake and shakeI > 0 and not paused then
        local c = cfg.shake
        local drivingRumble = d.state == "active" and c.travelRumble or 0
        -- Boost's shake swells in with the eased key and kick (no trauma
        -- spike); the travel drive's kicks stay sharp on purpose
        shake:setRumble(shakeI * (c.boostRumble * boosting + c.boostKick * self.boostKickEnv
            + c.chargeRumble * d.charge + drivingRumble))
        if engaged then shake:addTrauma(shakeI * c.travelKick) end
        if dropped then shake:addTrauma(shakeI * c.dropKick) end
    else
        shake:reset()
    end

    -- Where the ship is heading, on screen (0..1, y down)
    local rb = game.playerShip:get(PhysicsComponents.RigidBody):getRigidBody()
    local v = rb:getVelocity()
    local headU, headV = 0.5, 0.5
    if d.speed > 1e-9 then
        local u, w = project(v.x, v.y, v.z)
        if u and w then headU, headV = clamp01(u), clamp01(w) end
    end
    -- How squarely the view looks along the ship's motion: the radial
    -- effects (blur, the drive's tunnel) only make sense then; seen from the
    -- side, the streaks run past in parallel and those fade out
    local facing = 0
    if d.speed > 1e-9 then
        local f = CameraManager:getViewRot():getForward()
        local dot = (f.x * v.x + f.y * v.y + f.z * v.z) / d.speed
        local a, b = cfg.facing[1], cfg.facing[2]
        local t = clamp01((dot - a) / (b - a))
        facing = t * t * (3 - 2 * t)
    end

    -- First person: the camera is in the ship, and the middle of the view is
    -- where you look, so the overlay and the blur ease off there
    local firstPerson = game.player ~= nil and game.player:getMode() == Enums.CameraMode.FirstPerson
    local fp = firstPerson and cfg.firstPerson or nil

    -- Where the effects come from: in third person the ship on screen; in
    -- first person (the camera is in it), or with the ship behind the camera,
    -- where it is heading. The radial blur, the overlay's ring and streaks
    -- and the dust (see updateDust) all come from there.
    local srcU, srcV = headU, headV
    if not firstPerson then
        local eye = CameraManager:getEye()
        local shipPos = rb:getPos()
        local u, w = project(shipPos.x - eye.x, shipPos.y - eye.y, shipPos.z - eye.z)
        if u and w then srcU, srcV = clamp01(u), clamp01(w) end
    end
    -- The blur streaks out from where the ship is heading (the perspective
    -- vanishing point), so it agrees with the dust
    fx.blurCenterX, fx.blurCenterY = headU, headV

    -- The travel drive's ring: a ring `size` ship radii wide, `ahead` ship
    -- radii in front of the nose (in first person: of the camera, which sits
    -- above the ship's centre), projected: where it is on screen (0..1, y
    -- down) and its radius as a share of the screen height
    local ringU, ringV, ringR = srcU, srcV, 0.15
    do
        local rc = cfg.travelDrive
        local shipRadius = game.playerShip:get(PhysicsComponents.RigidBody):getRadius()
        local fwd = rb:getRot():getForward()
        local ahead = rc.ahead * shipRadius
        local x, y, z = fwd.x * ahead, fwd.y * ahead, fwd.z * ahead
        if not firstPerson then
            local eye = CameraManager:getEye()
            local p = rb:getPos()
            x, y, z = x + p.x - eye.x, y + p.y - eye.y, z + p.z - eye.z
        end
        local u, w, depth = project(x, y, z)
        fx.ringDistance = math.sqrt(x * x + y * y + z * z)
        if u and w then
            local tanHalf = math.tan(math.rad(CameraManager:getFov()) / 2)
            ringU, ringV = u, w
            ringR = Math.Clamp(rc.size * shipRadius / (2 * depth * tanHalf), rc.minRadius, 0.4)
            if fp then ringR = ringR * fp.ring end
        end
    end

    fx.radialBlur = cues.radialBlur
        and I * (cfg.radialBlur.boost * d.boost + cfg.radialBlur.travel * d.travel)
        * (fp and fp.radialBlur or 1) * facing or 0
    -- The blur leaves the bubble sharp, so it doesn't smear streaks into it
    fx.blurClearX, fx.blurClearY = ringU, ringV
    fx.blurClearRadius = travelShown > 0 and cfg.dust.travel.bubbleRadius * ringR * exitScale or 0
    fx.aberration = cues.aberration
        and I * (cfg.aberration.boosting * boosting + cfg.aberration.travel * d.travel) or 0
    -- Deep in a well the edges darken, slowly (no step at a well's edge)
    self.wellEase = self.wellEase + (d.well - self.wellEase) * math.min(1, dt * 0.8)
    fx.vignette = cues.vignette
        and I * (cfg.vignette.boost * d.boost + cfg.vignette.travel * d.travel
            + cfg.vignette.well * self.wellEase) or 0

    -- Travel drive overlay: smooth ramp in during charge/warp and silky
    -- exponential fade-out on approach/deceleration so it never flickers back
    -- into charge-up mode or snaps off abruptly.
    local targetOverlay = 0
    if cues.travelDrive then
        if d.state == "charging" then
            targetOverlay = d.charge
            self.travelWasActive = false
        elseif d.state == "active" then
            self.travelWasActive = true
            local s = clamp01((d.multiplier - 1.0) / 18.0)
            targetOverlay = s * s * (3.0 - 2.0 * s)
        elseif d.state == "decelerating" then
            local s = clamp01((d.multiplier - 1.0) / 18.0)
            targetOverlay = s * s * (3.0 - 2.0 * s)
        end
        if fp then targetOverlay = targetOverlay * fp.travelDrive end
        targetOverlay = targetOverlay * facing
    end
    ---@type number
    local curOverlay = self.travelOverlaySmooth or 0
    local rate = targetOverlay >= curOverlay and 5.0 or 2.4
    local kOverlay = 1.0 - math.exp(-rate * step)
    curOverlay = curOverlay + (targetOverlay - curOverlay) * kOverlay
    if curOverlay < 0.002 and targetOverlay == 0 then
        curOverlay = 0
        self.travelWasActive = false
    end
    self.travelOverlaySmooth = curOverlay

    if cues.travelDrive then
        fx.ringX, fx.ringY, fx.ringRadius = ringU, ringV, ringR
    end
    fx.travelDrive = I * cfg.travelDrive.gain * curOverlay
    -- No abrupt exit strobe flash; keep transition purely smooth
    fx.travelFlash = 0
    -- Hold driveSpeed in the active-warp regime while fading out so the shader
    -- never bounces back into charge-up pinch/filaments as multiplier drops < 40.
    if d.state == "charging" and not self.travelWasActive then
        fx.driveSpeed = 1.0
    elseif self.travelWasActive and curOverlay > 0 then
        fx.driveSpeed = math.max(42.0, d.multiplier)
    else
        fx.driveSpeed = d.multiplier
    end

    if self.dust then
        self:updateDust(cfg.dust, d, travelShown, v, facing, ringU, ringV,
            ringR * exitScale, paused and 0 or dt)
    end
end

---@private
---The dust follows the ship's motion at up to each layer's `maxSpeed`; above
---that (travel mode) it falls behind (the layer's offset grows), so specks
---stay visible, and travel mode draws long, bright streaks that the drive's
---bubble pushes aside around the ship.
---
---The streaks are the dust's own motion in the world: by perspective they
---meet where the ship is heading, and seen from the side they run past in
---parallel.
---@param dc { travel: { brightness: number, width: number, streakCells: number, bubbleRadius: number, curl: number }, layers: { maxSpeed: number, cell: number, fadeIn?: number[], widthPx: number }[], streakTime: number, restOpacity: number, fullAt: number } Config.render.speedFeel.dust
---@param d { speed: number, maxSpeed: number } what drives the cues (`self.drive`)
---@param travel number what to show of travel mode, 0..1 (d.travel, fading out on exit)
---@param v Vec3f the ship's velocity
---@param facing number how squarely the view looks along the motion, 0..1
---@param ringU number the travel drive's ring on screen: the bubble wraps it
---@param ringV number
---@param ringR number the ring's radius, share of the screen height
---@param dt number seconds since the last frame (0 while paused)
function SpeedFeelSystem:updateDust(dc, d, travel, v, facing, ringU, ringV, ringR, dt)
    local tc = dc.travel
    local speed = d.speed
    local dirX, dirY, dirZ = 0, 0, 0
    if speed > 1e-9 then dirX, dirY, dirZ = v.x / speed, v.y / speed, v.z / speed end
    local rel = speed / d.maxSpeed
    local brightness = self:getIntensity() * (1 + (tc.brightness - 1) * travel)
    local widthScale = (1 + (tc.width - 1) * travel)

    for i, layer in ipairs(self.dust.layers) do
        local lc = dc.layers[i]
        local dustSpeed = math.min(speed, lc.maxSpeed * d.maxSpeed)
        local lag = (speed - dustSpeed) * dt
        layer.offsetX = layer.offsetX + dirX * lag
        layer.offsetY = layer.offsetY + dirY * lag
        layer.offsetZ = layer.offsetZ + dirZ * lag

        -- A streak shows `streakTime` of the dust's motion; travel mode
        -- stretches it towards `streakCells` of the cube
        local length = math.max(dustSpeed * dc.streakTime, travel * tc.streakCells * lc.cell)
        length = math.min(length, 0.8 * lc.cell)
        layer.streakX, layer.streakY, layer.streakZ = dirX * length, dirY * length, dirZ * length

        local moving = dc.restOpacity + (1 - dc.restOpacity) * clamp01(rel / dc.fullAt)
        layer.opacity = (lc.fadeIn and band(rel, lc.fadeIn[1], lc.fadeIn[2]) or 1)
            * math.max(moving, travel)
        layer.brightness = brightness
        layer.widthPx = lc.widthPx * widthScale
    end

    local bubble = self.dust.bubble
    bubble.radius = tc.bubbleRadius * ringR
    bubble.curl = math.rad(tc.curl)
    -- (it parts them around the drive's ring: only when looking along the motion)
    bubble.strength = clamp01(1.5 * travel) * facing
    bubble.x, bubble.y = 2 * ringU - 1, 1 - 2 * ringV
    -- The streaks stay true to the world: parallel to the motion, meeting
    -- (by perspective) only where the ship is heading
    bubble.shiftX, bubble.shiftY = 0, 0
end

return SpeedFeelSystem()
