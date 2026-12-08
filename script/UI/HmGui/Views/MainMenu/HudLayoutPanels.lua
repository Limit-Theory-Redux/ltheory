-- The HUD layout editor's panels (HudLayoutEditor): on the left, the editor's
-- own (the mode being edited, Undo, Redo, Snap, the elements with a place
-- and Cancel and Done), and on the right the inspector of the element picked
-- (when it shows; its place: its anchor and how far it sits from it, named by
-- side as CSS does (Right, Bottom, Centre...); whether it's the same in every
-- mode, its size, text size and opacity). Both fade to `FADED` while an
-- element is dragged, so the HUD under them shows; everything here draws in
-- its colours times that fade. Positions are design pixels (MenuStyle), the
-- left panel at the window's left edge and the inspector at its right.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudLayout = require("UI.HmGui.Components.Hud.HudLayout")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local C = MenuStyle.color

local HudLayoutPanels = {}

HudLayoutPanels.FADED = 0.3
HudLayoutPanels.EDGE, HudLayoutPanels.WIDTH = 21, 344 -- from the window's edges, and wide
local TOP, BAND, PAD = 88, 52, 17
local ROW_TOP, ROW_PITCH = 192, 31
local LEFT_H = 520
local INSPECTOR_H = 562

local PANEL = Color(0.067, 0.075, 0.094, 0.90)
local PANEL_BAND = Color(0.118, 0.129, 0.157, 0.90)
local PANEL_BORDER = Color(0.227, 0.247, 0.282, 1.00)
local SECTION = Color(0.56, 0.59, 0.64, 1.00)
local DIM_ROW = Color(0.42, 0.44, 0.48, 1.00)
local SHAPE = Color(0.29, 0.64, 1.00, 1.00) -- the shapes for when an element shows
local OFF = Color(0.42, 0.44, 0.48, 1.00)
local WHITE = Color(1, 1, 1, 1)

local ANCHOR_WORDS = {
    tl = "the top left corner", tc = "the top centre", tr = "the top right corner",
    ml = "the middle of the left edge", mc = "the middle of the screen", mr = "the middle of the right edge",
    bl = "the bottom left corner", bc = "the bottom centre", br = "the bottom right corner", ret = "the reticle",
}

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

---A section's heading.
local function section(ctx, y, text)
    label(ctx, PAD, y, HudLayoutPanels.WIDTH - 2 * PAD, 20, text, "regular", 14, SECTION)
end

---A panel at x, y: its background takes the mouse from the HUD under it,
---its band holds `title`; `contents(ctx)` draws in it.
local function panel(ctx, x, y, h, title, titleFont, titleSize, contents)
    local w = HudLayoutPanels.WIDTH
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

-- THE EDITOR'S PANEL

local tips = {
    hide = Common.makeToolTip("Hides the panels (Tab). Tab again, or this button, brings them back."),
    undo = Common.makeToolTip("Takes back the last change (Ctrl+Z)."),
    redo = Common.makeToolTip("Does again what Undo took back (Ctrl+Y)."),
    snap = Common.makeToolTip("Snap: a moved element lines up with the screen's centre lines, its margin\n"
        .. "and the other elements' edges. Hold Shift while dragging for no snap."),
    cancel = Common.makeToolTip("Puts the HUD back as it was when the editor opened, and goes back to Settings."),
    done = Common.makeToolTip("Keeps the changes and goes back to Settings. Save there, or leave Settings, to\n"
        .. "write them to hud.toml."),
    reset = Common.makeToolTip("Puts the element back where it sits by default, at its default size."),
    same = Common.makeToolTip("On: the element sits in the same place in every mode, and a change here\n"
        .. "goes to every mode. Off: this mode's place is its own."),
}

---The rows of the elements with a place: its shape for when it shows, and its
---name (dim while it's hidden in the mode). Click one to pick it.
local function elementRows(ctx, ed)
    local layout = ed.layout
    for i, id in ipairs(layout.ids) do
        local y = ROW_TOP + (i - 1) * ROW_PITCH
        local picked, show = id == ed.selected, layout:show(id)
        local color = picked and C.fill or Color(0, 0, 0, 0)
        if box(ctx, 1, y, HudLayoutPanels.WIDTH - 2, ROW_PITCH - 1, color, picked and C.fillHover or C.listHover,
                nil, true, nil) then
            ed.select(id)
        end
        local ink = picked and WHITE or show == "hidden" and DIM_ROW or C.text
        showShape(ctx, PAD + 6, y + ROW_PITCH / 2, 11, show, picked and WHITE or show == "hidden" and OFF or SHAPE)
        label(ctx, PAD + 24, y, HudLayoutPanels.WIDTH - PAD - 40, ROW_PITCH, HudElement.declaration(id).name,
            "light", 20, ink)
    end
end

local function legend(ctx, y)
    local x = PAD
    for _, show in ipairs(HudElement.SHOWS) do
        showShape(ctx, x + 6, y + 10, 11, show, show == "hidden" and OFF or SHAPE)
        label(ctx, x + 16, y, 90, 20, show, "regular", 14, SECTION)
        x = x + 92
    end
end

---The mode being edited, its icon and name, and where it was picked.
local function modeLine(ctx, layout, w)
    local mode = HudProfile.mode(layout.mode)
    MenuStyle.beginAt(ctx, PAD, 64, 40, 40)
    HudModeIcons.draw(mode and mode.icon or HudModeIcons.DEFAULT, 20, 20, 28, F(WHITE))
    Gui:endContainer()
    label(ctx, PAD + 46, 64, 170, 40, mode and mode.name or "", "light", 23, WHITE)
    label(ctx, w - PAD - 130, 64, 130, 40, "from Settings › HUD", "regular", 14, SECTION, AlignHorizontal.Right)
end

---The Snap toggle, blue while it's on; a click turns it on or off.
local function snapToggle(ctx, ed)
    local on = ed.snap
    local function draw()
        MenuStyle.beginAt(ctx, 4, 0, 32, 36)
        GLYPHS.grid(on and WHITE or C.text, 32)
        Gui:endContainer()
        label(ctx, 38, 0, 60, 36, "Snap", "regular", 18, on and WHITE or C.text)
    end
    if box(ctx, PAD + 92, 116, 104, 36, on and C.fill or C.button, on and C.fillHover or C.buttonHover,
            on and C.fill or C.buttonBorder, true, draw, tips.snap) then
        ed.snap = not ed.snap
    end
end

local function editorPanel(ctx, ed)
    local layout, w = ed.layout, HudLayoutPanels.WIDTH
    panel(ctx, HudLayoutPanels.EDGE, TOP, LEFT_H, "HUD EDITOR", "medium", 18, function(inner)
        if glyphButton(inner, w - PAD - 36, 8, 36, "panels", true, false, tips.hide) then ed.togglePanels() end
        modeLine(inner, layout, w)
        if glyphButton(inner, PAD, 116, 36, "undo", layout:canUndo(), false, tips.undo) then ed.undo() end
        if glyphButton(inner, PAD + 42, 116, 36, "redo", layout:canRedo(), false, tips.redo) then ed.redo() end
        snapToggle(inner, ed)
        section(inner, 166, "ON THE SCREEN")
        elementRows(inner, ed)
        legend(inner, ROW_TOP + #layout.ids * ROW_PITCH + 10)
        fill(inner, 1, LEFT_H - 64, w - 2, 1, C.bandRule)
        local bw = (w - 2 * PAD - 10) / 2
        if button(inner, PAD, LEFT_H - 52, bw, 40, "CANCEL", nil, true, tips.cancel) then ed.cancel() end
        if button(inner, PAD + bw + 10, LEFT_H - 52, bw, 40, "DONE", "go", true, tips.done) then ed.close() end
    end)
end

-- THE INSPECTOR

local MINI_W, MINI_H = 133, 75
local MINI_X, MINI_Y = PAD, 208
-- Each anchor's dot on the small screen, as fractions of it ("ret" is the ring in the middle)
local DOTS = { "tl", "tc", "tr", "ml", "mc", "mr", "bl", "bc", "br" }

---The small screen with the anchors: a dot for each (the element's lit), the
---reticle's ring in the middle. Click one to measure the place from it.
local function anchorPicker(ctx, ed, place)
    MenuStyle.beginAt(ctx, MINI_X, MINI_Y, MINI_W, MINI_H)
    Gui:setBackgroundColor(F(Color(0.10, 0.11, 0.137, 1)))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(F(Color(0.29, 0.32, 0.376, 1)))
    Gui:endContainer()
    local function pick(name, x, y, d, draw)
        MenuStyle.beginAt(ctx, x - d / 2, y - d / 2, d, d)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        draw(name == place.anchor, hover)
        Gui:endContainer()
        if hover and MenuStyle.clicked() and name ~= place.anchor then
            MenuStyle.playClick()
            ed.layout:setAnchor(ed.selected, name)
        end
    end
    for _, name in ipairs(DOTS) do
        local a = HudElement.ANCHORS[name]
        pick(name, MINI_X + a[1] * MINI_W, MINI_Y + a[2] * MINI_H, 20, function(on, hover)
            local d = on and 13 or 10
            MenuStyle.beginAt(ctx, 10 - d / 2, 10 - d / 2, d, d)
            Gui:circle(F(on and SHAPE or hover and C.text or Color(0.29, 0.32, 0.376, 1)), false)
            Gui:setPercentSize(100, 100)
            Gui:endContainer()
        end)
    end
    pick("ret", MINI_X + MINI_W / 2, MINI_Y + MINI_H / 2, 22, function(on, hover)
        MenuStyle.beginAt(ctx, 3, 3, 16, 16)
        Gui:annulus(F(on and SHAPE or hover and C.text or Color(0.29, 0.32, 0.376, 1)), 2, false)
        Gui:setPercentSize(100, 100)
        Gui:endContainer()
    end)
end

local SIDE_WORDS = {
    left = "Left", right = "Right", centre = "Centre", top = "Top", bottom = "Bottom", middle = "Middle",
}

local acrossField, downField -- made once (MenuTextField), placed in the inspector
local FIELD_X, FIELD_W = 70, 98 -- after the side's name, and wide

local function round2(v) return math.floor(v * 100 + 0.5) / 100 end

local function numberField(get, set)
    return UIComponent.MenuTextField {
        x = 0, y = 0, w = FIELD_W, h = 34, size = 17, mono = true,
        get = function()
            local v = get()
            return v and HudLayout.formatNumber(round2(v)) or ""
        end,
        set = function(text)
            local v = tonumber(text)
            if v then set(v) end
        end,
    }
end

---The place's offsets from its anchor (HudLayout `offsets`), each named by the
---side it's measured from: typed in, or plain numbers while an element is dragged.
local function offsetFields(ctx, ed, across, down)
    local fx = MINI_X + MINI_W + 16
    label(ctx, fx, MINI_Y, FIELD_X, 34, SIDE_WORDS[across.side], "regular", 16, SECTION)
    label(ctx, fx, MINI_Y + 41, FIELD_X, 34, SIDE_WORDS[down.side], "regular", 16, SECTION)
    if fade < 1 then
        local acrossText = HudLayout.formatNumber(round2(across.value))
        label(ctx, fx + FIELD_X, MINI_Y, FIELD_W, 34, acrossText, "mono", 17, WHITE)
        local downText = HudLayout.formatNumber(round2(down.value))
        label(ctx, fx + FIELD_X, MINI_Y + 41, FIELD_W, 34, downText, "mono", 17, WHITE)
        return
    end
    if not acrossField then
        acrossField = numberField(function() return ed.offset("across") end, function(v) ed.setOffset("across", v) end)
        downField = numberField(function() return ed.offset("down") end, function(v) ed.setOffset("down", v) end)
    end
    MenuStyle.beginAt(ctx, fx + FIELD_X, MINI_Y, FIELD_W, 34)
    acrossField:render(MenuStyle.inside(ctx))
    Gui:endContainer()
    MenuStyle.beginAt(ctx, fx + FIELD_X, MINI_Y + 41, FIELD_W, 34)
    downField:render(MenuStyle.inside(ctx))
    Gui:endContainer()
end

---What the place's numbers mean, for the anchor they're measured from.
local function offsetWords(anchor, across, down)
    if across.side == "centre" and down.side == "middle" then
        return "How far it is right of and below " .. ANCHOR_WORDS[anchor] .. ", in 1080p pixels on any screen."
    elseif across.side == "centre" then
        return SIDE_WORDS[down.side] .. ": the gap to the edge. Centre: + is right of the middle line. In 1080p pixels."
    elseif down.side == "middle" then
        return SIDE_WORDS[across.side] .. ": the gap to the edge. Middle: + is below the middle line. In 1080p pixels."
    end
    return "The gaps from " .. ANCHOR_WORDS[anchor] .. " to its edges, in 1080p pixels on any screen."
end

local SLIDE = { label = 70, track = 170, value = 60 }
local sliding = nil -- the slider being dragged: { which, key }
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

---While slider `which` is dragged, its value (`lo` to `hi`) follows `mouse`
---along its track, which starts at `pos`; letting go ends the drag.
local function dragSlider(ctx, ed, which, lo, hi, pos, mouse)
    if not (sliding and sliding.which == which) then return end
    if not mouse:isDown(MouseControl.Left) then
        sliding = nil
        return
    end
    local t = (mouse:position().x - pos.x) / (SLIDE.track * ctx.s)
    ed.setValue(which, lo + math.max(0, math.min(1, t)) * (hi - lo), sliding.key)
end

---A slider for `which` ("size", "text" or "opacity") at y: its name, its track
---(drag on it), its value in percent. Dimmed and still while not `enabled`.
local function slider(ctx, ed, y, which, name, value, lo, hi, enabled, toolTip)
    label(ctx, PAD, y, SLIDE.label, 26, name, "regular", 16, enabled and C.text or OFF)
    local tx = PAD + SLIDE.label + 8
    MenuStyle.beginAt(ctx, tx, y, SLIDE.track, 26)
    Gui:setClipping(false) -- the thumb sticks out at the ends
    local hover = enabled and Gui:isMouseOver(FocusType.Mouse)
    local pos = Gui:containerPos()
    local mouse = Input:mouse()
    if hover and mouse:isPressed(MouseControl.Left) then
        slides = slides + 1
        sliding = { which = which, key = "slide:" .. slides }
    end
    sliderTrack(ctx, math.max(0, math.min(1, (value - lo) / (hi - lo))), hover, enabled)
    Gui:endContainer()
    if toolTip and fade == 1 then toolTip:render() end
    dragSlider(ctx, ed, which, lo, hi, pos, mouse)
    label(ctx, tx + SLIDE.track + 6, y, SLIDE.value, 26, string.format("%d%%", math.floor(value * 100 + 0.5)),
        "mono", 15, enabled and WHITE or OFF, AlignHorizontal.Right)
end

local sizeTips = {
    size = Common.makeToolTip("How big the element draws, its text and all. Or drag a corner of its frame."),
    sizeOff = Common.makeToolTip("A line of text has no size of its own: Text sets how big it draws."),
    text = Common.makeToolTip("How big the line of text draws. Or drag a corner of its frame."),
    textOff = Common.makeToolTip("This element's text grows with its size."),
    opacity = Common.makeToolTip("How much the element shows at most in this mode."),
}

---The three ways element `id` can show, side by side, the one it shows in
---blue; a click on another shows it that way.
local function showChoices(ctx, layout, id, w)
    local choices = HudElement.field(HudElement.declaration(id), "show").choices
    local cell = (w - 2 * PAD) / #choices
    for i, choice in ipairs(choices) do
        local show = choice.value
        local on = layout:show(id) == show
        local function draw()
            local cx, inner = cell / 2 - 30, MenuStyle.inside(ctx)
            showShape(inner, cx, 18, 11, show, on and WHITE or show == "hidden" and OFF or SHAPE)
            label(MenuStyle.inside(ctx), cx + 10, 0, 70, 36, choice.name, "regular", 16, on and WHITE or C.text)
        end
        if box(ctx, PAD + (i - 1) * cell, 136, cell - 1, 36, on and C.fill or C.button,
                on and C.fillHover or C.buttonHover, on and C.fill or C.buttonBorder, true, draw, nil) and not on then
            layout:setShow(id, show)
        end
    end
end

---The checkbox for whether element `id` sits in the same place in every mode.
local function sameToggle(ctx, layout, id, w)
    local same = layout.linked[id]
    local function draw()
        if not same then return end
        MenuStyle.beginAt(MenuStyle.inside(ctx), 5, 5, 12, 12)
        Gui:setBackgroundColor(F(C.check))
        Gui:endContainer()
    end
    if box(ctx, PAD, 340, 22, 22, C.box, C.boxHover, C.fieldBorder, true, draw, tips.same) then
        layout:setLinked(id, not same)
    end
    label(ctx, PAD + 32, 336, w - 2 * PAD - 32, 30, "Same place in every mode", "regular", 17, C.text)
end

---The size, text size and opacity sliders: Size for an element sized as a
---whole, Text for a line of text.
local function sizeSliders(ctx, ed, id, place, item)
    -- a slider for each of size and text size, on when the element declares it
    local def = HudElement.declaration(id)
    local bySize, byText = HudElement.field(def, "size") ~= nil, HudElement.field(def, "text") ~= nil
    slider(ctx, ed, 402, "size", "Size", place.size, HudLayout.MIN_SIZE, HudLayout.MAX_SIZE, bySize,
        bySize and sizeTips.size or sizeTips.sizeOff)
    slider(ctx, ed, 436, "text", "Text", place.text, HudLayout.MIN_SIZE, HudLayout.MAX_SIZE, byText,
        byText and sizeTips.text or sizeTips.textOff)
    slider(ctx, ed, 470, "opacity", "Opacity", item.opacity, HudLayout.MIN_OPACITY, HudLayout.MAX_OPACITY, true,
        sizeTips.opacity)
end

local function inspector(ctx, ed, x)
    local layout, id, w = ed.layout, ed.selected, HudLayoutPanels.WIDTH
    local def, place, item = HudElement.declaration(id), layout:place(id), layout:item(id)
    if not (place and item) then return end
    panel(ctx, x, TOP, INSPECTOR_H, def.name, "regular", 23, function(inner)
        if glyphButton(inner, w - PAD - 36, 8, 36, "close", true, false, nil) then ed.select(nil) end
        paragraph(inner, PAD, 62, w - 2 * PAD, 44, def.about, 16, SECTION)

        section(inner, 112, "SHOWS")
        showChoices(inner, layout, id, w)

        section(inner, 184, "PLACE")
        anchorPicker(inner, ed, place)
        local across, down = layout:offsets(id, place)
        offsetFields(inner, ed, across, down)
        paragraph(inner, PAD, 292, w - 2 * PAD, 42, offsetWords(place.anchor, across, down), 14, SECTION)
        sameToggle(inner, layout, id, w)

        section(inner, 376, "SIZE")
        sizeSliders(inner, ed, id, place, item)

        if button(inner, PAD, 512, 160, 36, "RESET PLACE", nil, true, tips.reset) then layout:resetPlace(id) end
    end)
end

--- Draws the panels: the editor's, and the inspector while an element is picked.
--- `ed` is the editor (HudLayoutEditor): its `layout`, `selected`, `snap`, and
--- what the panels do through it (`select`, `undo`, `redo`, `cancel`, `close`,
--- `togglePanels`, `offset`, `setOffset`, `setValue`). `ctx` is a MenuContext
--- whose design area starts at the window's left edge; `width` is the window's
--- width in design pixels.
---@param ctx MenuContext
---@param ed table
---@param width number
---@param faded boolean
function HudLayoutPanels.render(ctx, ed, width, faded)
    fade = faded and HudLayoutPanels.FADED or 1
    if not faded then sliding = sliding and Input:mouse():isDown(MouseControl.Left) and sliding or nil end
    editorPanel(ctx, ed)
    if ed.selected then
        inspector(ctx, ed, width - HudLayoutPanels.EDGE - HudLayoutPanels.WIDTH)
    else
        sliding = nil
    end
end

--- Draws what shows while the panels are hidden: a button that brings them back.
---@param ctx MenuContext
---@param ed table the editor (see `render`)
function HudLayoutPanels.renderHidden(ctx, ed)
    fade, sliding = 1, nil
    if glyphButton(ctx, HudLayoutPanels.EDGE, TOP, 40, "panels", true, false, tips.hide) then ed.togglePanels() end
end

--- Whether a slider in the inspector is being dragged.
---@return boolean
function HudLayoutPanels.sliding()
    return sliding ~= nil
end

return HudLayoutPanels
