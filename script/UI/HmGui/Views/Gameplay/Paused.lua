---@type UIView
local Paused = UICore.View {
    name = "Paused"
}

---@type ResponsiveSize
local ResponsiveSize = require("Types.ResponsiveSize")
local GameSave = require("States.GameSave")

-- NOTE: Escape handling is owned by LimitTheoryRedux:onInput (single
-- toggle point); the Paused view only provides the button callbacks. Pausing
-- and the cursor are owned by LimitTheoryRedux too (open/closePauseMenu), so
-- switching to the Controls view and back doesn't unpause the game.

function Paused:onInput() end

function Paused:onUpdate(dt) end

local menuContainer = UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
    padding = { 0, 0 },
    layoutType = GuiLayoutType.Vertical,
    color = {
        background = Color(0, 0, 0, 0.75)
    },
    contents = {
        UIComponent.Button_MainMenu {
            title = "Return to Game",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            callback = function()
                LimitTheoryRedux:closePauseMenu()
            end
        },
        UIComponent.Button_MainMenu {
            title = "Save Game",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            callback = function()
                if LimitTheoryRedux:saveGame(GameSave.newSlot(), { name = "Saved game" }) then
                    LimitTheoryRedux:closePauseMenu()
                end
            end
        },
        UIComponent.Button_MainMenu {
            title = "Load Game",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            callback = function() LimitTheoryRedux:openSaves() end
        },
        UIComponent.Button_MainMenu {
            title = "Controls",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            callback = function() LimitTheoryRedux:openControls() end
        },
        UIComponent.Button_MainMenu {
            title = "Settings",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            callback = function() LimitTheoryRedux:openSettings() end
        },
        UIComponent.Button_MainMenu {
            title = "Back to Main Menu",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            callback = function() LimitTheoryRedux:returnToMainMenu() end
        },
        UIComponent.Button_MainMenu {
            title = "Exit",
            size = ResponsiveSize(200, 40, true),
            font = { name = "Unageo-Medium", size = 20 },
            callback = function()
                LimitTheoryRedux:exit() -- run pre-exit operations & exit game
            end
        }
    }
}

Paused:addContent(menuContainer)

return Paused
