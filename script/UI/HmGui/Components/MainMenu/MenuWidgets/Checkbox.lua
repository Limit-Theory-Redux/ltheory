local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local makeToolTip, widget, isEnabled, checkHover, fieldBorder =
    Common.makeToolTip, Common.widget, Common.isEnabled, Common.hover, Common.fieldBorder

---A checkbox: a dark square with a teal square inside when on. When `label` is
---given, renders a single clickable row spanning the label and the 40×40 box
---(`labelAlign` "right", default, places the label to the left of `x` with
---`labelGap` pixels between them; "left" places it to the right of the box).
---@alias MenuCheckboxArgs { x: number, y: number, get: (fun(): boolean|number|nil), set: (fun(v: boolean)), enabled: (fun(): boolean)|nil, label: string|(fun(): string)|nil, labelGap: number|nil, labelWidth: number|nil, labelAlign: "left"|"right"|nil, toolTip: string|(fun(): string)|nil }

---@param enabled boolean
---@param hover boolean
---@param checked boolean|number|nil
local function drawBox(enabled, hover, checked)
    Gui:setBackgroundColor(hover and C.boxHover or C.box)
    Gui:setBorderWidth(2)
    Gui:setBorderColor(fieldBorder(enabled, false, hover))
    if checked then
        Gui:rect()
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        Gui:setFixedSize(22, 22)
        Gui:setBackgroundColor(enabled and C.check or C.disabled)
    end
end

---@param args MenuCheckboxArgs
---@return MenuWidget
local function Checkbox(args)
    local toolTip = makeToolTip(args.toolTip)
    local BOX = 40
    local gap = args.labelGap or 30
    local labelAlign = args.labelAlign or "right"
    return widget(function(_self, ctx)
        local enabled = isEnabled(args.enabled)
        local checked = args.get()
        ---@type boolean
        local hover
        local labelArg = args.label
        if labelArg then
            ---@type string
            local labelText
            if type(labelArg) == "function" then
                labelText = labelArg()
            else
                labelText = labelArg
            end
            if labelAlign == "left" then
                local labelW = args.labelWidth or math.max(0, (ctx.w or 400) - (args.x + BOX + gap))
                MenuStyle.beginAt(ctx, args.x, args.y, BOX + gap + labelW, BOX)
                hover = checkHover(enabled)
                Gui:beginStackContainer()
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setFixedSize(BOX, BOX)
                drawBox(enabled, hover, checked)
                Gui:endContainer()
                Gui:text(labelText, MenuStyle.fontOf("light", 27),
                    (not enabled and C.disabled) or (hover and C.textHover or C.label))
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                Gui:setFixedWidth(labelW)
                Gui:setTextAlign(AlignHorizontal.Left)
                Gui:setMaxWidth(labelW)
                Gui:endContainer()
            else
                local maxLeft = math.max(0, args.x - gap)
                local labelW = args.labelWidth or math.min(maxLeft, 340)
                MenuStyle.beginAt(ctx, args.x - gap - labelW, args.y, labelW + gap + BOX, BOX)
                hover = checkHover(enabled)
                Gui:text(labelText, MenuStyle.fontOf("light", 27),
                    (not enabled and C.disabled) or (hover and C.textHover or C.label))
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setFixedWidth(labelW)
                Gui:setTextAlign(AlignHorizontal.Right)
                Gui:setMaxWidth(labelW)
                Gui:beginStackContainer()
                Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
                Gui:setFixedSize(BOX, BOX)
                drawBox(enabled, hover, checked)
                Gui:endContainer()
                Gui:endContainer()
            end
        else
            MenuStyle.beginAt(ctx, args.x, args.y, BOX, BOX)
            hover = checkHover(enabled)
            drawBox(enabled, hover, checked)
            Gui:endContainer()
        end
        if toolTip then toolTip:render() end
        if hover and MenuStyle.clicked() then
            MenuStyle.playClick()
            args.set(not checked)
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuCheckbox = Checkbox

return Checkbox
