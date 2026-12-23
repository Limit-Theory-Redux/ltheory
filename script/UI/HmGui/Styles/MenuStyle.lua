--- The look of the main menu screens, after BFett's start menu mockups: a fixed
--- sidebar on the left, content in one dark bordered panel or a centred modal.
---
--- Sizes are design pixels on a 2000 x 1125 screen, scaled to the window by HmGui
--- (`MenuScreen` sets `Gui:setScale`, see `MenuStyle.context`). The widgets that use
--- this live in
--- `UI/HmGui/Components/MainMenu/MenuWidgets/` (one file per widget).
local Cache = require("Render.Cache")
local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
local EC = EdgeStyle.color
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
    sidebar      = EdgeStyle.alpha(EC.bgDeep, 0.00), -- the fade behind it is drawn by the sidebar
    rule         = EC.hair,
    text         = EC.text,
    textHover    = EC.textBright,
    label        = EC.sub,
    dim          = EC.dim,
    disabled     = EC.disabled,
    heading      = EC.teal,
    subheading   = EC.teal,
    panel        = EC.panel,
    panelBorder  = EC.hair,
    band         = EC.hoverSoft,
    bandRule     = EC.hair,
    button       = EC.none,
    buttonHover  = EC.hover,
    buttonBorder = EC.edgeBright,
    buttonBorderDisabled = EC.hairSoft,
    go           = EdgeStyle.alpha(EC.teal, 0.85),
    goHover      = EC.teal,
    goBorder     = EC.teal,
    field        = EdgeStyle.alpha(EC.white, 0.04),
    fieldHover   = EdgeStyle.alpha(EC.white, 0.07),
    fieldBorder  = EC.edge,
    fieldBorderHover = EC.tealSoft,
    fieldBorderDisabled = EC.hairSoft,
    fieldFocus   = EC.teal,
    arrowBox     = EdgeStyle.alpha(EC.white, 0.04),
    arrow        = EC.sub,
    listHover    = EC.hover,
    listSelected = EdgeStyle.alpha(EC.teal, 0.12),
    selection    = EdgeStyle.alpha(EC.teal, 0.45), -- behind selected text in a field
    fieldText    = EC.textBright, -- typed text: brighter than labels, easier to read
    track        = EC.track,
    fill         = EC.teal,
    fillHover    = EC.accentHi,
    thumb        = EC.text,
    thumbHover   = EC.textBright,
    box          = EdgeStyle.alpha(EC.white, 0.04),
    boxHover     = EdgeStyle.alpha(EC.white, 0.10),
    check        = EC.teal,
    overlay      = EdgeStyle.alpha(EC.ink, 0.70),
    cell         = EC.hoverSoft,
    cellRule     = EC.hair,
    ink          = EC.ink, -- text on teal
    error        = EC.error,
}

---@class (exact) MenuContext
---@field s number the UI scale: window pixels per design pixel (for what HmGui reports in window pixels, like the mouse)
---@field ox number x of the current parent's design origin, in design pixels
---@field oy number y of the current parent's design origin, in design pixels
---@field w? number content width of the current parent in design pixels, when bounded (e.g. inside `MenuPanel`)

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
---relative to its top left corner, bounded to `w` when given.
---@param ctx MenuContext
---@param w? number content width of the parent, in design pixels
---@return MenuContext
function MenuStyle.inside(ctx, w)
    return { s = ctx.s, ox = 0, oy = 0, w = w }
end

---A font at a design size (HmGui draws it at the UI scale).
---@param kind "light"|"regular"|"medium"
---@param size number design pixels
---@return Font
function MenuStyle.fontOf(kind, size)
    return Cache.Font(MenuStyle.font[kind] or MenuStyle.font.light, math.floor(size + 0.5))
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
