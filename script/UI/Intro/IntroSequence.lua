local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local CinematicDirector = require("Modules.Cameras.Systems.CinematicDirector")
local FilmCamera = require("Modules.Cameras.Managers.FilmCamera")
local PhysicsComponents = require("Modules.Physics.Components")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local Bindings = require("States.ApplicationBindings")
local MusicPlayer = require("Shared.Audio.MusicPlayer")
local StartupWindow = require("Shared.Tools.StartupWindow")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local IntroCamera = require("UI.Intro.IntroCamera")
local IntroLogo = require("UI.Intro.IntroLogo")
local IntroPrompt = require("UI.Intro.IntroPrompt")
local IntroShip = require("UI.Intro.IntroShip")

-- Seconds of the intro one frame moves at most: a long frame holds it up rather than skipping some of it.
local MAX_DT = 0.1
-- How much faster or slower the clock runs at most to stay with the music, and by how much for each
-- second that it is off.
local CATCH_UP, CATCH_RATE = 0.25, 1.5
-- When the menu's list comes in and the mark goes, as shares of the way into the menu.
local LIST_FROM, LIST_TO, MARK_GONE = 0.15, 0.85, 0.45

local min, max = math.min, math.max

---0 before `from`, 1 after `to`, smooth between.
local function ease(at, from, to)
    local u = max(0, min(1, (at - from) / (to - from)))
    return u * u * u * (u * (u * 6 - 15) + 10)
end

---The intro before the main menu (doc/script/intro.md), in the menu's own star system: a sunrise over a
---planet, a ship that jumps to it, and the logo drawn round the star, in one shot. Its last picture is the
---splash, the whole logo over the scene, which waits for a press; the menu's first shot then goes on from
---there. Its moments and measures are `Config.render.intro`.
---
---`start` puts it on, `update` moves it on every frame before the scene is drawn, `draw` draws the logo
---over the scene. It is "waiting" until the window shows, then "playing". A key or button during it cuts to
---the splash ("cutting", through black), and the end of it is the splash too. A press there is the way out,
---"leaving": the menu is there and works, and its camera (`CinematicDirector`) goes on from where this one
---was. `stop` ends it at once, for the scene to go.
---@class IntroSequence
---@field phase "off"|"waiting"|"playing"|"cutting"|"splash"|"leaving"
---@field clock number seconds into the intro; it stands still from the splash on
---@field since number seconds in the phase, while cutting, on the splash and leaving
---@overload fun(self: IntroSequence): IntroSequence class internal
---@overload fun(): IntroSequence class external
local IntroSequence = Class("IntroSequence", function(self)
    self.film = FilmCamera("IntroCamera")
    self.prompt = IntroPrompt()
    self.phase, self.clock, self.since = "off", 0, 0
end)

---@return boolean
function IntroSequence:isActive() return self.phase ~= "off" end

---Whether the intro or its splash has the camera.
---@return boolean
function IntroSequence:hasCamera() return self.phase ~= "off" and self.phase ~= "leaving" end

---Starts the intro in the menu's star system. It does nothing where the system has nothing to show it with.
---@param scene { world: Physics, star: Entity|nil, seed: integer }
---@param openMenu fun() shows the main menu
---@param splashOnly boolean|nil only its splash, out of the black
---@return boolean started
function IntroSequence:start(scene, openMenu, splashOnly)
    self:stop()
    local rng = RNG.Create(scene.seed)
    self.logo = self.logo or IntroLogo()
    self.logo:setWindow(Window:width(), Window:height())
    self.camera = IntroCamera.choose(scene.star, self.logo, rng)
    if not self.camera then return false end
    self.ship = not splashOnly and IntroShip(scene.world, rng) or nil
    self.openMenu, self.splashOnly = openMenu, splashOnly == true
    self.phase, self.since, self.pressed, self.warmed = "waiting", 0, false, false
    self.clock, self.fromBlack = splashOnly and Config.render.intro.at.splash or 0, false
    self.film:take()
    local fx, look = RenderCoreSystem:getPhotoFx(), Config.render.cinematic.attractLook
    fx.active, fx.grain, fx.vignette, fx.grade = true, look.grain, look.vignette, look.grade
    Input:setCursorVisible(false)
    self:place()
    Log.Info("Intro: on%s", splashOnly and " (its splash)" or "")
    return true
end

---How much of the logo and of the scene shows in the cut to the splash.
---@private
---@return number share 0 (black) to 1
function IntroSequence:shown()
    local cut = Config.render.intro.cut
    if self.phase == "cutting" then return 1 - ease(self.since, 0, cut.out) end
    if self.phase == "splash" and self.fromBlack then return ease(self.since, 0, cut.back) end
    return 1
end

---The picture's bars and brightness as they are now, and what they were at the way into the menu's start.
---@private
function IntroSequence:look()
    local cfg, t = Config.render.intro, self.clock
    local window = Window:width() / max(1, Window:height())
    local exposure, letterbox
    if self.phase == "leaving" then
        local u = ease(self.since, 0, cfg.leave)
        exposure = self.exposureFrom + (1 - self.exposureFrom) * u
        letterbox = self.letterboxFrom + (window - self.letterboxFrom) * u
    else
        exposure = self.phase == "waiting" and 0 or ease(t, 0, cfg.at.fadeIn) * self:shown()
            * (1 + (cfg.dim - 1) * ease(t, cfg.at.arcs, cfg.at.letters + 0.3))
        letterbox = max(cfg.letterbox, window)
    end
    self.exposure, self.letterbox = exposure, letterbox
    local fx = RenderCoreSystem:getPhotoFx()
    fx.exposure = exposure
    -- (at the window's own shape there are none)
    fx.letterbox = letterbox > window * 1.001 and letterbox or 0
end

---The space haze, thin while the intro has the camera, and the star's god rays, off meanwhile: with no haze
---over them their grain shows on the planet. Both come back over the `seconds` the menu's camera has had it.
---@private
---@param seconds number
function IntroSequence:thinHaze(seconds)
    local cfg = Config.render.intro
    local own = tonumber(GameState.render.spaceHaze) or Config.render.spaceLight.haze
    local back = ease(seconds, 0, cfg.blend)
    -- (by equal factors: that is how the glow comes up evenly)
    RenderCoreSystem.spaceHazeOverride = back < 1 and own > cfg.haze and cfg.haze * (own / cfg.haze) ^ back or nil
    RenderCoreSystem.godRayScale = back < 1 and back * back or nil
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
    if self.ship then self.ship:update(self.clock, camera) end
    self:look()
    self:thinHaze(0)
end

---@private
function IntroSequence:dropShip()
    if self.ship then self.ship:destroy() end
    self.ship = nil
end

---The splash: the whole logo, waiting for a press.
---@private
---@param fromBlack boolean the picture comes out of the black, not on from the intro
function IntroSequence:toSplash(fromBlack)
    self:dropShip()
    self.phase, self.since, self.fromBlack = "splash", 0, fromBlack
    self.clock = Config.render.intro.at.splash
    self:place()
    Log.Info("Intro: at the splash")
end

---The menu comes in, and its camera goes on from the splash's.
---@private
function IntroSequence:leave()
    local cfg, camera = Config.render.intro, self.camera
    local e, f, d = camera.eye, camera.forward, camera.distance
    self.film:release()
    CinematicDirector:start(true, {
        eye = { x = e.x, y = e.y, z = e.z },
        look = { x = e.x + f.x * d, y = e.y + f.y * d, z = e.z + f.z * d },
        fov = camera.fov, entity = camera.planet.entity, blend = cfg.blend,
    })
    self.exposureFrom, self.letterboxFrom = self.exposure, self.letterbox
    self.shownFrom, self.promptFrom = self:shown(), self:promptShown()
    self.promptAt = self.since
    self.phase, self.since = "leaving", 0
    PageKit.entrance.list, PageKit.entrance.logo = 0, false
    self:look()
    self.openMenu()
    require("UI.HmGui.Views.MainMenu.Title"):pass()
    self.menuView = require("UI.HmGui.Pages.MainMenu"):getCurrentView()
    Input:setCursorVisible(true)
    Log.Info("Intro: over to the menu")
end

---How much of the splash's line shows.
---@private
---@return number
function IntroSequence:promptShown()
    local prompt = Config.render.intro.prompt
    if self.phase == "splash" then return ease(self.since, prompt.after, prompt.after + prompt.seconds) end
    if self.phase == "leaving" then return self.promptFrom * (1 - ease(self.since, 0, prompt.gone)) end
    return 0
end

---Starts the menu's music, for its rises to fall on what the intro shows (`Config.render.intro.music`).
---@private
function IntroSequence:startMusic()
    local cfg, theme = Config.render.intro.music, GameState.audio.menuTheme
    self.musicFrom = theme == Config.audio.general.mainMenu and cfg.from or 0
    self.music = MusicPlayer:playFrom(theme, self.musicFrom, cfg.fade * 1000)
end

---How far the clock moves in a frame: as long as the frame took, a little more or less while the intro is
---behind or ahead of the music (a long frame moves the music on by all of it).
---@private
---@param realDt number
---@return number seconds
function IntroSequence:step(realDt)
    local dt = min(realDt, MAX_DT)
    local at = self.music and self.music:getPlayPos()
    if not at then return dt end
    local behind = at - self.musicFrom - (self.clock + dt)
    return dt * (1 + max(-CATCH_UP, min(CATCH_UP, behind * CATCH_RATE)))
end

---Whether a key or a button went down since the last call.
---@return boolean
local function anyPressed()
    return Bindings.All:get() == 1 or Input:isPressed(Bindings.Escape)
end

-- Keys that belong to other programs' shortcuts (another window, a screenshot): they skip nothing, but on
-- the splash, which asks for any key, they count.
local OTHER_KEYS = {
    Button.KeyboardShiftLeft, Button.KeyboardShiftRight, Button.KeyboardControlLeft, Button.KeyboardControlRight,
    Button.KeyboardAltLeft, Button.KeyboardAltRight, Button.KeyboardSuperLeft, Button.KeyboardSuperRight,
    Button.KeyboardCapsLock, Button.KeyboardF1, Button.KeyboardF2, Button.KeyboardF3, Button.KeyboardF4,
    Button.KeyboardF5, Button.KeyboardF6, Button.KeyboardF7, Button.KeyboardF8, Button.KeyboardF9,
    Button.KeyboardF10, Button.KeyboardF11, Button.KeyboardF12,
}

---@return boolean
local function otherPressed()
    for i = 1, #OTHER_KEYS do
        if Input:isPressed(OTHER_KEYS[i]) then return true end
    end
    return false
end

---The intro's part of a frame: on with the clock, up to the splash.
---@private
---@param realDt number
function IntroSequence:play(realDt)
    local at = Config.render.intro.at
    self.clock = self.clock + self:step(realDt)
    local pressed = anyPressed()
    if self.clock >= at.splash or pressed and self.clock >= at.nameDone then
        -- (with all of the logo there it is the splash already, and a press goes on to the menu)
        self:toSplash(false)
        self.pressed = pressed
        return
    end
    if pressed then
        self.phase, self.since = "cutting", 0
        Log.Info("Intro: skipped")
    end
    self:place()
end

---Moves the intro on: call once a frame before the scene is drawn.
---@param realDt number wall-clock seconds since the last frame
function IntroSequence:update(realDt)
    local dt = min(realDt, MAX_DT)
    if self.hazeFor and not self:hasCamera() then self:thinHaze(self.hazeFor + dt) end
    if self.phase == "off" then return end
    self.logo:setWindow(Window:width(), Window:height())
    self.since = self.since + dt
    if self.phase == "waiting" then
        anyPressed() -- a key held since before is not a skip
        self:place()
        if StartupWindow.isShown() then
            self:startMusic()
            if self.splashOnly then self:toSplash(true) else self.phase = "playing" end
        end
    elseif self.phase == "playing" then
        self:play(realDt)
    elseif self.phase == "cutting" then
        anyPressed()
        self.clock = min(self.clock + dt, Config.render.intro.at.splash)
        if self.since >= Config.render.intro.cut.out then self:toSplash(true) else self:place() end
    elseif self.phase == "splash" then
        -- The press goes on the next frame: the menu that comes then doesn't see it as its own.
        if self.pressed then
            self:leave()
        else
            self.pressed = anyPressed() or otherPressed()
            self:place()
        end
    else
        PageKit.entrance.list = ease(self.since / Config.render.intro.leave, LIST_FROM, LIST_TO)
        self:look()
        -- Whoever opens another screen of the menu meanwhile has it at once.
        local view = require("UI.HmGui.Pages.MainMenu"):getCurrentView()
        if self.since >= Config.render.intro.leave or view ~= self.menuView then self:finish() end
    end
end

---Draws the logo, and the splash's line, over the scene and the menu, into the current pass.
function IntroSequence:draw()
    if self.phase == "off" then return end
    if not self.warmed then
        self.warmed = true
        self.logo:warm()
    end
    if self.phase == "waiting" then return end
    local seconds = self.since
    if self.phase == "leaving" then
        local u = self.since / Config.render.intro.leave
        self.logo:draw(self.clock, self.shownFrom + (1 - self.shownFrom) * u, 1 - ease(u, 0, MARK_GONE),
            ease(u, 0, 1))
        seconds = self.promptAt + self.since
    else
        self.logo:draw(self.clock, self:shown(), 1, 0)
    end
    local x, y = self.logo:promptAt(self.letterbox)
    self.prompt:draw(x, y, Window:height(), seconds - Config.render.intro.prompt.after, self:promptShown())
end

---Ends the intro where it is, for its scene to go: everything as it is without it.
function IntroSequence:stop()
    if self.hazeFor then
        self.hazeFor, RenderCoreSystem.spaceHazeOverride, RenderCoreSystem.godRayScale = nil, nil, nil
    end
    self:finish()
end

---The intro is over: the menu as it is without it, but for the haze, which still eases back.
---@private
function IntroSequence:finish()
    if self.phase == "off" then return end
    local hadCamera = self:hasCamera()
    self.phase = "off"
    self:dropShip()
    self.film:reset()
    PageKit.entrance.list, PageKit.entrance.logo = 1, true
    if hadCamera then
        Input:setCursorVisible(true)
    else
        local fx = RenderCoreSystem:getPhotoFx()
        fx.exposure, fx.letterbox = 1, 0
    end
    self.camera, self.menuView, self.music = nil, nil, nil
end

return IntroSequence()
