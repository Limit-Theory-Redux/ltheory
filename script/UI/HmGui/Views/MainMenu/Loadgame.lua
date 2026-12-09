---@type UIView
local LoadgameView = UICore.View {
    name = "Loadgame",
    noDarken = true -- the sidebar and the modal carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local GameSave = require("States.GameSave")
local SaveGame = require("Core.Save.SaveGame")

-- The saved games, newest first (`GameSave.list`): a click loads one. Read again each time the
-- view opens.

local ROWS = 10
local saves = {}
local status = ""

function LoadgameView:onInput() end
function LoadgameView:onUpdate(dt) end
function LoadgameView:onViewOpen(isPageOpen)
    saves = GameSave.list()
    status = ""
    SaveGame.loadError = nil
end
function LoadgameView:onViewClose(isPageClose) end

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

local function load(index)
    local save = saves[index]
    if not save or save.error then return end
    local ok, err = LimitTheoryRedux:requestLoad(save.path)
    if not ok then status = "Couldn't load " .. save.name .. ": " .. tostring(err) end
end

local MODAL_W = 590
local ROW_H, ROW_GAP, FIRST_ROW = 52, 8, 120

local contents = {
    UIComponent.MenuClose { x = MODAL_W - 48, y = 6, callback = switchToMainScreen },
    UIComponent.MenuLabel { x = 0, y = 36, w = MODAL_W, h = 56, size = 40, align = "center", text = "LOAD GAME", color = MenuStyle.color.text },
    UIComponent.MenuLabel {
        x = 0, y = 380, w = MODAL_W, h = 44, size = 30, align = "center", text = "No saved games yet",
        visible = function() return #saves == 0 end,
    },
    UIComponent.MenuLabel {
        x = 0, y = 430, w = MODAL_W, h = 30, size = 20, font = "regular", align = "center", color = MenuStyle.color.dim,
        text = "Save from the pause menu, or quicksave with F6.",
        visible = function() return #saves == 0 end,
    },
    UIComponent.MenuLabel {
        x = 0, y = 780, w = MODAL_W, h = 30, size = 18, font = "regular", align = "center", color = MenuStyle.color.dim,
        -- Why a load could not start, or why the load failed once it read the save.
        text = function() return status ~= "" and status or ("Couldn't load it: " .. tostring(SaveGame.loadError)) end,
        visible = function() return status ~= "" or SaveGame.loadError ~= nil end,
    },
    UIComponent.MenuButton { x = 229, y = 836, w = 132, h = 44, size = 26, title = "Close", callback = switchToMainScreen },
}
for i = 1, ROWS do
    contents[#contents + 1] = UIComponent.MenuButton {
        x = 30, y = FIRST_ROW + (i - 1) * (ROW_H + ROW_GAP), w = MODAL_W - 60, h = ROW_H, size = 20, uppercase = false,
        title = function() return saves[i] and GameSave.describe(saves[i]) or "" end,
        visible = function() return saves[i] ~= nil end,
        enabled = function() return saves[i] ~= nil and not saves[i].error end,
        callback = function() load(i) end,
    }
end

LoadgameView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 88, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54, align = "center", text = "LOAD GAME", color = MenuStyle.color.text },
                UIComponent.MenuMainNav { selected = 2 },
                UIComponent.MenuVersion(),
            }
        },
        UIComponent.MenuPanel {
            x = 958, y = 108, w = MODAL_W, h = 912, band = 122,
            contents = contents,
        },
    }
})

return LoadgameView
