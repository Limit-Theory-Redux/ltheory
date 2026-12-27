local UserSettings = require("Shared.UserSettings")
local InitFiles = require("Legacy.Systems.Files.InitFiles")
local PicturePreview = require("Render.PicturePreview")
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")
local MenuRows = require("UI.HmGui.Components.MainMenu.Pages.MenuRows")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")

local C, F = Style.Color, Style.Font

---The screen setup (doc/script/menus.md): the dark end, the bright end, then the result, each on a picture. It
---shows once at a first start, before the main menu, and from Settings > Graphics at any time.
---@class ScreenSetupView: UIView
local ScreenSetupView = UICore.View {
    name = "ScreenSetup"
}

-- The pictures' width in design pixels.
local PICTURE_W = 1040

local KEYS = { "screenDark", "screenBright" }

---@param key string of GameState.render
---@param label string
---@param help string
---@return MenuRow
local function fitRow(key, label, help)
    return {
        kind = "slider", label = label, help = help, default = "0", min = -1, max = 1, step = 0.05,
        format = function(v)
            local percent = math.floor(v * 100 + 0.5)
            return percent > 0 and ("+" .. percent .. "%") or (percent .. "%")
        end,
        get = function() return GameState.render[key] end,
        set = function(v) GameState.render[key] = v end,
    }
end

local steps = {
    {
        picture = PicturePreview.darkEnd,
        rows = {
            fitRow("screenDark", "Dark areas",
                "Move the slider until the ship in the dark is only just visible. Lower, and dark places lose their "
                    .. "shapes; higher, and space turns grey."),
        },
    },
    {
        picture = PicturePreview.brightEnd,
        rows = {
            fitRow("screenBright", "Bright areas",
                "Raise the slider until the lightest plates run into the white behind them, then lower it until "
                    .. "every plate stands apart from the next one."),
        },
    },
    {
        picture = PicturePreview.scene,
        title = "Your screen",
        text = "This is how the game will look. The menus and the HUD are shown as they are at every value. "
            .. "Settings > Graphics brings this page back at any time.",
    },
}

local list = MenuRows("screen-setup")
local step, entered, isOpen = 1, {}, false
-- Where leaving leads, when not to the main menu.
local leaveTo

---Whether the setup still has to show itself: after a first start, in the game itself, not in a run nobody
---watches.
---@return boolean
function ScreenSetupView.isDue()
    return GameState.ui.screenSetupDue == true and __app__ == "LTheoryRedux" and not LimitTheoryRedux.testRun
end

---The main menu's first view: the setup when it is due.
---@return string
function ScreenSetupView.menuView()
    return ScreenSetupView.isDue() and "ScreenSetup" or "Main"
end

---Opens the setup on `page`, leaving to `toWhere()`.
---@param page UIPage
---@param toWhere fun()
function ScreenSetupView:openFrom(page, toWhere)
    leaveTo = toWhere
    page:setView(self.name)
end

---@return boolean
function ScreenSetupView:isOpen() return isOpen end

---@return integer
function ScreenSetupView:getStep() return step end

---Leaves the setup, keeping what was set or putting back what was there before it.
---@param keep boolean
local function finish(keep)
    if not keep then
        for _, key in ipairs(KEYS) do GameState.render[key] = entered[key] end
    end
    GameState.ui.screenSetupDue = false
    InitFiles:writeUserInits()
    local back = leaveTo
    leaveTo = nil
    if back then back() else UIRouter:getCurrentPage():setView("Main") end
end

function ScreenSetupView:skip() finish(false) end

---On to the next step; after the last one, done.
function ScreenSetupView:next()
    if step < #steps then step = step + 1 else finish(true) end
end

---A step back; from the first one, skips.
function ScreenSetupView:back()
    if step > 1 then step = step - 1 else finish(false) end
end

function ScreenSetupView:onInput() end
function ScreenSetupView:onUpdate(dt) end

function ScreenSetupView:onViewOpen(isPageOpen)
    step, isOpen = 1, true
    for _, key in ipairs(KEYS) do entered[key] = GameState.render[key] end
    PageKit.opened()
end

function ScreenSetupView:onViewClose(isPageClose) isOpen = false end

---@param width number
---@param height number
---@param keys PageKeys
local function body(width, height, keys)
    local shown = steps[step]
    local wide = math.min(PICTURE_W, width - 80)
    Gui:beginVerticalContainer()
    -- (the rows take the height the picture leaves)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding((width - wide) / 2, 24)
    Gui:setSpacing(16)
    PicturePreview.show(wide, shown.picture)
    if shown.rows then list:draw(shown.rows, keys) end
    Gui:endContainer()
end

---@param width number
local function side(width)
    local shown = steps[step]
    if shown.rows then
        list:help(width)
    else
        PageKit.about(width, shown.title, shown.text)
    end
end

---@param keys PageKeys
local function footer(keys)
    -- (in a game the game's own Escape comes here through Settings)
    if PageKit.action("Skip", nil, "Esc") or keys.escape and not GameState.paused then
        ScreenSetupView:skip()
        return
    end
    Style.fill()
    if PageKit.action("Reset") then
        for _, key in ipairs(KEYS) do GameState.render[key] = UserSettings.defaultOf("render", key) end
    end
    local last = step == #steps
    if PageKit.action(last and "Done" or "Next", Style.Button.Primary, "Enter") or keys.enter then
        ScreenSetupView:next()
    end
end

ScreenSetupView:addContent(PageKit.page {
    title = "SET UP YOUR SCREEN",
    subtitle = function() return "step " .. step .. " of " .. #steps end,
    back = function() ScreenSetupView:back() end,
    -- Escape skips (the footer), it doesn't step back.
    escape = false,
    header = function() end, body = body, side = side, footer = footer,
    hints = { { "Esc", "skip" }, { { "←", "→" }, "change" }, { "Enter", "next" } },
})

return ScreenSetupView
