-- What the HUD editor's panels draw with (HudLayoutPanels and the dialogs it
-- opens): their colours, labels, boxes, buttons, glyph buttons, the shapes
-- for when an element shows, section headings and the panel itself. All of
-- it draws in its colours times the panels' fade (`setFade`), which they
-- take while an element is dragged so the HUD under them shows. Positions are
-- design pixels (MenuStyle) in the container begun.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local C = MenuStyle.color

local HudPanelKit = {}

local WIDTH, BAND, PAD = 344, 52, 17
HudPanelKit.WIDTH, HudPanelKit.BAND, HudPanelKit.PAD = WIDTH, BAND, PAD -- a panel's width, its band, its padding

local PANEL = Color(0.067, 0.075, 0.094, 0.90)
local PANEL_BAND = Color(0.118, 0.129, 0.157, 0.90)
local PANEL_BORDER = Color(0.227, 0.247, 0.282, 1.00)
local SECTION = Color(0.56, 0.59, 0.64, 1.00)
local DIM_ROW = Color(0.42, 0.44, 0.48, 1.00)
local SHAPE = Color(0.29, 0.64, 1.00, 1.00) -- the shapes for when an element shows
local OFF = Color(0.42, 0.44, 0.48, 1.00)
local WHITE = Color(1, 1, 1, 1)

local fade = 1

--- `c` at the panels' fade.
local function F(c) return Color(c.r, c.g, c.b, c.a * fade) end

local function mono(size) return Cache.Font("FiraMono", math.floor(size + 0.5)) end

---A line of text in a box at x, y (w, h), aligned in it; `font`: a MenuStyle font kind, or "mono".
local function label(ctx, x, y, w, h, text, font, size, color, align)
    MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:text(text, font == "mono" and mono(size) or MenuStyle.fontOf(font, size), F(color))
    Gui:setAlignment(align or AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
end

---Wrapped text from x, y, `w` wide.
local function paragraph(ctx, x, y, w, h, text, size, color)
    MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:text(text, MenuStyle.fontOf("regular", size), F(color))
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMaxWidth(w)
    Gui:setTextWrap(true)
    Gui:setTextAlign(AlignHorizontal.Left)
    Gui:endContainer()
end

---A rect filled `color` at x, y, w, h.
local function fill(ctx, x, y, w, h, color)
    MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:setBackgroundColor(F(color))
    Gui:endContainer()
end

---A boxed area at x, y, w, h that can be clicked: its background (`hoverColor` under
---the mouse), a border, and `draw()` for its inside. Returns whether it was clicked.
local function box(ctx, x, y, w, h, color, hoverColor, border, enabled, draw, toolTip)
    MenuStyle.beginAt(ctx, x, y, w, h)
    local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(F(hover and hoverColor or color))
    if border then
        Gui:setBorderWidth(1)
        Gui:setBorderColor(F(border))
    end
    if draw then draw(hover) end
    Gui:endContainer()
    if toolTip and enabled and fade == 1 then toolTip:render() end
    if hover and MenuStyle.clicked() then
        MenuStyle.playClick()
        return true
    end
    return false
end

---A button with a title; `style` "go" for the green one, "on" for a blue one.
local function button(ctx, x, y, w, h, title, style, enabled, toolTip)
    local color, hover, border = C.button, C.buttonHover, C.buttonBorder
    if style == "go" then color, hover, border = C.go, C.goHover, C.goBorder end
    if style == "on" then color, hover, border = C.fill, C.fillHover, C.fill end
    return box(ctx, x, y, w, h, color, hover, border, enabled, function()
        Gui:text(title, MenuStyle.fontOf("regular", 18), F(enabled and C.text or C.disabled))
        Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    end, toolTip)
end

---A stroke from x0, y0 to x1, y1 in its container, fractions of a `size` square, bent `bend` degrees.
local function stroke(color, size, x0, y0, x1, y1, width, bend)
    Gui:strokeBetween(F(color), x0, y0, x1, y1, bend or 0, width)
    Gui:setFixedSize(size, size)
    Gui:setPosition(0, 0)
    Gui:setStrokeRoundCaps(true)
end

-- The small buttons' glyphs: drawn in a square `size` wide, in `color`.
local GLYPHS = {
    undo = function(color, size)
        stroke(color, size, 0.72, 0.70, 0.30, 0.42, 2, -150)
        stroke(color, size, 0.30, 0.42, 0.30, 0.24, 2)
        stroke(color, size, 0.30, 0.42, 0.48, 0.44, 2)
    end,
    redo = function(color, size)
        stroke(color, size, 0.28, 0.70, 0.70, 0.42, 2, 150)
        stroke(color, size, 0.70, 0.42, 0.70, 0.24, 2)
        stroke(color, size, 0.70, 0.42, 0.52, 0.44, 2)
    end,
    panels = function(color, size)
        stroke(color, size, 0.26, 0.30, 0.74, 0.30, 1.5)
        stroke(color, size, 0.74, 0.30, 0.74, 0.70, 1.5)
        stroke(color, size, 0.74, 0.70, 0.26, 0.70, 1.5)
        stroke(color, size, 0.26, 0.70, 0.26, 0.30, 1.5)
        stroke(color, size, 0.36, 0.38, 0.36, 0.62, 3)
    end,
    close = function(color, size)
        stroke(color, size, 0.32, 0.32, 0.68, 0.68, 2)
        stroke(color, size, 0.68, 0.32, 0.32, 0.68, 2)
    end,
    grid = function(color, size)
        stroke(color, size, 0.38, 0.22, 0.38, 0.78, 1.5)
        stroke(color, size, 0.62, 0.22, 0.62, 0.78, 1.5)
        stroke(color, size, 0.22, 0.38, 0.78, 0.38, 1.5)
        stroke(color, size, 0.22, 0.62, 0.78, 0.62, 1.5)
    end,
}

---A square button `size` wide showing glyph `name`; blue while `on`. Returns whether it was clicked.
local function glyphButton(ctx, x, y, size, name, enabled, on, toolTip)
    local color, hover, border = C.button, C.buttonHover, C.buttonBorder
    if on then color, hover, border = C.fill, C.fillHover, C.fill end
    return box(ctx, x, y, size, size, color, hover, border, enabled, function(over)
        local ink = not enabled and OFF or (on or over) and WHITE or C.text
        GLYPHS[name](ink, size)
    end, toolTip)
end

---The shape for when an element shows, `d` wide, centred on x, y: a dot
---always, a half dot as a popup, a ring hidden.
local function showShape(ctx, x, y, d, show, color)
    MenuStyle.beginAt(ctx, x - d / 2, y - d / 2, d, d)
    if show == "always" then
        Gui:circle(F(color), false)
        Gui:setPercentSize(100, 100)
    else
        Gui:annulus(F(color), 2, false)
        Gui:setPercentSize(100, 100)
        if show == "popup" then
            Gui:wedge(F(color), d / 2, 180, 180, false)
            Gui:setPercentSize(100, 100)
        end
    end
    Gui:endContainer()
end

---A section's heading at y, in a panel `w` wide (default `WIDTH`).
local function section(ctx, y, text, w)
    label(ctx, PAD, y, (w or WIDTH) - 2 * PAD, 20, text, "regular", 14, SECTION)
end

---A panel at x, y, `w` wide (default `WIDTH`) and `h` high: its background
---takes the mouse from the HUD under it, its band holds `title`;
---`contents(ctx)` draws in it.
local function panel(ctx, x, y, h, title, titleFont, titleSize, contents, w)
    w = w or WIDTH
    MenuStyle.beginAt(ctx, x, y, w, h)
    Gui:setBackgroundColor(F(PANEL))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(F(PANEL_BORDER))
    Gui:isMouseOver(FocusType.Mouse)
    local inner = MenuStyle.inside(ctx)
    fill(inner, 1, 1, w - 2, BAND - 1, PANEL_BAND)
    fill(inner, 1, BAND, w - 2, 1, C.bandRule)
    label(inner, PAD, 0, w - 2 * PAD - 44, BAND, title, titleFont, titleSize, WHITE)
    contents(inner)
    Gui:endContainer()
end

--- Sets the fade everything here draws at: 1, or less while an element is dragged.
---@param f number
function HudPanelKit.setFade(f) fade = f end

--- The fade everything here draws at.
---@return number
function HudPanelKit.fade() return fade end

HudPanelKit.color = {
    panel = PANEL, band = PANEL_BAND, border = PANEL_BORDER, section = SECTION, dimRow = DIM_ROW, shape = SHAPE,
    off = OFF, white = WHITE,
}
HudPanelKit.F, HudPanelKit.mono, HudPanelKit.label, HudPanelKit.paragraph = F, mono, label, paragraph
HudPanelKit.fill, HudPanelKit.box, HudPanelKit.button, HudPanelKit.stroke = fill, box, button, stroke
HudPanelKit.GLYPHS, HudPanelKit.glyphButton, HudPanelKit.showShape = GLYPHS, glyphButton, showShape
HudPanelKit.section, HudPanelKit.panel = section, panel

return HudPanelKit
