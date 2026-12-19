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

-- The saved games, newest first (`GameSave.list`): a click loads one, and each row's Delete
-- deletes its save once the player confirms it. Read again each time the view opens and after a
-- delete.

local ROWS = 10
local saves = {}
local status = ""
---@type SaveSlotInfo|nil The save the confirmation asks about
local deleting = nil

function LoadgameView:onInput() end
function LoadgameView:onUpdate(dt) end
function LoadgameView:onViewOpen(isPageOpen)
    saves = GameSave.list()
    status = ""
    deleting = nil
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

---A save's name in the confirmation: its slot when it can't be read.
---@param save SaveSlotInfo
local function nameOf(save)
    return save.error and save.slot or save.name
end

---The saves listed, newest first.
---@return SaveSlotInfo[]
function LoadgameView:getSaves()
    return saves
end

---Asks whether to delete the `index`-th save listed.
---@param index integer
function LoadgameView:askDelete(index)
    deleting = saves[index]
end

---The save the confirmation asks about, if it is open.
---@return SaveSlotInfo|nil
function LoadgameView:getDeleting()
    return deleting
end

function LoadgameView:cancelDelete()
    deleting = nil
end

---Deletes the save the confirmation asks about, and lists the saves again.
function LoadgameView:confirmDelete()
    local save = deleting
    deleting = nil
    if not save then return end
    local ok, err = GameSave.delete(save)
    status = ok and "" or ("Couldn't delete " .. nameOf(save) .. ": " .. tostring(err))
    saves = GameSave.list()
end

local MODAL_W = 590
local ROW_H, ROW_GAP, FIRST_ROW = 52, 8, 120
local DELETE_W, DELETE_GAP = 96, 8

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
        -- Why a load could not start, why the load failed once it read the save, or why a delete
        -- failed.
        text = function() return status ~= "" and status or ("Couldn't load it: " .. tostring(SaveGame.loadError)) end,
        visible = function() return status ~= "" or SaveGame.loadError ~= nil end,
    },
    UIComponent.MenuButton { x = 229, y = 836, w = 132, h = 44, size = 26, title = "Close", callback = switchToMainScreen },
}
for i = 1, ROWS do
    local y = FIRST_ROW + (i - 1) * (ROW_H + ROW_GAP)
    contents[#contents + 1] = UIComponent.MenuButton {
        x = 30, y = y, w = MODAL_W - 60 - DELETE_W - DELETE_GAP, h = ROW_H, size = 20, uppercase = false,
        title = function() return saves[i] and GameSave.describe(saves[i]) or "" end,
        visible = function() return saves[i] ~= nil end,
        enabled = function() return saves[i] ~= nil and not saves[i].error end,
        callback = function() load(i) end,
    }
    contents[#contents + 1] = UIComponent.MenuButton {
        x = MODAL_W - 30 - DELETE_W, y = y, w = DELETE_W, h = ROW_H, size = 20, title = "Delete",
        toolTip = "Deletes this save from disk, after you confirm it.",
        visible = function() return saves[i] ~= nil end,
        callback = function() LoadgameView:askDelete(i) end,
    }
end

local CONFIRM_X, CONFIRM_Y, CONFIRM_W, CONFIRM_H = 700, 400, 600, 260

-- Asks before a save is deleted: a delete can't be undone.
local confirmModal = UIComponent.MenuOverlay {
    visible = function() return deleting ~= nil end,
    contents = {
        UIComponent.MenuPanel {
            x = CONFIRM_X, y = CONFIRM_Y, w = CONFIRM_W, h = CONFIRM_H, band = 90,
            contents = {
                UIComponent.MenuClose { x = CONFIRM_W - 48, y = 6, callback = function() LoadgameView:cancelDelete() end },
                UIComponent.MenuLabel { x = 0, y = 22, w = CONFIRM_W, h = 48, size = 34, align = "center",
                    text = "DELETE SAVE", color = MenuStyle.color.text },
                UIComponent.MenuLabel { x = 20, y = 110, w = CONFIRM_W - 40, h = 34, size = 25, align = "center",
                    text = function() return deleting and ("Delete " .. nameOf(deleting) .. "?") or "" end },
                UIComponent.MenuLabel {
                    x = 0, y = 144, w = CONFIRM_W, h = 30, size = 20,
                    font = "regular", align = "center", color = MenuStyle.color.dim,
                    text = "This can't be undone.",
                },
                UIComponent.MenuButton {
                    x = 70, y = 192, w = 210, h = 46, size = 24, title = "Delete", style = "danger",
                    callback = function() LoadgameView:confirmDelete() end,
                },
                UIComponent.MenuButton {
                    x = 320, y = 192, w = 210, h = 46, size = 24, title = "Cancel",
                    callback = function() LoadgameView:cancelDelete() end,
                },
            }
        },
    }
}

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
        confirmModal,
    }
})

return LoadgameView
