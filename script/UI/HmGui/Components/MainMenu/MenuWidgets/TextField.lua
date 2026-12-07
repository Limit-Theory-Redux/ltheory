local ffi = require("ffi")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color
local makeToolTip, widget = Common.makeToolTip, Common.widget

---@class MenuTextFieldArgs
---@field x number
---@field y number
---@field w number
---@field h number|nil its height (40)
---@field size number|nil the text size (22)
---@field mono boolean|nil
---@field lines integer|nil
---@field get fun(): string
---@field set fun(text: string)
---@field toolTip string|function|nil

---A text field the player types in, in a dark box: it shows `get()` while it
---isn't being typed in (so it follows changes made elsewhere), and typing
---calls `set(text)`. `mono` sets it in a fixed-width font, for rules;
---`lines` above 1 wraps the text over that many lines.
---@param args MenuTextFieldArgs
local function TextField(args)
    local toolTip = makeToolTip(args.toolTip)
    local h, size = args.h or 40, args.size or 22
    local focused = false
    local view
    view = UIComponent.TextView {
        text = args.get(),
        editable = true,
        multiline = (args.lines or 1) > 1,
        style = {
            font = { size = size, family = args.mono and "Fira Mono" or "Unageo" },
            brush = C.fieldText,
            selectionBrush = C.selection,
            cursorBrush = C.text,
        },
        width = args.w - 24,
        align = { AlignHorizontal.Left, (args.lines or 1) > 1 and AlignVertical.Top or AlignVertical.Center },
        -- with a callback, the TextView copies what is typed into its text data
        callback = function() args.set(ffi.string(view.state.textData():text())) end,
    }

    return widget(function(self, ctx)
        local data = view.state.textData()
        local text = args.get()
        if not focused and text ~= ffi.string(data:text()) then data:setText(text) end
        MenuStyle.beginAt(ctx, args.x, args.y, args.w, h)
        Gui:setBackgroundColor(focused and C.box or C.arrowBox)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(focused and C.fill or C.fieldBorder)
        Gui:setClipping(true)
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
        Gui:setMarginEx(12, (args.lines or 1) > 1 and 8 or 0, 12, 0)
        view:render()
        focused = Gui:hasFocus()
        Gui:endContainer()
        Gui:endContainer()
        if toolTip then toolTip:render() end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuTextField = TextField

return TextField
