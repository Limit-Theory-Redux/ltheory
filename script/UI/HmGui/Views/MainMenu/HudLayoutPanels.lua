-- The HUD layout editor's panels (HudLayoutEditor): on the left, the editor's
-- own (the mode being edited, Undo, Redo, Snap, the elements with a place,
-- Add element, and Cancel and Done), and on the right the inspector of the
-- element picked (when it shows; its place: its anchor and how far it sits
-- from it, named by side as CSS does (Right, Bottom, Centre...); whether it's
-- the same in every mode, its size, text size and opacity; its angle; its own
-- options (HudLayoutOptions); Replace and Remove). Both fade to `FADED` while an
-- element is dragged, so the HUD under them shows; everything here draws in
-- its colours times that fade. Positions are design pixels (MenuStyle), the
-- left panel at the window's left edge and the inspector at its right.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudLayout = require("UI.HmGui.Components.Hud.HudLayout")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudProfileItems = require("UI.HmGui.Components.Hud.HudProfileItems")
local HudLayoutOptions = require("UI.HmGui.Views.MainMenu.HudLayoutOptions")
local HudPanelKit = require("UI.HmGui.Views.MainMenu.HudPanelKit")
local C = MenuStyle.color

local HudLayoutPanels = {}

HudLayoutPanels.FADED = 0.3
HudLayoutPanels.EDGE, HudLayoutPanels.WIDTH = HudPanelKit.EDGE, HudPanelKit.WIDTH -- from the window's edges, and wide
local TOP = HudPanelKit.TOP
local ROW_TOP, ROW_PITCH = 192, 31

local K = HudPanelKit
local PAD = K.PAD
local SECTION, DIM_ROW, SHAPE, OFF, WHITE = K.color.section, K.color.dimRow, K.color.shape, K.color.off, K.color.white
local F, label, paragraph, fill, box, button = K.F, K.label, K.paragraph, K.fill, K.box, K.button
local GLYPHS, glyphButton, showShape, section, panel = K.GLYPHS, K.glyphButton, K.showShape, K.section, K.panel
local check = K.check

local ANCHOR_WORDS = {
    tl = "the top left corner", tc = "the top centre", tr = "the top right corner",
    ml = "the middle of the left edge", mc = "the middle of the screen", mr = "the middle of the right edge",
    bl = "the bottom left corner", bc = "the bottom centre", br = "the bottom right corner", ret = "the reticle",
}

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
    add = Common.makeToolTip("Adds an element to this mode: one of the mods' elements turned on in\n"
        .. "Settings › HUD › Elements."),
    reset = Common.makeToolTip("Puts the element back where it sits by default, at its default size, upright."),
    resetOptions = Common.makeToolTip("Puts the element's options back to their defaults."),
    replace = Common.makeToolTip("Puts another element of the same kind where this one draws."),
    remove = Common.makeToolTip("Takes the element out of this mode. Add brings it back."),
    removeBuiltIn = Common.makeToolTip("The game's own elements stay in every mode: Hidden keeps one from drawing."),
    same = Common.makeToolTip("On: the element sits in the same place in every mode, and a change here\n"
        .. "goes to every mode. Off: this mode's place is its own."),
}

---Element `id`'s row at y: its shape for when it shows, its name (dim while
---it's hidden in the mode), MOD for a mod's. A click picks it.
local function elementRow(ctx, ed, y, id)
    local picked, show = id == ed.selected, ed.layout:show(id)
    local w, mod = HudLayoutPanels.WIDTH, HudMods.isModId(id)
    if box(ctx, 1, y, w - 2, ROW_PITCH - 1, picked and C.fill or Color(0, 0, 0, 0),
            picked and C.fillHover or C.listHover, nil, true, nil) then
        ed.select(id)
    end
    local ink, shape = C.text, SHAPE
    if picked then ink, shape = WHITE, WHITE elseif show == "hidden" then ink, shape = DIM_ROW, OFF end
    showShape(ctx, PAD + 6, y + ROW_PITCH / 2, 11, show, shape)
    local name = HudElement.declaration(id).name
    label(ctx, PAD + 24, y, w - PAD - (mod and 84 or 40), ROW_PITCH, name, "light", 20, ink)
    if mod then
        label(ctx, w - PAD - 50, y, 50, ROW_PITCH, "MOD", "regular", 13, picked and WHITE or SHAPE,
            AlignHorizontal.Right)
    end
end

---The rows of the elements with a place. Click one to pick it.
local function elementRows(ctx, ed)
    for i, id in ipairs(ed.layout.ids) do elementRow(ctx, ed, ROW_TOP + (i - 1) * ROW_PITCH, id) end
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

--- The editor's panel, as high as its rows need.
local function editorPanel(ctx, ed)
    local layout, w = ed.layout, HudLayoutPanels.WIDTH
    local rowsEnd = ROW_TOP + #layout.ids * ROW_PITCH
    local h = rowsEnd + 155
    local frame = { x = HudLayoutPanels.EDGE, y = TOP, h = h, title = "HUD EDITOR", font = "medium", size = 18 }
    panel(ctx, frame, function(inner)
        if glyphButton(inner, w - PAD - 36, 8, 36, "panels", true, false, tips.hide) then ed.togglePanels() end
        modeLine(inner, layout, w)
        if glyphButton(inner, PAD, 116, 36, "undo", layout:canUndo(), false, tips.undo) then ed.undo() end
        if glyphButton(inner, PAD + 42, 116, 36, "redo", layout:canRedo(), false, tips.redo) then ed.redo() end
        snapToggle(inner, ed)
        section(inner, 166, "ON THE SCREEN")
        elementRows(inner, ed)
        local adding = ed.picker and ed.picker.what == "add"
        if button(inner, PAD, rowsEnd + 8, w - 2 * PAD, 36, "+ ADD ELEMENT", adding and "on" or nil, true,
                tips.add) then
            ed.openPicker(not adding and "add" or nil)
        end
        legend(inner, rowsEnd + 54)
        fill(inner, 1, h - 64, w - 2, 1, C.bandRule)
        local bw = (w - 2 * PAD - 10) / 2
        if button(inner, PAD, h - 52, bw, 40, "CANCEL", nil, true, tips.cancel) then ed.cancel() end
        if button(inner, PAD + bw + 10, h - 52, bw, 40, "DONE", "go", true, tips.done) then ed.close() end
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
            MenuStyle.beginAt(MenuStyle.inside(ctx), 10 - d / 2, 10 - d / 2, d, d)
            Gui:circle(F(on and SHAPE or hover and C.text or Color(0.29, 0.32, 0.376, 1)), false)
            Gui:setPercentSize(100, 100)
            Gui:endContainer()
        end)
    end
    pick("ret", MINI_X + MINI_W / 2, MINI_Y + MINI_H / 2, 22, function(on, hover)
        MenuStyle.beginAt(MenuStyle.inside(ctx), 3, 3, 16, 16)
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
    if K.fade() < 1 then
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
        return "How far its point (the cross) is right of and below " .. ANCHOR_WORDS[anchor] .. ", in 1080p pixels."
    elseif across.side == "centre" then
        return SIDE_WORDS[down.side] .. ": the gap to the edge. Centre: + puts its point (the cross) right of the"
            .. " middle line."
    elseif down.side == "middle" then
        return SIDE_WORDS[across.side] .. ": the gap to the edge. Middle: + puts its point (the cross) below the"
            .. " middle line."
    end
    return "The gaps from " .. ANCHOR_WORDS[anchor] .. " to its edges, in 1080p pixels on any screen."
end

local function percent(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end

local function degrees(v) return string.format("%d°", math.floor(v + 0.5)) end

-- The sliders in degrees, by what they set; the rest are in percent
local DEGREES = { rotate = true, tiltBack = true, turnIn = true }

---The ends of the slider for `which`: the size and text size, the opacity,
---or a turn.
local function range(which)
    if which == "opacity" then return HudLayout.MIN_OPACITY, HudLayout.MAX_OPACITY end
    if DEGREES[which] then return HudElement.LIMITS[which][1], HudElement.LIMITS[which][2] end
    return HudLayout.MIN_SIZE, HudLayout.MAX_SIZE
end

---The value typed into the field of the slider for `which`: a number in
---degrees or in percent, as the slider says it (its "°" or "%" optional, a
---decimal comma read as a point), snapped to the slider's ends; nil if `text`
---isn't a number.
---@param which string
---@param text string
---@return number|nil
function HudLayoutPanels.typedValue(which, text)
    local v = tonumber((text:gsub("°", ""):gsub("%%", ""):gsub(",", "."):gsub("%s", "")))
    if not v then return nil end
    if not DEGREES[which] then v = v / 100 end
    local lo, hi = range(which)
    return math.max(lo, math.min(hi, v))
end

local specs = {} -- each slider's spec as it showed last, for its field
local valueFields = {} -- each slider's field to type its value in, made once (MenuTextField)
local typedFor = {} -- each field's element: the one picked when it was clicked into

---Slider `which`'s field: it shows the slider's value; what's typed in is set
---(`typedValue`) on the element picked when it was clicked into, one step for
---Undo.
local function valueField(ed, which)
    return UIComponent.MenuTextField {
        x = 0, y = 0, w = K.SLIDE.value, h = 26, size = 15, mono = true, pad = K.SLIDE.pad,
        get = function() return specs[which] and specs[which].text or "" end,
        focus = function() typedFor[which] = ed.selected end,
        commit = function(text)
            local v = HudLayoutPanels.typedValue(which, text)
            if v then ed.setValue(which, v, nil, typedFor[which]) end
        end,
    }
end

---A slider at y for `s.id` (a value `ed.setValue` sets; see HudPanelKit's
---slider, without `lo`, `hi`, `text`, `field` and `set`): its value in degrees
---or percent, dragged or typed in its field, set through the editor.
local function slider(ctx, ed, y, s)
    s.lo, s.hi = range(s.id)
    s.text = (DEGREES[s.id] and degrees or percent)(s.value)
    valueFields[s.id] = valueFields[s.id] or valueField(ed, s.id)
    s.field, specs[s.id] = valueFields[s.id], s
    s.set = function(v, key) ed.setValue(s.id, v, key) end
    K.slider(ctx, y, s)
end

local sliderTips = {
    size = Common.makeToolTip("How big the element draws, its text and all. Or drag a corner of its frame."),
    sizeOff = Common.makeToolTip("A line of text has no size of its own: Text sets how big it draws."),
    text = Common.makeToolTip("How big the line of text draws. Or drag a corner of its frame."),
    textOff = Common.makeToolTip("This element's text grows with its size."),
    opacity = Common.makeToolTip("How much the element shows at most in this mode."),
    rotate = Common.makeToolTip("Turns the element clockwise round its middle. Or drag the round handle above its\n"
        .. "frame; [ and ] turn it 5° (Shift: 1°)."),
    tiltBack = Common.makeToolTip("Tips the element's top away from you, in perspective. Or Alt+drag it up or down."),
    turnIn = Common.makeToolTip("Takes the element's right side away from you, in perspective. Or Alt+drag it left\n"
        .. "or right."),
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
    if check(ctx, PAD, 340, same, true, tips.same) then layout:setLinked(id, not same) end
    label(ctx, PAD + 32, 336, w - 2 * PAD - 32, 30, "Same place in every mode", "regular", 17, C.text)
end

-- Where the inspector's lower sections sit, below what the element is: SIZE
-- AND ANGLE's six sliders, a pitch apart; then OPTIONS and the buttons, which
-- with `HudOptions.MAX` options still end inside the design area
-- (`inspectorBottom`)
local SIZE_Y, PITCH = 376, 30
local OPTIONS_Y = SIZE_Y + 26 + 6 * PITCH + 12
local MOD_LINE, BUTTONS_H = 22, 96

---The size, text size and opacity sliders, then the angles: Size for an
---element sized as a whole, Text for a line of text; how far it's rotated,
---tilted back and turned in.
local function sizeSliders(ctx, ed, id, place, item)
    -- a slider for each of size and text size, on when the element declares it
    local def = HudElement.declaration(id)
    local bySize, byText = HudElement.field(def, "size") ~= nil, HudElement.field(def, "text") ~= nil
    local y = SIZE_Y + 26
    slider(ctx, ed, y, { id = "size", name = "Size", value = place.size, enabled = bySize,
        toolTip = bySize and sliderTips.size or sliderTips.sizeOff })
    slider(ctx, ed, y + PITCH, { id = "text", name = "Text", value = place.text, enabled = byText,
        toolTip = byText and sliderTips.text or sliderTips.textOff })
    slider(ctx, ed, y + 2 * PITCH, { id = "opacity", name = "Opacity", value = item.opacity, enabled = true,
        toolTip = sliderTips.opacity })
    for i, turn in ipairs({ { "rotate", "Rotate" }, { "tiltBack", "Tilt" }, { "turnIn", "Turn" } }) do
        slider(ctx, ed, y + (2 + i) * PITCH, { id = turn[1], name = turn[2], value = place[turn[1]] or 0,
            enabled = true, toolTip = sliderTips[turn[1]] })
    end
end

--- Where the inspector's buttons start, for options `optionsH` high.
local function buttonsY(optionsH)
    return optionsH > 0 and OPTIONS_Y + 26 + optionsH + 8 or OPTIONS_Y
end

--- Where the inspector ends, in design pixels from the design area's top:
--- for an element with `options` options, under its mod's line when `mod`.
---@param options integer
---@param mod boolean
---@return number
function HudLayoutPanels.inspectorBottom(options, mod)
    return TOP + (mod and MOD_LINE or 0) + buttonsY(options * HudLayoutOptions.ROW) + BUTTONS_H
end

--- "MOD · <its mod> · <version>" for a mod's element, else nil.
local function modLine(id)
    local entry = HudMods.isModId(id) and HudMods.entry(id)
    if not entry then return nil end
    local line = "MOD · " .. string.upper(entry.mod.name)
    if entry.mod.version then line = line .. " · " .. entry.mod.version end
    return line
end

--- The inspector's buttons at y: Reset place (and Reset options for an
--- element with options), Replace... and Remove.
local function inspectorButtons(ctx, ed, id, y, w, options)
    local layout, bw = ed.layout, (w - 2 * PAD - 10) / 2
    if button(ctx, PAD, y, bw, 36, "RESET PLACE", nil, true, tips.reset) then layout:resetPlace(id) end
    if options and button(ctx, PAD + bw + 10, y, bw, 36, "RESET OPTIONS", nil, true, tips.resetOptions) then
        ed.resetOptions()
    end
    local replacing = ed.picker and ed.picker.what == "replace"
    if button(ctx, PAD, y + 46, bw, 36, "REPLACE...", replacing and "on" or nil, true, tips.replace) then
        ed.openPicker(not replacing and "replace" or nil)
    end
    local canRemove = HudProfileItems.canRemove(id, layout.mode)
    if button(ctx, PAD + bw + 10, y + 46, bw, 36, "REMOVE", nil, canRemove, tips.remove) then ed.remove(id) end
    if not canRemove and K.fade() == 1 then tips.removeBuiltIn:render() end
end

local function inspector(ctx, ed, x)
    local layout, id, w = ed.layout, ed.selected, HudLayoutPanels.WIDTH
    local def, place, item = HudElement.declaration(id), layout:place(id), layout:item(id)
    if not (def and place and item) then return end
    local mod, optionsH = modLine(id), HudLayoutOptions.height(id)
    local top = mod and MOD_LINE or 0 -- the mod's line, under what the element is
    local frame = { x = x, y = TOP, h = top + buttonsY(optionsH) + BUTTONS_H, title = def.name, font = "regular",
        size = 23 }
    panel(ctx, frame, function(inner)
        if glyphButton(inner, w - PAD - 36, 8, 36, "close", true, false, nil) then ed.select(nil) end
        paragraph(inner, PAD, 62, w - 2 * PAD, 44, def.about, 16, SECTION)
        if mod then label(inner, PAD, 102, w - 2 * PAD, 20, mod, "regular", 13, SHAPE) end
        local body = { s = inner.s, ox = inner.ox, oy = inner.oy + top }

        section(body, 112, "SHOWS")
        showChoices(body, layout, id, w)

        section(body, 184, "PLACE")
        anchorPicker(body, ed, place)
        local across, down = layout:offsets(id, place)
        offsetFields(body, ed, across, down)
        paragraph(body, PAD, 292, w - 2 * PAD, 42, offsetWords(place.anchor, across, down), 14, SECTION)
        sameToggle(body, layout, id, w)

        section(body, SIZE_Y, "SIZE AND ANGLE")
        sizeSliders(body, ed, id, place, item)

        if optionsH > 0 then
            section(body, OPTIONS_Y, "OPTIONS")
            HudLayoutOptions.render(body, ed, id, layout.mode, OPTIONS_Y + 26, w)
        end
        inspectorButtons(body, ed, id, buttonsY(optionsH), w, optionsH > 0)
    end)
end

--- Draws the panels: the editor's, and the inspector while an element is picked.
--- `ed` is the editor (HudLayoutEditor): its `layout`, `selected`, `snap`,
--- `picker`, and what the panels do through it (`select`, `undo`, `redo`,
--- `cancel`, `close`, `togglePanels`, `offset`, `setOffset`, `setValue`,
--- `setOption`, `resetOptions`, `openPicker`, `remove`). `ctx` is a MenuContext
--- whose design area starts at the window's left edge; `width` is the window's
--- width in design pixels.
---@param ctx MenuContext
---@param ed table
---@param width number
---@param faded boolean
function HudLayoutPanels.render(ctx, ed, width, faded)
    K.setFade(faded and HudLayoutPanels.FADED or 1)
    if not faded then K.endSlide() end
    editorPanel(ctx, ed)
    if ed.selected then
        inspector(ctx, ed, width - HudLayoutPanels.EDGE - HudLayoutPanels.WIDTH)
    else
        K.endSlide(true)
    end
end

--- Draws what shows while the panels are hidden: a button that brings them back.
---@param ctx MenuContext
---@param ed table the editor (see `render`)
function HudLayoutPanels.renderHidden(ctx, ed)
    K.setFade(1)
    K.endSlide(true)
    if glyphButton(ctx, HudLayoutPanels.EDGE, TOP, 40, "panels", true, false, tips.hide) then ed.togglePanels() end
end

--- Whether a slider in the inspector is being dragged.
---@return boolean
function HudLayoutPanels.sliding()
    return K.sliding()
end

return HudLayoutPanels
