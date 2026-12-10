---@type UIView
local Paused = UICore.View {
    name = "Paused"
}

local GameSave = require("States.GameSave")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

-- NOTE: Escape handling is owned by LimitTheoryRedux:onInput (single
-- toggle point); the Paused view only provides the menu's actions. Pausing
-- and the cursor are owned by LimitTheoryRedux too (open/closePauseMenu), so
-- switching to the Controls view and back doesn't unpause the game.

function Paused:onInput() end

function Paused:onUpdate(dt) end

local logo = Tex2D.Load("./res/images/LTR-logo-name.png")

-- The pause menu's rows, in the main menu's look.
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
    { title = "Main Menu", callback = function() LimitTheoryRedux:returnToMainMenu() end },
    { title = "Exit Game", callback = function() LimitTheoryRedux:exit() end }, -- pre-exit operations, then exit
}

Paused:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuImage { x = 32, y = 92, w = 268, image = logo },
                UIComponent.MenuNav { y = 225, items = items },
                UIComponent.MenuVersion(),
            }
        },
        UIComponent.MenuLabel { x = 440, y = 80, size = 34, text = "PAUSED", color = MenuStyle.color.text },
    }
})

return Paused
