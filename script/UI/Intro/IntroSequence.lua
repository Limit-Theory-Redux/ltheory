local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local CinematicDirector = require("Modules.Cameras.Systems.CinematicDirector")
local FilmCamera = require("Modules.Cameras.Managers.FilmCamera")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local Bindings = require("States.ApplicationBindings")
local StartupWindow = require("Shared.Tools.StartupWindow")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local IntroCamera = require("UI.Intro.IntroCamera")
local IntroLogo = require("UI.Intro.IntroLogo")
local IntroShip = require("UI.Intro.IntroShip")

-- Seconds of the intro one frame moves at most: a long frame holds it up rather than skipping some of it.
local MAX_DT = 0.1
-- When the sidebar slides in and the mark goes, as shares of the way into the menu.
local SIDEBAR_FROM, SIDEBAR_TO, MARK_GONE = 0.15, 0.85, 0.45

local min, max = math.min, math.max

---0 before `from`, 1 after `to`, smooth between.
local function ease(at, from, to)
    local u = max(0, min(1, (at - from) / (to - from)))
    return u * u * u * (u * (u * 6 - 15) + 10)
end

---The intro before the main menu (doc/script/intro.md), in the menu's own star system: a sunrise over a
---planet, a ship that jumps to it, and the logo drawn round the star, in one shot that ends as the menu's
---first. Its moments and measures are `Config.render.intro`.
---
---`start` puts it on, `update` moves it on every frame before the scene is drawn, `draw` draws the logo
---over the scene. It is "waiting" until the window shows, then "playing"; at the end, or once a key or
---button is pressed, it is "leaving": the menu is there and works, and its camera (`CinematicDirector`)
---goes on from where the intro's was. `stop` ends it at once, for the scene to go.
---@class IntroSequence
---@field phase "off"|"waiting"|"playing"|"leaving"
---@field clock number seconds into the intro
---@overload fun(self: IntroSequence): IntroSequence class internal
---@overload fun(): IntroSequence class external
local IntroSequence = Class("IntroSequence", function(self)
    self.film = FilmCamera("IntroCamera")
    self.phase, self.clock = "off", 0
end)

---@return boolean
function IntroSequence:isActive() return self.phase ~= "off" end

---Whether the intro has the camera.
---@return boolean
function IntroSequence:hasCamera() return self.phase == "waiting" or self.phase == "playing" end

---Starts the intro in the menu's star system. It does nothing where the system has nothing to show it with.
---@param scene { world: Physics, star: Entity|nil, seed: integer }
---@param openMenu fun() shows the main menu
---@return boolean started
function IntroSequence:start(scene, openMenu)
    self:stop()
    local rng = RNG.Create(scene.seed)
    self.logo = self.logo or IntroLogo()
    self.logo:setWindow(Window:width(), Window:height())
    self.camera = IntroCamera.choose(scene.star, self.logo, rng)
    if not self.camera then return false end
    self.ship = IntroShip(scene.world, rng)
    self.openMenu = openMenu
    self.phase, self.clock, self.skipAsked, self.warmed = "waiting", 0, false, false
    self.film:take()
    local fx, look = RenderCoreSystem:getPhotoFx(), Config.render.cinematic.attractLook
    fx.active, fx.grain, fx.vignette, fx.grade = true, look.grain, look.vignette, look.grade
    Input:setCursorVisible(false)
    self:place()
    Log.Info("Intro: on")
    return true
end

---The picture's bars and brightness as they are now, and what they were at the way into the menu's start.
---@private
function IntroSequence:look()
    local cfg, t = Config.render.intro, self.clock
    local window = Window:width() / max(1, Window:height())
    local exposure, letterbox
    if self.phase == "leaving" then
        local u = ease(self.left, 0, self.leaveSeconds)
        exposure = self.exposureFrom + (1 - self.exposureFrom) * u
        letterbox = self.letterboxFrom + (window - self.letterboxFrom) * u
    else
        exposure = self.phase == "waiting" and 0 or ease(t, 0, cfg.at.fadeIn)
            * (1 + (cfg.dim - 1) * ease(t, cfg.at.arcs, cfg.at.letters + 0.3))
        letterbox = max(cfg.letterbox, window)
    end
    self.exposure, self.letterbox = exposure, letterbox
    local fx = RenderCoreSystem:getPhotoFx()
    fx.exposure = exposure
    -- (at the window's own shape there are none)
    fx.letterbox = letterbox > window * 1.001 and letterbox or 0
end

---The space haze: thin while the intro has the camera, then back to the player's setting over `seconds`
---the menu's camera has had it.
---@private
---@param seconds number
function IntroSequence:thinHaze(seconds)
    local cfg = Config.render.intro
    local own = tonumber(GameState.render.spaceHaze) or Config.render.spaceLight.haze
    local back = ease(seconds, 0, cfg.blend)
    RenderCoreSystem.spaceHazeOverride = back < 1 and own + (min(own, cfg.haze) - own) * (1 - back) or nil
    self.hazeFor = back < 1 and seconds or nil
end

---The camera, the ship and the look at this moment.
---@private
function IntroSequence:place()
    local camera = self.camera
    camera:pose(self.clock)
    local e, f = camera.eye, camera.forward
    local transform = self.film.entity:get(PhysicsComponents.Transform)
    transform:setPos(Position(e.x, e.y, e.z))
    transform:setRot(Quat.FromLook(Vec3f(f.x, f.y, f.z), Vec3f(0, 1, 0)))
    CameraManager:setFovOverride(camera.fov)
    self.ship:update(self.clock, camera)
    self:look()
    self:thinHaze(0)
end

---The menu comes in, and its camera goes on from the intro's.
---@private
---@param skipped boolean the logo goes at once instead of moving to its place
function IntroSequence:leave(skipped)
    local cfg, camera = Config.render.intro, self.camera
    local e, f, d = camera.eye, camera.forward, camera.distance
    self.ship:destroy()
    self.film:release()
    CinematicDirector:start(true, {
        eye = { x = e.x, y = e.y, z = e.z },
        look = { x = e.x + f.x * d, y = e.y + f.y * d, z = e.z + f.z * d },
        fov = camera.fov, entity = camera.planet.entity, blend = cfg.blend,
    })
    self.exposureFrom, self.letterboxFrom = self.exposure, self.letterbox
    self.phase, self.skipped, self.left = "leaving", skipped, 0
    self.leaveSeconds = skipped and cfg.skip or cfg.at.done - cfg.at.menu
    MenuStyle.entrance.sidebar, MenuStyle.entrance.logo = skipped and 1 or 0, skipped
    self:look()
    self.openMenu()
    self.menuView = require("UI.HmGui.Pages.MainMenu"):getCurrentView()
    Input:setCursorVisible(true)
    Log.Info("Intro: %s", skipped and "skipped" or "over to the menu")
end

---Whether a key or a button went down since the last call.
---@return boolean
local function pressed()
    return Bindings.All:get() == 1 or Input:isPressed(Bindings.Escape)
end

---Moves the intro on: call once a frame before the scene is drawn.
---@param realDt number wall-clock seconds since the last frame
function IntroSequence:update(realDt)
    if self.hazeFor and not self:hasCamera() then self:thinHaze(self.hazeFor + min(realDt, MAX_DT)) end
    if self.phase == "off" then return end
    self.logo:setWindow(Window:width(), Window:height())
    if self.phase == "waiting" then
        pressed() -- a key held since before is not a skip
        if StartupWindow.isShown() then self.phase = "playing" end
        self:place()
    elseif self.phase == "playing" then
        self.clock = self.clock + min(realDt, MAX_DT)
        -- A press skips on the next frame: the menu that comes then doesn't see it as its own.
        if self.skipAsked then
            self:leave(true)
        elseif self.clock >= Config.render.intro.at.menu then
            self:place()
            self:leave(false)
        else
            self.skipAsked = pressed()
            self:place()
        end
    else
        self.left = self.left + min(realDt, MAX_DT)
        local u = self.left / self.leaveSeconds
        MenuStyle.entrance.sidebar = self.skipped and 1 or ease(u, SIDEBAR_FROM, SIDEBAR_TO)
        self:look()
        -- Whoever opens another screen of the menu meanwhile has it at once.
        local view = require("UI.HmGui.Pages.MainMenu"):getCurrentView()
        if u >= 1 or view ~= self.menuView then self:finish() end
    end
end

---Draws the logo over the scene and the menu, into the current pass.
function IntroSequence:draw()
    if self.phase == "off" then return end
    if not self.warmed then
        self.warmed = true
        self.logo:warm()
    end
    if self.phase == "playing" then
        self.logo:draw(self.clock, 1, 1, 0)
    elseif self.phase == "leaving" then
        local u = self.left / self.leaveSeconds
        if self.skipped then
            self.logo:draw(self.clock, 1 - ease(u, 0, 1), 1, 0)
        else
            self.logo:draw(self.clock, 1, 1 - ease(u, 0, MARK_GONE), ease(u, 0, 1))
        end
    end
end

---Ends the intro where it is, for its scene to go: everything as it is without it.
function IntroSequence:stop()
    if self.hazeFor then self.hazeFor, RenderCoreSystem.spaceHazeOverride = nil, nil end
    self:finish()
end

---The intro is over: the menu as it is without it, but for the haze, which still eases back.
---@private
function IntroSequence:finish()
    if self.phase == "off" then return end
    local hadCamera = self:hasCamera()
    self.phase = "off"
    self.ship:destroy()
    self.film:reset()
    MenuStyle.entrance.sidebar, MenuStyle.entrance.logo = 1, true
    if hadCamera then
        Input:setCursorVisible(true)
    else
        local fx = RenderCoreSystem:getPhotoFx()
        fx.exposure, fx.letterbox = 1, 0
    end
    self.camera, self.ship, self.menuView = nil, nil, nil
end

return IntroSequence()
