---@type UIView
local LoadgameView = UICore.View {
    name = "Loadgame",
    noDarken = true -- the sidebar and the modal carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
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
-- The rows start under the panel's title band (122 high), and the ten of them end above the status
-- line.
local ROW_H, ROW_GAP, FIRST_ROW = 56, 6, 142
local ROW_X, ROW_PAD = 30, 16
local DELETE_W, DELETE_GAP = 96, 8
local ROW_W = MODAL_W - 2 * ROW_X - DELETE_W - DELETE_GAP

---A save's second line in its row: when it was saved and where, or that it can't be read.
---@param save SaveSlotInfo
local function detailsOf(save)
    if save.error then return "Can't be read" end
    local when = save.created > 0 and os.date("%Y-%m-%d %H:%M", math.floor(save.created / 1000)) or "?"
    local where = save.info.system and (" in " .. save.info.system) or ""
    return "Saved " .. when .. where
end

---The `i`-th save's row: its name over when and where it was saved, left aligned and clipped to the
---row; a click loads it. An unreadable save's row is greyed and doesn't load.
---@param i integer
local function SaveRow(i)
    local C = MenuStyle.color
    return Common.widget(function(self, ctx)
        local save = saves[i]
        if not save then return end
        local enabled = not save.error
        MenuStyle.beginAt(ctx, ROW_X, FIRST_ROW + (i - 1) * (ROW_H + ROW_GAP), ROW_W, ROW_H)
        Gui:setClipping(true)
        local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hover and C.buttonHover or C.button)
        Gui:setBorderColor(C.buttonBorder)
        Gui:setBorderWidth(1)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(ROW_PAD, 0, ROW_PAD, 0)
        Gui:text(enabled and save.name or save.slot, MenuStyle.fontOf("regular", 20), enabled and C.text or C.disabled)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(detailsOf(save), MenuStyle.fontOf("regular", 15), C.dim)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        Gui:endContainer()
        if hover and MenuStyle.clicked() then
            MenuStyle.playClick()
            load(i)
        end
    end)
end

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
    contents[#contents + 1] = SaveRow(i)
    contents[#contents + 1] = UIComponent.MenuButton {
        x = MODAL_W - ROW_X - DELETE_W, y = y, w = DELETE_W, h = ROW_H, size = 18, title = "Delete",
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
