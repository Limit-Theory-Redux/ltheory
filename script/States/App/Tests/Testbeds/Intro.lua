-- Intro testbed: plays the intro (doc/script/intro.md) in the game's own main menu, always in the same star
-- system, and saves a picture at fixed moments of it. It checks that the star and the planet stand where
-- the logo's mark needs them, that the splash waits for a press, that the menu's camera goes on from there
-- without a jump, that the menu is as it should be afterwards, and that a click and a key skip to the splash
-- at several moments without reaching the menu. It then looks at the splash alone, and at further star
-- systems and window shapes at a few moments each. Logs each failed check and the frame times, and ends with
-- a failure exit code.
--
--   ./target/release/ltr Testbeds/Intro
--
-- It is heard as well: it checks that the menu's music plays from the first picture and that the picture
-- stays with it, also in a run that is otherwise mute (LTHEORY_MUTE, LTHEORY_BACKGROUND).
--
-- Environment (all optional):
--   LTHEORY_INTRO_SHOTS  the folder for the pictures (default: the working folder)
--   LTHEORY_INTRO_SEED   the star system's seed (default 3)
--   LTHEORY_INTRO_SEEDS  the further systems, "4,5,6,7,8" ("" for none)
--   LTHEORY_INTRO_SIZES  the further window sizes, "1280x800,1720x720" ("" for none)
--   LTHEORY_INTRO_FILM   a folder: only plays the intro and saves every frame there, 30 a second of film
--                        however long each takes (without sound)

local Game              = require('States.App.LTheoryRedux')
local CameraManager     = require('Modules.Cameras.Managers.CameraManager')
local CameraEntity      = require('Modules.Cameras.Entities').Camera
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local RenderCoreSystem  = require('Modules.Rendering.Systems.RenderCoreSystem')
local IntroSequence     = require('UI.Intro.IntroSequence')
local MusicPlayer       = require('Shared.Audio.MusicPlayer')
local PageKit           = require('UI.HmGui.Components.MainMenu.Pages.PageKit')
local UIPageMainMenu    = require('UI.HmGui.Pages.MainMenu')

---@class IntroTestbed: LimitTheoryRedux
local IntroTest = Subclass("IntroTestbed", Game)

local SHOTS = os.getenv('LTHEORY_INTRO_SHOTS') or '.'
local FILM = os.getenv('LTHEORY_INTRO_FILM')
local FILM_STEP = 1 / 30
-- Seconds the film shows of the splash before its press, and of the menu's camera after it.
local FILM_SPLASH = 4
local FILM_AFTER = 8
local MOMENTS = { 0.9, 3.5, 6.2, 7.4, 8.6, 10.6, 11.0, 11.8, 12.3, 12.5, 12.7, 13.2, 13.8, 14.45, 15.1, 15.8, 16.6,
    17.4 }
-- The moments of the further systems and window shapes.
local LOOKS = { 0.9, 6.7, 8.0, 10.3, 14.0, 17.5 }
-- Frames a look is held before its picture (the textures and the effects settle).
local SETTLE = 12
-- ..and before the first, in which the haze of the menu before it goes.
local FIRST_SETTLE = 90
-- How long the first look waits for the ship's hull, seconds.
local SHIP_WAIT = 30
-- How far off its place on the screen the star or the planet may be, pixels.
local OFF = 4

IntroTest.introForced = true
IntroTest.fixedMenuSeed = tonumber(os.getenv('LTHEORY_INTRO_SEED')) or 3

-- The test's keyboard and mouse: a tapped button reads as down for one frame, and the rest as let go.
local tapped = {}
local RealInput = Input
local FakeInput = setmetatable({}, { __index = function(_, k)
    local v = RealInput[k]
    if type(v) == 'function' or type(v) == 'cdata' then return function(_, ...) return v(RealInput, ...) end end
    return v
end })
function FakeInput:getValue(button) return tapped[button] and 1 or 0 end
function FakeInput:isDown(button) return tapped[button] == true end
function FakeInput:isPressed(button) return tapped[button] == true end

-- The sound as the player has it, before a mute run turns it off; a film's frames are too slow for it.
local loadMusic = MusicPlayer.loadMusic
function MusicPlayer:loadMusic()
    if not FILM then GameState.audio.soundEnabled, GameState.audio.masterVolume = true, 1 end
    loadMusic(self)
end

---@param data EventData
function IntroTest:onInput(data)
    -- A film's frames are all as long as each other, whatever saving them takes.
    if FILM then self.lastInputTime = Engine:getTime() - FILM_STEP end
    if self.holdAt and IntroSequence.phase == "playing" then IntroSequence.clock = self.holdAt end
    Input = FakeInput
    local ok, err = pcall(Game.onInput, self, data)
    Input = RealInput
    tapped = {}
    if not ok then error(err, 0) end
end

---@param data EventData
function IntroTest:onPreRender(data)
    if FILM then
        -- The effects run on the bus's clock: slowed by as much as the frames are long.
        local now = Engine:getTime()
        local took = self.filmedAt and now - self.filmedAt or FILM_STEP
        self.filmedAt = now
        GameState.timeScale = math.min(1, FILM_STEP / math.max(took, 1e-3))
    end
    Game.onPreRender(self, data)
end

function IntroTest:check(ok, what, ...)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    local text = string.format(what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("Intro: ok - %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("Intro: FAILED - %s", text)
    end
end

function IntroTest:shot(name)
    self:captureSave(string.format("%s/%s.png", SHOTS, name))
end

---Where a body shows on the screen, pixels.
---@return number x, number y, boolean ahead
local function onScreen(b)
    local eye, w, h = CameraManager:getEye(), Window:width(), Window:height()
    local x, y, along = CameraManager:projectDirection({ x = b.x - eye.x, y = b.y - eye.y, z = b.z - eye.z }, w / h)
    return (x + 1) * 0.5 * w, (1 - y) * 0.5 * h, along > 0
end

local function viewName()
    local view = UIPageMainMenu:getCurrentView()
    return view and view.name
end

---The star in the mark's middle and the planet behind its large body, as they are drawn now.
function IntroTest:checkPlaces(what)
    local camera, logo = IntroSequence.camera, IntroSequence.logo
    local mark = logo.logo.mark
    local mx, my, scale = logo:markAt(IntroSequence.clock)
    local sx, sy = onScreen(camera.star)
    local px, py = onScreen(camera.planet)
    local bx, by = mx + (mark.large[1] - mark.x) * scale, my + (mark.large[2] - mark.y) * scale
    self:check(math.abs(sx - mx) < OFF and math.abs(sy - my) < OFF,
        "%s: the star is in the mark's middle (%.1f, %.1f of %.1f, %.1f)", what, sx, sy, mx, my)
    self:check(math.abs(px - bx) < OFF and math.abs(py - by) < OFF,
        "%s: the planet is behind the large body (%.1f, %.1f of %.1f, %.1f)", what, px, py, bx, by)
end

---The menu as it is without an intro before it.
function IntroTest:checkMenu(what)
    local fx = RenderCoreSystem:getPhotoFx()
    self:check(not IntroSequence:isActive(), "%s: the intro is over", what)
    self:check(viewName() == "Main", "%s: the main screen shows (%s)", what, tostring(viewName()))
    self:check(CinematicDirector:isActive() and CameraManager:getActiveCameraName() == "CinematicCamera",
        "%s: the menu's camera films (%s)", what, tostring(CameraManager:getActiveCameraName()))
    self:check(fx.exposure == 1 and fx.letterbox == 0,
        "%s: the picture is as bright as the menu's, without bars", what)
    self:check(PageKit.entrance.list == 1 and PageKit.entrance.logo,
        "%s: the list is in, with the name over it", what)
    self:check(not CameraManager:hasCamera("IntroCamera"), "%s: the intro's camera is gone", what)
end

---Plays the intro, or its splash alone, again in the scene as it is.
---@param splashOnly boolean|nil
function IntroTest:replay(splashOnly)
    CinematicDirector:stop()
    local started = IntroSequence:start({ world = self.world, star = self.starEntity, seed = self.menuSeed },
        function() UIPageMainMenu:setView("Main") end, splashOnly)
    self:check(started, "the intro plays in system %s", tostring(self.menuSeed))
    if started then UIPageMainMenu:setView("Intro") end
    return started
end

---The whole intro once, a picture at each moment.
function IntroTest:play(frame)
    while IntroSequence.phase == "waiting" do frame() end
    local next, times, last = 1, {}, Engine:getTime()
    local musicAt, apart, atEnd, builtAt = nil, 0, nil, nil
    while IntroSequence.phase == "playing" do
        local clock = IntroSequence.clock
        local now = Engine:getTime()
        times[#times + 1], last = { ms = (now - last) * 1000, at = clock }, now
        local music = IntroSequence.music
        if music then
            local heard = music:getPlayPos()
            if heard then
                musicAt = musicAt or clock
                -- (its place in the track is known some frames after it starts there)
                if clock > 1 then apart = math.max(apart, math.abs(heard - IntroSequence.musicFrom - clock)) end
                atEnd = math.abs(heard - IntroSequence.musicFrom - clock)
            end
        end
        if IntroSequence.ship and IntroSequence.ship.handle then builtAt = builtAt or clock end
        if MOMENTS[next] and clock >= MOMENTS[next] then
            self:shot(string.format("play-%05.2f", MOMENTS[next]))
            if clock >= Config.render.intro.at.rest then
                self:checkPlaces(string.format("%.2f s", clock))
            end
            while MOMENTS[next] and clock >= MOMENTS[next] do next = next + 1 end
            last = Engine:getTime() -- (the picture's own time is not the intro's)
        end
        frame()
    end
    table.sort(times, function(a, b) return a.ms < b.ms end)
    local n = #times
    Log.Info("Intro: %d frames, ms: median %.1f, 99%% %.1f", n, times[math.ceil(n / 2)].ms,
        times[math.ceil(n * 0.99)].ms)
    for i = n, math.max(1, n - 11), -1 do Log.Info("Intro: a frame of %.1f ms at %.2f s", times[i].ms, times[i].at) end
    self:check(builtAt ~= nil and builtAt < Config.render.intro.at.ship, "the ship was ready in time (%s s)",
        builtAt and string.format("%.1f", builtAt) or "never")
    self:check(musicAt ~= nil and musicAt < 0.5, "the music plays from the start (%s s)",
        musicAt and string.format("%.2f", musicAt) or "never")
    self:check(musicAt ~= nil and atEnd < 0.1, "the picture is with the music (%.2f s apart at most, %.2f at the end)",
        apart, atEnd or -1)
    self:check(MusicPlayer.currentlyPlaying ~= nil and MusicPlayer.currentlyPlaying:IsPlaying() == true,
        "the music goes on in the menu")
    self:splash(frame, "the splash", "splash")
    for _, after in ipairs({ 1, 4, 9 }) do
        local from = Engine:getTime()
        while Engine:getTime() - from < after - (self.after or 0) do frame() end
        self.after = after
        self:shot(string.format("play-after-%d", after))
    end
    self:check(RenderCoreSystem.spaceHazeOverride == nil, "the haze is the player's own again")
end

---Waits `seconds`.
local function wait(frame, seconds)
    local from = Engine:getTime()
    while Engine:getTime() - from < seconds do frame() end
end

---The splash: it waits, and a press goes on to the menu.
---@param button Button|nil Space by default
function IntroTest:splash(frame, what, name, button)
    self:check(IntroSequence.phase == "splash", "%s: it is there (%s)", what, IntroSequence.phase)
    wait(frame, 2.5)
    self:check(IntroSequence.phase == "splash" and viewName() == "Intro", "%s: it waits for a press (%s, %s)", what,
        IntroSequence.phase, tostring(viewName()))
    if IntroSequence.phase ~= "splash" then return end
    self:shot(name)
    self:checkPlaces(what)
    -- How far the planet's picture moves from the splash's last frame to the menu's first.
    local planet = IntroSequence.camera.planet
    local x0, y0 = onScreen(planet)
    tapped[button or Button.KeyboardSpace] = true
    local frames = 0
    while IntroSequence.phase == "splash" and frames < 10 do
        frame()
        frames = frames + 1
    end
    local x, y = onScreen(planet)
    local moved = math.sqrt((x - x0) ^ 2 + (y - y0) ^ 2)
    self:check(IntroSequence.phase == "leaving" and viewName() == "Main", "%s: a press goes on to the menu (%s, %s)",
        what, IntroSequence.phase, tostring(viewName()))
    self:check(moved < OFF, "%s: the menu's camera goes on without a jump (%.1f px)", what, moved)
    for _, share in ipairs({ 0.35, 0.7 }) do
        local seconds = share * Config.render.intro.leave
        while IntroSequence.phase == "leaving" and IntroSequence.since < seconds do frame() end
        self:shot(string.format("%s-out-%d", name, share * 100))
    end
    local from = Engine:getTime()
    while IntroSequence:isActive() and Engine:getTime() - from < 5 do frame() end
    self:checkMenu(what)
end

---How long the frames take as the menu takes over from the splash, without pictures between them.
function IntroTest:timeHandover(frame)
    if not self:replay(true) then return end
    while IntroSequence.phase == "waiting" do frame() end
    wait(frame, 2.5)
    tapped[Button.KeyboardSpace] = true
    local times, from = {}, Engine:getTime()
    local last = from
    while last - from < 4 do
        frame()
        local now = Engine:getTime()
        times[#times + 1], last = { ms = (now - last) * 1000, at = now - from }, now
    end
    table.sort(times, function(a, b) return a.ms < b.ms end)
    local n = #times
    Log.Info("Intro: the menu takes over: %d frames, ms: median %.1f, longest %.1f at %.2f s, then %.1f at %.2f s", n,
        times[math.ceil(n / 2)].ms, times[n].ms, times[n].at, times[n - 1].ms, times[n - 1].at)
end

---Skips it at a moment, by a button.
function IntroTest:skipAt(frame, at, button, name)
    if not self:replay() then return end
    while IntroSequence.phase == "waiting" do frame() end
    IntroSequence.clock = at
    for _ = 1, 5 do frame() end
    tapped[button] = true
    for _ = 1, 3 do frame() end
    local what = string.format("skipped at %.1f s by %s", at, name)
    self:check(IntroSequence.phase == "cutting" or IntroSequence.phase == "splash", "%s: it stops at once (%s)", what,
        IntroSequence.phase)
    self:check(viewName() == "Intro", "%s: the press opens nothing (%s)", what, tostring(viewName()))
    wait(frame, 0.5)
    self:splash(frame, what, string.format("skip-%04.1f", at), button)
end

---The small ship flies when the picked one's hull is not made in time.
function IntroTest:understudy(frame)
    if not self:replay() then return end
    local ship = IntroSequence.ship
    ship.design = { name = "ship that is never ready" }
    local from = Engine:getTime()
    while ship.stage == "making" and Engine:getTime() - from < SHIP_WAIT do frame() end
    self:check(ship.handle ~= nil and ship.flown == ship.understudy, "a %s flies for a %s",
        ship.understudy and ship.understudy.name or "?", ship.design.name)
end

---Pictures of the intro held at a few moments.
function IntroTest:looks(frame, name)
    while IntroSequence.phase == "waiting" do frame() end
    self.holdAt = LOOKS[1]
    local from = Engine:getTime()
    while IntroSequence.ship.stage == "making" and Engine:getTime() - from < SHIP_WAIT do frame() end
    self:check(IntroSequence.ship.handle ~= nil, "%s: its ship is a %s, ready after %.1f s", name,
        IntroSequence.ship.design.name, Engine:getTime() - from)
    for i, at in ipairs(LOOKS) do
        self.holdAt = at
        for _ = 1, i == 1 and FIRST_SETTLE or SETTLE do frame() end
        self:shot(string.format("%s-%05.2f", name, at))
        if at >= Config.render.intro.at.rest then self:checkPlaces(name .. string.format(" at %.1f s", at)) end
    end
    self.holdAt = nil
    IntroSequence:stop()
    CinematicDirector:start(true)
    UIPageMainMenu:setView("Main")
end

function IntroTest:run(frame)
    self:check(IntroSequence:isActive(), "the intro starts with the menu")
    self:check(viewName() == "Intro", "nothing of the menu shows with it (%s)", tostring(viewName()))
    self:play(frame)
    self:skipAt(frame, 2, Button.KeyboardEscape, "Escape")
    self:skipAt(frame, 11.8, Button.MouseLeft, "a click")
    self:skipAt(frame, 14, Button.GamepadSouth, "the gamepad's A")
    self:understudy(frame)
    if self:replay(true) then
        while IntroSequence.phase == "waiting" do frame() end
        self:splash(frame, "the splash alone", "splash-alone")
    end
    self:timeHandover(frame)

    local w, h = Window:width(), Window:height()
    for size in (os.getenv('LTHEORY_INTRO_SIZES') or "1280x800,1720x720"):gmatch("[^,]+") do
        local x, y = size:match("(%d+)x(%d+)")
        Window:setSize(tonumber(x), tonumber(y))
        for _ = 1, 20 do frame() end
        if self:replay() then self:looks(frame, "size-" .. size) end
    end
    Window:setSize(w, h)
    for _ = 1, 20 do frame() end
    for seed in (os.getenv('LTHEORY_INTRO_SEEDS') or "4,5,6,7,8"):gmatch("[^,]+") do
        frame(function()
            GameState:HoldScene("intro test")
            self:cleanupMenuBackground()
            CameraManager:registerCamera("IntroTestCamera", CameraEntity())
            CameraManager:setActiveCamera("IntroTestCamera")
        end)
        for _ = 1, 5 do frame() end -- (the renderer lets go of the old scene)
        frame(function()
            GameState:ReleaseScene("intro test")
            self.fixedMenuSeed = tonumber(seed)
            self:createMenuBackground("intro")
            CameraManager:destroyCamera("IntroTestCamera")
        end)
        self:check(IntroSequence:isActive(), "the intro plays in system %s", seed)
        if IntroSequence:isActive() then
            UIPageMainMenu:setView("Intro")
            self:looks(frame, "seed-" .. seed)
        end
    end
end

---The film: every frame a picture.
function IntroTest:film(frame)
    while IntroSequence.phase == "waiting" do frame() end
    local n, after = 0, 0
    while IntroSequence:isActive() or after < FILM_AFTER do
        n = n + 1
        if IntroSequence.phase == "splash" and IntroSequence.since > FILM_SPLASH then
            tapped[Button.KeyboardSpace] = true
        end
        if not IntroSequence:isActive() then after = after + FILM_STEP end
        self:captureSave(string.format("%s/%05d.png", FILM, n))
        frame()
    end
    GameState.timeScale = 1
    Log.Info("Intro: %d frames of film", n)
end

---@param data EventData
function IntroTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.testDone then return end
    self.script = self.script or coroutine.create(function()
        if FILM then self:film(coroutine.yield) else self:run(coroutine.yield) end
    end)
    local ok, back = coroutine.resume(self.script)
    if not ok then self:check(false, "raised: %s", tostring(back)) end
    -- (what the script hands over runs outside it: there a scene goes and comes in one go, in it over frames)
    if ok and type(back) == "function" then back() end
    if coroutine.status(self.script) == "dead" then
        self.testDone = true
        Log.Info("Intro: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
        self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return IntroTest
