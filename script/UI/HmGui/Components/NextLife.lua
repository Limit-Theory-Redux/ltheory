local GameSave = require("States.GameSave")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
local Succession = require("Modules.Player.Managers.Succession")

-- Between two lives (`Succession`): who died, where and how, and under it who the player can go on as, in the
-- pause menu's list over the game that runs on; its last line loads the newest save instead.

local LIST_Y = 380
local list = { picked = 1, shown = {} }
local HINTS = { { { "↑", "↓" }, "pick" }, { "Enter", "choose" }, { "Esc", "menu" } }

---@type LostLife|nil The life the list was made for
local life
---@type LifeChoice[]|nil And its choices then
local choices
---@type ScenicItem[]
local items = {}
---@type SaveSlotInfo|nil The newest save that can be read
local save

---@return SaveSlotInfo|nil
local function newestSave()
    for _, slot in ipairs(GameSave.list()) do
        if not slot.error then return slot end
    end
    return nil
end

local function makeItems()
    items = {}
    for i, choice in ipairs(choices) do
        items[i] = { title = choice.name:upper(), about = choice.about, run = function() Succession:choose(choice) end }
    end
    if save then
        items[#items + 1] = { title = "LOAD LAST SAVE", about = GameSave.describe(save),
            run = function() LimitTheoryRedux:requestLoad(save.path) end }
    end
end

return {
    state = {},
    render = function()
        local now = Succession.life
        if not now or now.phase ~= "choosing" then
            life = nil
            return
        end
        if LimitTheoryRedux.pauseMenuOpen or PhotoModeSystem:isActive() then return end
        if life ~= now then
            life, choices, list.picked, save = now, nil, 1, newestSave()
            PageKit.opened()
        end
        if choices ~= now.choices then
            choices = now.choices
            makeItems()
        end
        local ctx = PageKit.begin()
        local keys = PageKit.keys()
        PageKit.leftShade(ctx)
        PageKit.footShade(ctx)
        PageKit.beginRow({ ox = 0, oy = ctx.oy }, PageKit.LOGO.x, LIST_Y - 64, nil, 30)
        Style.text(now.line, 20, Style.Color.Ink, Style.Font.Medium)
        Gui:endContainer()
        PageKit.scenicList(ctx, list, items, keys, PageKit.LOGO.x, LIST_Y)
        PageKit.footLine(ctx, HINTS, true)
        Gui:endContainer()
    end,
}
