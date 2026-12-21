--- The look of the main menu screens, after BFett's start menu mockups: a fixed
--- sidebar on the left, content in one dark bordered panel or a centred modal.
---
--- Sizes are design pixels on a 2000 x 1125 screen, scaled to the window by HmGui
--- (`MenuScreen` sets `Gui:setScale`, see `MenuStyle.context`). The widgets that use
--- this live in
--- `UI/HmGui/Components/MainMenu/MenuWidgets/` (one file per widget).
local Cache = require("Render.Cache")
local MenuStyle = {}

MenuStyle.DESIGN_WIDTH = 2000
MenuStyle.DESIGN_HEIGHT = 1125

-- Sidebar: left edge and width in design pixels; it is always as tall as the window.
MenuStyle.SIDEBAR_X = 45
MenuStyle.SIDEBAR_WIDTH = 333

-- The Edge look (UI/HmGui/Styles/EdgeStyle): Roboto, neutral greys, one
-- teal accent, hairlines rather than boxes.
MenuStyle.font = {
    light = "RobotoLight",
    regular = "Roboto",
    medium = "RobotoMedium",
}

MenuStyle.color = {
    sidebar      = Color(0.024, 0.031, 0.047, 0.00), -- the fade behind it is drawn by the sidebar
    rule         = Color(1.00, 1.00, 1.00, 0.08),
    text         = Color(0.89, 0.91, 0.93, 1.00),
    textHover    = Color(0.95, 0.96, 0.97, 1.00),
    label        = Color(0.76, 0.79, 0.82, 1.00),
    dim          = Color(0.55, 0.58, 0.62, 1.00),
    disabled     = Color(0.40, 0.43, 0.47, 1.00),
    heading      = Color(0.25, 0.82, 0.75, 1.00),
    subheading   = Color(0.25, 0.82, 0.75, 1.00),
    panel        = Color(0.03, 0.04, 0.055, 0.94),
    panelBorder  = Color(1.00, 1.00, 1.00, 0.08),
    band         = Color(1.00, 1.00, 1.00, 0.03),
    bandRule     = Color(1.00, 1.00, 1.00, 0.08),
    button       = Color(0.00, 0.00, 0.00, 0.00),
    buttonHover  = Color(1.00, 1.00, 1.00, 0.05),
    buttonBorder = Color(1.00, 1.00, 1.00, 0.16),
    go           = Color(0.25, 0.82, 0.75, 0.85),
    goHover      = Color(0.25, 0.82, 0.75, 1.00),
    goBorder     = Color(0.25, 0.82, 0.75, 1.00),
    field        = Color(1.00, 1.00, 1.00, 0.04),
    fieldHover   = Color(1.00, 1.00, 1.00, 0.07),
    fieldBorder  = Color(1.00, 1.00, 1.00, 0.12),
    arrowBox     = Color(1.00, 1.00, 1.00, 0.04),
    arrow        = Color(0.76, 0.79, 0.82, 1.00),
    listHover    = Color(1.00, 1.00, 1.00, 0.05),
    listSelected = Color(0.25, 0.82, 0.75, 0.12),
    selection    = Color(0.25, 0.82, 0.75, 0.45), -- behind selected text in a field
    fieldText    = Color(0.95, 0.96, 0.97, 1.00), -- typed text: brighter than labels, easier to read
    track        = Color(1.00, 1.00, 1.00, 0.10),
    fill         = Color(0.25, 0.82, 0.75, 1.00),
    fillHover    = Color(0.40, 0.88, 0.82, 1.00),
    thumb        = Color(0.89, 0.91, 0.93, 1.00),
    box          = Color(1.00, 1.00, 1.00, 0.04),
    boxHover     = Color(1.00, 1.00, 1.00, 0.08),
    check        = Color(0.25, 0.82, 0.75, 1.00),
    overlay      = Color(0.016, 0.024, 0.04, 0.70),
    cell         = Color(1.00, 1.00, 1.00, 0.03),
    cellRule     = Color(1.00, 1.00, 1.00, 0.08),
    ink          = Color(0.016, 0.024, 0.04, 1.00), -- text on teal
    error        = Color(0.95, 0.34, 0.30, 1.00),
}

---@class MenuContext
---@field s number the UI scale: window pixels per design pixel (for what HmGui reports in window pixels, like the mouse)
---@field ox number x of the current parent's design origin, in design pixels
---@field oy number y of the current parent's design origin, in design pixels

---The context of a full screen: the design area is scaled to fit the window and
---centred in it (on a 16:9 window it fills it). `MenuScreen` scales everything in
---it by `s` (`Gui:setScale`), so the widgets place and size in design pixels.
---@return MenuContext
function MenuStyle.context()
    local width, height = Window:width(), Window:height()
    local s = math.min(width / MenuStyle.DESIGN_WIDTH, height / MenuStyle.DESIGN_HEIGHT)
    return {
        s = s,
        ox = (width / s - MenuStyle.DESIGN_WIDTH) / 2,
        oy = (height / s - MenuStyle.DESIGN_HEIGHT) / 2,
    }
end

---The context for the children of a widget placed in `ctx`: they are placed
---relative to its top left corner.
---@param ctx MenuContext
---@return MenuContext
function MenuStyle.inside(ctx)
    return { s = ctx.s, ox = 0, oy = 0 }
end

---A font at a design size (HmGui draws it at the UI scale).
---@param kind "light"|"regular"|"medium"
---@param size number design pixels
---@return Font
function MenuStyle.fontOf(kind, size)
    return Cache.Font(MenuStyle.font[kind] or MenuStyle.font.light, math.floor(size + 0.5)) --[[@as Font]]
end

---Begin a stack container at a design position in its parent (`Gui:setPosition`:
---out of the parent's layout), with a design size if given. Close it with
---`Gui:endContainer()`.
---@param ctx MenuContext
---@param x number
---@param y number
---@param w number|nil
---@param h number|nil
function MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:beginStackContainer()
    Gui:setPosition(ctx.ox + x, ctx.oy + y)
    if w and h then
        Gui:setFixedSize(w, h)
    end
end

---The thickness of a rect drawn as a line, in design pixels, so that it lands on
---whole window pixels and stays at least one wide at the UI scale `s`. (Border
---widths do this by themselves.)
---@param width number design pixels
---@param s number scale
---@return number
function MenuStyle.line(width, s)
    return math.max(1, math.floor(width * s + 0.5)) / s
end

---Whether the left mouse button went down this frame: test it right after
---`Gui:isMouseOver` on the widget that should react.
---@return boolean
function MenuStyle.clicked()
    return Input:mouse():isPressed(MouseControl.Left)
end

function MenuStyle.playClick()
    if Config.audio.sounds.click then
        Config.audio.sounds.click:play(1.0)
    end
end

---A text in sentence case ("MAINTAINERS" -> "Maintainers").
---@param text string
---@return string
function MenuStyle.sentenceCase(text)
    return (string.lower(text):gsub("^%l", string.upper))
end

return MenuStyle
