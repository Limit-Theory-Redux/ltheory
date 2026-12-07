local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local C = MenuStyle.color
local makeToolTip, widget = Common.makeToolTip, Common.widget

local IN_USE = Color(0.62, 0.83, 1.00, 1.00) -- "IN USE"
local SWITCHER_OFF = Color(0.40, 0.42, 0.46, 0.80) -- the ring of a mode off the quick switcher
local H, ROW_H, ICON, ARROW_W, RING_W, TAG_W = 40, 36, 26, 38, 40, 78

---@class MenuModeDropdownArgs
---@field x number
---@field y number
---@field w number
---@field modes fun(): string[] the modes' ids, in order
---@field mode fun(id: string): table|nil mode `id`: its name, icon and whether it's on the switcher
---@field inUse fun(): string the mode in use
---@field picked fun(): string the mode picked
---@field pick fun(id: string)
---@field toolTip string|function|nil

---A mode's icon, its name and, when `inUse`, "IN USE" at the right, in the
---stack container begun (`w` by `h`), keeping `right` free at its right.
local function modeLine(mode, w, h, right, inUse, color, size)
    HudModeIcons.draw(mode.icon, 24, h / 2, ICON, color)
    local nameW = w - 48 - right - (inUse and TAG_W or 0)
    Gui:beginStackContainer()
    Gui:setPosition(48, 0)
    Gui:setFixedSize(nameW, h)
    Gui:text(mode.name, MenuStyle.fontOf("light", size), color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(nameW) -- a longer name ends with "…"
    Gui:endContainer()
    if inUse then
        Gui:beginStackContainer()
        Gui:setPosition(w - right - TAG_W, 0)
        Gui:setFixedSize(TAG_W - 8, h)
        Gui:text("IN USE", MenuStyle.fontOf("regular", 15), IN_USE)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:endContainer()
    end
end

---A dropdown of the HUD's modes. The field shows the picked mode's icon and
---name, and "IN USE" when the HUD is in it. Open, the list below it shows
---every mode in its order, each with its icon, name, "IN USE" and a ring at
---its right: solid blue for a mode on the quick switcher, dashed grey for one
---off it. Picking a mode calls `pick(id)`.
---@param args MenuModeDropdownArgs
local function ModeDropdown(args)
    local toolTip = makeToolTip(args.toolTip)
    local open = false

    local dropdown
    dropdown = widget(function(self, ctx)
        local picked, inUse = args.picked(), args.inUse()
        local mode = args.mode(picked)
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, H)
        local hoverField = Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hoverField and C.fieldHover or C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
        if mode then modeLine(mode, args.w, H, ARROW_W, picked == inUse, C.text, 24) end
        Gui:rect()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Stretch)
        Gui:setFixedWidth(ARROW_W)
        Gui:setBackgroundColor(C.arrowBox)
        Gui:triangle(C.arrow, 0, 0, 1, 0, 0.5, 1, false)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setFixedSize(22, 17)
        Gui:setMarginEx(0, 0, 8, 0)
        Gui:endContainer()
        if toolTip and not open then toolTip:render() end

        if hoverField and MenuStyle.clicked() then
            MenuStyle.playClick()
            open = not open
        elseif open then
            self:renderList(args.modes(), picked, inUse)
        end
    end)

    ---The open list, on a layer of its own below the field, as wide as it.
    dropdown.renderList = function(self, ids, picked, inUse)
        local w = args.w
        Gui:beginLayerBelow()
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setFixedWidth(w)
        Gui:setPadding(0, 4)
        Gui:setBackgroundColor(C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
        local chosen
        for _, id in ipairs(ids) do
            local mode = args.mode(id)
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
            Gui:setFixedHeight(ROW_H)
            local hover = Gui:isMouseOver(FocusType.Mouse)
            if hover then
                Gui:setBackgroundColor(C.listHover)
            elseif id == picked then
                Gui:setBackgroundColor(C.listSelected)
            end
            local color = hover and C.textHover or C.text
            modeLine(mode, w - 4, ROW_H, RING_W, id == inUse, color, 22)
            if mode.switcher then
                Gui:annulus(C.check, 4, false) -- solid, in the switcher checkbox's blue
            else
                Gui:annulus(SWITCHER_OFF, 2, false)
                Gui:setStrokeDash(2.5, 4, 0)
            end
            Gui:setFixedSize(20, 20)
            Gui:setPosition(w - 4 - RING_W + 10, (ROW_H - 20) / 2)
            Gui:endContainer()
            if hover and MenuStyle.clicked() then chosen = id end
        end
        Gui:endContainer()
        local hoverList = Gui:isMouseOver(FocusType.Mouse)
        Gui:endLayer()

        if chosen then
            MenuStyle.playClick()
            open = false
            args.pick(chosen)
        elseif MenuStyle.clicked() and not hoverList then
            open = false
        end
    end

    return dropdown
end

-- Add to the global UIComponent table
UIComponent.MenuModeDropdown = ModeDropdown

return ModeDropdown
