local GameSave = require("States.GameSave")
local SaveGame = require("Core.Save.SaveGame")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

local C, F = Style.Color, Style.Font

local ROW_H = 46
-- The table's columns: what a save tells, its width (nil: what is left) and where it stands in it.
local COLUMNS = {
    { "Save" }, { "Where", 270 }, { "Credits", 130, AlignHorizontal.Right },
    { "Played", 130, AlignHorizontal.Right }, { "Saved", 170, AlignHorizontal.Right },
}
local HINTS = { { "Esc", "back" }, { { "↑", "↓" }, "pick" }, { "Enter", "load" } }

---The page of saved games, newest first: one is picked, and its actions are in the page's foot. The main
---menu's Load Game and the pause menu's show it. What can't be undone asks first.
---@class SavesPage
---@field saves SaveSlotInfo[]
---@field picked integer
---@field deleting SaveSlotInfo|nil the save the question asks about deleting
---@field overwriting SaveSlotInfo|nil the save the question asks about saving over
---@field status string why the last action didn't work
---@overload fun(self: SavesPage, back: fun(), overwrite: nil|fun(save: SaveSlotInfo)): SavesPage class internal
---@overload fun(back: fun(), overwrite: nil|fun(save: SaveSlotInfo)): SavesPage class external
local SavesPage = Class("SavesPage", function(self, back, overwrite)
    self.back = back
    self.overwrite = overwrite
    self.saves, self.picked, self.status = {}, 1, ""
end)

---Reads the saves again, as the page opens.
function SavesPage:open()
    self.saves, self.picked, self.status = GameSave.list(), 1, ""
    self.deleting, self.overwriting = nil, nil
    SaveGame.loadError = nil
    PageKit.opened()
end

---A save's name: its slot when it can't be read.
---@param save SaveSlotInfo
---@return string
local function nameOf(save)
    return save.error and save.slot or save.name
end

---Loads the picked save.
function SavesPage:load()
    local save = self.saves[self.picked]
    if not save or save.error then return end
    local ok, err = LimitTheoryRedux:requestLoad(save.path)
    if not ok then self.status = "Couldn't load " .. save.name .. ": " .. tostring(err) end
end

---Deletes the save the question asks about, and lists the saves again.
function SavesPage:confirmDelete()
    local save = self.deleting
    self.deleting = nil
    if not save then return end
    local ok, err = GameSave.delete(save)
    self.status = ok and "" or "Couldn't delete " .. nameOf(save) .. ": " .. tostring(err)
    self.saves = GameSave.list()
    self.picked = math.max(1, math.min(#self.saves, self.picked))
end

---@return boolean
function SavesPage:asks()
    return self.deleting ~= nil or self.overwriting ~= nil
end

function SavesPage:closeQuestion()
    self.deleting, self.overwriting = nil, nil
end

---@param save SaveSlotInfo
---@param column integer
---@return string
local function cellOf(save, column)
    local info = save.info
    if column == 1 then return nameOf(save) end
    if save.error then return column == 2 and "Can't be read" or "" end
    if column == 2 then return info.system or "–" end
    if column == 3 then return info.credits and Style.thousands(math.floor(info.credits)) or "–" end
    if column == 4 then return info.playTime and PageKit.playTime(info.playTime) or "–" end
    return save.created > 0 and PageKit.ago(save.created / 1000) or "–"
end

---@private
---@param save SaveSlotInfo
---@param index integer
function SavesPage:row(save, index)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(ROW_H)
    Gui:setPadding(24, 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local over = Style.hover()
    local picked = self.picked == index
    if picked then Gui:setBackgroundColor(C.HoloDim) elseif over then Gui:setBackgroundColor(C.Line3) end
    for i, column in ipairs(COLUMNS) do
        local text = cellOf(save, i)
        local color = save.error and C.Ink3 or (i == 1 and C.Ink or C.Ink2)
        if column[2] then
            Style.cell(text, column[2], 14, color, i == 2 and F.Regular or F.Number, column[3], ROW_H)
        else
            Style.cutText(text, 15, color, F.Medium)
        end
    end
    Gui:endContainer()
    if over and Style.pressed() then
        MenuStyle.playClick()
        self.picked = index
    end
end

---@private
---@param width number
---@param keys PageKeys
function SavesPage:list(width, keys)
    local saves = self.saves
    if #saves == 0 then
        PageKit.about(width, "No saved games yet", "Save from the pause menu, or quicksave with F6.")
        return
    end
    local by = (keys.down and 1 or 0) - (keys.up and 1 or 0)
    if by ~= 0 then
        self.picked = math.max(1, math.min(#saves, self.picked + by))
        Style.showRow("menu-saves", self.picked)
    end
    Style.columnHeads(COLUMNS, 24)
    local first, last = Style.beginList("menu-saves", #saves, ROW_H)
    for i = first, last do self:row(saves[i], i) end
    Style.endList("menu-saves")
end

---@private
---@param width number
function SavesPage:details(width)
    local save = self.saves[self.picked]
    if save then
        local when = save.created > 0 and "Saved " .. os.date("%Y-%m-%d %H:%M", math.floor(save.created / 1000))
        PageKit.about(width, nameOf(save), save.error and "This save can't be read: " .. tostring(save.error) or when
            or nil)
    end
    -- Why a load could not start or failed once it read the save, or why a delete failed.
    local problem = self.status
    if problem == "" and SaveGame.loadError then problem = "Couldn't load it: " .. tostring(SaveGame.loadError) end
    if problem ~= "" then
        Gui:beginVerticalContainer()
        Gui:setPadding(28, 0)
        Style.wrapped(problem, 15, C.DownInk, F.Regular, width - 56)
        Gui:endContainer()
    end
end

---@private
---@param keys PageKeys
function SavesPage:foot(keys)
    local save = self.saves[self.picked]
    local Button = Style.Button
    if PageKit.action("Delete", save and Button.Sell or Button.Off) then self.deleting = save end
    if self.overwrite then
        local own = save and not save.error
        if PageKit.action("Save over it", own and Button.Plain or Button.Off) then self.overwriting = save end
    end
    Style.fill()
    local ready = save ~= nil and not save.error
    if PageKit.action("Load", ready and Button.Primary or Button.Off, "Enter") or keys.enter then self:load() end
end

local ASK = { x = 700, y = 400, w = 600, h = 260 }

---The question before what can't be undone.
---@private
---@return table widget
function SavesPage:question()
    local function close() self:closeQuestion() end
    local function yes()
        if self.deleting then
            self:confirmDelete()
        elseif self.overwriting then
            local save = self.overwriting
            self.overwriting = nil
            self.overwrite(save)
        end
    end
    return UIComponent.MenuScreen {
        contents = {
            UIComponent.MenuOverlay {
                visible = function() return self:asks() end,
                contents = {
                    UIComponent.MenuPanel {
                        x = ASK.x, y = ASK.y, w = ASK.w, h = ASK.h, band = 90,
                        contents = {
                            UIComponent.MenuClose { x = ASK.w - 48, y = 6, callback = close },
                            UIComponent.MenuLabel {
                                x = 0, y = 22, w = ASK.w, h = 48, size = 34, align = "center",
                                text = function() return self.deleting and "DELETE SAVE" or "SAVE OVER IT" end,
                                color = MenuStyle.color.text,
                            },
                            UIComponent.MenuLabel {
                                x = 20, y = 110, w = ASK.w - 40, h = 34, size = 25, align = "center",
                                text = function()
                                    if self.deleting then return "Delete " .. nameOf(self.deleting) .. "?" end
                                    return self.overwriting and "Replace " .. nameOf(self.overwriting) .. "?" or ""
                                end,
                            },
                            UIComponent.MenuLabel {
                                x = 0, y = 144, w = ASK.w, h = 30, size = 20, font = "regular", align = "center",
                                color = MenuStyle.color.dim, text = "This can't be undone.",
                            },
                            UIComponent.MenuButton {
                                x = 70, y = 192, w = 210, h = 46, size = 24, style = "danger", callback = yes,
                                title = function() return self.deleting and "Delete" or "Replace" end,
                            },
                            UIComponent.MenuButton {
                                x = 320, y = 192, w = 210, h = 46, size = 24, title = "Cancel", callback = close,
                            },
                        },
                    },
                },
            },
        },
    }
end

---Adds the page to a view.
---@param view UIView
---@param subtitle string|nil
---@param escape boolean Escape goes back (not where the game's own does)
function SavesPage:addTo(view, subtitle, escape)
    view:addContent(PageKit.page {
        title = "LOAD GAME", subtitle = subtitle, back = self.back, escape = escape, hints = HINTS,
        blocked = function() return self:asks() end,
        cancel = function() self:closeQuestion() end,
        body = function(width, _, keys) self:list(width, keys) end,
        side = function(width) self:details(width) end,
        footer = function(keys) self:foot(keys) end,
    })
    view:addContent(self:question())
end

return SavesPage
