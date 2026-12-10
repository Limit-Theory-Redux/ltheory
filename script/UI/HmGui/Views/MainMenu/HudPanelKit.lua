-- What the HUD editor's panels draw with (HudLayoutPanels and the dialogs it
-- opens): their colours, labels, boxes, buttons, glyph buttons, checkboxes,
-- sliders, the shapes for when an element shows, section headings and the
-- panel itself. All of
-- it draws in its colours times the panels' fade (`setFade`), which they
-- take while an element is dragged so the HUD under them shows. Positions are
-- design pixels (MenuStyle) in the container begun.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local C = MenuStyle.color

local HudPanelKit = {}

local WIDTH, BAND, PAD = 344, 52, 17
HudPanelKit.WIDTH, HudPanelKit.BAND, HudPanelKit.PAD = WIDTH, BAND, PAD -- a panel's width, its band, its padding
HudPanelKit.EDGE, HudPanelKit.TOP = 21, 88 -- the editor's panels: from the window's sides, and the design area's top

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

---A checkbox at x, y, ticked while `on`. Returns whether it was clicked.
local function check(ctx, x, y, on, enabled, toolTip)
    local function draw()
        if not on then return end
        MenuStyle.beginAt(MenuStyle.inside(ctx), 5, 5, 12, 12)
        Gui:setBackgroundColor(F(enabled and C.check or OFF))
        Gui:endContainer()
    end
    return box(ctx, x, y, 22, 22, C.box, C.boxHover, C.fieldBorder, enabled, draw, toolTip)
end

-- SLIDERS

-- a slider's name, track and value, wide; `pad`: the gap round a typed value
local SLIDE = { label = 70, track = 152, value = 72, pad = 8 }
local sliding = nil -- the slider being dragged: { id, key }
local slides = 0

---The slider's track in the container begun: filled to `frac` while
---`enabled`, with its thumb there.
local function sliderTrack(ctx, frac, hover, enabled)
    MenuStyle.beginAt(MenuStyle.inside(ctx), 0, 10, SLIDE.track, 6)
    Gui:setBackgroundColor(F(C.track))
    Gui:endContainer()
    if enabled then
        fill(MenuStyle.inside(ctx), 0, 10, frac * SLIDE.track, 6, (hover or sliding) and C.fillHover or C.fill)
    end
    fill(MenuStyle.inside(ctx), frac * SLIDE.track - 3, 4, 6, 18, enabled and C.thumb or OFF)
end

---While slider `s` is dragged, `s.set` takes the value under `mouse` along
---its track, which starts at screen point `pos`; letting go ends the drag.
local function dragSlider(ctx, s, pos, mouse)
    if not (sliding and sliding.id == s.id) then return end
    if not mouse:isDown(MouseControl.Left) then
        sliding = nil
        return
    end
    local t = (mouse:position().x - pos.x) / (SLIDE.track * ctx.s)
    s.set(s.lo + math.max(0, math.min(1, t)) * (s.hi - s.lo), sliding.key)
end

---@class HudPanelSlider
---@field id string names it while it's dragged
---@field name string
---@field value number
---@field lo number
---@field hi number
---@field enabled boolean dimmed and still while false
---@field toolTip table|nil
---@field text string its value, as it shows at the right
---@field field table|nil a field to type the value in (a MenuTextField, `SLIDE.value` wide), shown with `text`
---@field set fun(value: number, key: string) takes each value it's dragged to; `key` is the same for one drag

---Slider `s`'s field at x, y: typed in while it's enabled and the panels
---show, else its text in a box like it.
local function valueField(ctx, x, y, s)
    MenuStyle.beginAt(ctx, x, y, SLIDE.value, 26)
    if s.enabled and fade == 1 then
        s.field:render(MenuStyle.inside(ctx))
        Gui:endContainer()
        return
    end
    Gui:setBackgroundColor(F(C.arrowBox))
    Gui:setBorderWidth(2)
    Gui:setBorderColor(F(C.fieldBorder))
    Gui:endContainer()
    label(ctx, x + SLIDE.pad, y, SLIDE.value - 2 * SLIDE.pad, 26, s.text, "mono", 15, s.enabled and WHITE or OFF)
end

---A slider at y: its name, its track (drag on it) and its value at the right,
---in a field to type it in when `s.field`.
---@param ctx MenuContext
---@param y number
---@param s HudPanelSlider
local function slider(ctx, y, s)
    label(ctx, PAD, y, SLIDE.label, 26, s.name, "regular", 16, s.enabled and C.text or OFF)
    local tx = PAD + SLIDE.label + 8
    MenuStyle.beginAt(ctx, tx, y, SLIDE.track, 26)
    Gui:setClipping(false) -- the thumb sticks out at the ends
    local hover = s.enabled and Gui:isMouseOver(FocusType.Mouse)
    local pos = Gui:containerPos()
    local mouse = Input:mouse()
    if hover and mouse:isPressed(MouseControl.Left) then
        slides = slides + 1
        sliding = { id = s.id, key = "slide:" .. slides }
    end
    sliderTrack(ctx, math.max(0, math.min(1, (s.value - s.lo) / (s.hi - s.lo))), hover, s.enabled)
    Gui:endContainer()
    if s.toolTip and fade == 1 then s.toolTip:render() end
    dragSlider(ctx, s, pos, mouse)
    local vx = tx + SLIDE.track + 6
    if s.field then
        valueField(ctx, vx, y, s)
    else
        label(ctx, vx, y, SLIDE.value, 26, s.text, "mono", 15, s.enabled and WHITE or OFF, AlignHorizontal.Right)
    end
end

--- Whether a slider is being dragged.
---@return boolean
function HudPanelKit.sliding() return sliding ~= nil end

--- Lets go of the slider dragged (`always`), or of one whose mouse button is up.
---@param always boolean|nil
function HudPanelKit.endSlide(always)
    if always or not Input:mouse():isDown(MouseControl.Left) then sliding = nil end
end

---A section's heading at y, in a panel `w` wide (default `WIDTH`).
local function section(ctx, y, text, w)
    label(ctx, PAD, y, (w or WIDTH) - 2 * PAD, 20, text, "regular", 14, SECTION)
end

---@class HudPanelFrame
---@field x number
---@field y number
---@field w number|nil default `WIDTH`
---@field h number
---@field title string in its band
---@field font string the title's MenuStyle font kind
---@field size number the title's size

---A panel where `frame` says: its background takes the mouse from the HUD
---under it, its band holds its title; `contents(ctx)` draws in it.
---@param ctx MenuContext
---@param frame HudPanelFrame
---@param contents fun(ctx: MenuContext)
local function panel(ctx, frame, contents)
    local w = frame.w or WIDTH
    MenuStyle.beginAt(ctx, frame.x, frame.y, w, frame.h)
    Gui:setBackgroundColor(F(PANEL))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(F(PANEL_BORDER))
    Gui:isMouseOver(FocusType.Mouse)
    local inner = MenuStyle.inside(ctx)
    fill(inner, 1, 1, w - 2, BAND - 1, PANEL_BAND)
    fill(inner, 1, BAND, w - 2, 1, C.bandRule)
    label(inner, PAD, 0, w - 2 * PAD - 44, BAND, frame.title, frame.font, frame.size, WHITE)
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
HudPanelKit.section, HudPanelKit.panel, HudPanelKit.check, HudPanelKit.slider = section, panel, check, slider
HudPanelKit.SLIDE = SLIDE

return HudPanelKit
