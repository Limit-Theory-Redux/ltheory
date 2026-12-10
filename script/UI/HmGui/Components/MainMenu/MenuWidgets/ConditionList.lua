local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")
local C = MenuStyle.color
local value, makeToolTip, widget, glyphButton = Common.value, Common.makeToolTip, Common.widget, Common.glyphButton

local BUTTON, EDGE = 31, 7
local BAD = Color(0.96, 0.45, 0.40, 1.00) -- a condition that doesn't read

---@class MenuConditionListArgs
---@field x number
---@field y number
---@field w number
---@field h number|function|nil a row's height (60)
---@field pitch fun(): number from one row to the next
---@field conditions fun(): table[] the conditions ({ name, label, expr })
---@field edit fun(i: integer)
---@field editTip string|nil

---The list of conditions in Settings: a row per condition, each with its
---label, below it `name = rule` in a fixed-width font (red when the rule
---doesn't read), and a button to edit it. Rows are `h` high (a number or a
---function; below 50 they show only the label) and `pitch()` apart.
---@param args MenuConditionListArgs
local function ConditionList(args)
    local editTip = makeToolTip(args.editTip)
    return widget(function(self, ctx)
        local conditions = args.conditions()
        local pitch, h = args.pitch(), value(args.h) or 60
        local size, both = math.min(BUTTON, h - 8), h >= 50
        local textW = args.w - 14 - EDGE - BUTTON - 10
        local codeFont = Cache.Font("FiraMono", 15)
        for i, c in ipairs(conditions) do
            MenuStyle.beginAt(ctx, args.x, args.y + (i - 1) * pitch, args.w, h)
            Gui:setBackgroundColor(C.cell)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(C.bandRule)
            Gui:beginStackContainer()
            Gui:setPosition(14, both and 4 or 0)
            Gui:setFixedHeight(both and 30 or h)
            Gui:text(c.label or c.name, MenuStyle.fontOf("regular", 21), C.text)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMaxWidth(textW)
            Gui:endContainer()
            local ok = HudRules.compile(c.expr or "", conditions, c.name).ok
            if both then
                Gui:beginStackContainer()
                Gui:setPosition(14, 32)
                Gui:setFixedHeight(22)
                Gui:text(c.name .. " = " .. (c.expr or ""), codeFont, ok and C.dim or BAD)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setMaxWidth(textW)
                Gui:endContainer()
            end
            local edit = glyphButton(MenuStyle.inside(ctx), args.w - EDGE - size, (h - size) / 2, size, "edit",
                true, editTip)
            Gui:endContainer()
            if edit then args.edit(i) end
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuConditionList = ConditionList

return ConditionList
