--- Widgets for the main menu screens, in the style of `UI/HmGui/Styles/MenuStyle.lua`:
--- one file per widget in this folder, each adding itself to `UIComponent` as
--- `UIComponent.Menu<Name>`. This file holds what they share.
---
--- Every widget is placed at a design position (x, y in design pixels, see
--- MenuStyle) inside its parent: `MenuScreen` at the top, then `MenuSidebar`,
--- `MenuPanel` (a panel or a modal) and their children. A widget's `render`
--- takes the parent's `MenuContext`; at the top of a view it computes its own.
---
--- Values are read every frame through `get`/`getIndex` functions and changed
--- through `set`/`setIndex`, so a widget can be made once and kept.
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

local Common = {}

---Read a value that may be given as a function.
function Common.value(v, ...)
    if type(v) == "function" then
        return v(...)
    end
    return v
end

---A tooltip for a widget, or nil. Render it right after the widget's container.
function Common.makeToolTip(text)
    if not text then
        return nil
    end
    return UIComponent.ToolTip { text = function() return Common.value(text) end }
end

---Render children that are given as a list, or as a function returning one.
function Common.renderChildren(children, ctx)
    for _, child in ipairs(Common.value(children) or {}) do
        if type(child) == "function" then
            child = child()
        end
        if child then
            child:render(ctx)
        end
    end
end

---A widget table the views can hold: `render(self, ctx)`, and a `state` so a
---view can render it at its top level.
function Common.widget(render)
    return { state = {}, render = render }
end

-- The glyphs a small button shows: strokes from (x0, y0) to (x1, y1), as
-- fractions of the button, and their width in design pixels.
local GLYPHS = {
    edit = { { 0.38, 0.62, 0.70, 0.30, 4.5 }, { 0.27, 0.73, 0.33, 0.67, 2 } },
    up = { { 0.5, 0.74, 0.5, 0.27, 2 }, { 0.31, 0.45, 0.5, 0.26, 2 }, { 0.69, 0.45, 0.5, 0.26, 2 } },
    down = { { 0.5, 0.26, 0.5, 0.73, 2 }, { 0.31, 0.55, 0.5, 0.74, 2 }, { 0.69, 0.55, 0.5, 0.74, 2 } },
    remove = { { 0.32, 0.32, 0.68, 0.68, 2 }, { 0.68, 0.32, 0.32, 0.68, 2 } },
}
local GLYPH_OFF = Color(0.31, 0.33, 0.37, 1.00)

---A small square button showing glyph `name` ("edit", "up", "down" or
---"remove"), `size` design pixels wide at x, y in its parent. Returns whether
---it was clicked this frame (never while not `enabled`).
---@param ctx MenuContext
---@param x number
---@param y number
---@param size number
---@param name string
---@param enabled boolean
---@param toolTip table|nil from `makeToolTip`
---@return boolean
function Common.glyphButton(ctx, x, y, size, name, enabled, toolTip)
    local C = MenuStyle.color
    MenuStyle.beginAt(ctx, x, y, size, size)
    local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(hover and C.buttonHover or C.button)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.buttonBorder)
    local color = enabled and (hover and C.textHover or C.text) or GLYPH_OFF
    for _, stroke in ipairs(GLYPHS[name]) do
        Gui:strokeBetween(color, stroke[1], stroke[2], stroke[3], stroke[4], 0, stroke[5])
        Gui:setFixedSize(size, size)
        Gui:setPosition(0, 0)
        Gui:setStrokeRoundCaps(true)
    end
    Gui:endContainer()
    if toolTip and enabled then toolTip:render() end
    if hover and MenuStyle.clicked() then
        MenuStyle.playClick()
        return true
    end
    return false
end

return Common
