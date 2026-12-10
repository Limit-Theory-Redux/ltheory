---@type UIView
local Paused = UICore.View {
    name = "Paused"
}

local GameSave = require("States.GameSave")
local DevTools = require("Shared.Tools.DevTools")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

-- NOTE: Escape handling is owned by LimitTheoryRedux:onInput (single
-- toggle point); the Paused view only provides the menu's actions. Pausing
-- and the cursor are owned by LimitTheoryRedux too (open/closePauseMenu), so
-- switching to the Controls view and back doesn't unpause the game.

function Paused:onInput() end

function Paused:onUpdate(dt) end

local logo = Tex2D.Load("./res/images/LTR-logo-name.png")

-- The pause menu's rows, in the main menu's look: the Debug row only while the developer tools are
-- on (Settings > Interface).
local items = {
    { title = "Return to Game", callback = function() LimitTheoryRedux:closePauseMenu() end },
    {
        title = "Save Game",
        callback = function()
            if LimitTheoryRedux:saveGame(GameSave.newSlot(), { name = "Saved game" }) then
                LimitTheoryRedux:closePauseMenu()
            end
        end
    },
    { title = "Load Game", callback = function() LimitTheoryRedux:openSaves() end },
    { title = "Controls",  callback = function() LimitTheoryRedux:openControls() end },
    { title = "Settings",  callback = function() LimitTheoryRedux:openSettings() end },
    { title = "Debug",     callback = function() LimitTheoryRedux:openDebug() end, dev = true },
    { title = "Main Menu", callback = function() LimitTheoryRedux:returnToMainMenu() end },
    { title = "Exit Game", callback = function() LimitTheoryRedux:exit() end }, -- pre-exit operations, then exit
}

local shown = {}
local function shownItems()
    local dev = DevTools.enabled()
    for i = #shown, 1, -1 do shown[i] = nil end
    for _, item in ipairs(items) do
        if dev or not item.dev then shown[#shown + 1] = item end
    end
    return shown
end

Paused:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuImage { x = 32, y = 92, w = 268, image = logo },
                UIComponent.MenuNav { y = 225, items = shownItems },
                UIComponent.MenuVersion(),
            }
        },
        UIComponent.MenuLabel { x = 440, y = 80, size = 34, text = "PAUSED", color = MenuStyle.color.text },
    }
})

return Paused
