local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local C = MenuStyle.color
local makeToolTip, widget = Common.makeToolTip, Common.widget

local MARK = Color(0.90, 0.97, 1.00, 1.00) -- the line under the mode in use
local SWITCHER_OFF = Color(0.40, 0.42, 0.46, 1.00)

---A row of HUD mode tabs, side by side: each the mode's icon and name, the
---picked one filled blue, a bright line under the mode in use, and at its
---right a toggle for whether the mode is on the quick switcher. Click a tab to
---pick it, its toggle to put it on the switcher or take it off. As many tabs
---as fit in `w` show.
---@param args { x: number, y: number, w: number, h: number|nil, tabW: number|nil, gap: number|nil, modes: fun(): string[], mode: fun(id: string): table|nil, inUse: fun(): string, picked: fun(): string, pick: fun(id: string), setOnSwitcher: fun(id: string, on: boolean), toolTip: string|function|nil, switcherTip: string|function|nil }
local function ModeTabs(args)
    local toolTip, switcherTip = makeToolTip(args.toolTip), makeToolTip(args.switcherTip)
    local h, tabW, gap = args.h or 58, args.tabW or 200, args.gap or 22
    return widget(function(self, ctx)
        local ids = args.modes()
        local fit = math.max(1, math.floor((args.w + gap) / (tabW + gap)))
        local picked, inUse = args.picked(), args.inUse()
        for i = 1, math.min(#ids, fit) do
            local id = ids[i]
            local mode = args.mode(id)
            local x = args.x + (i - 1) * (tabW + gap)
            local chosen = id == picked
            -- the tab: icon and name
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
            if id == inUse then
                Gui:rect()
                Gui:setBackgroundColor(MARK)
                Gui:setFixedSize(tabW - 20, 4)
                Gui:setPosition(10, h - 5)
            end
            Gui:endContainer()
            if toolTip then toolTip:render() end
            if hover and not chosen and MenuStyle.clicked() then
                MenuStyle.playClick()
                args.pick(id)
            end
            -- the switcher toggle, on top of the tab
            MenuStyle.beginAt(ctx, x + tabW - 38, args.y + h / 2 - 15, 30, 30)
            local over = Gui:isMouseOver(FocusType.Mouse)
            if over then Gui:setBackgroundColor(chosen and C.fillHover or C.fieldHover) end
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
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuModeTabs = ModeTabs

return ModeTabs
