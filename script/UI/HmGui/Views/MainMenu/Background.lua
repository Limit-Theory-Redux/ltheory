---@type UIView
local BackgroundView = UICore.View {
    name = "Background",
    noDarken = true -- idle screensaver: keep the scene clean, no UI dim
}

-- The screensaver: the menu's star system by itself, with the time and date when asked. Its name, list and keys
-- are drawn with the menu's parts and go while nothing is pressed and the mouse rests; the clock stays.

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local CinematicDirector = require("Modules.Cameras.Systems.CinematicDirector")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

local C, F = Style.Color, Style.Font

-- Seconds of rest until the list goes, and how far the mouse moves to bring it back, pixels.
local REST_SECONDS = 5
local MIN_DISTANCE = 50
-- The list's height on the page, the same as the main menu's, and the clock's distance from the window's right.
local LIST_Y = 628
local CLOCK_MARGIN = 120

local lastMousePos = Vec2f(0, 0)
local lastMoved = TimeStamp.Now()
local menuVisible = true
local list = { picked = 1, shown = {} }

---@param on boolean whether the list and the cursor show
local function show(on)
    menuVisible = on
    Input:setCursorVisible(on)
    if on then lastMoved = TimeStamp.Now() end
end

local function toMain()
    UIRouter:getCurrentPage():setView("Main")
end

---@type ScenicItem[]
local items = {
    {
        title = "TOGGLE CLOCK",
        about = function()
            return GameState.ui.backgroundClockEnabled and "Hides the time and date" or "Shows the time and date"
        end,
        run = function() GameState.ui.backgroundClockEnabled = not GameState.ui.backgroundClockEnabled end,
    },
    { title = "BACK TO MAIN MENU", about = "The menu over the same scene", run = toMain },
}

local HINTS = { { { "↑", "↓" }, "pick" }, { "Enter", "choose" }, { "Esc", "back" } }

function BackgroundView:onInput()
    -- Back to the menu by keyboard or gamepad, as from its other views (the page takes the right mouse button).
    if Input:isPressed(Button.KeyboardEscape) or Input:isPressed(Button.GamepadEast) then return toMain() end

    local mouse = Input:mouse():position()
    local dx, dy = mouse.x - lastMousePos.x, mouse.y - lastMousePos.y
    if dx * dx + dy * dy > MIN_DISTANCE * MIN_DISTANCE then
        lastMousePos = mouse
        show(true)
    end
    if menuVisible and lastMoved:getElapsed() >= REST_SECONDS then show(false) end
end

function BackgroundView:onUpdate(dt) end

function BackgroundView:onViewOpen(isPageOpen)
    CinematicDirector:setRoaming(true)
    list.picked = 1
    show(true)
    PageKit.opened()
end

function BackgroundView:onViewClose(isPageClose)
    CinematicDirector:setRoaming(false)
    show(true) -- the cursor back for the other views
end

---The time and date, large, at the window's right.
local function clock()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Right)
    Gui:setMarginEx(0, 0, CLOCK_MARGIN, 0)
    Gui:setSpacing(8)
    PageKit.spaced(os.date("%H:%M") --[[@as string]], 96, 0.04, C.Ink, F.Medium)
    PageKit.spaced(string.upper(os.date("%B %d %Y") --[[@as string]]), 24, 0.16, C.Ink2, F.Medium)
    Gui:endContainer()
end

BackgroundView:addContent({
    state = {},
    render = function()
        local ctx = PageKit.begin()
        local keys = PageKit.keys()
        -- A key brings a resting list back, and does nothing else.
        local pressed = keys.up or keys.down or keys.enter
        local rested = not menuVisible
        if pressed then show(true) end
        if menuVisible and not rested then
            PageKit.leftShade(ctx)
            PageKit.footShade(ctx)
            PageKit.beginRow({ ox = 0, oy = ctx.oy }, PageKit.LOGO.x, PageKit.LOGO.y, PageKit.LOGO.w, 48)
            PageKit.spaced("SCREENSAVER", 30, 0.18, C.Ink, F.Medium)
            Gui:endContainer()
            PageKit.build()
            PageKit.scenicList(ctx, list, items, keys, PageKit.LOGO.x, LIST_Y)
            PageKit.footLine(ctx, HINTS, true)
        end
        if GameState.ui.backgroundClockEnabled then clock() end
        Gui:endContainer()
    end,
})

return BackgroundView
