local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local C = MenuStyle.color
local makeToolTip, widget = Common.makeToolTip, Common.widget

local MARK = Color(0.90, 0.97, 1.00, 1.00) -- the line under the mode in use
local SWITCHER_OFF = Color(0.40, 0.42, 0.46, 1.00)

---@class MenuModeTabsArgs
---@field x number
---@field y number
---@field w number the row's width: as many tabs as fit show
---@field h number|nil a tab's height (58)
---@field tabW number|nil a tab's width (200)
---@field gap number|nil between two tabs (22)
---@field modes fun(): string[] the modes' ids, in order
---@field mode fun(id: string): table|nil mode `id`: its name, icon and whether it's on the switcher
---@field inUse fun(): string the mode in use
---@field picked fun(): string the mode picked
---@field pick fun(id: string)
---@field setOnSwitcher fun(id: string, on: boolean)
---@field toolTip string|function|nil
---@field switcherTip string|function|nil

---A row of HUD mode tabs, side by side: each the mode's icon and name, the
---picked one filled blue, a bright line under the mode in use, and at its
---right a toggle for whether the mode is on the quick switcher. Click a tab to
---pick it, its toggle to put it on the switcher or take it off. As many tabs
---as fit in `w` show.
---@param args MenuModeTabsArgs
local function ModeTabs(args)
    local toolTip, switcherTip = makeToolTip(args.toolTip), makeToolTip(args.switcherTip)
    local h, tabW, gap = args.h or 58, args.tabW or 200, args.gap or 22

    -- The tab at `x`: the mode's icon and name, filled blue when `chosen`, the
    -- bright line under it when `inUse`. Returns whether the mouse is over it.
    local function drawTab(ctx, x, mode, chosen, inUse)
        MenuStyle.beginAt(ctx, x, args.y, tabW, h)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        if chosen then
            Gui:setBackgroundColor(hover and C.fillHover or C.fill)
        else
            Gui:setBackgroundColor(hover and C.fieldHover or C.field)
            Gui:setBorderWidth(2)
            Gui:setBorderColor(C.fieldBorder)
        end
        local textColor = chosen and C.fieldText or C.text
        HudModeIcons.draw(mode.icon, 27, h / 2, 30, textColor)
        Gui:beginStackContainer()
        Gui:setFixedSize(tabW - 52 - 40, h)
        Gui:setPosition(52, 0)
        Gui:text(mode.name, MenuStyle.fontOf("light", 22), textColor)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        if inUse then
            Gui:rect()
            Gui:setBackgroundColor(MARK)
            Gui:setFixedSize(tabW - 20, 4)
            Gui:setPosition(10, h - 5)
        end
        Gui:endContainer()
        return hover
    end

    -- The tab at `x` for mode `id`; a click picks it.
    local function tab(ctx, x, id, mode, chosen, inUse)
        local hover = drawTab(ctx, x, mode, chosen, inUse)
        if toolTip then toolTip:render() end
        if hover and not chosen and MenuStyle.clicked() then
            MenuStyle.playClick()
            args.pick(id)
        end
    end

    -- The switcher toggle on top of the tab at `x`, ringed while the mode is
    -- on the quick switcher; a click puts it on or takes it off.
    local function switcherToggle(ctx, x, id, mode, chosen)
        MenuStyle.beginAt(ctx, x + tabW - 38, args.y + h / 2 - 15, 30, 30)
        local over = Gui:isMouseOver(FocusType.Mouse)
        if over then Gui:setBackgroundColor(chosen and C.fillHover or C.fieldHover) end
        local textColor = chosen and C.fieldText or C.text
        Gui:annulus(mode.switcher and textColor or SWITCHER_OFF, 3.5, false)
        Gui:setStrokeDash(7, 2.4, 0)
        Gui:setFixedSize(20, 20)
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:endContainer()
        if switcherTip then switcherTip:render() end
        if over and MenuStyle.clicked() then
            MenuStyle.playClick()
            args.setOnSwitcher(id, not mode.switcher)
        end
    end

    return widget(function(self, ctx)
        local ids = args.modes()
        local fit = math.max(1, math.floor((args.w + gap) / (tabW + gap)))
        local picked, inUse = args.picked(), args.inUse()
        for i = 1, math.min(#ids, fit) do
            local id = ids[i]
            local mode = args.mode(id)
            local x = args.x + (i - 1) * (tabW + gap)
            tab(ctx, x, id, mode, id == picked, id == inUse)
            switcherToggle(ctx, x, id, mode, id == picked)
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuModeTabs = ModeTabs

return ModeTabs
