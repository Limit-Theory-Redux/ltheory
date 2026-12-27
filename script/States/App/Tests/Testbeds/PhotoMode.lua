-- Photo mode testbed: starts the game into the default scenario and works photo mode through its real
-- bindings: the test stands in for the keyboard and the mouse wheel by answering the game's `Input`
-- reads for the keys it presses (everything else reads the real devices), so each key goes through its
-- ActionBinding as a player's would. Checks every key, the free camera's speed (Ctrl + wheel), the
-- panel's settings (through PhotoModeSystem's `set`) and the panel itself (clicks and drags of a test
-- pointer on its sliders, switches and buttons), and saves a screenshot at the
-- interesting steps to LTHEORY_PHOTO_SHOTS (default: the working folder). Logs each failed check and
-- ends with a failure exit code. The hi-res shot goes to Config.render.photo.shotDir; the test deletes
-- it once checked.
--
--   LTHEORY_MUTE=1 ./target/release/ltr Testbeds/PhotoMode

local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local ApplicationBindings = require('States.ApplicationBindings')
local CameraManager     = require('Modules.Cameras.Managers.CameraManager')
local RenderCoreSystem  = require('Modules.Rendering.Systems.RenderCoreSystem')
local PhotoModeSystem   = require('Modules.Cameras.Systems.PhotoModeSystem')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')
local RenderComp        = require('Modules.Rendering.Components').Render
local UIPageGameplay    = require('UI.HmGui.Pages.Gameplay')
local ColorTables       = require('Modules.Rendering.Managers.ColorTables')
local LightManager      = require('Modules.Rendering.Managers.LightManager')
local PhotoLight        = require('Modules.Cameras.Managers.PhotoLight')
local PhysicsComponents = require('Modules.Physics.Components')

---@class PhotoModeTestbed: LimitTheoryRedux
local PhotoModeTest = Subclass("PhotoModeTestbed", Game)

local SHOTS = os.getenv('LTHEORY_PHOTO_SHOTS') or '.'
-- The game look's grain, where photo mode's Reset look returns (0 with the Film Grain setting off)
local function lookGrain()
    local film = Config.render.postFx.film
    return film.enable and film.grain or 0
end
-- Frames the game gets between two steps at least, whatever the wall clock says (a screenshot's
-- frame takes long): enough for a key's press and its release to be read.
local MIN_FRAMES = 3

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
PhotoModeTest.autostartScenario = scenario
PhotoModeTest.autostartSeed = 3

-- The test's keyboard and wheel: `held` buttons read as down until let go, `tapped` ones for one
-- frame (pressed in it), the wheel's notches for one frame. Reads of anything else go to the devices,
-- but the cursor stays at the window's centre, so the real one being over the panel changes nothing.
local held, tapped, wheel = {}, {}, 0
-- The test's mouse pointer for the panel (see FakeGui below)
local pointer = { active = false, x = 0, y = 0, down = false, pressed = false }
local RealInput, RealWindow = Input, Window

local function forward(real)
    return setmetatable({}, { __index = function(_, k)
        local v = real[k]
        if type(v) == 'function' or type(v) == 'cdata' then
            return function(_, ...) return v(real, ...) end
        end
        return v
    end })
end

local FakeMouse = nil
local FakeInput = forward(RealInput)
function FakeInput:getValue(button)
    if button == Button.MouseScrollY and wheel ~= 0 then return wheel end
    if held[button] or tapped[button] then return 1 end
    return RealInput:getValue(button)
end
function FakeInput:isDown(button)
    return held[button] or tapped[button] or RealInput:isDown(button)
end
function FakeInput:isPressed(button)
    return tapped[button] or RealInput:isPressed(button)
end
function FakeInput:isKeyboardCtrlDown()
    return held[Button.KeyboardControlLeft] or RealInput:isKeyboardCtrlDown()
end
function FakeInput:isKeyboardShiftDown()
    return held[Button.KeyboardShiftLeft] or RealInput:isKeyboardShiftDown()
end
function FakeInput:isKeyboardAltDown()
    return held[Button.KeyboardAltLeft] or RealInput:isKeyboardAltDown()
end
function FakeInput:mouse()
    if not FakeMouse then
        FakeMouse = forward(RealInput:mouse())
        function FakeMouse:position()
            if pointer.active then return Vec2f(pointer.x, pointer.y) end
            return Vec2f(RealWindow:width() / 2, RealWindow:height() / 2)
        end
    end
    return FakeMouse
end
-- The free camera only moves in a focused window; the test's window may sit behind others
local FakeWindow = forward(RealWindow)
function FakeWindow:isFocused() return true end

-- While `pointer.active`, the panel gets the test's mouse pointer: where it is (window pixels), and
-- its left button down, or pressed in this frame. The panel's widgets ask HmGui whether the mouse is over
-- them: the test answers from the widget's place as HmGui laid it out and the pointer's.
local RealGui = Gui
local PointerMouse = nil
local function pointerMouse()
    if not PointerMouse then
        PointerMouse = forward(RealInput:mouse())
        function PointerMouse:position() return Vec2f(pointer.x, pointer.y) end
        function PointerMouse:isPressed(button) return button == MouseControl.Left and pointer.pressed end
        function PointerMouse:isDown(button) return button == MouseControl.Left and pointer.down end
    end
    return PointerMouse
end
local PanelInput = forward(RealInput)
function PanelInput:mouse() return pointerMouse() end
local FakeGui = forward(RealGui)
function FakeGui:isMouseOver(ty)
    local pos, size = RealGui:containerPos(), RealGui:containerSize()
    return pointer.x >= pos.x and pointer.x < pos.x + size.x and pointer.y >= pos.y and pointer.y < pos.y + size.y
end
-- The Gameplay page draws its views (the Photo view's panel) with the test's pointer
local pageUpdate = UIPageGameplay.update
UIPageGameplay.update = function(page, dt)
    if not pointer.active then return pageUpdate(page, dt) end
    Input, Gui = PanelInput, FakeGui
    local ok, err = pcall(pageUpdate, page, dt)
    Input, Gui = RealInput, RealGui
    if not ok then error(err, 0) end
end

--- The game's input reads the test's keys; the rest of the frame (HmGui's own read of the devices
--- among it) the real ones.
---@param data EventData
function PhotoModeTest:onInput(data)
    Input, Window = FakeInput, FakeWindow
    local ok, err = pcall(Game.onInput, self, data)
    Input, Window = RealInput, RealWindow
    if not ok then error(err, 0) end
end

function PhotoModeTest:check(ok, what)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    if ok then
        self.passed = self.passed + 1
        Log.Info("PhotoMode: ok - %s", what)
    else
        self.failed = self.failed + 1
        Log.Warn("PhotoMode: FAILED - %s", what)
    end
end

function PhotoModeTest:finishTest()
    self:putFiles(false)
    Log.Info("PhotoMode: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.testDone = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---Whether the star stands where it did when the test last looked.
function PhotoModeTest:sunInPlace()
    local pos = self.starEntity:get(PhysicsComponents.Transform):getPos()
    local body = self.starEntity:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
    return pos:distance(self.sun0) == 0 and body:distance(self.sunBody0) == 0
end

-- The files the test puts into the player's folder, and takes out again: two good ones, four that are broken
local function ownFiles()
    local folder = ColorTables.folder()
    Directory.Create(folder:sub(1, -2))
    local file = assert(io.open("./res/lut/ember.png", "rb"))
    local strip = file:read("*a")
    file:close()
    local cube = { "TITLE \"warm\"", "LUT_3D_SIZE 2" }
    for i = 0, 7 do cube[#cube + 1] = string.format("%d %d %.2f", i % 2, math.floor(i / 2) % 2, math.floor(i / 4) * 0.8) end
    file = assert(io.open("./res/images/LTR-logo-name.png", "rb"))
    local photo = file:read("*a")
    file:close()
    return {
        [folder .. "test strip.png"] = strip, [folder .. "test warm.cube"] = table.concat(cube, "\n"),
        [folder .. "test cut.png"] = strip:sub(1, 900), [folder .. "test photo.png"] = photo,
        [folder .. "test short.cube"] = table.concat(cube, "\n", 1, 6),
        [folder .. "test range.cube"] = "LUT_3D_INPUT_RANGE 0.0 4.0\n" .. table.concat(cube, "\n"),
    }
end

function PhotoModeTest:putFiles(there)
    for path, content in pairs(self.files or ownFiles()) do
        self.files = self.files or {}
        self.files[path] = content
        if there then
            local file = assert(io.open(path, "wb"))
            file:write(content)
            file:close()
        else
            os.remove(path)
        end
    end
end

---Saves what the window shows now (the frame just drawn) as `<name>.png`.
function PhotoModeTest:shot(name)
    local path = string.format("%s/%s.png", SHOTS, name)
    self:captureSave(path)
    Log.Info("PhotoMode: saved %s", path)
end

local K = Button
local function tap(button) tapped[button] = true end
local function fx() return RenderCoreSystem:getPhotoFx() end
local function cam() return PhotoModeSystem.controller end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-4) end
local PhotoView = require('UI.HmGui.Views.Gameplay.Photo')
--- Puts the pointer at `t` (0..1) across the control `name` of the panel, at its middle height, and
--- presses the left button there (`press`), or only moves it there.
local function pointAt(self, name, t, press)
    local r = PhotoView:controlRect(name)
    if not r then
        self:check(false, string.format("the panel has a control '%s'", name))
        return
    end
    pointer.active = true
    pointer.x, pointer.y = r.x + (t or 0.5) * r.w, r.y + r.h / 2
    if press then pointer.down, pointer.pressed = true, true end
end
local function click(self, name, t) pointAt(self, name, t, true) end
local function release() pointer.down, pointer.pressed = false, false end

local function viewName()
    local view = UIPageGameplay:getCurrentView()
    return view and view.name
end
local function shipVisible(self)
    local render = self.playerShip:get(RenderComp)
    return render and render:isVisible()
end
-- The steps, each when the last has had its time (wall-clock seconds) and MIN_FRAMES frames.
local STEPS = {
    { wait = 3, run = function(self)
        self.flightCamera = CameraManager:getActiveCameraName()
        self:putFiles(true)
        self.notes = {}
        local showNote = PhotoModeSystem.showNote
        PhotoModeSystem.showNote = function(system, text)
            self.notes[#self.notes + 1] = text
            return showNote(system, text)
        end
        tap(K.KeyboardO)
    end },
    -- The panel as it opens: only the camera's section unfolded
    { wait = 0.8, run = function(self)
        self:check(PhotoView:controlRect("Field of view") ~= nil, "the camera's section is open")
        self:check(PhotoView:controlRect("Exposure") == nil, "the lens's section is folded")
        self:shot("00-folded")
    end },
    -- Every section of the panel open, so the clicks reach every control
    { wait = 0.3, run = function() PhotoView:setSectionsOpen(true) end },
    { wait = 0.5, run = function(self)
        self:check(PhotoModeSystem:isActive(), "O opens photo mode")
        self:check(GameState.paused, "photo mode freezes the sim")
        self:check(CameraManager:getActiveCameraName() == "PhotoCamera", "photo mode's camera is the active one")
        self:check(shipVisible(self), "photo mode shows the ship")
        self:check(viewName() == "Photo", string.format("the photo panel shows (%s)", tostring(viewName())))
        self.eye0 = cam():getPosition()
        held[K.KeyboardS] = true
    end },
    { wait = 0.6, run = function(self)
        self:shot("01-panel")
        self:check(PhotoModeSystem.panelRect ~= nil, "the panel has its place on screen")
        held[K.KeyboardS] = nil
        local moved = cam():getPosition():distance(self.eye0) / self:perMetre() / PhotoModeSystem:get("speed")
        self:check(moved > 0.1, string.format("S flies the camera back (%.2f s at its speed)", moved))
        held[K.KeyboardE] = true
    end },
    { wait = 0.5, run = function(self)
        held[K.KeyboardE] = nil
        local roll = PhotoModeSystem:get("roll")
        self:check(roll > 5, string.format("E rolls the camera right (%.1f deg)", roll))
        tap(K.KeyboardR)
    end },
    { wait = 0.3, run = function(self)
        self:check(math.abs(PhotoModeSystem:get("roll")) < 0.5, string.format("R levels the roll (%.2f)", PhotoModeSystem:get("roll")))
        PhotoModeSystem:set("roll", 30)
        self:check(near(PhotoModeSystem:get("roll"), 30, 0.5), string.format("the roll slider rolls to 30 deg (%.1f)", PhotoModeSystem:get("roll")))
        PhotoModeSystem:set("roll", -20)
        self:check(near(PhotoModeSystem:get("roll"), -20, 0.5), string.format("and to -20 deg (%.1f)", PhotoModeSystem:get("roll")))
    end },
    { wait = 0.3, run = function(self)
        self:shot("02-rolled")
        tap(K.KeyboardR)
    end },
    { wait = 0.3, run = function(self)
        self.fov0 = PhotoModeSystem:get("fov")
        self.speed0 = PhotoModeSystem:get("speed")
        wheel = 3
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem:get("fov") < self.fov0, string.format("the wheel narrows the lens (%.1f -> %.1f)", self.fov0, PhotoModeSystem:get("fov")))
        self:check(near(CameraManager:getFov(), PhotoModeSystem:get("fov"), 0.5), string.format("the camera takes the lens (%.1f)", CameraManager:getFov()))
        self:check(near(PhotoModeSystem:get("speed"), self.speed0, 1e-6 * self.speed0), "the wheel alone leaves the speed")
        -- Ctrl + wheel, at once: the speed, not the lens, and the camera doesn't sink
        self.fov1 = PhotoModeSystem:get("fov")
        self.eye1 = cam():getPosition()
        held[K.KeyboardControlLeft] = true
        wheel = 2
    end },
    { wait = 0.6, run = function(self)
        local speed = PhotoModeSystem:get("speed")
        self:check(near(speed / self.speed0, 2, 0.01), string.format("Ctrl + wheel doubles the speed in two notches (%.3g -> %.3g m/s)", self.speed0, speed))
        self:check(near(PhotoModeSystem:get("fov"), self.fov1, 1e-6), "Ctrl + wheel leaves the lens")
        local sank = cam():getPosition():distance(self.eye1)
        self:check(sank < 1e-9 + 0.01 * speed * self:perMetre(), string.format("Ctrl held for the speed doesn't fly down (%.3g m)", sank / self:perMetre()))
        held[K.KeyboardControlLeft] = nil
    end },
    { wait = 0.3, run = function(self)
        held[K.KeyboardControlLeft] = true
        wheel = -2
    end },
    { wait = 0.3, run = function(self)
        self:check(near(PhotoModeSystem:get("speed"), self.speed0, 0.01 * self.speed0), "Ctrl + wheel down slows it again")
        held[K.KeyboardControlLeft] = nil
    end },
    { wait = 0.3, run = function(self)
        -- Ctrl alone: flies down once held a moment
        self.eye2 = cam():getPosition()
        self.up2 = cam():getRotation():getUp()
        held[K.KeyboardControlLeft] = true
    end },
    { wait = 0.8, run = function(self)
        held[K.KeyboardControlLeft] = nil
        local d = cam():getPosition():relativeTo(self.eye2)
        local down = -(d.x * self.up2.x + d.y * self.up2.y + d.z * self.up2.z) / self:perMetre()
        self:check(down > 0.2 * self.speed0, string.format("Ctrl alone flies down (%.2f m)", down))
        PhotoModeSystem:set("speed", 1234)
        self:check(near(PhotoModeSystem:get("speed"), 1234, 0.01), "the speed slider sets the speed in m/s")
        PhotoModeSystem:set("speed", self.speed0)
        self.exp0 = PhotoModeSystem:get("exposure")
        tap(K.KeyboardKey2)
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem:get("exposure") > self.exp0, "2 raises the exposure")
        self:check(fx().exposure > 1, "the exposure reaches the post chain")
        tap(K.KeyboardKey1)
    end },
    { wait = 0.3, run = function(self)
        self:check(near(PhotoModeSystem:get("exposure"), self.exp0), string.format("1 lowers the exposure (%.2f)", PhotoModeSystem:get("exposure")))
        self.dof0 = fx().dof
        tap(K.KeyboardG)
    end },
    { wait = 0.3, run = function(self)
        self:check(fx().dof ~= self.dof0, "G toggles depth of field")
        if not fx().dof then tap(K.KeyboardG) end
    end },
    { wait = 0.3, run = function(self)
        self.ap0 = fx().aperture
        tap(K.KeyboardKey4)
    end },
    { wait = 0.3, run = function(self)
        self:check(fx().aperture > self.ap0, "4 strengthens the blur")
        tap(K.KeyboardKey3)
    end },
    { wait = 0.3, run = function(self)
        self:check(near(fx().aperture, self.ap0, 0.01), string.format("3 weakens the blur (%.2f)", fx().aperture))
        tap(K.KeyboardF)
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem.focusLabel ~= nil and PhotoModeSystem.focusLabel ~= "subject",
            string.format("F picks a focus (%s)", tostring(PhotoModeSystem.focusLabel)))
        PhotoModeSystem.focusLabel = nil
        tap(K.MouseMiddle)
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem.focusLabel ~= nil, "middle mouse picks a focus")
        PhotoModeSystem:set("focus", 250)
        self:check(near(PhotoModeSystem:get("focus"), 250, 0.5), "the focus slider sets the focus in metres")
        PhotoModeSystem:set("focus", math.huge)
        self:check(PhotoModeSystem:get("focus") == math.huge, "the focus slider's far end is infinity")
        -- On the ship, for the picture
        local shipAt = require('Shared.Helpers.EntityPosition').Get(self.playerShip)
        PhotoModeSystem:set("focus", cam():getPosition():distance(shipAt) / self:perMetre())
        PhotoModeSystem:set("aperture", 20)
    end },
    { wait = 0.3, run = function(self)
        self:shot("03-dof")
        self.table0 = PhotoModeSystem:get("table")
        tap(K.KeyboardC)
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem:get("table") ~= self.table0, "C steps the colour look")
        self:check(fx().table == PhotoModeSystem:get("table"),
            string.format("the colour look reaches the post chain (%s)", tostring(fx().table)))
        held[K.KeyboardShiftLeft] = true
        tap(K.KeyboardC)
    end },
    { wait = 0.3, run = function(self)
        held[K.KeyboardShiftLeft] = nil
        self:check(PhotoModeSystem:get("table") == self.table0, "Shift + C steps the colour look back")
        PhotoModeSystem:set("table", ColorTables.list()[1].key)
        held[K.KeyboardShiftLeft] = true
        tap(K.KeyboardC)
    end },
    { wait = 0.3, run = function(self)
        held[K.KeyboardShiftLeft] = nil
        local list = ColorTables.list()
        self:check(PhotoModeSystem:get("table") == list[#list].key,
            string.format("back from the first colour look is the last (%s)", PhotoModeSystem:get("table")))
        PhotoModeSystem:act("Grade")
        self:check(PhotoModeSystem:get("table") == list[1].key, "and the next after the last is the first")
        self.vig0 = PhotoModeSystem:get("vignette")
        tap(K.KeyboardX)
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem:get("vignette") ~= self.vig0, string.format("X steps the vignette (%.2f -> %.2f)", self.vig0, PhotoModeSystem:get("vignette")))
        self:check(fx().vignette == PhotoModeSystem:get("vignette"), "the vignette reaches the post chain")
        tap(K.KeyboardN)
    end },
    { wait = 0.3, run = function(self)
        self:check(fx().grain > 0, "N turns film grain on")
        tap(K.KeyboardL)
    end },
    { wait = 0.3, run = function(self)
        self:check(fx().letterbox > 0, "L crops the frame")
        PhotoModeSystem:set("saturation", 0.2)
        PhotoModeSystem:set("contrast", 1.3)
        PhotoModeSystem:set("temperature", 0.6)
        PhotoModeSystem:set("aberration", 0.8)
        self:check(fx().saturation == 0.2 and fx().contrast == 1.3 and fx().temperature == 0.6 and fx().aberration == 0.8,
            "saturation, contrast, temperature and aberration reach the post chain")
        PhotoModeSystem:set("saturation", 5)
        self:check(fx().saturation == 2, "a setting keeps to its range")
        PhotoModeSystem:set("saturation", 0.2)
    end },
    { wait = 0.3, run = function(self)
        self:shot("04-look")
        PhotoModeSystem:set("frame", 4) -- 1:1
        self:check(fx().letterbox == 1.0, "the frame can be square")
    end },
    { wait = 0.3, run = function(self)
        self:shot("05-square")
        PhotoModeSystem:resetLook()
        -- Reset look starts from the game's look, whose grain a look may set (the Limit Theory look's is not 0)
        self:check(fx().grain == lookGrain() and fx().letterbox == 0 and not fx().dof,
            "Reset look clears the look")
        tap(K.KeyboardJ)
    end },
    { wait = 0.3, run = function(self)
        self:check(not shipVisible(self), "J hides the ship")
        tap(K.KeyboardZ)
    end },
    { wait = 0.3, run = function(self)
        self:check(not PhotoModeSystem.panelShown, "Z hides the panel")
        self:shot("06-no-ship-no-panel")
        tap(K.KeyboardZ)
        tap(K.KeyboardJ)
    end },
    { wait = 0.3, run = function(self)
        self:check(PhotoModeSystem.panelShown, "Z shows the panel again")
        self:check(shipVisible(self), "J shows the ship again")
        -- The panel, with the mouse
        click(self, "Exposure", 0.75)
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(near(PhotoModeSystem:get("exposure"), 2, 0.15),
            string.format("a click on the exposure slider sets it (%.2f EV)", PhotoModeSystem:get("exposure")))
        click(self, "Saturation", 0.5)
    end },
    { wait = 0.2, run = function(self)
        pointAt(self, "Saturation", 0.1) -- still down: a drag
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(near(PhotoModeSystem:get("saturation"), 0.2, 0.05),
            string.format("dragging the saturation slider sets it (%.2f)", PhotoModeSystem:get("saturation")))
        click(self, "Frame:1:1")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(PhotoModeSystem:get("frame") == 4 and fx().letterbox == 1.0, "a click on 1:1 crops the frame square")
        self.dofClick = PhotoModeSystem:get("dof")
        click(self, "Depth of field")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(PhotoModeSystem:get("dof") ~= self.dofClick, "a click on the depth of field box toggles it")
        click(self, "Table:ember")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(PhotoModeSystem:get("table") == "ember", "a click on a colour look's preview takes it")
        click(self, "Strength", 0.4)
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(near(fx().tableStrength, 0.4, 0.03), string.format("its strength slider sets it (%.2f)", fx().tableStrength))
        PhotoModeSystem:set("table", ColorTables.gradeKey("Neutral"))
        click(self, "Strength", 0.9)
    end },
    { wait = 0.2, run = function(self)
        release()
        self:shot("09-neutral")
        self:check(near(fx().tableStrength, 0.4, 0.03), "with Neutral the strength slider is off")
        PhotoModeSystem:set("table", "ember")
        self:check(PhotoModeSystem:hasTableStrength(), "with another colour look it is on")
        -- The player's folder: a strip and a .cube are in the choice, the four broken files are not
        local seen = {}
        for _, entry in ipairs(ColorTables.list()) do seen[entry.file] = entry end
        self:check(seen["test strip.png"] and seen["test strip.png"].tex ~= nil, "the player's own PNG strip is in the choice")
        self:check(seen["test warm.cube"] and seen["test warm.cube"].tex ~= nil, "the player's own .cube is in the choice")
        self:check(not (seen["test cut.png"] or seen["test short.cube"] or seen["test photo.png"] or seen["test range.cube"]),
            "the player's broken files are left out")
        self:check(#self.notes >= 4, string.format("each broken file gives a line (%d: %s)", #self.notes, table.concat(self.notes, "; ")))
        -- Every colour look on the picture, a few frames each
        self.lookAt = 0
    end },
    -- (a step that asks for another go returns true)
    { wait = 0, run = function(self)
        local tables = ColorTables.list()
        self.lookAt = self.lookAt + 1
        local entry = tables[self.lookAt]
        if not entry then return end
        self.looksOk = (self.looksOk or 0) + (PhotoModeSystem:set("table", entry.key) and fx().table == entry.key and 1 or 0)
        return true
    end },
    { wait = 0.1, run = function(self)
        self:check(self.looksOk == #ColorTables.list(), string.format("every colour look can be taken (%d of %d)",
            self.looksOk, #ColorTables.list()))
        PhotoModeSystem:set("table", ColorTables.gradeKey("Cinematic"))
        self:check(fx().grade == "Cinematic", "a colour grade reaches the grade pass")
        PhotoModeSystem:set("table", "ember")
        self:check(fx().grade == nil, "a colour table leaves the grade to the game's look")
        PhotoModeSystem:resetLook()
        self:check(PhotoModeSystem:get("table") == ColorTables.gradeKey(RenderCoreSystem.postSettings.colorgrade.mode),
            "Reset look goes back to the game look's own grade")
        for _, name in ipairs({ "Neutral", "Cinematic", "Space", "Warm", "Cool", "Vibrant", "Bleach" }) do
            self:check(ColorTables.index(ColorTables.gradeKey(name)) ~= nil, "the grade " .. name .. " is in the choice")
        end
        -- The sun: turned while a frame is drawn, where it was between two
        self.sun0 = self.starEntity:get(PhysicsComponents.Transform):getPos()
        self.sunBody0 = self.starEntity:get(PhysicsComponents.RigidBody):getRigidBody():getPos()
        self.sunDir0 = CameraManager:getStarDir()
        self.sunDir0 = Vec3f(self.sunDir0.x, self.sunDir0.y, self.sunDir0.z)
        click(self, "Sun round", 0.75)
    end },
    { wait = 0.3, run = function(self)
        release()
        local dir, was = CameraManager:getStarDir(), self.sunDir0
        local turned = math.deg(math.acos(Math.Clamp(dir.x * was.x + dir.y * was.y + dir.z * was.z, -1, 1)))
        self:check(near(PhotoModeSystem:get("sunTurn"), 90, 3), string.format("the sun slider turns it (%.0f deg)", PhotoModeSystem:get("sunTurn")))
        self:check(turned > 30, string.format("the picture's light comes from there (%.0f deg away)", turned))
        self:check(self:sunInPlace(), "between two frames the sun is where it was")
        self.lights0 = #LightManager:getPointLights()
        PhotoModeSystem:set("lamp2", true)
        click(self, "Lamp 1")
    end },
    { wait = 0.3, run = function(self)
        release()
        self:check(PhotoModeSystem:get("lamp1") and #LightManager:getPointLights() == self.lights0 + 2,
            string.format("two lamps are lights of the picture (%d, before %d)", #LightManager:getPointLights(), self.lights0))
        click(self, "Lamp 1:place")
    end },
    { wait = 0.2, run = function(self)
        release()
        local at = PhotoLight.lamps[1].pos
        self:check(at and at:distance(cam():getPosition()) < 1e-6, "Put it here puts the lamp where the camera is")
        PhotoModeSystem:set("lamp1", false)
        PhotoModeSystem:set("lamp2", false)
        for i = 1, #Config.render.photo.dof.shapes do PhotoModeSystem:set("blurShape", i) end
        self:check(fx().blurShape == #Config.render.photo.dof.shapes, "the blur shape reaches the post chain")
        PhotoModeSystem:set("halation", 0.8)
        PhotoModeSystem:set("streak", 0.6)
        self:check(fx().halation == 0.8 and fx().streak == 0.6, "halation and streaks reach the post chain")
    end },
    { wait = 0.2, run = function(self)
        self:check(#LightManager:getPointLights() == self.lights0, "the lamps off, their lights are gone")
        PhotoModeSystem:resetLook()
        self:check(PhotoModeSystem:get("sunTurn") == 0 and fx().halation == 0 and fx().blurShape == 1,
            "Reset look puts the sun and the lens back")
        click(self, "Time:Live")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(PhotoModeSystem:get("time") == 4 and not GameState.paused, "a click on Live runs the sim")
        click(self, "Time:Frozen")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(PhotoModeSystem:get("time") == 1 and GameState.paused, "a click on Frozen freezes it")
        click(self, "Speed", 0.5)
    end },
    { wait = 0.2, run = function(self)
        release()
        local cam = Config.render.photo.camera
        local mid = math.sqrt(cam.speedMin * cam.speedMax)
        local speed = PhotoModeSystem:get("speed")
        self:check(math.abs(math.log10(speed / mid)) < 0.15,
            string.format("a click on the speed slider's middle sets it (%.0f m/s, ~%.0f)", speed, mid))
        PhotoModeSystem:set("speed", self.speed0)
        -- The wheel over the panel is the panel's: neither the lens nor the speed
        pointAt(self, "Contrast", 0.5)
        self.fovPanel = PhotoModeSystem:get("fov")
        wheel = 3
    end },
    { wait = 0.2, run = function(self)
        self:check(near(PhotoModeSystem:get("fov"), self.fovPanel, 1e-6), "the wheel over the panel leaves the lens")
        held[K.KeyboardControlLeft] = true
        wheel = 3
    end },
    { wait = 0.2, run = function(self)
        held[K.KeyboardControlLeft] = nil
        self:check(near(PhotoModeSystem:get("speed"), self.speed0, 1e-6 * self.speed0), "Ctrl + wheel over the panel leaves the speed")
        PhotoModeSystem:set("grain", 0.05)
        click(self, "Reset look")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(fx().grain == lookGrain() and fx().letterbox == 0
            and near(PhotoModeSystem:get("exposure"), 0),
            "a click on Reset look clears the look")
        self:check(PhotoModeSystem:get("showShip") and shipVisible(self), "a click on the ship's box hides it: before")
        click(self, "Your ship")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(not shipVisible(self), "a click on the ship's box hides it")
        click(self, "Your ship")
    end },
    { wait = 0.2, run = function(self)
        release()
        self:check(shipVisible(self), "and shows it again")
        click(self, "Take photo")
    end },
    { wait = 5, run = function(self) -- a thread writes the file
        release()
        local note = PhotoModeSystem:currentNote()
        local path = note and note:match("Saved %d+x%d+: (.+)$")
        self:check(path ~= nil and File.Exists(path), string.format("a click on Take photo saves one (%s)", tostring(note)))
        if path then os.remove(path) end
        PhotoModeSystem.note = nil
        pointer.active = false
        tap(K.KeyboardT)
    end },
    { wait = 0.5, run = function(self)
        self:check(not GameState.paused and near(EventBus:getTimeScale(), Config.render.photo.timeScales[2]),
            string.format("T runs the sim in slow motion (x%.2f)", EventBus:getTimeScale()))
        tap(ApplicationBindings.Pause)
    end },
    { wait = 0.3, run = function(self)
        self:check(GameState.paused and PhotoModeSystem:get("time") == 1, "P freezes it again and the time setting follows")
        PhotoModeSystem:set("time", 4)
    end },
    { wait = 0.3, run = function(self)
        self:check(not GameState.paused and near(EventBus:getTimeScale(), 1), "Live runs the sim at its speed")
        PhotoModeSystem:set("time", 1)
        -- A finished picture: the panel away, a film look, the ship sharp
        local shipAt = require('Shared.Helpers.EntityPosition').Get(self.playerShip)
        PhotoModeSystem:set("focus", cam():getPosition():distance(shipAt) / self:perMetre())
        PhotoModeSystem:set("dof", true)
        PhotoModeSystem:set("aperture", 16)
        PhotoModeSystem:set("table", "ember")
        PhotoModeSystem:set("frame", 3) -- 2.39
        PhotoModeSystem:set("vignette", 0.6)
        PhotoModeSystem:set("grain", 0.02)
        PhotoModeSystem:set("roll", -8)
        tap(K.KeyboardZ)
    end },
    { wait = 0.5, run = function(self)
        self:shot("07-finished")
        tap(K.KeyboardZ)
        PhotoModeSystem:set("roll", 0)
        -- A colour look that isn't the default, to find again in the next session, and light to be put away
        self.keptTable = "twocolour"
        PhotoModeSystem:set("table", self.keptTable)
        PhotoModeSystem:set("sunTurn", 120)
        PhotoModeSystem:set("sunHeight", 30)
        PhotoModeSystem:set("lamp1", true)
        tap(K.KeyboardEnter)
    end },
    { wait = 5, run = function(self)
        local note = PhotoModeSystem:currentNote()
        self:check(note ~= nil and note:find("Saved") ~= nil, string.format("Enter saves a hi-res shot (%s)", tostring(note)))
        local path = note and note:match("Saved %d+x%d+: (.+)$")
        self:check(path ~= nil and File.Exists(path), "the hi-res shot is on disk")
        if path then os.remove(path) end
        tap(K.KeyboardO)
    end },
    { wait = 0.5, run = function(self)
        self:check(not PhotoModeSystem:isActive(), "O closes photo mode")
        self:check(not GameState.paused and near(EventBus:getTimeScale(), 1), "the sim runs again at its speed")
        self:check(CameraManager:getActiveCameraName() ~= "PhotoCamera",
            string.format("the flight camera is back (%s)", tostring(CameraManager:getActiveCameraName())))
        self:check(not fx().active and fx().saturation == nil and fx().table == nil, "the photo look is off and reset")
        self:check(PhotoLight.turn == 0 and PhotoLight.height == 0 and self:sunInPlace(), "the sun is back")
        local lamps, lit = 0, {}
        PhotoLight:appendLights(lit, function() lamps = lamps + 1 end)
        for _, lamp in ipairs(PhotoLight.lamps) do if lamp.on or lamp.pos then lamps = lamps + 1 end end
        self:check(lamps == 0, "the lamps are gone, and where they were")
        self:check(RenderCoreSystem:tablePreviews() == nil and fx().grade == nil, "the previews are gone")
        self:check(viewName() == "In_Game", string.format("the HUD is back (%s)", tostring(viewName())))
        -- From the cockpit: photo mode shows the ship all the same
        self.player:setMode(Enums.CameraMode.FirstPerson)
        self:check(not shipVisible(self), "first person hides the hull")
        tap(K.KeyboardO)
    end },
    { wait = 0.5, run = function(self)
        self:check(PhotoModeSystem:isActive(), "O opens photo mode again")
        self:check(shipVisible(self), "photo mode shows the ship, even from first person")
        self:check(PhotoModeSystem:get("table") == self.keptTable, "the look stays from the last session")
        tap(ApplicationBindings.Escape)
    end },
    { wait = 0.5, run = function(self)
        self:check(not PhotoModeSystem:isActive(), "Escape leaves photo mode")
        self:check(self.player:getMode() == Enums.CameraMode.FirstPerson and not shipVisible(self),
            "back in first person, the hull hidden again")
        self.player:setMode(Enums.CameraMode.Chase)
        self:check(not self.pauseMenuOpen, "Escape out of photo mode doesn't open the pause menu")
        tap(K.KeyboardU)
    end },
    { wait = 1.0, run = function(self)
        self:check(CinematicDirector:isActive(), "U starts the cinematic camera")
        self:check(fx().saturation == nil, "the cinematic camera has its own look")
        tap(K.KeyboardTab)
    end },
    { wait = 1.0, run = function(self)
        self:shot("08-cinematic")
        tap(K.KeyboardU)
    end },
    { wait = 0.5, run = function(self)
        self:check(not CinematicDirector:isActive(), "U stops the cinematic camera")
        self:finishTest()
    end },
}

---@return number game units per metre
function PhotoModeTest:perMetre()
    return require('Config.Gen.UniverseScaleConfig'):toGameUnits(1, "starSystem")
end

---@param data EventData
function PhotoModeTest:onPostRender(data)
    Game.onPostRender(self, data)
    -- The frame read this frame's taps and notches: they end here
    tapped, wheel, pointer.pressed = {}, 0, false
    if self.testDone or not self.playerShip or not self.player then return end
    self.frame = (self.frame or 0) + 1
    local t = Engine:getTime()
    self.stepAt = self.stepAt or t
    self.stepFrame = self.stepFrame or self.frame
    self.stepIndex = self.stepIndex or 1
    local step = STEPS[self.stepIndex]
    if step and t - self.stepAt >= step.wait and self.frame - self.stepFrame >= MIN_FRAMES then
        self.stepIndex, self.stepAt, self.stepFrame = self.stepIndex + 1, t, self.frame
        local ok, err = pcall(step.run, self)
        if ok and err == true then self.stepIndex = self.stepIndex - 1 end -- the step asks for another go
        if not ok then
            self:check(false, string.format("step %d raised: %s", self.stepIndex - 1, tostring(err)))
            self:finishTest()
        end
    end
end

return PhotoModeTest
