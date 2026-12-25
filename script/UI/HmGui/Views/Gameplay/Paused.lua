---@type UIView
local Paused = UICore.View {
    name = "Paused"
}

local GameSave = require("States.GameSave")
local DevTools = require("Shared.Tools.DevTools")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

-- The pause menu: the main menu's list over the game that stands still.
--
-- Escape is `LimitTheoryRedux:onInput`'s (the one place that opens and closes the menu); the view only
-- has the menu's actions. Pausing and the cursor are `LimitTheoryRedux`'s too, so going to Settings and
-- back doesn't let the game run on.

function Paused:onInput() end
function Paused:onUpdate(dt) end
function Paused:onViewOpen(isPageOpen)
    PageKit.opened()
end

local LIST_Y = 380
local list = { picked = 1, shown = {} }

---@type ScenicItem[]
local items = {
    { title = "RESUME", about = "Back to the game", run = function() LimitTheoryRedux:closePauseMenu() end },
    {
        title = "SAVE GAME", about = "A new save of the game as it is now",
        run = function()
            if LimitTheoryRedux:saveGame(GameSave.newSlot(), { name = "Saved game" }) then
                LimitTheoryRedux:closePauseMenu()
            end
        end,
    },
    { title = "LOAD GAME", about = "The saved games; this one stays paused",
        run = function() LimitTheoryRedux:openSaves() end },
    { title = "SETTINGS", about = "Interface, HUD, graphics, audio and controls",
        run = function() LimitTheoryRedux:openSettings() end },
    { title = "DEBUG", about = "The developer tools", visible = DevTools.enabled,
        run = function() LimitTheoryRedux:openDebug() end },
    { title = "MAIN MENU", about = "Leaves this game; what is not saved is lost",
        run = function() LimitTheoryRedux:returnToMainMenu() end },
    { title = "EXIT GAME", about = "To the desktop; what is not saved is lost",
        run = function() LimitTheoryRedux:exit() end },
}

local HINTS = { { { "↑", "↓" }, "pick" }, { "Enter", "choose" }, { "Esc", "resume" } }

Paused:addContent({
    state = {},
    render = function()
        local ctx = PageKit.begin()
        local keys = PageKit.keys()
        PageKit.leftShade(ctx)
        PageKit.footShade(ctx)
        PageKit.masthead(ctx)
        PageKit.beginRow({ ox = 0, oy = ctx.oy }, PageKit.LOGO.x, LIST_Y - 64, nil, 30, 14)
        Style.chip("PAUSED", Style.Color.Warn, Style.Color.WarnDim, nil, 13)
        Style.text(PageKit.playTime(LimitTheoryRedux.playTime or 0) .. " played", 14, Style.Color.Ink2,
            Style.Font.Regular)
        Gui:endContainer()
        PageKit.scenicList(ctx, list, items, keys, PageKit.LOGO.x, LIST_Y)
        PageKit.footLine(ctx, HINTS, true)
        Gui:endContainer()
        if keys.back then LimitTheoryRedux:closePauseMenu() end
    end,
})

return Paused
