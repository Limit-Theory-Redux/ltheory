local UIMouse = require("Input.UIMouse")
local MessageLogPanel = require("UI.HmGui.Views.Gameplay.MessageLogPanel")
local Sfx = require("Shared.Audio.Sfx")
local E = require("UI.HmGui.Styles.EdgeStyle")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")
local HudLanes = require("UI.HmGui.Components.Hud.HudLanes")

-- The bottom of the flight HUD: the strip that darkens the bottom edge so
-- the log, the action bar and the sensor read over any background
-- (`MenuBarPanel.strip`, drawn under them), and along its left a slim row
-- of the drawer's tabs and the other screens, each with its key: click it
-- or learn the key.

local MenuBarPanel = {}

local C = E.color

--- The height of a row, design pixels, and its distance from the bottom/left.
MenuBarPanel.HEIGHT = 20
MenuBarPanel.BOTTOM = 22
MenuBarPanel.LEFT = 32
MenuBarPanel.SPACING = 16
MenuBarPanel.COMPACT_SPACING = 12
MenuBarPanel.ROW_GAP = 4
MenuBarPanel.ACTION_BAR_GAP = 16

---@alias MenuBarItem { key: string, label: string, active: boolean, fn: fun() }

---@return Meridian|nil
local function flying()
    local game = Meridian
    if not (game and game.playerShip and game.isTravelGame and game:isTravelGame()) then
        return nil
    end
    if game.isFlightHudVisible then
        if not game:isFlightHudVisible() then return nil end
    elseif game.docked or game.hudHidden then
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

--- Estimate a single menu item's design-pixel width at `scale`.
---@param key string
---@param label string
---@param scale number
---@return number
function MenuBarPanel.measureItemWidth(key, label, scale)
    local effKey = E.effectiveSize(E.type.mono, scale)
    local effLabel = E.effectiveSize(E.type.caption, scale)
    local keyW = #key * effKey * 0.62
    local labelW = #label * effLabel * 0.58
    local keyFont = E.mono(E.type.mono, true, scale)
    if keyFont and keyFont.getSize then
        local sz = keyFont:getSize(key)
        if sz and sz.z and sz.z > 0 then keyW = sz.z end
    end
    local labelFont = E.font(E.type.caption, "medium", scale)
    if labelFont and labelFont.getSize then
        local sz = labelFont:getSize(label)
        if sz and sz.z and sz.z > 0 then labelW = sz.z end
    end
    return math.ceil(keyW + 5 + labelW + 2)
end

--- Compute total width of a slice of item widths separated by `spacing`.
---@param widths number[]
---@param first integer
---@param last integer
---@param spacing number
---@return number
local function spanWidth(widths, first, last, spacing)
    if last < first then return 0 end
    ---@type number
    local total = (last - first) * spacing
    for i = first, last do
        local iw = widths[i]
        if iw then total = total + iw end
    end
    return total
end

--- Partition `items` into 1 row if they fit within `maxWidth` at `MenuBarPanel.SPACING`,
--- otherwise wrap into a balanced 2-row (or greedy multi-row) compact layout.
---@param items MenuBarItem[]
---@param maxWidth number
---@param scale number
---@return MenuBarItem[][], number, number
function MenuBarPanel.layoutRows(items, maxWidth, scale)
    local n = #items
    if n == 0 then return {}, MenuBarPanel.SPACING, 0 end

    ---@type number[]
    local widths = {}
    for i = 1, n do
        widths[i] = MenuBarPanel.measureItemWidth(items[i].key, items[i].label, scale)
    end

    local singleW = spanWidth(widths, 1, n, MenuBarPanel.SPACING)
    if maxWidth <= 0 or singleW <= maxWidth then
        return { items }, MenuBarPanel.SPACING, singleW
    end

    local spacing = MenuBarPanel.COMPACT_SPACING
    local split = math.ceil(n / 2)
    local firstW = spanWidth(widths, 1, split, spacing)
    local secondW = split < n and spanWidth(widths, split + 1, n, spacing) or 0
    if firstW <= maxWidth and secondW <= maxWidth then
        ---@type MenuBarItem[]
        local row1 = {}
        ---@type MenuBarItem[]
        local row2 = {}
        for i = 1, split do row1[#row1 + 1] = items[i] end
        for i = split + 1, n do row2[#row2 + 1] = items[i] end
        local maxRowW = firstW > secondW and firstW or secondW
        return { row1, row2 }, spacing, maxRowW
    end

    -- Greedy fallback when even a balanced 2-row split exceeds maxWidth
    ---@type MenuBarItem[][]
    local rows = {}
    ---@type MenuBarItem[]
    local cur = {}
    local curW = 0
    local maxRowW = 0
    for i = 1, n do
        local iw = widths[i]
        local nextW = #cur == 0 and iw or (curW + spacing + iw)
        if #cur > 0 and nextW > maxWidth then
            rows[#rows + 1] = cur
            if curW > maxRowW then maxRowW = curW end
            cur = { items[i] }
            curW = iw
        else
            cur[#cur + 1] = items[i]
            curW = nextW
        end
    end
    if #cur > 0 then
        rows[#rows + 1] = cur
        if curW > maxRowW then maxRowW = curW end
    end
    return rows, spacing, maxRowW
end

---@param key string
---@param label string
---@param active boolean
---@param rowH number
---@return boolean, boolean
local function item(key, label, active, rowH)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(rowH)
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

    local s = E.hudScale()
    local rowH = math.max(MenuBarPanel.HEIGHT, math.ceil(E.effectiveSize(E.type.caption, s) * 1.25))
    local anyHover = false
    ---@type (fun())|nil
    local action = nil

    local tab = game.getDrawerTab and game:getDrawerTab() or nil
    local overviewShown = game.isOverviewShown and game:isOverviewShown() or false
    ---@type MenuBarItem[]
    local items = {}
    for _, t in ipairs(require("UI.HmGui.Views.Gameplay.WindowsPanel").TABS) do
        items[#items + 1] = { key = ControlsHelp.keyOf(t.binding) or "", label = t.label, active = tab == t.id,
            fn = function() game:toggleWindow(t.id) end }
    end
    items[#items + 1] = { key = ControlsHelp.keyOf(GeneralActions.Overview) or "R", label = "Overview",
        active = overviewShown,
        fn = function() game:setOverview(not overviewShown) end }
    items[#items + 1] = { key = ControlsHelp.keyOf(GeneralActions.CycleMapMode) or "M", label = "Map",
        active = false, fn = function() game:setMapMode(1) end }
    items[#items + 1] = { key = ControlsHelp.keyOf(GeneralActions.MessageLog) or "L", label = "Log",
        active = MessageLogPanel.shown,
        fn = function() MessageLogPanel.toggle() end }

    local maxWidth = HudLanes.bottomLeftMaxWidth(MenuBarPanel.LEFT, MenuBarPanel.ACTION_BAR_GAP, s)
    local rows, spacing = MenuBarPanel.layoutRows(items, maxWidth, s)
    local totalH = #rows * rowH + math.max(0, #rows - 1) * MenuBarPanel.ROW_GAP

    Gui:beginStackContainer()
    Gui:setScale(s)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setPaddingEx(MenuBarPanel.LEFT, 0, 0, MenuBarPanel.BOTTOM)

    ---@type boolean
    local over
    if #rows <= 1 then
        Gui:beginHorizontalContainer()
        over = Gui:isMouseOver(FocusType.Scroll)
        Gui:setSpacing(spacing)
        for _, it in ipairs(rows[1] or {}) do
            local h, clicked = item(it.key, it.label, it.active, rowH)
            if h then anyHover = true end
            if clicked then action = it.fn end
        end
    else
        Gui:beginVerticalContainer()
        over = Gui:isMouseOver(FocusType.Scroll)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
        Gui:setSpacing(MenuBarPanel.ROW_GAP)
        for _, rowItems in ipairs(rows) do
            Gui:beginHorizontalContainer()
            Gui:setSpacing(spacing)
            for _, it in ipairs(rowItems) do
                local h, clicked = item(it.key, it.label, it.active, rowH)
                if h then anyHover = true end
                if clicked then action = it.fn end
            end
            Gui:endContainer()
        end
    end

    local barPos, barSize = Gui:containerPos(), Gui:containerSize()
    local fallbackTop = HudLanes.fromBottomWindowY(MenuBarPanel.BOTTOM + totalH, s)
    local topY = (barSize.y > 0) and barPos.y or fallbackTop
    HudLanes.reserveBottomLeft(topY)

    Gui:endContainer()
    Gui:endContainer()

    if over or anyHover then UIMouse.claim() end
    if action then
        Sfx.play("ui_click", 0.7)
        action()
    end
end

return MenuBarPanel
