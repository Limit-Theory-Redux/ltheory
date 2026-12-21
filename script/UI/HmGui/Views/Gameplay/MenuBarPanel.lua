local UIMouse = require("Input.UIMouse")
local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
local Sfx = require("Shared.Audio.Sfx")
local E = require("UI.HmGui.Styles.EdgeStyle")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")

-- The bottom of the flight HUD: the strip that darkens the bottom edge so
-- the log, the action bar and the sensor read over any background
-- (`MenuBarPanel.strip`, drawn under them), and along its left a slim row
-- of the drawer's tabs and the other screens, each with its key: click it
-- or learn the key.

local MenuBarPanel = {}

local C = E.color

--- The height of the row, design pixels, and its distance from the bottom.
MenuBarPanel.HEIGHT = 20
MenuBarPanel.BOTTOM = 22

---@return Meridian|nil
local function flying()
    local game = Meridian
    if not (game and game.playerShip and game.isTravelGame and game:isTravelGame())
        or game.docked or game.hudHidden or (game.mapMode or 0) ~= 0 or game.pauseMenuOpen then
        return nil
    end
    return game
end

--- The dark strip along the bottom edge, under the bottom panels.
function MenuBarPanel.strip()
    if not flying() then return end
    Gui:beginStackContainer()
    Gui:setScale(E.hudScale())
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    E.fade("bottom", 70, 90, 0.98)
    Gui:endContainer()
end

local function item(key, label, active)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(MenuBarPanel.HEIGHT)
    Gui:setSpacing(5)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:text(key, E.mono(E.type.mono, true), active and C.teal or C.sub)
    Gui:text(label, E.font(E.type.caption, "medium"), (active or hover) and C.text or C.sub)
    Gui:endContainer()
    return hover, hover and Input:mouse():isPressed(MouseControl.Left)
end

function MenuBarPanel.render()
    local game = flying()
    if not game then return end

    local anyHover = false
    ---@type (fun())|nil
    local action = nil

    Gui:beginStackContainer()
    Gui:setScale(E.hudScale())
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setPaddingEx(32, 0, 0, MenuBarPanel.BOTTOM)

    Gui:beginHorizontalContainer()
    local over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setSpacing(16)

    local tab = game.drawerTab
    ---@type { key: string, label: string, active: boolean, fn: fun() }[]
    local items = {}
    for _, t in ipairs(require("UI.HmGui.Views.Gameplay.WindowsPanel").TABS) do
        items[#items + 1] = { key = ControlsHelp.keyOf(t.binding) or "", label = t.label, active = tab == t.id,
            fn = function() game:toggleWindow(t.id) end }
    end
    items[#items + 1] = { key = ControlsHelp.keyOf(GeneralActions.Overview) or "R", label = "Overview",
        active = game.overviewShown == true,
        fn = function() game:setOverview(not game.overviewShown) end }
    items[#items + 1] = { key = ControlsHelp.keyOf(GeneralActions.CycleMapMode) or "M", label = "Map",
        active = false, fn = function() game:setMapMode(1) end }
    items[#items + 1] = { key = ControlsHelp.keyOf(GeneralActions.MessageLog) or "L", label = "Log",
        active = MessageLogPanel.shown,
        fn = function() MessageLogPanel.toggle() end }

    for _, it in ipairs(items) do
        local h, clicked = item(it.key, it.label, it.active)
        if h then anyHover = true end
        if clicked then action = it.fn end
    end

    Gui:endContainer()
    Gui:endContainer()

    if over or anyHover then UIMouse.claim() end
    if action then
        Sfx.play("ui_click", 0.7)
        action()
    end
end

return MenuBarPanel
