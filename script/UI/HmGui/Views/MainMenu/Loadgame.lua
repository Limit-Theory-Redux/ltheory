---@type UIView
local LoadgameView = UICore.View {
    name = "Loadgame",
    noDarken = true -- the sidebar and the modal carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

local SaveGame = require("Shared.Save.SaveGame")
local ControlsHelp = require("Input.ControlsHelp")
local AppActions = require("Input.ActionBindings.AppActions")

-- The pilots: one character per slot, what each has, Load (resumes that
-- character where it last saved) and Delete (arms confirmation with a danger
-- Confirm button and explicit Cancel; frees the slot for a new game). The
-- slots are read when the screen opens (SaveGame.listCached), not every frame.

-- The slot currently armed for deleting, or nil.
---@type string|nil
local armed = nil

function LoadgameView:onInput() end
function LoadgameView:onUpdate(_dt) end
function LoadgameView:onViewOpen(_isPageOpen)
    armed = nil
    SaveGame.invalidate()
end
function LoadgameView:onViewClose(_isPageClose)
    armed = nil
end

--- The slot at a row of the list (SaveGame.SLOTS order), read when shown.
---@param index integer
---@return SaveSlotEntry|nil row
local function slotRow(index)
    return SaveGame.listCached()[index]
end

--- A save's summary over two lines: where, then what and when.
local summary = SaveGame.describeLines

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

function LoadgameView:onBack()
    if armed ~= nil then
        armed = nil
        return
    end
    switchToMainScreen()
end

---@param slot string
---@return boolean
local function isArmed(slot)
    return armed ~= nil and armed == slot
end

---@param index integer
local function deleteRow(index)
    local r = slotRow(index)
    if not r or not (r.meta or r.problem) then return end
    if isArmed(r.slot) then
        armed = nil
        SaveGame.remove(r.slot)
    else
        armed = r.slot
    end
end

local MODAL_W = 590
local HEADER_BAND = 104
local ROW_TOP = 124
local ROW_STEP = 122

--- The widgets of row `i`: the pilot, where and what, Load/Cancel and Delete/Confirm.
---@param i integer
---@return MenuWidget[]
local function rowWidgets(i)
    local y = ROW_TOP + (i - 1) * ROW_STEP
    return {
        UIComponent.MenuLabel { x = 28, y = y, w = 408, h = 30, size = 24,
            text = function() local r = slotRow(i); return r and r.name or "" end,
            color = function()
                local r = slotRow(i)
                return (r and r.meta and r.compatible) and MenuStyle.color.text or MenuStyle.color.dim
            end },
        UIComponent.MenuLabel { x = 28, y = y + 32, w = 414, h = 24, size = 16, font = "regular",
            text = function()
                local r = slotRow(i)
                if r and isArmed(r.slot) then return "Click Confirm to permanently delete this pilot." end
                if r and r.problem then return r.problem end
                if r and r.incompatibleReason then return r.incompatibleReason end
                return (summary(r and r.meta))
            end,
            color = function()
                local r = slotRow(i)
                if r and (isArmed(r.slot) or r.incompatibleReason or r.problem) then return MenuStyle.color.error end
                return MenuStyle.color.dim
            end },
        UIComponent.MenuLabel { x = 28, y = y + 56, w = 414, h = 24, size = 16, font = "regular",
            text = function()
                local r = slotRow(i)
                if r and isArmed(r.slot) then
                    local escKey = ControlsHelp.keyOf(AppActions.Escape) or "Esc"
                    return string.format("Click Cancel or press %s to keep this pilot.", escKey)
                end
                local _, second = summary(r and r.meta)
                return second
            end,
            color = MenuStyle.color.dim },
        UIComponent.MenuButton { x = 456, y = y + 4, w = 106, h = 40, size = 22,
            title = function() local r = slotRow(i); return r and isArmed(r.slot) and "Cancel" or "Load" end,
            enabled = function()
                local r = slotRow(i)
                if r and isArmed(r.slot) then return true end
                return r ~= nil and r.meta ~= nil and r.compatible == true
            end,
            callback = function()
                local r = slotRow(i)
                if r and isArmed(r.slot) then
                    armed = nil
                    return
                end
                if r and r.compatible then
                    armed = nil
                    Meridian:loadGame(r.slot)
                end
            end },
        UIComponent.MenuButton { x = 456, y = y + 50, w = 106, h = 34, size = 17,
            title = function() local r = slotRow(i); return r and isArmed(r.slot) and "Confirm" or "Delete" end,
            style = function() local r = slotRow(i); return r and isArmed(r.slot) and "danger" or nil end,
            enabled = function() local r = slotRow(i); return r ~= nil and (r.meta ~= nil or r.problem ~= nil) end,
            callback = function() deleteRow(i) end },
    }
end

local panelContents = {
    UIComponent.MenuClose { x = MODAL_W - 48, y = 6, callback = switchToMainScreen },
    UIComponent.MenuLabel { x = 0, y = 24, w = MODAL_W, h = 56, size = 40, align = "center", text = "LOAD GAME", color = MenuStyle.color.text },
}
for i = 1, #SaveGame.SLOTS do
    for _, w in ipairs(rowWidgets(i)) do panelContents[#panelContents + 1] = w end
end
panelContents[#panelContents + 1] = UIComponent.MenuLabel { x = 28, y = 740, w = MODAL_W - 56, h = 24, size = 16, font = "regular", align = "center",
    text = function() return SaveGame.lastProblem or "" end,
    color = MenuStyle.color.error }
panelContents[#panelContents + 1] = UIComponent.MenuButton { x = 229, y = 782, w = 132, h = 44, size = 26, title = "Close", callback = switchToMainScreen }

LoadgameView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 88, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54, align = "center", text = "LOAD GAME", color = MenuStyle.color.text },
                UIComponent.MenuMainNav { selected = 3 },
                UIComponent.MenuVersion(),
            }
        },
        UIComponent.MenuPanel {
            x = 958, y = 114, w = MODAL_W, h = 856, band = HEADER_BAND,
            contents = panelContents,
        },
    }
})

return LoadgameView
