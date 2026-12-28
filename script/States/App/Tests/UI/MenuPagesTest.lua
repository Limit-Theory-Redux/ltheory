-- Opens every page of the menus (doc/script/menus.md) at several window shapes and saves a picture of each:
-- the main menu, New Game with its galaxy step, Load Game, each category of Settings, its search and the
-- question before leaving it, Credits, and in a game the pause menu, its Settings and its saves. It also
-- changes every setting through its row, and checks that each is saved to user.ini, read back from there and
-- put back by Undo and by Reset, that the arrow keys, Enter and Escape do what the pages say, and that a pick
-- from a list by mouse does no more than pick, that the HUD's rows work by keys and a stray arrow leaves its
-- preset alone, and that the screen setup walks its steps, keeps what was set with Done and puts it back with
-- Escape. Logs each failed check and ends with a failure exit code. The
-- player's settings are as before afterwards.
--
--   ./target/release/ltr UI/MenuPagesTest
--
-- Environment (all optional):
--   LTHEORY_MENU_SHOTS  the folder for the pictures (default: the working folder)
--   LTHEORY_MENU_SIZES  the window sizes, "1280x720,1920x1080" ("" for none: only the checks)

local Game            = require('States.App.LTheoryRedux')
local InitFiles       = require('Legacy.Systems.Files.InitFiles')
local UserSettings    = require('Shared.UserSettings')
local Scenarios       = require('Config.Scenarios')
local UIPageMainMenu  = require('UI.HmGui.Pages.MainMenu')
local UIPageGameplay  = require('UI.HmGui.Pages.Gameplay')
local NewgameView     = require('UI.HmGui.Views.MainMenu.Newgame')
local SettingsView    = require('UI.HmGui.Views.MainMenu.Settings')
local CreditsView     = require('UI.HmGui.Views.MainMenu.Credits')
local ScreenSetupView = require('UI.HmGui.Views.MainMenu.ScreenSetup')
local PageKit         = require('UI.HmGui.Components.MainMenu.Pages.PageKit')
local SettingsRows    = require('UI.HmGui.Views.MainMenu.SettingsRows')
local SettingsHud     = require('UI.HmGui.Views.MainMenu.SettingsHud')
local HudProfile      = require('UI.HmGui.Components.Hud.HudProfile')
local Style           = require('UI.HmGui.Views.Gameplay.Docked.Style')

---@class MenuPagesTest: LimitTheoryRedux
local MenuPagesTest = Subclass("MenuPagesTest", Game)

local SHOTS = os.getenv('LTHEORY_MENU_SHOTS') or '.'
local SIZES = os.getenv('LTHEORY_MENU_SIZES') or '1280x720,1920x1080,2560x1440,1280x800,1720x720'
-- Frames a page is shown before its picture: the layout and the galaxy's preview settle.
local SETTLE = 15
local GALAXY_SETTLE = 90
local GAME_SETTLE = 60
local GAME_SEED = 5022463494542550306ULL

-- The test's keyboard and mouse: a tapped button is down for one whole frame.
local tapped, nextTapped = {}, {}
local RealInput = Input
local FakeInput = setmetatable({}, { __index = function(_, k)
    local v = RealInput[k]
    if type(v) == 'function' or type(v) == 'cdata' then return function(_, ...) return v(RealInput, ...) end end
    return v
end })
function FakeInput:getValue(button) return tapped[button] and 1 or 0 end
function FakeInput:isDown(button) return tapped[button] == true end
function FakeInput:isPressed(button) return tapped[button] == true end

function MenuPagesTest:onInit()
    Game.onInit(self)
    -- (the engine's own call needs the real one)
    setfenv(Gui.endGui, setmetatable({ Input = RealInput }, { __index = _G }))
    Input = FakeInput
end

function MenuPagesTest:check(ok, what, ...)
    self.passed, self.failed = self.passed or 0, self.failed or 0
    local text = string.format(what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("MenuPages: ok - %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("MenuPages: FAILED - %s", text)
    end
end

---@param frame fun()
---@param count integer
local function wait(frame, count)
    for _ = 1, count do frame() end
end

---Presses a button for a frame and lets the page act on it.
local function tap(frame, button)
    nextTapped[button] = true
    wait(frame, 3)
end

---@param page UIPage
---@return string|nil
local function viewOf(page)
    local view = page:getCurrentView()
    return view and view.name
end

---Shows a page and takes its picture.
---@param open fun()|nil
function MenuPagesTest:picture(frame, name, open, settle)
    if open then open() end
    wait(frame, settle or SETTLE)
    self:captureSave(string.format("%s/%s-%s.png", SHOTS, self.size, name))
    wait(frame, 2)
end

---@param view string
---@return fun()
local function show(view)
    return function() UIPageMainMenu:setView(view) end
end

function MenuPagesTest:pictures(frame)
    self:picture(frame, "main", show("Main"))
    self:picture(frame, "newgame", show("Newgame"))
    for _ = 1, 12 do tap(frame, Button.KeyboardDown) end -- (the nebula's brightness, the last row)
    self:picture(frame, "newgame-nebula")
    for i, scenario in ipairs(Scenarios) do
        if scenario.id == 'Galaxy' then NewgameView.setScenarioIndex(i) end
    end
    self:picture(frame, "newgame-galaxy", show("NewgameGalaxy"), GALAXY_SETTLE)
    self:picture(frame, "load", show("Loadgame"))
    show("Settings")()
    for i = 1, SettingsView:getCategoryCount() do
        self:picture(frame, "settings-" .. SettingsView:getCategoryName(i):lower(), function()
            SettingsView:setCategory(i)
        end)
    end
    SettingsView:setCategory(2)
    for i, name in ipairs({ "switching", "elements" }) do
        self:picture(frame, "settings-hud-" .. name, function() SettingsView:setHudPage(i + 1) end)
    end
    SettingsView:setHudPage(1)
    self:picture(frame, "settings-search", function() SettingsView:search("blur") end)
    SettingsView:search("")
    SettingsView:setCategory(1)
    local before = GameState.input.invertPitch
    self:picture(frame, "settings-unsaved", function()
        GameState.input.invertPitch = not before
        SettingsView:back()
    end)
    SettingsView:back()
    GameState.input.invertPitch = before
    self:credits(frame)
end

---The credits' cards, each once it has come in, one on its way in, and a long list of contributors.
function MenuPagesTest:credits(frame)
    local names
    for _, group in ipairs(Config.credits) do
        if group.grid then names = group.names end
    end
    show("Main")()
    wait(frame, 3)
    show("Credits")()
    self:picture(frame, "credits-coming", function() CreditsView:setCard(1, 0.9) end)
    local count = CreditsView:getCardCount()
    for i = 1, count do
        self:picture(frame, "credits-" .. i, function() CreditsView:setCard(i) end)
    end
    CreditsView:setCard(1)
    tap(frame, Button.KeyboardRight)
    self:check(CreditsView:getCard() == 2, "the right arrow goes on to the next card (%d)", CreditsView:getCard())
    tap(frame, Button.KeyboardLeft)
    tap(frame, Button.GamepadDPadLeft)
    self:check(CreditsView:getCard() == count, "back from the first card is the last (%d)", CreditsView:getCard())

    local own = #names
    for i = 1, 40 do names[#names + 1] = { name = "Contributor " .. i } end
    show("Main")()
    wait(frame, 3)
    show("Credits")()
    wait(frame, 3)
    self:check(CreditsView:getCardCount() > count, "more contributors have more cards (%d, else %d)",
        CreditsView:getCardCount(), count)
    for i = #names, own + 1, -1 do names[i] = nil end
end

------------------------------------------------------------------------------
-- The settings

-- The window's own settings: they are checked by value, and the window is left as it is.
local WINDOW_ROWS = { ["Display mode"] = true, ["Resolution"] = true }

---The value of a row a step away from what it is.
---@param row MenuRow
---@return any
local function another(row)
    local now = row.get()
    if row.kind == "toggle" then return not now end
    if row.kind == "choice" then
        local options = type(row.options) == "function" and row.options() or row.options
        return now < #options and now + 1 or now - 1
    end
    return now + row.step <= row.max + 1e-6 and now + row.step or now - row.step
end

---@param a any
---@param b any
---@return boolean
local function same(a, b)
    if type(a) == "number" and type(b) == "number" then return math.abs(a - b) < 1e-4 end
    return a == b
end

---@param visit fun(row: MenuRow)
local function eachSetting(visit)
    for _, rows in ipairs({ SettingsRows.interface, SettingsRows.graphics, SettingsRows.audio }) do
        for _, row in ipairs(rows) do
            -- (a button holds no value)
            if row.kind ~= "section" and row.kind ~= "button" and not WINDOW_ROWS[row.label] then visit(row) end
        end
    end
end

function MenuPagesTest:settings(frame)
    local before = UserSettings.snapshot()
    show("Settings")()
    wait(frame, 3)
    local old, new = {}, {}
    eachSetting(function(row)
        old[row] = row.get()
        local to = another(row)
        row.set(to)
        new[row] = row.get()
        self:check(same(new[row], to), "%s takes %s", row.label, tostring(to))
        self:check(row.changed(), "%s says it is not saved", row.label)
    end)
    wait(frame, 3)
    self:check(SettingsView:getUnsaved() > 0, "%d settings are not saved", SettingsView:getUnsaved())

    for _, row in ipairs(SettingsRows.interface) do
        if row.label == "Mouse sensitivity" then
            row.set(row.min)
            self:check(same(GameState.input.mouseSensitivity, 0.05), "the mouse sensitivity's lowest is 5%%")
            row.set(row.max)
            self:check(same(GameState.input.mouseSensitivity, 1), "its highest is 100%%")
            GameState.input.mouseSensitivity = 0.35
            self:check(row.format(row.get()) == "35%", "a value saved before the finer steps reads as it was (%s)",
                row.format(row.get()))
            row.set(new[row])
        end
    end

    InitFiles:writeUserInits()
    UserSettings.restore(before)
    eachSetting(function(row) self:check(same(row.get(), old[row]), "Undo puts %s back", row.label) end)
    InitFiles:readUserInits()
    eachSetting(function(row) self:check(same(row.get(), new[row]), "%s is kept in user.ini", row.label) end)

    for _, group in ipairs({ "interface", "audio" }) do UserSettings.reset(group) end
    for _, rows in ipairs({ SettingsRows.interface, SettingsRows.audio }) do
        for _, row in ipairs(rows) do
            if row.kind ~= "section" then
                self:check(same(row.get(), row.default), "Reset puts %s to its default", row.label)
            end
        end
    end
    UserSettings.restore(before)
    InitFiles:writeUserInits()
    wait(frame, 3)
end

---The keys, as the pages' lower edge names them.
function MenuPagesTest:keys(frame)
    show("Main")()
    wait(frame, 5)
    -- (over New Game and Load Game to Settings, whether or not there is a game to continue)
    for _ = 1, 6 do tap(frame, Button.KeyboardUp) end
    self:check(viewOf(UIPageMainMenu) == "Main", "the arrow keys stay on the main menu")

    -- The background view is the entry above Quit: in by Enter or A, back by Escape or B.
    for _, keys in ipairs({
        { "Escape", Button.KeyboardUp, Button.KeyboardEnter, Button.KeyboardEscape },
        { "B", Button.GamepadDPadUp, Button.GamepadSouth, Button.GamepadEast },
    }) do
        local name, up, choose, back = unpack(keys)
        show("Credits")()
        wait(frame, 5)
        show("Main")() -- (opened anew, its first entry is picked)
        wait(frame, 5)
        tap(frame, up)
        tap(frame, up)
        tap(frame, choose)
        self:check(viewOf(UIPageMainMenu) == "Background", "the entry above Quit opens the background view (%s)",
            tostring(viewOf(UIPageMainMenu)))
        tap(frame, back)
        self:check(viewOf(UIPageMainMenu) == "Main", "%s goes back from the background view (%s)", name,
            tostring(viewOf(UIPageMainMenu)))
    end

    show("Settings")()
    SettingsView:setCategory(1)
    wait(frame, 5)
    local idle = self:maxFps()
    function FakeInput:mouse() return { isDown = function() return true end } end
    local held = self:maxFps()
    FakeInput.mouse = nil
    self:check(idle == Config.render.general.menuFps and held > idle,
        "a held mouse button draws the menus at the screen's rate (%d, else %d)", held, idle)
    local before = GameState.input.invertPitch
    tap(frame, before and Button.KeyboardLeft or Button.KeyboardRight)
    self:check(GameState.input.invertPitch ~= before, "an arrow key changes the first setting")
    tap(frame, Button.KeyboardEscape)
    self:check(viewOf(UIPageMainMenu) == "Settings", "Escape asks about what is not saved")
    tap(frame, Button.KeyboardEscape)
    tap(frame, Button.KeyboardEnter)
    self:check(SettingsView:getUnsaved() == 0, "Enter saves")
    tap(frame, before and Button.KeyboardRight or Button.KeyboardLeft)
    self:check(GameState.input.invertPitch == before, "the other arrow key changes it back")
    tap(frame, Button.KeyboardEnter)
    tap(frame, Button.KeyboardEscape)
    self:check(viewOf(UIPageMainMenu) == "Main", "Escape goes back to the main menu (%s)",
        tostring(viewOf(UIPageMainMenu)))

    -- The gamepad: out by B, through the question by A.
    show("Settings")()
    wait(frame, 5)
    tap(frame, before and Button.GamepadDPadLeft or Button.GamepadDPadRight)
    self:check(GameState.input.invertPitch ~= before, "the D-pad changes the first setting")
    tap(frame, Button.GamepadEast)
    self:check(viewOf(UIPageMainMenu) == "Settings", "B asks about what is not saved")
    tap(frame, Button.GamepadSouth)
    self:check(viewOf(UIPageMainMenu) == "Main" and GameState.input.invertPitch ~= before,
        "A saves it and goes back (%s)", tostring(viewOf(UIPageMainMenu)))
    GameState.input.invertPitch = before
    show("Settings")()
    wait(frame, 5)
    tap(frame, Button.GamepadEast)
    self:check(viewOf(UIPageMainMenu) == "Main", "B goes back from Settings (%s)", tostring(viewOf(UIPageMainMenu)))

    -- A choice's list, by Space: the arrow keys are the list's until Escape closes it, and only it.
    show("Settings")()
    SettingsView:setCategory(3)
    wait(frame, 5)
    for _ = 1, 2 do tap(frame, Button.KeyboardDown) end -- (the render resolution)
    local rate = GameState.render.superSampleRate
    tap(frame, Button.KeyboardSpace)
    self:check(PageKit.hasList(), "Space opens a choice's list")
    tap(frame, rate > 0.6 and Button.KeyboardUp or Button.KeyboardDown)
    self:check(GameState.render.superSampleRate ~= rate, "the arrow keys change what the list picks")
    tap(frame, Button.KeyboardSpace)
    self:check(not PageKit.hasList(), "Space closes it")
    tap(frame, Button.KeyboardSpace)
    tap(frame, Button.KeyboardEscape)
    self:check(not PageKit.hasList() and viewOf(UIPageMainMenu) == "Settings", "Escape closes the list alone")
    GameState.render.superSampleRate = rate
    SettingsView:setCategory(1)

    for _, view in ipairs({ "Newgame", "Loadgame", "Credits" }) do
        show(view)()
        wait(frame, 5)
        tap(frame, Button.KeyboardEscape)
        self:check(viewOf(UIPageMainMenu) == "Main", "Escape goes back from %s (%s)", view,
            tostring(viewOf(UIPageMainMenu)))
    end
end

---Places the mouse and lets the left button go down for one frame.
local function click(frame, x, y)
    Input:setMousePosition(x, y)
    wait(frame, 3) -- (the hover is the last frame's)
    local real = RealInput:mouse()
    local mouse = setmetatable({}, { __index = function(_, k)
        return function(_, ...) return real[k](real, ...) end
    end })
    function mouse:isPressed(control) return control == MouseControl.Left end
    function FakeInput:mouse() return mouse end
    wait(frame, 1)
    FakeInput.mouse = nil
    wait(frame, 3)
end

---The first row of a list lies where the page's Back button does, each in its own layer.
function MenuPagesTest:mouse(frame)
    show("Settings")()
    SettingsView:setCategory(3)
    wait(frame, 5)
    local rate = GameState.render.superSampleRate
    GameState.render.superSampleRate = 1
    for _ = 1, 12 do tap(frame, Button.KeyboardUp) end
    for _ = 1, 2 do tap(frame, Button.KeyboardDown) end -- (the render resolution)
    local resolution
    for _, row in ipairs(SettingsRows.graphics) do
        if row.label == "Render resolution" then resolution = row end
    end
    local first = resolution.options()[1]

    -- where the list draws its first name
    local text, at = Style.text, nil
    Style.text = function(name, ...)
        if name == first then
            local pos, size = Gui:containerPos(), Gui:containerSize()
            at = { pos.x + size.x / 2, pos.y + size.y / 2 }
        end
        text(name, ...)
    end
    local back, backs = SettingsView.back, 0
    SettingsView.back = function(view)
        backs = backs + 1
        back(view)
    end
    tap(frame, Button.KeyboardSpace)
    wait(frame, 3)
    self:check(PageKit.hasList() and at ~= nil, "the render resolution's list is open")
    if at then click(frame, at[1], at[2]) end
    self:check(resolution.get() == 1 and not PageKit.hasList(), "a click picks the list's first row and closes it")
    self:check(backs == 0, "and does not go back (%d)", backs)
    Style.text, SettingsView.back = text, back
    GameState.render.superSampleRate = rate
    SettingsView:setCategory(1)
end

function MenuPagesTest:game(frame)
    frame(function() self:startGame(GAME_SEED, nil, { newGame = true }) end)
    wait(frame, GAME_SETTLE)
    self:picture(frame, "pause", function() self:openPauseMenu() end)
    self:picture(frame, "pause-settings", function() self:openSettings() end)
    tap(frame, Button.KeyboardEscape)
    self:check(viewOf(UIPageGameplay) == "Paused", "Escape goes from Settings to the pause menu (%s)",
        tostring(viewOf(UIPageGameplay)))
    self:openSettings()
    wait(frame, 5)
    tap(frame, Button.GamepadEast)
    self:check(viewOf(UIPageGameplay) == "Paused", "B goes from Settings to the pause menu (%s)",
        tostring(viewOf(UIPageGameplay)))
    self:picture(frame, "pause-saves", function() self:openSaves() end)
    tap(frame, Button.KeyboardEscape)
    self:check(viewOf(UIPageGameplay) == "Paused", "Escape goes from the saves to the pause menu (%s)",
        tostring(viewOf(UIPageGameplay)))
    tap(frame, Button.KeyboardEscape)
    self:check(viewOf(UIPageGameplay) == "In_Game", "Escape goes from the pause menu to the game (%s)",
        tostring(viewOf(UIPageGameplay)))
end

---Settings > HUD by keys: the preset, the popup time and the page switch are its first rows. Nothing is
---saved: the profile and the popup time are put back.
function MenuPagesTest:hud(frame)
    local snapshot, popup, preset = HudProfile.snapshot(), GameState.ui.hudPopupTime, GameState.ui.hudPreset
    show("Settings")()
    SettingsView:setCategory(2)
    wait(frame, 5)
    tap(frame, Button.KeyboardRight)
    tap(frame, Button.KeyboardLeft)
    self:check(GameState.ui.hudPreset == preset and not HudProfile.differsFrom(snapshot),
        "arrow keys leave the HUD preset alone")
    tap(frame, Button.KeyboardSpace)
    self:check(PageKit.hasList(), "Space opens the preset's list")
    tap(frame, Button.KeyboardDown)
    self:check(GameState.ui.hudPreset == preset, "moving in the list picks nothing yet")
    tap(frame, Button.KeyboardEscape)
    self:check(not PageKit.hasList() and GameState.ui.hudPreset == preset, "Escape closes it, and nothing changed")
    tap(frame, Button.KeyboardDown)
    tap(frame, popup < 15 and Button.KeyboardRight or Button.KeyboardLeft)
    self:check(GameState.ui.hudPopupTime ~= popup, "the arrow keys change the popup time")
    GameState.ui.hudPopupTime = popup
    tap(frame, Button.KeyboardDown)
    tap(frame, Button.KeyboardRight)
    self:check(SettingsHud.list.picked.label == "Page", "the third row is the page switch")
    local rules = HudProfile.auto()
    tap(frame, Button.KeyboardDown)
    self:check(SettingsHud.list.picked.label == "Switch modes by itself", "its right arrow shows Switching (%s)",
        tostring(SettingsHud.list.picked.label))
    tap(frame, rules and Button.KeyboardLeft or Button.KeyboardRight)
    self:check(HudProfile.auto() ~= rules, "the arrow keys switch the rules off and on")
    SettingsView:setHudPage(1)
    HudProfile.restore(snapshot)
    GameState.ui.hudPreset = preset
    SettingsView:setCategory(1)
end

function MenuPagesTest:screenSetup(frame)
    local dark = GameState.render.screenDark
    local function open()
        show("Settings")()
        wait(frame, 3)
        ScreenSetupView:openFrom(UIPageMainMenu, show("Settings"))
        wait(frame, SETTLE)
    end
    open()
    self:check(ScreenSetupView:isOpen() and ScreenSetupView:getStep() == 1, "the screen setup opens on its first step")
    GameState.render.screenDark = 0.5
    tap(frame, Button.KeyboardEnter)
    self:check(ScreenSetupView:getStep() == 2, "Enter goes on (step %d)", ScreenSetupView:getStep())
    tap(frame, Button.KeyboardEscape)
    self:check(viewOf(UIPageMainMenu) == "Settings", "Escape leaves the setup to Settings (%s)",
        tostring(viewOf(UIPageMainMenu)))
    self:check(same(GameState.render.screenDark, dark), "Escape puts the screen's values back")
    open()
    GameState.render.screenDark = 0.5
    for _ = 1, 3 do tap(frame, Button.KeyboardEnter) end
    self:check(viewOf(UIPageMainMenu) == "Settings", "Done after the last step leaves (%s)",
        tostring(viewOf(UIPageMainMenu)))
    self:check(same(GameState.render.screenDark, 0.5), "Done keeps what was set")
    GameState.render.screenDark = dark
    InitFiles:writeUserInits()
    show("Main")()
    wait(frame, 3)
end

function MenuPagesTest:run(frame)
    wait(frame, 30)
    self:keys(frame)
    self:mouse(frame)
    self:hud(frame)
    self:settings(frame)
    self:screenSetup(frame)
    local w, h = Window:width(), Window:height()
    for size in SIZES:gmatch("[^,]+") do
        local x, y = size:match("(%d+)x(%d+)")
        self.size = size
        Window:setSize(tonumber(x), tonumber(y))
        wait(frame, 20)
        self:check(Window:width() == tonumber(x) and Window:height() == tonumber(y), "the window is %s (%dx%d)", size,
            Window:width(), Window:height())
        self:pictures(frame)
    end
    Window:setSize(w, h)
    self.size = string.format("%dx%d", w, h)
    wait(frame, 20)
    self:game(frame)
end

---@param data EventData
function MenuPagesTest:onInput(data)
    tapped, nextTapped = nextTapped, {}
    Game.onInput(self, data)
end

---@param data EventData
function MenuPagesTest:onPostRender(data)
    Game.onPostRender(self, data)
    if self.testDone then return end
    self.script = self.script or coroutine.create(function() self:run(coroutine.yield) end)
    local ok, back = coroutine.resume(self.script)
    if not ok then self:check(false, "raised: %s", tostring(back)) end
    -- (what the script hands over runs outside it: there a game starts in one go, in it over frames)
    if ok and type(back) == "function" then back() end
    if coroutine.status(self.script) == "dead" then
        self.testDone = true
        Input = RealInput
        Log.Info("MenuPages: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
        self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return MenuPagesTest
