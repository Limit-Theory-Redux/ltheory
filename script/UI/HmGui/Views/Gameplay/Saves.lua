---@type UIView
local Saves = UICore.View {
    name = "Saves"
}

---@type ResponsiveSize
local ResponsiveSize = require("Types.ResponsiveSize")
local GameSave = require("States.GameSave")

-- The pause menu's list of saved games, newest first (`GameSave.list`): a click loads one in place
-- of the game running now. Read again each time the view opens.

local ROWS = 8
local saves = {}

function Saves:onInput() end
function Saves:onUpdate(dt) end
function Saves:onViewOpen(isPageOpen)
    saves = GameSave.list()
end

local contents = {
    UIComponent.Text {
        text = "LOAD GAME",
        font = "Unageo-Semibold",
        size = 28,
        color = Color(1, 1, 1, 1),
    },
    UIComponent.Text {
        visible = function() return #saves == 0 end,
        text = "No saved games yet",
        font = "Unageo-Regular",
        size = 18,
        color = Color(0.8, 0.8, 0.8, 1),
    },
}
for i = 1, ROWS do
    contents[#contents + 1] = UIComponent.Button_MainMenu {
        visible = function() return saves[i] ~= nil end,
        title = function() return saves[i] and GameSave.describe(saves[i]) or "" end,
        size = ResponsiveSize(520, 36, true),
        margin = { 0, 2 },
        font = { name = "Unageo-Regular", size = 16 },
        align = { AlignHorizontal.Center, AlignVertical.Center },
        callback = function()
            local save = saves[i]
            if save and not save.error then
                local ok, err = LimitTheoryRedux:requestLoad(save.path)
                if not ok then require("UI.HmGui.Views.Gameplay.InGame"):notice("Can't load it: " .. tostring(err)) end
            end
        end,
    }
end
contents[#contents + 1] = UIComponent.Button_MainMenu {
    title = "Back",
    size = ResponsiveSize(200, 40, true),
    margin = { 0, 16 },
    font = { name = "Unageo-Medium", size = 20 },
    align = { AlignHorizontal.Center, AlignVertical.Center },
    callback = function() LimitTheoryRedux:closeSaves() end,
}

Saves:addContent(UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
    padding = { 0, 0 },
    layoutType = GuiLayoutType.Vertical,
    color = { background = Color(0, 0, 0, 0.75) },
    contents = contents,
})

return Saves
