---@type UIView
local MainView = UICore.View {
    name = "Main",
    noDarken = true -- the scene is the menu's picture
}

-- The main menu: the game's name and a list of large words over its star system, at a planet's lit edge
-- (`CinematicDirector`), with a line about the picked one. Left alone for a while it shows the scene by
-- itself (the Background view).

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local GameSave = require("States.GameSave")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

-- Seconds without a key or the mouse until the scene shows by itself.
local IDLE_SECONDS = 20
local LIST_Y = 628

local lastUsed = TimeStamp.Now()
local list = { picked = 1, shown = {} }
---@type SaveSlotInfo[]
local saves = {}
---@type SaveSlotInfo|nil the newest save that can be read
local newest = nil

local function goTo(view)
    return function() UIRouter:getCurrentPage():setView(view) end
end

---@return string
local function newestText()
    local parts = { newest.name }
    if newest.info.system then parts[2] = newest.info.system end
    parts[#parts + 1] = PageKit.ago(newest.created / 1000)
    return table.concat(parts, " · ")
end

---@return string
local function savesText()
    if #saves == 0 then return "No saved games yet" end
    local count = #saves == 1 and "1 save" or #saves .. " saves"
    return newest and count .. ", the newest " .. PageKit.ago(newest.created / 1000) or count
end

---@type ScenicItem[]
local items = {
    {
        title = "CONTINUE",
        visible = function() return newest ~= nil end,
        about = newestText,
        run = function()
            local ok, err = LimitTheoryRedux:requestLoad(newest.path)
            if not ok then Log.Warn("Main menu: can't load %s: %s", newest.name, tostring(err)) end
        end,
    },
    { title = "NEW GAME", about = "A new galaxy: pick a scenario and a seed", run = goTo("Newgame") },
    { title = "LOAD GAME", about = savesText, run = goTo("Loadgame") },
    { title = "SETTINGS", about = "Interface, HUD, graphics, audio and controls", run = goTo("Settings") },
    { title = "CREDITS", about = "The people behind Limit Theory Redux", run = goTo("Credits") },
    { title = "BACKGROUND", about = "The scene without the menu", run = goTo("Background") },
    { title = "QUIT", about = "Back to the desktop", run = function() LimitTheoryRedux:exit() end },
}

local HINTS = { { { "↑", "↓" }, "pick" }, { "Enter", "choose" } }

function MainView:onInput()
    if lastUsed:getElapsed() >= IDLE_SECONDS then goTo("Background")() end
end

function MainView:onUpdate(dt) end

function MainView:onViewOpen(isPageOpen)
    lastUsed = TimeStamp.Now()
    list.picked = 1
    saves, newest = GameSave.list(), nil
    for _, save in ipairs(saves) do
        if not save.error then
            newest = save
            break
        end
    end
    PageKit.opened()
end

function MainView:onViewClose(isPageClose) end

MainView:addContent({
    state = {},
    render = function()
        local entrance = PageKit.entrance
        local ctx = PageKit.begin()
        local keys = PageKit.keys()
        -- A click is use too: the track's buttons are clicked with the mouse at rest.
        local used = keys.mouseMoved or keys.up or keys.down or Input:mouse():isPressed(MouseControl.Left)
        if used or entrance.list < 1 then lastUsed = TimeStamp.Now() end
        PageKit.leftShade(ctx, entrance.list)
        PageKit.footShade(ctx, entrance.list)
        if entrance.logo then PageKit.masthead(ctx) end
        PageKit.build()
        PageKit.scenicList(ctx, list, items, keys, PageKit.LOGO.x, LIST_Y, entrance.list)
        if entrance.list >= 1 then PageKit.footLine(ctx, HINTS, true) end
        Gui:endContainer()
    end,
})

return MainView
