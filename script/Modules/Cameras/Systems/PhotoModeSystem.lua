local Registry             = require("Core.ECS.Registry")
local CameraManager        = require("Modules.Cameras.Managers.CameraManager")
local CameraEntity         = require("Modules.Cameras.Entities").Camera
local CameraDataComponent  = require("Modules.Cameras.Components.CameraDataComponent")
local FreeCameraController = require("Modules.Cameras.Managers.CameraControllers.FreeCameraController")
local RenderCoreSystem     = require("Modules.Rendering.Systems.RenderCoreSystem")
local PhysicsComponents    = require("Modules.Physics.Components")
local CelestialComponents  = require("Modules.CelestialObjects.Components")
local PhotoActions         = require("Input.ActionBindings.PhotoActions")
local CursorManager        = require("Input.CursorManager")
local ScaleConfig          = require("Config.Gen.UniverseScaleConfig")

local CAMERA_NAME = "PhotoCamera"

-- Vignette strengths to cycle through (nil = the Graphics setting's)
local VIGNETTES = { false, 0.0, 0.45, 0.8 }
local VIGNETTE_NAMES = { "Setting", "Off", "Soft", "Strong" }
-- Grain strengths to cycle through
local GRAINS = { 0, 0.02, 0.045, 0.08 }
local GRAIN_NAMES = { "Off", "Fine", "Medium", "Heavy" }

local EXPOSURE_STEP = 2 ^ (1 / 3) -- a third of a stop
local APERTURE_STEP = 1.25

local PANEL_COLOR = Color(0.02, 0.03, 0.05, 0.72)
local PANEL_BORDER = Color(0.51, 0.92, 1.00, 0.35)
local LABEL_COLOR = Color(0.55, 0.75, 0.85, 1.0)
local VALUE_COLOR = Color(0.92, 0.96, 1.0, 1.0)
local TITLE_COLOR = Color(0.51, 0.92, 1.00, 1.0)
local NOTE_COLOR = Color(1.0, 0.85, 0.4, 1.0)

--- Photo mode: the sim paused, the HUD hidden, a free-fly camera with roll and
--- a field of view of its own, and the post chain's photo look (RenderCoreSystem's
--- `photoFx`): exposure, depth of field with a focus picked on screen, vignette,
--- film grain, letterbox and a colour grade. Enter saves a hi-res screenshot.
---
--- The game state calls `toggle` on its key, then `handleInput` and `drawPanel`
--- each frame while `isActive`, in place of the flight's input and HUD.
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
    ---@type Entity|nil
    self.camera = nil
    ---@type FreeCameraController|nil
    self.controller = nil
    ---@type string|nil the camera that was active before photo mode
    self.previousCamera = nil
    self.wasPaused = false
    self.panelShown = true
    self.fov = Config.render.camera.fov
    self.gradeIndex = 1
    self.vignetteIndex = 1
    self.grainIndex = 1
    self.letterboxIndex = 1
    self.focusLabel = nil
    self.note = nil
    self.noteUntil = 0
    self.font = nil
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

--- Opens photo mode where the active camera is.
---@param subject Entity|nil
function PhotoModeSystem:enter(subject)
    if self.active then return end
    local eye = CameraManager:getEye()
    local rot = CameraManager:getViewRot()
    self.previousCamera = CameraManager:getActiveCameraName()

    self:ensureCamera()
    self.controller:place(eye, rot)

    -- The subject sets the first focus and how fast the camera flies: a ship
    -- framed at a few hull lengths wants a slow camera, a planet a fast one.
    local focus = subject and self:distanceTo(subject, eye) or nil
    local cfg = Config.render.photo.camera
    local scale = focus or 1
    self.controller.moveSpeed = math.max(scale * cfg.speedPerDistance, 1e-4)

    CameraManager:setActiveCamera(CAMERA_NAME)
    self.fov = CameraManager:getFov()
    CameraManager:setFovOverride(self.fov)
    CameraManager:setSteady(true)

    self.wasPaused = GameState.paused
    GameState:Pause()
    CursorManager:free()

    local fx = RenderCoreSystem:getPhotoFx()
    fx.active = true
    fx.exposure = 1.0
    fx.focus = focus or fx.focus
    fx.aperture = Config.render.photo.dof.aperture
    fx.maxBlur = Config.render.photo.dof.maxBlur
    self:applyLook()
    self.focusLabel = subject and "subject" or nil
    self.subject = subject

    self.active = true
    self.panelShown = true
    Log.Info("PhotoModeSystem: on")
end

--- Closes photo mode: back to the camera, the field of view and the sim as they were.
function PhotoModeSystem:exit()
    if not self.active then return end
    self.active = false
    local fx = RenderCoreSystem:getPhotoFx()
    fx.active = false
    fx.dof = false
    CameraManager:setFovOverride(nil)
    CameraManager:setSteady(false)
    if self.previousCamera and CameraManager:hasCamera(self.previousCamera) then
        CameraManager:setActiveCamera(self.previousCamera)
    end
    if not self.wasPaused then GameState:Unpause() end
    Log.Info("PhotoModeSystem: off")
end

---@private
function PhotoModeSystem:ensureCamera()
    if self.camera and Registry:hasEntity(self.camera) then return end
    local cfg = Config.render.photo.camera
    self.camera = CameraEntity()
    self.controller = FreeCameraController(self.camera, {
        moveSpeed        = 1,
        fastMultiplier   = cfg.fastMultiplier,
        slowMultiplier   = cfg.slowMultiplier,
        rollSpeed        = cfg.rollSpeed,
        mouseSensitivity = cfg.mouseSensitivity,
        wallClock        = true,
    })
    self.camera:get(CameraDataComponent):setController(self.controller)
    CameraManager:registerCamera(CAMERA_NAME, self.camera)
end

--- Forgets the camera (its entity goes with the scene): the next photo mode makes a new one.
function PhotoModeSystem:reset()
    if self.active then self:exit() end
    if self.camera then
        if CameraManager:hasCamera(CAMERA_NAME) then CameraManager:unregisterCamera(CAMERA_NAME) end
        if Registry:hasEntity(self.camera) then Registry:destroyEntity(self.camera) end
    end
    self.camera, self.controller = nil, nil
end

--- The look's cycling settings onto `photoFx`.
---@private
function PhotoModeSystem:applyLook()
    local fx = RenderCoreSystem:getPhotoFx()
    local photo = Config.render.photo
    local grade = photo.grades[self.gradeIndex]
    fx.grade = grade ~= "Setting" and grade or nil
    local vignette = VIGNETTES[self.vignetteIndex]
    fx.vignette = vignette or nil
    fx.grain = GRAINS[self.grainIndex]
    fx.letterbox = photo.letterboxes[self.letterboxIndex]
end

---@param list table
---@param i integer
---@return integer
local function nextIndex(list, i)
    return i % #list + 1
end

-- The keys that do one thing per press, in the order they are read
local PRESS_ACTIONS = {
    "DepthOfField", "FocusPick", "Grade", "Vignette", "Grain", "Letterbox", "Reset", "HidePanel", "HiResShot",
}

--- Photo mode's keys; the camera's own (CameraActions) run in its controller.
---@param realDt number wall-clock seconds since the last frame
function PhotoModeSystem:handleInput(realDt)
    if not self.active then return end
    for _, action in pairs(PhotoActions) do action:update(realDt) end

    -- The wheel changes the lens: narrower (in) or wider (out)
    local wheel = PhotoActions.Fov:get()
    if math.abs(wheel) > 0.01 then self:zoom(wheel) end
    if PhotoActions.Exposure:isPressed() then
        self:act(PhotoActions.Exposure:get() > 0 and "ExposureUp" or "ExposureDown")
    end
    if PhotoActions.Aperture:isPressed() then
        self:act(PhotoActions.Aperture:get() > 0 and "ApertureUp" or "ApertureDown")
    end
    for _, name in ipairs(PRESS_ACTIONS) do
        if PhotoActions[name]:isPressed() then self:act(name) end
    end
end

--- Narrows (positive notches) or widens the lens.
---@param notches number
function PhotoModeSystem:zoom(notches)
    local cfg = Config.render.photo.camera
    self.fov = Math.Clamp(self.fov - notches * cfg.fovStep, cfg.fovMin, cfg.fovMax)
    CameraManager:setFovOverride(self.fov)
end

--- Does what one press of a photo mode key does: `name` is a PhotoActions
--- name, or ExposureUp/Down, ApertureUp/Down for the paired keys. Scripted
--- runs (LTHEORY_PHOTO) call it with the same names.
---@param name string
function PhotoModeSystem:act(name)
    if not self.active then return end
    local fx = RenderCoreSystem:getPhotoFx()
    local photo = Config.render.photo
    if name == "ExposureUp" or name == "ExposureDown" then
        local dir = name == "ExposureUp" and 1 or -1
        fx.exposure = Math.Clamp(fx.exposure * EXPOSURE_STEP ^ dir, 1 / 16, 16)
    elseif name == "ApertureUp" or name == "ApertureDown" then
        local dir = name == "ApertureUp" and 1 or -1
        fx.aperture = Math.Clamp(fx.aperture * APERTURE_STEP ^ dir, 1, photo.dof.apertureMax)
        fx.maxBlur = math.max(photo.dof.maxBlur, fx.aperture * 1.5)
        fx.dof = true
    elseif name == "DepthOfField" then
        fx.dof = not fx.dof
    elseif name == "FocusPick" then
        self:pickFocus()
    elseif name == "FocusCenter" then
        self:pickFocus(true)
    elseif name == "Grade" then
        self.gradeIndex = nextIndex(photo.grades, self.gradeIndex)
    elseif name == "Vignette" then
        self.vignetteIndex = nextIndex(VIGNETTES, self.vignetteIndex)
    elseif name == "Grain" then
        self.grainIndex = nextIndex(GRAINS, self.grainIndex)
    elseif name == "Letterbox" then
        self.letterboxIndex = nextIndex(photo.letterboxes, self.letterboxIndex)
    elseif name == "Reset" then
        self.controller:level()
        self.fov = Config.render.camera.fov
        CameraManager:setFovOverride(self.fov)
    elseif name == "HidePanel" then
        self.panelShown = not self.panelShown
    elseif name == "HiResShot" then
        if not RenderCoreSystem:isHiResShotPending() then self:takeHiResShot() end
    elseif name == "ZoomIn" or name == "ZoomOut" then
        self:zoom(name == "ZoomIn" and 4 or -4)
    elseif name:match("^Orbit:") then
        local yaw, pitch, dolly = name:match("^Orbit:([%-%d%.]+);?([%-%d%.]*);?([%d%.]*)$")
        self:orbitSubject(tonumber(yaw) or 0, tonumber(pitch) or 0, tonumber(dolly) or 1)
    else
        Log.Warn("PhotoModeSystem: no action '%s'", name)
    end
    self:applyLook()
end

--- Swings the camera round the subject photo mode opened on: `yaw` degrees
--- about the world's up, `pitch` degrees up or down, and `dolly` times as far
--- from it; then looks at it. For scripted runs (`act("Orbit:<yaw>;<pitch>;<dolly>")`).
---@param yaw number
---@param pitch number
---@param dolly number
function PhotoModeSystem:orbitSubject(yaw, pitch, dolly)
    if not (self.subject and Registry:hasEntity(self.subject)) then return end
    local center = self:boundsOf(self.subject)
    if not center then return end
    local eye = self.controller:getPosition()
    local v = { x = eye.x - center.x, y = eye.y - center.y, z = eye.z - center.z }
    -- Rodrigues: `v` turned by `angle` about the unit `axis`
    local function turn(a, axis, angle)
        local c, s = math.cos(angle), math.sin(angle)
        local d = a.x * axis.x + a.y * axis.y + a.z * axis.z
        local cx = axis.y * a.z - axis.z * a.y
        local cy = axis.z * a.x - axis.x * a.z
        local cz = axis.x * a.y - axis.y * a.x
        return {
            x = a.x * c + cx * s + axis.x * d * (1 - c),
            y = a.y * c + cy * s + axis.y * d * (1 - c),
            z = a.z * c + cz * s + axis.z * d * (1 - c),
        }
    end
    v = turn(v, { x = 0, y = 1, z = 0 }, math.rad(yaw))
    -- Pitch about the horizontal axis across the line of sight
    local rx, rz = -v.z, v.x
    local rl = math.sqrt(rx * rx + rz * rz)
    if rl > 1e-12 and pitch ~= 0 then v = turn(v, { x = rx / rl, y = 0, z = rz / rl }, math.rad(pitch)) end
    v = { x = v.x * dolly, y = v.y * dolly, z = v.z * dolly }
    local len = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    if len < 1e-12 then return end
    local pos = Position(center.x + v.x, center.y + v.y, center.z + v.z)
    local rot = Quat.FromLook(Vec3f(-v.x / len, -v.y / len, -v.z / len), Vec3f(0, 1, 0))
    self.controller:place(pos, rot)
end

--- The distance from `eye` to `entity`'s centre.
---@private
---@param entity Entity
---@param eye Position
---@return number|nil
function PhotoModeSystem:distanceTo(entity, eye)
    local center, radius = self:boundsOf(entity)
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

--- Focuses on what is under the cursor (the screen's centre while the mouse
--- looks): the nearest body the ray through it meets, by its bounding sphere,
--- or infinity when it meets none.
---@param center boolean|nil through the view's centre, whatever the cursor (FocusCenter, scripted runs)
function PhotoModeSystem:pickFocus(center)
    local fx = RenderCoreSystem:getPhotoFx()
    local eye = self.controller:getPosition()
    local dir
    if center or not CursorManager:isVisible() then
        -- The camera's own axis: right even before the frame's view matrix follows a move
        dir = self.controller:getRotation():getForward()
    else
        local mp = Input:mouse():position()
        local ray = CameraManager:screenToRay(Vec2f(mp.x, mp.y))
        if not ray then return end
        dir = Vec3f(ray.dirx, ray.diry, ray.dirz)
    end

    -- The nearest bounding sphere the ray meets picks the body. A ship's or a
    -- station's sphere stands well clear of its hull, so the focus goes to the
    -- depth of its centre along the ray; a planet's surface is its sphere.
    local best, bestName, bestFocus = math.huge, nil, nil
    local function test(entity, center, radius, name, onSurface)
        if entity == self.camera or radius <= 0 then return end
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

    fx.dof = true
    if bestFocus then
        fx.focus = bestFocus
        self.focusLabel = string.format("%s, %s", bestName, self:formatDistance(bestFocus))
    else
        fx.focus = 1e12
        self.focusLabel = "infinity"
    end
end

---@private
---@param d number world units
---@return string
function PhotoModeSystem:formatDistance(d)
    local m = d / ScaleConfig:toGameUnits(1, "starSystem")
    if m >= 1e9 then return "far" end
    if m >= 1000 then return string.format("%.1f km", m / 1000) end
    return string.format("%.0f m", m)
end

--- Saves the next frame at `Config.render.photo.shotScale` times the window's resolution.
function PhotoModeSystem:takeHiResShot()
    local dir = Config.render.photo.shotDir
    Directory.Create(dir)
    local t = Time.GetLocal()
    local stamp = string.format("%04d-%02d-%02d %02d-%02d-%02d",
        t.year, t.month, t.dayOfMonth, t.hour, t.minute, t.second)
    local path = string.format("%sphoto %s.png", dir, stamp)
    local n = 1
    while File.Exists(path) do
        n = n + 1
        path = string.format("%sphoto %s (%d).png", dir, stamp, n)
    end
    RenderCoreSystem:requestHiResShot(path, Config.render.photo.shotScale, function(saved, w, h)
        self:showNote(string.format("Saved %dx%d: %s", w, h, saved))
    end)
end

---@param text string
function PhotoModeSystem:showNote(text)
    self.note = text
    self.noteUntil = Engine:getTime() + 4
end

--- The controls and the current look, in a panel at the top left (Z hides it).
function PhotoModeSystem:drawPanel()
    if not self.active then return end
    if not self.font then
        self.font = Font.Load('Exo2Medium', 15)
        self.lineH = math.floor(self.font:getLineHeight()) + 2
    end
    local now = Engine:getTime()
    local note = self.note and now < self.noteUntil and self.note or nil
    if not self.panelShown then
        if note then self.font:draw(note, 16, Window:height() - 16, NOTE_COLOR) end
        return
    end

    local fx = RenderCoreSystem:getPhotoFx()
    local photo = Config.render.photo
    local letterbox = photo.letterboxes[self.letterboxIndex]
    local rows = {
        { "PHOTO MODE", nil },
        { "Exposure  1 / 2", string.format("%+.1f EV", math.log(fx.exposure) / math.log(2)) },
        { "Lens  wheel", string.format("%.0f\194\176", self.fov) },
        { "Depth of field  G", fx.dof and "on" or "off" },
        { "Focus  F / middle mouse", self.focusLabel or "-" },
        { "Aperture  3 / 4", string.format("%.1f px", fx.aperture) },
        { "Grade  C", photo.grades[self.gradeIndex] },
        { "Vignette  X", VIGNETTE_NAMES[self.vignetteIndex] },
        { "Grain  N", GRAIN_NAMES[self.grainIndex] },
        { "Letterbox  L", letterbox > 0 and string.format("%.2f : 1", letterbox) or "off" },
        { "Level roll, reset lens  R", nil },
        { "Hi-res shot  Enter", string.format("x%d", photo.shotScale) },
        { "Fly  WASD, Space, Ctrl, Q / E roll", nil },
        { "Look  right mouse     Hide  Z     Leave  O", nil },
    }
    local pad, w = 12, 360
    local h = #rows * self.lineH + pad * 2 + (note and self.lineH or 0)
    local x0, y0 = 16, 16
    Imm.Rect(x0, y0, w, h, PANEL_COLOR)
    Imm.Border(1, x0, y0, w, h, PANEL_BORDER)
    local y = y0 + pad + math.floor(self.lineH * 0.75)
    for i, row in ipairs(rows) do
        local label, value = row[1], row[2]
        self.font:draw(label, x0 + pad, y, i == 1 and TITLE_COLOR or LABEL_COLOR)
        if value then
            local vw = self.font:getSize2(value).x
            self.font:draw(value, x0 + w - pad - vw, y, VALUE_COLOR)
        end
        y = y + self.lineH
    end
    if note then self.font:draw(note, x0 + pad, y, NOTE_COLOR) end
end

return PhotoModeSystem()
