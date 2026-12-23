local CursorManager = require("Input.CursorManager")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local makeToolTip, widget, isEnabled, checkHover, fieldBorder =
    Common.makeToolTip, Common.widget, Common.isEnabled, Common.hover, Common.fieldBorder

---A bordered single-line text field in the main menu style, wrapping
---`TextEntry.text` with full-container hit targeting, full-height `TextView`
---sizing, `text` cursor coverage across padding, focus border styling, and
---stable placeholder sibling ordering.
---@alias MenuTextFieldArgs { x: number, y: number, w: number, h: number|nil, id: string, get: (fun(): string), set: (fun(text: string)), placeholder: string|nil, size: number|nil, pad: number|nil, enabled: (fun(): boolean)|nil, toolTip: string|(fun(): string)|nil }

---@param args MenuTextFieldArgs
---@return MenuWidget
local function TextField(args)
    local toolTip = makeToolTip(args.toolTip)
    local h = args.h or 40
    local pad = args.pad or 10
    local size = args.size or 24
    ---@type TextEntryOptions
    local entryOpts = {
        width = args.w - pad * 2,
        height = h,
        size = size,
        family = MenuStyle.font.regular,
        color = C.fieldText,
        selection = C.selection,
    }
    local focused = false
    local hoverText = false

    return widget(function(_self, ctx)
        local enabled = isEnabled(args.enabled)
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, h)
        local hoverOuter = checkHover(enabled, "text")
        local hover = hoverOuter or (enabled and hoverText)
        if hover and not hoverOuter then
            CursorManager:want("text")
        end
        Gui:setBackgroundColor(hover and C.fieldHover or C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(fieldBorder(enabled, focused, hover))

        -- First child: the TextEntry container (always first so sibling order
        -- before TextView stays stable and keyboard focus never drops).
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
        Gui:setMarginEx(pad, 0, pad, 0)
        local text = args.get()
        TextEntry.text(args.id, text, entryOpts, args.set):render()
        if enabled and hoverOuter and MenuStyle.clicked() then
            Gui:setFocus(true)
        end
        focused = enabled and Gui:hasFocus() or false
        hoverText = Gui:isMouseOver(FocusType.Mouse)
        Gui:endContainer()

        -- Draw placeholder after TextEntry (always a widget) so sibling order stays stable
        if args.placeholder then
            Gui:text(text == "" and args.placeholder or "", MenuStyle.fontOf("regular", size), C.dim)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginEx(pad + 1, 0, 0, 0)
        end

        Gui:endContainer()
        if toolTip then toolTip:render() end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuTextField = TextField

return TextField
