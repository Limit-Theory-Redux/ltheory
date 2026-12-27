local Registry             = require("Core.ECS.Registry")
local CameraManager        = require("Modules.Cameras.Managers.CameraManager")
local FilmCamera           = require("Modules.Cameras.Managers.FilmCamera")
local FreeCameraController = require("Modules.Cameras.Managers.CameraControllers.FreeCameraController")
local RenderCoreSystem     = require("Modules.Rendering.Systems.RenderCoreSystem")
local PhysicsComponents    = require("Modules.Physics.Components")
local CelestialComponents  = require("Modules.CelestialObjects.Components")
local RenderComp           = require("Modules.Rendering.Components").Render
local PhotoActions         = require("Input.ActionBindings.PhotoActions")
local GeneralActions       = require("Input.ActionBindings.GeneralActions")
local Looks                = require("Shared.Rendering.Looks")
local CursorManager        = require("Input.CursorManager")
local ScaleConfig          = require("Config.Gen.UniverseScaleConfig")
local ColorTables          = require("Modules.Rendering.Managers.ColorTables")
local PhotoLight           = require("Modules.Cameras.Managers.PhotoLight")
local PhotoFolder          = require("Modules.Cameras.Managers.PhotoFolder")

local MAX_CAMERA_DT = 0.1   -- seconds of camera motion one frame moves at most
local APERTURE_STEP = 1.25  -- per press of the aperture keys
local EXPOSURE_STEP = 1 / 3 -- stops per press of the exposure keys
local INFINITY      = 1e12  -- a focus this far is at infinity (world units)
local NOTE_SECONDS  = 4     -- how long a note (a saved shot) shows
local VERDICT_SECONDS = 8   -- how long a shot's verdict for the photo commissions shows
local AIM_SECONDS = 0.25    -- how often the live check looks for a photo commission's subject

--- Photo mode: a free-fly camera with roll, a lens of its own and a flying speed
--- of its own (Ctrl + wheel), the sim frozen or in slow motion, the HUD hidden, and
--- the post chain's photo look (RenderCoreSystem's `photoFx`) over one of the game's
--- looks (Config.render.looks): exposure, depth of
--- field with a focus picked on screen, a colour table (`ColorTables`: the game's or the
--- player's own file) with its strength, saturation, contrast and temperature, vignette, chromatic aberration, film grain and a
--- frame to crop to. Enter saves a hi-res screenshot; V takes a photo contract's picture without a file.
---
--- The game state calls `toggle` on its key, then `handleInput` each frame while
--- `isActive`, in place of the flight's input and HUD. The Gameplay page's Photo
--- view is its panel: a slider or a switch per setting, through `get` and `set`.
--- The look stays from one photo session to the next while the game's look stays
--- the same; the lens, the speed and the focus start from the view each time. A
--- look picked in photo mode is the game's again when photo mode closes. The picture's light (the sun turned,
--- two lamps: `PhotoLight`) is only ever in the picture, and gone when photo mode closes.
---@class PhotoModeSystem
---@overload fun(self: PhotoModeSystem): PhotoModeSystem class internal
---@overload fun(): PhotoModeSystem class external
local PhotoModeSystem = Class("PhotoModeSystem", function(self)
    ---@diagnostic disable-next-line: invisible
    self:registerVars()
end)

---@private
function PhotoModeSystem:registerVars()
    self.active = false
    self.film = FilmCamera("PhotoCamera")
    ---@type FreeCameraController|nil the film camera's, made with its entity
    self.controller = nil
    ---@type Entity|nil what the view was on when photo mode opened (the player's ship)
    self.subject = nil
    self.wasPaused = false
    self.subjectWasVisible = nil
    self.panelShown = true
    ---@type { x: number, y: number, w: number, h: number }|nil the panel's place on screen, window pixels (the Photo view sets it)
    self.panelRect = nil
    self.fov = CameraManager:verticalFov(Config.render.camera.fov)
    self.timeIndex = 1
    self.lastRunningIndex = #Config.render.photo.timeScales
    self.showShip = true
    ---@type table|nil the look's settings (see `defaultLook`), made on the first `enter`
    self.look = nil
    self.focusLabel = nil
    self.note = nil
    self.noteUntil = 0
    ---@type string|nil what the last shot was to the running photo commissions (`PhotoMissions.judgeShot`)
    self.verdict = nil
    ---@type "saving"|"saved"|"failed"|"none"|"full"|nil what became of that shot's file
    self.verdictFile = nil
    self.verdictUntil = 0
    ---@type { subject: string, verdict: PhotoVerdict }|nil the live check of a photo commission's subject
    self.aim = nil
    self.aimIn = 0
end

---@return boolean
function PhotoModeSystem:isActive()
    return self.active
end

--- Opens photo mode on the current view, or closes it.
---@param subject Entity|nil what the view was on (the player's ship): the first focus, and the flying speed's scale
function PhotoModeSystem:toggle(subject)
    if self.active then self:exit() else self:enter(subject) end
end

-- The photo look's settings that come from the game's look (`defaultLook`): picked again with a look
local LOOK_FIELDS = { "table", "tableStrength", "streak", "saturation", "contrast", "temperature", "vignette", "aberration", "glow",
    "splitTone", "grain" }

--- The look the game has now, from the post settings: the photo look starts from it.
---@return table
function PhotoModeSystem:defaultLook()
    local post = RenderCoreSystem.postSettings
    local grade = post.colorgrade
    return {
        gameLook    = Looks.current(), -- the game's look it started from
        lookIndex   = Looks.index(Looks.current()), -- into Config.render.looks.order
        exposure    = 0, -- stops
        table       = ColorTables.gradeKey(grade.mode), -- a `ColorTable`'s key: the game look's own grade
        tableStrength = 1,
        saturation  = grade.saturation,
        contrast    = grade.contrast,
        temperature = grade.temperature,
        vignette    = post.vignette.enable and post.vignette.strength or 0,
        aberration  = post.aberration.enable and post.aberration.strength or 0,
        glow        = post.bloom.glow,
        splitTone   = post.tonemap.splitTone.enable and post.tonemap.splitTone.strength or 0,
        shadows     = 0,
        midtones    = 0,
        highlights  = 0,
        grain       = post.film.enable and post.film.grain or 0,
        frameIndex  = 1,
        dof         = false,
        aperture    = Config.render.photo.dof.aperture,
        blurShape   = 1, -- into Config.render.photo.dof.shapes
        halation    = 0,
        streak      = nil, -- the game's, until it is set
    }
end

--- Opens photo mode where the active camera is.
---@param subject Entity|nil
function PhotoModeSystem:enter(subject)
    if self.active then return end
    local eye = CameraManager:getEye()
    local rot = CameraManager:getViewRot()
    self:ensureController()
    self.controller:place(eye, rot)

    -- The subject sets the first focus and how fast the camera flies: a ship
    -- framed at a few hull lengths wants a slow camera, a planet a fast one.
    local focus = subject and self:distanceTo(subject, eye) or nil
    local cfg = Config.render.photo.camera
    self.controller.moveSpeed = Math.Clamp((focus or 1) * cfg.speedPerDistance,
        self.controller.minSpeed, self.controller.maxSpeed)

    self.fov = CameraManager:getFov()
    self.film:take()
    self.controller:enable()
    CameraManager:setFovOverride(self.fov)

    self.wasPaused = GameState.paused
    CursorManager:free()

    -- The look starts from the game's (a look picked in photo mode goes back on exit)
    self.gameLook = Looks.current()
    if self.look and self.look.gameLook ~= self.gameLook then self.look = nil end
    self.look = self.look or self:defaultLook()
    -- The player's folder as it is now: a file mended or added since is in, one taken out is not
    ColorTables.refresh()
    PhotoFolder.clearUnfinished()
    PhotoFolder.refresh()
    if not ColorTables.index(self.look.table) then self.look.table = self:defaultLook().table end
    PhotoLight.reset()
    local picked = Config.render.looks.order[self.look.lookIndex]
    if picked and picked ~= self.gameLook then Looks.apply(picked) end
    local fx = RenderCoreSystem:getPhotoFx()
    fx.active = true
    fx.focus = focus or fx.focus
    self.focusLabel = subject and "subject" or nil

    -- The ship is drawn in photo mode (first person hides it) unless the player hides it
    self.subject = subject
    local render = subject and subject:get(RenderComp)
    self.subjectWasVisible = render and render:isVisible()

    self.active = true
    self.panelShown = true
    self.aim, self.aimIn = nil, 0
    self:applyTime()
    self:applyLook()
    Log.Info("PhotoModeSystem: on")
end

--- Closes photo mode: back to the camera, the field of view and the sim as they were.
function PhotoModeSystem:exit()
    if not self.active then return end
    self.active = false
    self.aim = nil
    if Looks.current() ~= self.gameLook then Looks.apply(self.gameLook) end
    PhotoLight.reset()
    self.controller:disable()
    self.film:release()
    GameState.timeScale = 1.0
    if self.wasPaused then GameState:Pause() else GameState:Unpause() end
    local render = self.subject and self.subject:isValid() and self.subject:get(RenderComp)
    if render and self.subjectWasVisible ~= nil then render:setVisible(self.subjectWasVisible) end
    self.subject = nil
    Log.Info("PhotoModeSystem: off")
end

--- The free-fly controller of the film camera, made with a new camera entity.
---@private
function PhotoModeSystem:ensureController()
    local entity = self.film:ensure()
    if self.controller and self.controller.entity == entity then return end
    local cfg = Config.render.photo.camera
    local perMetre = ScaleConfig:toGameUnits(1, "starSystem")
    self.controller = FreeCameraController(entity, {
        moveSpeed        = 1,
        fastMultiplier   = cfg.fastMultiplier,
        slowMultiplier   = cfg.slowMultiplier,
        rollSpeed        = cfg.rollSpeed,
        mouseSensitivity = cfg.mouseSensitivity,
        speedStep        = cfg.speedStep,
        minSpeed         = cfg.speedMin * perMetre,
        maxSpeed         = cfg.speedMax * perMetre,
    })
    -- Not the camera's controller: CameraSystem would drive it with the sim's
    -- frame time, 0 while paused; handleInput drives it with the wall clock's.
end

--- Forgets the camera (its entity goes with the scene): the next photo mode makes a new one.
function PhotoModeSystem:reset()
    if self.active then self:exit() end
    self.film:reset()
    self.controller = nil
end

--- The look's settings onto `photoFx`, and the ship shown or hidden.
---@private
function PhotoModeSystem:applyLook()
    if not self.active then return end
    local fx = RenderCoreSystem:getPhotoFx()
    local photo, look = Config.render.photo, self.look
    fx.exposure = 2 ^ look.exposure
    local entry = ColorTables.get(look.table)
    fx.table, fx.grade = look.table, entry and entry.grade
    fx.tableStrength = look.tableStrength
    fx.blurShape = look.blurShape
    fx.halation = look.halation
    fx.streak = look.streak
    fx.saturation = look.saturation
    fx.contrast = look.contrast
    fx.temperature = look.temperature
    fx.vignette = look.vignette
    fx.aberration = look.aberration
    fx.glow = look.glow
    fx.splitTone = look.splitTone
    fx.shadows = look.shadows
    fx.midtones = look.midtones
    fx.highlights = look.highlights
    fx.grain = look.grain
    fx.letterbox = photo.letterboxes[look.frameIndex]
    fx.dof = look.dof
    fx.aperture = look.aperture
    fx.maxBlur = math.max(photo.dof.maxBlur, look.aperture * 1.5)
    local render = self.subject and self.subject:isValid() and self.subject:get(RenderComp)
    if render then render:setVisible(self.showShip) end
end

--- The time setting onto the sim: frozen (paused) or running at its time scale.
---@private
function PhotoModeSystem:applyTime()
    local scale = Config.render.photo.timeScales[self.timeIndex]
    if scale > 0 then self.lastRunningIndex = self.timeIndex end
    GameState.timeScale = scale > 0 and scale or 1.0
    if scale > 0 then GameState:Unpause() else GameState:Pause() end
end

---@return number game units per metre
local function perMetre()
    return ScaleConfig:toGameUnits(1, "starSystem")
end

---@param list table
---@param i integer
---@return integer
local function nextIndex(list, i)
    return i % #list + 1
end

--- The first of `steps` above `value`, else the first.
---@param steps number[]
---@param value number
---@return number
local function nextStep(steps, value)
    for _, step in ipairs(steps) do
        if step > value + 1e-6 then return step end
    end
    return steps[1]
end

-- The keys that do one thing per press, in the order they are read
local PRESS_ACTIONS = {
    "DepthOfField", "FocusPick", "Grade", "GradeBack", "Vignette", "Grain", "Letterbox", "Time", "ShowShip", "Reset",
    "HidePanel", "HiResShot", "ContractShot",
}
-- Photo mode's own bindings: the game updates the ones that open and leave it
-- (Toggle, Cinematic, NextShot) before photo mode reads its keys
local OWN_ACTIONS = { "Fov", "Exposure", "Aperture" }
for _, name in ipairs(PRESS_ACTIONS) do OWN_ACTIONS[#OWN_ACTIONS + 1] = name end

--- Whether the mouse is over the panel: the wheel and the mouse buttons are the panel's there.
---@return boolean
function PhotoModeSystem:mouseOverPanel()
    local r = self.panelShown and self.panelRect
    if not r or not CursorManager:isVisible() then return false end
    local mp = Input:mouse():position()
    return mp.x >= r.x and mp.x <= r.x + r.w and mp.y >= r.y and mp.y <= r.y + r.h
end

--- Photo mode's keys, and its camera's (CameraActions, in its controller).
---@param realDt number wall-clock seconds since the last frame (the sim is paused)
function PhotoModeSystem:handleInput(realDt)
    if not self.active then return end
    -- The pause key (P) stops and starts the sim here too: the time setting follows it
    local frozen = Config.render.photo.timeScales[self.timeIndex] == 0
    if GameState.paused ~= frozen then
        self.timeIndex = GameState.paused and 1 or self.lastRunningIndex
        self:applyTime()
    end

    local overPanel = self:mouseOverPanel()
    self.controller.wheelBlocked = overPanel
    -- A long frame (the hi-res shot's) must not throw the camera
    self.controller:onInput(math.min(realDt, MAX_CAMERA_DT))
    for _, name in ipairs(OWN_ACTIONS) do PhotoActions[name]:update(realDt) end

    -- The wheel changes the lens, narrower (in) or wider (out); with Ctrl it is the flying speed's
    local wheel = PhotoActions.Fov:get()
    if math.abs(wheel) > 0.01 and not overPanel and not self.controller:speedModifierDown() then
        self:zoom(wheel)
    end
    if PhotoActions.Exposure:isPressed() then
        self:act(PhotoActions.Exposure:get() > 0 and "ExposureUp" or "ExposureDown")
    end
    if PhotoActions.Aperture:isPressed() then
        self:act(PhotoActions.Aperture:get() > 0 and "ApertureUp" or "ApertureDown")
    end
    -- C is the next colour look, with Shift the previous; a Shift that comes while C is down is neither
    local grade, back = PhotoActions.Grade, PhotoActions.GradeBack
    local silent = back:isPressed() and (grade:isDown() and not grade:isPressed() and "GradeBack" or "Grade") or nil
    for _, name in ipairs(PRESS_ACTIONS) do
        -- The middle mouse picks the focus on the scene only
        if name ~= silent and PhotoActions[name]:isPressed() and not (name == "FocusPick" and overPanel and
                Input:mouse():isPressed(MouseControl.Middle)) then
            self:act(name)
        end
    end
    -- The game's Look key switches photo mode's look
    GeneralActions.CycleLook:update(realDt)
    if GeneralActions.CycleLook:isPressed() then self:act("Look") end

    self.aimIn = self.aimIn - realDt
    if self.aimIn <= 0 then
        self.aimIn = AIM_SECONDS
        self.aim = require("Modules.Missions.Sources.PhotoMissions").aim()
    end
end

--- Narrows (positive notches) or widens the lens.
---@param notches number
function PhotoModeSystem:zoom(notches)
    self:set("fov", self.fov - notches * Config.render.photo.camera.fovStep)
end

--- Does what one press of a photo mode key does: `name` is a PhotoActions
--- name, or ExposureUp/Down, ApertureUp/Down for the paired keys.
---@param name string
function PhotoModeSystem:act(name)
    if not self.active then return end
    local photo, look = Config.render.photo, self.look
    if name == "ExposureUp" or name == "ExposureDown" then
        local dir = name == "ExposureUp" and 1 or -1
        self:set("exposure", look.exposure + dir * EXPOSURE_STEP)
    elseif name == "ApertureUp" or name == "ApertureDown" then
        local dir = name == "ApertureUp" and 1 or -1
        self:set("aperture", look.aperture * APERTURE_STEP ^ dir)
        self:set("dof", true)
    elseif name == "DepthOfField" then
        self:set("dof", not look.dof)
    elseif name == "FocusPick" then
        self:pickFocus()
    elseif name == "Look" then
        self:set("look", nextIndex(Config.render.looks.order, look.lookIndex))
    elseif name == "Grade" then
        self:stepTable(1)
    elseif name == "GradeBack" then
        self:stepTable(-1)
    elseif name == "Vignette" then
        self:set("vignette", nextStep(photo.vignettes, look.vignette))
    elseif name == "Grain" then
        self:set("grain", nextStep(photo.grains, look.grain))
    elseif name == "Letterbox" then
        self:set("frame", nextIndex(photo.letterboxes, look.frameIndex))
    elseif name == "Time" then
        self:set("time", nextIndex(photo.timeScales, self.timeIndex))
    elseif name == "ShowShip" then
        self:set("showShip", not self.showShip)
    elseif name == "Reset" then
        self.controller:level()
        self:set("fov", CameraManager:verticalFov(Config.render.camera.fov))
    elseif name == "HidePanel" then
        self.panelShown = not self.panelShown
    elseif name == "HiResShot" then
        if RenderCoreSystem:isHiResShotPending() then
            self:showNote("Still saving the last picture")
        else
            self:takeHiResShot()
        end
    elseif name == "ContractShot" then
        self:takeContractShot()
    else
        Log.Warn("PhotoModeSystem: no action '%s'", name)
    end
end

--- Back to the look the game has outside photo mode (its look and the post settings), depth of field off.
function PhotoModeSystem:resetLook()
    if self.active and Looks.current() ~= self.gameLook then Looks.apply(self.gameLook) end
    self.look = self:defaultLook()
    PhotoLight.reset()
    self:applyLook()
end

--- The next (`step` 1) or previous (-1) colour table of the list that can be used, round its ends.
---@param step integer
function PhotoModeSystem:stepTable(step)
    local at = ColorTables.index(self.look.table) or 1
    for _ = 1, #ColorTables.list() do
        local list = ColorTables.list()
        at = (at - 1 + step) % #list + 1
        if self:set("table", list[at].key) then return end
        if step > 0 then at = at - 1 end -- the broken one is out of the list
    end
end

--- Whether the colour look chosen has a strength: Neutral changes nothing, whatever its strength.
---@return boolean
function PhotoModeSystem:hasTableStrength()
    return self.look.table ~= ColorTables.gradeKey(Enums.ColorGrades.Neutral)
end

--- For a frame that shows the tables' previews: they are drawn in it, and a table more is loaded for them. What is
--- wrong with a file of the player's is a note.
---@return Tex2D|nil the previews (`RenderCoreSystem:tablePreviews`), once there are any
function PhotoModeSystem:showTables()
    if not self.active then return nil end
    local broken = ColorTables.loadSome(1)
    if broken then self:showNote(broken.file .. " " .. broken.problem) end
    RenderCoreSystem:getPhotoFx().previews = true
    return RenderCoreSystem:tablePreviews()
end

--- How far what the picture is of is from the camera: the focus, else the ship, game units.
---@private
---@return number
function PhotoModeSystem:reach()
    local focus = RenderCoreSystem:getPhotoFx().focus
    if focus and focus < INFINITY then return focus end
    local subject = self.subject and self.subject:isValid() and self.subject or nil
    return subject and self:distanceTo(subject, self.controller:getPosition()) or 100 * perMetre()
end

--- Puts a lamp where the camera is.
---@param i integer
function PhotoModeSystem:placeLamp(i)
    if not self.active then return end
    PhotoLight.place(i, self.controller:getPosition(), self:reach())
    PhotoLight.lamps[i].on = true
end

--- Switches a lamp on or off. One that has no place yet gets its first (`Config.render.photo.lamps.start`).
---@private
---@param i integer
---@param on boolean
function PhotoModeSystem:switchLamp(i, on)
    local lamp = PhotoLight.lamps[i]
    lamp.on = on and self.active
    if not lamp.on or lamp.pos then return end
    local start, reach = Config.render.photo.lamps.start[i], self:reach()
    local rot, eye = self.controller:getRotation(), self.controller:getPosition()
    local right, up, ahead = rot:getRight(), rot:getUp(), rot:getForward()
    local function along(axis)
        return reach * (start.right * right[axis] + start.up * up[axis] + start.ahead * ahead[axis])
    end
    local x, y, z = along("x"), along("y"), along("z")
    -- As far from the lamp as the focus is
    local fx, fy, fz = reach * ahead.x - x, reach * ahead.y - y, reach * ahead.z - z
    PhotoLight.place(i, Position(eye.x + x, eye.y + y, eye.z + z), math.sqrt(fx * fx + fy * fy + fz * fz))
end

-- The lamps' settings by name: which lamp, and what of it
local LAMP_SETTINGS = {}
for i = 1, #Config.render.photo.lamps.start do
    for suffix, field in pairs({ [""] = "on", Stops = "stops", Kelvin = "kelvin" }) do
        LAMP_SETTINGS["lamp" .. i .. suffix] = { lamp = i, field = field }
    end
end

--- A setting of photo mode, as the panel shows it:
---  fov (degrees, vertical), roll (degrees, right positive), speed (metres per second),
---  time (index into Config.render.photo.timeScales), exposure (stops), dof (boolean),
---  focus (metres, math.huge = infinity), aperture (pixels), look (index into
---  Config.render.looks.order), table (a `ColorTable`'s key), tableStrength, blurShape (index into the
---  shapes), halation, streak, sunTurn and sunHeight (degrees), lamp1 and lamp2 (boolean), lamp1Stops and
---  lamp1Kelvin (and lamp2's),
---  saturation, contrast, temperature, vignette, aberration, glow, splitTone, shadows,
---  midtones (stops), highlights, grain, frame (index into the
---  letterboxes), showShip (boolean).
---@param name string
---@return number|boolean|string
function PhotoModeSystem:get(name)
    local look = self.look or self:defaultLook()
    local fx = RenderCoreSystem:getPhotoFx()
    if name == "fov" then return self.fov
    elseif name == "roll" then return self.controller and math.deg(self.controller:getRoll()) or 0
    elseif name == "speed" then return self.controller and self.controller.moveSpeed / perMetre() or 0
    elseif name == "time" then return self.timeIndex
    elseif name == "exposure" then return look.exposure
    elseif name == "dof" then return look.dof
    elseif name == "focus" then
        if fx.focus >= INFINITY then return math.huge end
        return fx.focus / perMetre()
    elseif name == "aperture" then return look.aperture
    elseif name == "look" then return look.lookIndex
    elseif name == "streak" then
        if look.streak then return look.streak end
        local post = RenderCoreSystem.postSettings
        return post.streak.enable and post.bloom.enable and post.streak.strength or 0
    elseif name == "sunTurn" then return PhotoLight.turn
    elseif name == "sunHeight" then return PhotoLight.height
    elseif LAMP_SETTINGS[name] then
        local at = LAMP_SETTINGS[name]
        return PhotoLight.lamps[at.lamp][at.field]
    elseif name == "frame" then return look.frameIndex
    elseif name == "showShip" then return self.showShip
    elseif name == "photoSpace" then return GameState.render.photoSpace
    end
    return look[name]
end

-- The look's settings that are plain numbers, with their ranges (a function: the config may change)
local LOOK_RANGES = {
    tableStrength = function() return 0, 1 end,
    halation    = function() return 0, 1 end,
    streak      = function() return 0, Config.render.photo.streakMax end,
    saturation  = function() return 0, 2 end,
    contrast    = function() return 0.5, 1.5 end,
    temperature = function() return -1, 1 end,
    vignette    = function() return 0, 1 end,
    aberration  = function() return 0, 1 end,
    grain       = function() return 0, Config.render.photo.grainMax end,
    glow        = function() return 0, Config.render.photo.glowMax end,
    splitTone   = function() return 0, 1 end,
    shadows     = function() local r = Config.render.photo.shadowsRange return -r, r end,
    midtones    = function() local r = Config.render.photo.midtonesRange return -r, r end,
    highlights  = function() local r = Config.render.photo.highlightsRange return -r, r end,
}

--- Changes a setting (see `get` for the names and units); the value is kept to its range.
---@param name string
---@param value number|boolean|string
---@return boolean whether it was taken
function PhotoModeSystem:set(name, value)
    local photo, look = Config.render.photo, self.look or self:defaultLook()
    self.look = look
    local cam = photo.camera
    if name == "fov" then
        self.fov = Math.Clamp(value, cam.fovMin, cam.fovMax)
        if self.active then CameraManager:setFovOverride(self.fov) end
    elseif name == "roll" then
        if self.controller then self.controller:setRoll(math.rad(Math.Clamp(value, -180, 180))) end
    elseif name == "speed" then
        if self.controller then
            self.controller.moveSpeed = Math.Clamp(value, cam.speedMin, cam.speedMax) * perMetre()
        end
    elseif name == "time" then
        self.timeIndex = Math.Clamp(math.floor(value), 1, #photo.timeScales)
        if self.active then self:applyTime() end
    elseif name == "exposure" then
        look.exposure = Math.Clamp(value, -photo.exposureEv, photo.exposureEv)
    elseif name == "dof" then
        look.dof = value and true or false
    elseif name == "focus" then
        local fx = RenderCoreSystem:getPhotoFx()
        if value == math.huge or value >= photo.dof.focusMax then
            fx.focus, self.focusLabel = INFINITY, "infinity"
        else
            local m = math.max(value, photo.dof.focusMin)
            fx.focus, self.focusLabel = m * perMetre(), self:formatDistance(m * perMetre())
        end
    elseif name == "aperture" then
        look.aperture = Math.Clamp(value, 1, photo.dof.apertureMax)
    elseif name == "look" then
        -- The game's look under the photo look: its table, saturation, vignette and the rest start from it
        local order = Config.render.looks.order
        look.lookIndex = Math.Clamp(math.floor(value), 1, #order)
        if self.active then
            Looks.apply(order[look.lookIndex])
            local own = self:defaultLook()
            for _, field in ipairs(LOOK_FIELDS) do look[field] = own[field] end
        end
    elseif name == "table" then
        if not ColorTables.get(value) then
            local broken = ColorTables.drop(value)
            if broken then self:showNote(broken.file .. " " .. broken.problem) end
            return false
        end
        look.table = value
    elseif name == "blurShape" then
        look.blurShape = Math.Clamp(math.floor(value), 1, #photo.dof.shapes)
    elseif name == "sunTurn" then
        PhotoLight.turn = self.active and Math.Clamp(value, -180, 180) or 0
    elseif name == "sunHeight" then
        PhotoLight.height = self.active and Math.Clamp(value, -90, 90) or 0
    elseif LAMP_SETTINGS[name] then
        local at, lamps = LAMP_SETTINGS[name], photo.lamps
        if at.field == "on" then
            self:switchLamp(at.lamp, value and true or false)
        elseif at.field == "stops" then
            PhotoLight.lamps[at.lamp].stops = Math.Clamp(value, -lamps.stops, lamps.stops)
        else
            PhotoLight.lamps[at.lamp].kelvin = Math.Clamp(value, lamps.kelvinMin, lamps.kelvinMax)
        end
    elseif name == "frame" then
        look.frameIndex = Math.Clamp(math.floor(value), 1, #photo.letterboxes)
    elseif name == "showShip" then
        self.showShip = value and true or false
    elseif name == "photoSpace" then
        GameState.render.photoSpace = Math.Clamp(value, photo.space.min, photo.space.max)
    elseif LOOK_RANGES[name] then
        look[name] = Math.Clamp(value, LOOK_RANGES[name]())
    else
        Log.Warn("PhotoModeSystem: no setting '%s'", name)
        return false
    end
    self:applyLook()
    return true
end

--- The distance from `eye` to `entity`'s centre.
---@private
---@param entity Entity
---@param eye Position
---@return number|nil
function PhotoModeSystem:distanceTo(entity, eye)
    local center = self:boundsOf(entity)
    if not center then return nil end
    -- Its centre: a hull doesn't fill its bounding sphere
    return math.max(center:distance(eye), 1e-6)
end

--- An entity's centre and radius: its body's, else its transform's (planets, moons, the star).
---@private
---@param entity Entity
---@return Position|nil center
---@return number radius
function PhotoModeSystem:boundsOf(entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody()
    if body then return body:getPos(), body:getBoundingRadius() end
    local t = entity:get(PhysicsComponents.Transform)
    if t then return t:getPos(), t:getScale() end
    return nil, 0
end

--- Focuses on what is under the cursor (the screen's centre while the mouse looks).
function PhotoModeSystem:pickFocus()
    local eye = self.controller:getPosition()
    if not CursorManager:isVisible() then
        -- The camera's own axis: right even before the frame's view matrix follows a move
        self:focusAlong(eye, self.controller:getRotation():getForward())
        return
    end
    local mp = Input:mouse():position()
    local ray = CameraManager:screenToRay(Vec2f(mp.x, mp.y))
    if ray then self:focusAlong(eye, Vec3f(ray.dirx, ray.diry, ray.dirz)) end
end

--- Focuses on the nearest body the ray from `eye` along `dir` meets, by its
--- bounding sphere, or at infinity when it meets none. Turns depth of field on.
---@param eye Position
---@param dir Vec3f unit
function PhotoModeSystem:focusAlong(eye, dir)
    local fx = RenderCoreSystem:getPhotoFx()

    -- The nearest bounding sphere the ray meets picks the body. A ship's or a
    -- station's sphere stands well clear of its hull, so the focus goes to the
    -- depth of its centre along the ray; a planet's surface is its sphere. A
    -- hidden ship is not in the picture.
    local best, bestName, bestFocus = math.huge, nil, nil
    local function test(entity, center, radius, name, onSurface)
        if entity == self.film.entity or radius <= 0 then return end
        if entity == self.subject and not self.showShip then return end
        local rel = center:relativeTo(eye)
        local oc = Vec3f(-rel.x, -rel.y, -rel.z)
        local t = CameraManager:raySphereIntersect(oc, dir, Vec3f(0, 0, 0), radius)
        if t and t < best then
            local depth = rel.x * dir.x + rel.y * dir.y + rel.z * dir.z
            best, bestName = t, name
            bestFocus = onSurface and t or math.max(t, depth)
        end
    end
    for entity, rb in Registry:iterEntities(PhysicsComponents.RigidBody) do
        local body = rb:getRigidBody()
        if body then test(entity, body:getPos(), body:getBoundingRadius(), "object") end
    end
    for _, comp in ipairs({ CelestialComponents.Planet, CelestialComponents.Moon, CelestialComponents.Star }) do
        for entity in Registry:iterEntities(comp) do
            local t = entity:get(PhysicsComponents.Transform)
            if t then test(entity, t:getPos(), t:getScale(), "body", true) end
        end
    end

    if bestFocus then
        fx.focus = bestFocus
        self.focusLabel = string.format("%s, %s", bestName, self:formatDistance(bestFocus))
    else
        fx.focus = INFINITY
        self.focusLabel = "infinity"
    end
    self:set("dof", true)
end

--- A distance in world units as metres or kilometres.
---@param d number world units
---@return string
function PhotoModeSystem:formatDistance(d)
    local m = d / perMetre()
    if m >= 1e9 then return "far" end
    if m >= 1000 then return string.format("%.1f km", m / 1000) end
    return string.format("%.0f m", m)
end

--- Judges the picture, as the camera stands now, for the running photo commissions.
---@private
---@param path string the file it is saved to, "" without one
---@param file "saving"|"none"|"full" what becomes of the file, for the card
function PhotoModeSystem:judgeShot(path, file)
    local verdict = require("Modules.Missions.Sources.PhotoMissions").judgeShot(path)
    self.verdict, self.verdictFile, self.verdictUntil = verdict, file, Engine:getTime() + VERDICT_SECONDS
    self.aimIn = 0 -- the live check knows of the picture kept at once
    if verdict then Log.Info("PhotoModeSystem: %s", verdict) end
end

--- Takes the picture for the running photo commissions alone: judged and kept like any, without a file.
function PhotoModeSystem:takeContractShot()
    self:judgeShot("", "none")
    if not self.verdict then self:showNote("No photo contract is running") end
end

--- Judges the picture for the running photo commissions and saves the next frame at
--- `Config.render.photo.shotScale` times the window's resolution, while the pictures have room (`PhotoFolder`).
function PhotoModeSystem:takeHiResShot()
    PhotoFolder.refresh()
    if not PhotoFolder.hasRoom() then
        self:judgeShot("", "full")
        self:showNote("Not saved: your pictures fill their " .. PhotoFolder.sizeText(PhotoFolder.limit()))
        return
    end
    local path = PhotoFolder.newPath()
    self:judgeShot(path, "saving")
    local verdict = self.verdict
    RenderCoreSystem:requestHiResShot(path, Config.render.photo.shotScale, function(saved, w, h)
        local there = File.Exists(saved)
        PhotoFolder.refresh()
        self:showNote(there and string.format("Saved %dx%d: %s", w, h, saved) or "Could not save " .. saved)
        -- Unless another picture was taken for a contract meanwhile
        if self.verdict == verdict and self.verdictFile == "saving" then
            self.verdictFile = there and "saved" or "failed"
            self.verdictUntil = Engine:getTime() + VERDICT_SECONDS
        end
    end)
end

---@return string|nil the last shot's verdict for the photo commissions, while it shows
function PhotoModeSystem:currentVerdict()
    if self.verdict and Engine:getTime() < self.verdictUntil then return self.verdict end
    return nil
end

---@param text string
function PhotoModeSystem:showNote(text)
    self.note = text
    self.noteUntil = Engine:getTime() + NOTE_SECONDS
end

---@return string|nil the note to show now (a saved shot's), if any
function PhotoModeSystem:currentNote()
    if self.note and Engine:getTime() < self.noteUntil then return self.note end
    return nil
end

return PhotoModeSystem()
