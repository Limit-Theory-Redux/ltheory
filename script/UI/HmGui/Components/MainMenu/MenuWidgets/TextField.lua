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
---@field pad number|nil the gap left and right of the text (12)
---@field get fun(): string
---@field set fun(text: string)|nil
---@field commit fun(text: string)|nil
---@field focus fun()|nil
---@field toolTip string|function|nil

---A text field the player types in, in a dark box: it shows `get()` while it
---isn't being typed in (so it follows changes made elsewhere), and typing
---calls `set(text)`. With `commit` instead, what was typed counts once it's
---done: Enter or a click elsewhere calls `commit(text)`, Escape drops it.
---`focus()` is called as it's clicked into. `mono` sets it in a fixed-width
---font, for rules; `lines` above 1 wraps the text over that many lines.
---@param args MenuTextFieldArgs
local function TextField(args)
    local toolTip = makeToolTip(args.toolTip)
    local h, size, pad = args.h or 40, args.size or 22, args.pad or 12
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
        width = args.w - 2 * pad,
        align = { AlignHorizontal.Left, (args.lines or 1) > 1 and AlignVertical.Top or AlignVertical.Center },
        -- with a callback, the TextView copies what is typed into its text data
        callback = function()
            if args.set then args.set(ffi.string(view.state.textData():text())) end
        end,
    }

    ---With `commit`, what was typed counts as the field is let go of (`was`:
    ---whether it had the focus a frame ago); Enter and Escape let go of it.
    local function done(data, was)
        if focused and Input:isPressed(Button.KeyboardEscape) then
            data:setText(args.get())
            Gui:setFocus(false)
            focused = false
            return
        end
        if focused and (Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardNumpadEnter)) then
            Gui:setFocus(false)
            focused = false
        end
        if was and not focused then args.commit(ffi.string(data:text())) end
    end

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
        Gui:setMarginEx(pad, (args.lines or 1) > 1 and 8 or 0, pad, 0)
        view:render()
        local was = focused
        focused = Gui:hasFocus()
        if focused and not was and args.focus then args.focus() end
        if args.commit then done(data, was) end
        Gui:endContainer()
        Gui:endContainer()
        if toolTip then toolTip:render() end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuTextField = TextField

return TextField
