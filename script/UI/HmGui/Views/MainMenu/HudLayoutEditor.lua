-- The HUD layout editor, Settings > HUD > Edit HUD: where the elements of one
-- of the HUD's modes sit on the screen and how big they draw. It fills the
-- window: the mode's elements with a place, over black, drawn from made-up
-- feeds (HudSample) as they draw in flight; those hidden in the mode dimmed,
-- in a grey frame, so they can still be placed. Popups show at full.
--
-- Each element has a faint frame (its box, HudElement.boxOf). Click one, or
-- its row in the panel, to pick it: a dashed blue frame with corner handles
-- and its name, and blue lines with the gaps from the screen's edges it's
-- anchored to (HudLayout `offsets`). Drag it to move it (snapping, while Snap
-- is on, to the screen's centre lines, its margin and the other elements'
-- edges, with a yellow line for each; Shift: no snap); drag a corner to size
-- it, keeping those gaps. Drag the round handle above its frame (below, at
-- the window's top) to rotate it, or Alt+drag it to tilt it in perspective,
-- both in 5° steps while Snap is on; a turned element's frame turns with it,
-- and a faint upright one shows the box its gaps are measured to. Arrow keys
-- move it a pixel (Shift: ten), `[` and `]` rotate it 5° (Shift: 1°), Tab
-- hides the panels, Ctrl+Z and Ctrl+Y undo and redo, Escape lets go of it
-- (with nothing picked, closes the editor as Done does). The panels
-- (HudLayoutPanels) hold the rest, and fade while an element is dragged. Add
-- element and the inspector's Replace open a list to pick an element from
-- (HudElementPicker) over the screen; Escape or a click on the screen closes
-- it.
--
-- The changes go straight into the HUD profile, as Settings > HUD's table's
-- do: Settings' Back offers to undo them, and leaving Settings or Save writes
-- hud.toml. Done goes back to Settings > HUD; Cancel first puts the profile
-- back as it was when the editor opened. The editing itself is HudLayout's.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudLayout = require("UI.HmGui.Components.Hud.HudLayout")
local HudMods = require("UI.HmGui.Components.Hud.HudMods")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudSample = require("UI.HmGui.Components.Hud.HudSample")
local HudElementPicker = require("UI.HmGui.Views.MainMenu.HudElementPicker")
local HudLayoutPanels = require("UI.HmGui.Views.MainMenu.HudLayoutPanels")
require("UI.HmGui.Components.Hud.Elements.FlightElements")
require("UI.HmGui.Components.Hud.Elements.TextElements")
require("UI.HmGui.Components.Hud.Elements.SensorElements")

local HudLayoutEditor = {}

local HIDDEN_ALPHA = 0.3 -- an element hidden in the mode, dimmed
local DRAG_START = 3     -- window pixels the mouse moves before a press is a drag
local REPEAT_AFTER, REPEAT_EVERY = 0.4, 0.05 -- a held arrow key repeats, seconds

local BLUE = Color(0.29, 0.64, 1.00, 1.00)
local FAINT_BLUE = Color(0.29, 0.64, 1.00, 0.40)
local CHIP = Color(0.18, 0.50, 0.92, 1.00)
local YELLOW = Color(1.00, 0.85, 0.29, 1.00)
local FAINT = Color(1, 1, 1, 0.18)
local HOVER = Color(1, 1, 1, 0.55)
local GREY = Color(0.42, 0.44, 0.48, 1.00)
local GREY_CHIP = Color(0.157, 0.173, 0.204, 0.90)
local GREY_TEXT = Color(0.66, 0.68, 0.72, 1.00)
local READOUT = Color(0.04, 0.047, 0.063, 0.92)
local WHITE = Color(1, 1, 1, 1)

-- The editor: whether it's `open`, its `layout` (HudLayout), the element
-- `selected` and the one under the mouse (`hover`, `corner`), the `drag` going
-- on and what it shows (`shown`), whether the panels show and Snap is on.
-- `picker`: the Add or Replace list open over it (HudElementPicker), or nil.
local ed = { open = false, panels = true, snap = true }
local elements = {}     -- by id, made the first time the layout lists the element
local elementList = {}  -- the same elements in a list, kept on the mode being edited (HudProfile.keep)
local modsSeen = nil    -- HudMods.generation() the elements were made under
local drawScale = 1     -- window pixels per reference pixel the elements draw at this frame
local feeds = nil
local lastTime = nil
local held = nil        -- the key held that moves or turns the picked element: { key, left }

local function scale() return drawScale end

--- An element for each one the layout lists, made from the made-up feeds;
--- all made again when a mod's element was turned on or off (its type may
--- be gone or new). A new list each time one is added, as HudProfile.keep
--- keeps a list once.
local function makeElements()
    feeds = feeds or HudSample.feeds()
    if modsSeen ~= HudMods.generation() then
        modsSeen, elements, elementList = HudMods.generation(), {}, {}
    end
    local added = false
    for _, id in ipairs(ed.layout and ed.layout.ids or {}) do
        if not elements[id] and HudElement.declaration(id) then
            elements[id] = HudElement.create(id, { scale = scale })
            added = true
        end
    end
    if not added then return end
    elementList = {}
    for _, element in pairs(elements) do elementList[#elementList + 1] = element end
end

-- OPENING AND CLOSING

---Opens the editor on mode `id`. Returns whether it opened (not for a mode the profile hasn't).
---@param id string
---@return boolean
function HudLayoutEditor.open(id)
    if not HudProfile.mode(id) then return false end
    ed.layout = HudLayout.new(id)
    makeElements()
    ed.open, ed.selected, ed.hover, ed.corner, ed.drag, ed.shown, ed.panels = true, nil, nil, nil, nil, nil, true
    ed.picker = nil
    lastTime, held = nil, nil
    return true
end

---Whether the editor is open.
---@return boolean
function HudLayoutEditor.isOpen()
    return ed.open
end

---Closes the editor, keeping the changes: what Done does.
function HudLayoutEditor.close()
    ed.open, ed.drag, ed.shown, ed.picker = false, nil, nil, nil
end

---What Cancel does: puts the HUD profile back as it was when the editor
---opened, and goes back to Settings > HUD.
function HudLayoutEditor.cancel()
    if ed.open and ed.layout then ed.layout:cancel() end
    HudLayoutEditor.close()
end

---The editor's HudLayout while it's open (what its changes go through), or nil.
---@return HudLayout|nil
function HudLayoutEditor.layout()
    return ed.open and ed.layout or nil
end

---Picks element `id` (nil: none), as clicking it or its row does.
---@param id string|nil
function HudLayoutEditor.select(id)
    if id and not (ed.layout and ed.layout:lists(id)) then return end
    ed.selected = id
end

---The element picked, or nil.
---@return string|nil
function HudLayoutEditor.selected()
    return ed.open and ed.selected or nil
end

---Sets `which` (see `ed.setValue`) on the picked element, or on `id`, as its
---slider in the inspector or the field beside it does.
---@param which string
---@param value number
---@param id string|nil
function HudLayoutEditor.setValue(which, value, id) ed.setValue(which, value, nil, id) end

---What Escape does: lets go of the element picked or, with none picked,
---closes the editor, keeping the changes (as Done). The key is read as the
---editor draws, after the frame's game input.
function HudLayoutEditor.escape()
    if ed.selected then
        ed.selected = nil
    else
        HudLayoutEditor.close()
    end
end

---Hides the panels, or shows them again (Tab).
function HudLayoutEditor.togglePanels()
    ed.panels, ed.picker = not ed.panels, nil
end

---Whether the panels show.
---@return boolean
function HudLayoutEditor.panelsShown()
    return ed.panels
end

-- What the panels do through the editor
ed.select = HudLayoutEditor.select
ed.close = HudLayoutEditor.close
ed.cancel = HudLayoutEditor.cancel
ed.togglePanels = HudLayoutEditor.togglePanels
--- After the mode's elements changed: lets go of one no longer listed.
local function listed()
    makeElements()
    if ed.selected and not ed.layout:lists(ed.selected) then ed.selected = nil end
end
function ed.undo() ed.layout:undo(); listed() end
function ed.redo() ed.layout:redo(); listed() end
--- How far the picked element sits from its anchor across or down (`axis`; HudLayout `offsets`).
function ed.offset(axis)
    if not (ed.selected and ed.layout:place(ed.selected)) then return nil end
    local across, down = ed.layout:offsets(ed.selected)
    return (axis == "across" and across or down).value
end
--- Sets how far the picked element sits from its anchor (typed in the inspector: one step per field).
function ed.setOffset(axis, value)
    if ed.selected then ed.layout:setOffset(ed.selected, axis, value, axis .. ":" .. ed.selected) end
end
local TURNING = { rotate = true, tiltBack = true, turnIn = true }
--- Sets the picked element's "size", "text", "opacity", or its turn: "rotate",
--- "tiltBack" or "turnIn" (a slider; `key`: one step per drag). `id` sets it
--- on that element instead (a value typed in before another was picked).
function ed.setValue(which, value, key, id)
    id = id or ed.selected
    if not id then return end
    if TURNING[which] then
        local place = ed.layout:place(id)
        if place and math.abs((place[which] or 0) - value) >= 0.5 then ed.layout:setTurn(id, which, value, key) end
        return
    end
    if which == "opacity" then
        local item = ed.layout:item(id)
        if item and math.abs(item.opacity - value) >= 0.005 then ed.layout:setOpacity(id, value, key) end
        return
    end
    local place = ed.layout:place(id)
    if place and math.abs(place[which] - value) >= 0.005 then ed.layout:setSize(id, which, value, key) end
end

---Opens the Add list (`what` "add") or, for the picked element, the Replace
---list ("replace"); nil closes it.
---@param what string|nil
function HudLayoutEditor.openPicker(what)
    if what == "replace" and not ed.selected then return end
    ed.picker = what and { what = what, id = ed.selected } or nil
end

---Which list is open over the editor: "add", "replace" or nil.
---@return string|nil
function HudLayoutEditor.picker()
    return ed.open and ed.picker and ed.picker.what or nil
end

---Adds element `id` to the mode at its default place and picks it. Returns whether it did.
---@param id string
---@return boolean
function HudLayoutEditor.add(id)
    if not (ed.open and ed.layout:add(id)) then return false end
    listed()
    ed.selected, ed.picker = id, nil
    return true
end

---Takes element `id` (default: the picked one; not a built-in) out of the
---mode. Returns whether it did.
---@param id string|nil
---@return boolean
function HudLayoutEditor.remove(id)
    id = id or ed.selected
    if not (ed.open and id and ed.layout:remove(id)) then return false end
    listed()
    return true
end

---Puts element `by` where element `id` (default: the picked one) draws, in
---its stead, and picks it. Returns whether it did.
---@param by string
---@param id string|nil
---@return boolean
function HudLayoutEditor.replace(by, id)
    id = id or ed.selected
    if not (ed.open and id and ed.layout:replace(id, by)) then return false end
    listed()
    ed.selected, ed.picker = by, nil
    return true
end

ed.openPicker = HudLayoutEditor.openPicker
ed.add = HudLayoutEditor.add
ed.remove = HudLayoutEditor.remove
ed.replace = HudLayoutEditor.replace
--- Sets the picked element's option `key` (`undoKey`: one step per drag).
function ed.setOption(key, value, undoKey)
    if ed.selected then ed.layout:setOption(ed.selected, key, value, undoKey) end
end
--- Puts the picked element's options back to their defaults.
function ed.resetOptions()
    if ed.selected then ed.layout:resetOptions(ed.selected) end
end

-- INPUT

local function shiftDown()
    return Input:isDown(Button.KeyboardShiftLeft) or Input:isDown(Button.KeyboardShiftRight)
end

local function controlDown()
    return Input:isDown(Button.KeyboardControlLeft) or Input:isDown(Button.KeyboardControlRight)
end

local function altDown()
    return Input:isDown(Button.KeyboardAltLeft) or Input:isDown(Button.KeyboardAltRight)
end

-- The keys that move the picked element dx, dy pixels, or rotate it a `turn` step
local function moveKey(button, dx, dy) return { button, dx = dx, dy = dy, turn = 0 } end
local function turnKey(button, turn) return { button, dx = 0, dy = 0, turn = turn } end
local NUDGES = {
    moveKey(Button.KeyboardLeft, -1, 0), moveKey(Button.KeyboardRight, 1, 0),
    moveKey(Button.KeyboardUp, 0, -1), moveKey(Button.KeyboardDown, 0, 1),
    turnKey(Button.KeyboardBracketLeft, -1), turnKey(Button.KeyboardBracketRight, 1),
}

--- Tab, Ctrl+Z, Ctrl+Y (or Ctrl+Shift+Z; not while dragging) and Escape.
local function commandKeys()
    if Input:isPressed(Button.KeyboardTab) then HudLayoutEditor.togglePanels() end
    if controlDown() and not ed.drag then -- mid-drag, the drag's next step would take an undo back
        if Input:isPressed(Button.KeyboardZ) then
            if shiftDown() then ed.redo() else ed.undo() end
        elseif Input:isPressed(Button.KeyboardY) then
            ed.redo()
        end
    end
    if Input:isPressed(Button.KeyboardEscape) then
        if ed.picker then ed.picker = nil else HudLayoutEditor.escape() end
    end
end

--- What key `key` of NUDGES does to element `id`: a move of a pixel (`shift`:
--- ten) or a rotation by `ROTATE_STEP` degrees (`shift`: one); `again`: a repeat.
local function nudge(id, key, shift, again)
    if key.turn ~= 0 then
        ed.layout:rotateBy(id, key.turn * (shift and 1 or HudLayout.ROTATE_STEP), again)
    else
        local step = shift and 10 or 1
        ed.layout:nudge(id, key.dx * step, key.dy * step, again)
    end
end

--- The keys that move or rotate element `id` (NUDGES); one held repeats after
--- REPEAT_AFTER seconds, then every REPEAT_EVERY.
local function nudgeKeys(id, shift, dt)
    for _, key in ipairs(NUDGES) do
        if Input:isPressed(key[1]) then
            held = { key = key, left = REPEAT_AFTER }
            nudge(id, key, shift)
        end
    end
    if not held then return end
    if not Input:isDown(held.key[1]) then
        held = nil
        return
    end
    held.left = held.left - dt
    if held.left <= 0 then
        held.left = REPEAT_EVERY
        nudge(id, held.key, shift, true)
    end
end

--- The keys: Tab, Ctrl+Z, Ctrl+Y (or Ctrl+Shift+Z), Escape, the arrows and
--- `[` `]` (held, they repeat). None while a field is being typed in.
local function keys(dt)
    if Gui:hasActiveInput() then
        held = nil
        return
    end
    commandKeys()
    local id = ed.selected
    if not id or ed.drag or ed.picker then
        held = nil
        return
    end
    nudgeKeys(id, shiftDown(), dt)
end

--- What's under window point x, y: the picked element's corner or rotate
--- handle (HudLayout `corner`), or an element.
local function under(x, y)
    ed.corner = ed.selected and ed.layout:corner(ed.selected, x, y)
    ed.hover = ed.corner and ed.selected or ed.layout:hit(x, y, ed.selected)
end

--- A press at window point x, y: picks what's under it (or nothing) and
--- starts a drag on it; a tilt with `tilt` (Alt held).
local function press(x, y, tilt)
    under(x, y)
    ed.selected = ed.hover
    if ed.hover then ed.drag = ed.layout:beginDrag(ed.hover, x, y, tilt and "tilt" or ed.corner) end
end

--- The drag carried on to window point x, y, once it's gone far enough to be one.
local function carry(x, y, snap)
    local drag = ed.drag
    if not drag.moved and math.abs(x - drag.x) + math.abs(y - drag.y) >= DRAG_START then drag.moved = true end
    if drag.moved then ed.shown = ed.layout:dragTo(drag, x, y, snap) end
end

--- The mouse on the screen (`over`: not on a panel): picks, starts and
--- carries on drags. A drag started by `HudLayoutEditor.press` is left to
--- `moveTo` and `release`.
local function mouse(over)
    local m = Input:mouse()
    local p = m:position()
    if ed.drag then
        if ed.drag.byCall then return end
        if not m:isDown(MouseControl.Left) then
            ed.drag, ed.shown = nil, nil
            return
        end
        carry(p.x, p.y, ed.snap and not shiftDown())
        return
    end
    ed.hover, ed.corner = nil, nil
    if not over then return end
    under(p.x, p.y)
    if m:isPressed(MouseControl.Left) then press(p.x, p.y, altDown()) end
end

---As a press of the mouse at window point x, y on the screen: picks the
---element under it (or nothing) and starts a drag on it, a size from the
---picked element's corner, a rotation from its rotate handle, a tilt with
---`tilt` (as with Alt held). The drag goes on through `moveTo` until `release`.
---@param x number
---@param y number
---@param tilt boolean|nil
function HudLayoutEditor.press(x, y, tilt)
    if not ed.open then return end
    press(x, y, tilt)
    if ed.drag then ed.drag.byCall = true end
end

---As the mouse moving to window point x, y while pressed; `snap` false: as
---with Shift held (no snap; finer size steps).
---@param x number
---@param y number
---@param snap boolean|nil default: as Snap is
function HudLayoutEditor.moveTo(x, y, snap)
    if not (ed.open and ed.drag) then return end
    if snap == nil then snap = ed.snap end
    carry(x, y, snap)
end

---As letting go of the mouse: the drag ends.
function HudLayoutEditor.release()
    ed.drag, ed.shown = nil, nil
end

---What the drag going on shows ({ guides, readout }, see HudLayout:dragTo), or nil.
---@return table|nil
function HudLayoutEditor.dragShown()
    return ed.shown
end

---Turns Snap on or off.
---@param on boolean
function HudLayoutEditor.setSnap(on)
    ed.snap = on == true
end

-- DRAWING (window pixels)

--- A line from x0, y0 to x1, y1, `width` wide; dashed when `dash` ({ on, off }).
local function line(color, width, x0, y0, x1, y1, dash)
    local pad = width
    local left, top = math.min(x0, x1) - pad, math.min(y0, y1) - pad
    local w, h = math.abs(x1 - x0) + 2 * pad, math.abs(y1 - y0) + 2 * pad
    Gui:strokeBetween(color, (x0 - left) / w, (y0 - top) / h, (x1 - left) / w, (y1 - top) / h, 0, width)
    Gui:setFixedSize(w, h)
    Gui:setPosition(left, top)
    if dash then Gui:setStrokeDash(dash[1], dash[2], 0) end
end

local function frame(color, width, l, t, r, b, dash)
    line(color, width, l, t, r, t, dash)
    line(color, width, r, t, r, b, dash)
    line(color, width, r, b, l, b, dash)
    line(color, width, l, b, l, t, dash)
end

--- A frame through corners `c` (tl, tr, br, bl), as a turned element shows.
local function quad(color, width, c, dash)
    line(color, width, c.tl[1], c.tl[2], c.tr[1], c.tr[2], dash)
    line(color, width, c.tr[1], c.tr[2], c.br[1], c.br[2], dash)
    line(color, width, c.br[1], c.br[2], c.bl[1], c.bl[2], dash)
    line(color, width, c.bl[1], c.bl[2], c.tl[1], c.tl[2], dash)
end

--- A dot `d` wide centred on x, y; with a `ring` round it.
local function dot(x, y, d, color, ring)
    Gui:circle(color, false)
    Gui:setFixedSize(d, d)
    Gui:setPosition(x - d / 2, y - d / 2)
    if not ring then return end
    Gui:annulus(ring, 2, false)
    Gui:setFixedSize(d, d)
    Gui:setPosition(x - d / 2, y - d / 2)
end

local function rect(x, y, w, h, color, border, borderColor)
    Gui:beginStackContainer()
    Gui:setPosition(x, y)
    Gui:setFixedSize(w, h)
    Gui:setBackgroundColor(color)
    if border then
        Gui:setBorderWidth(border)
        Gui:setBorderColor(borderColor)
    end
    Gui:endContainer()
end

--- A chip of text at x, y (its top left) in `look`: `font`, `h` high, on
--- `color` in `ink`, with a `border` if given; `ring` puts a small ring
--- before the text.
local function chip(x, y, text, look)
    local ink = look.ink
    Gui:beginStackContainer()
    Gui:setPosition(x, y)
    Gui:setFixedHeight(look.h)
    Gui:setBackgroundColor(look.color)
    if look.border then
        Gui:setBorderWidth(1)
        Gui:setBorderColor(look.border)
    end
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setPaddingEx(8, 0, 8, 0)
    Gui:setSpacing(6)
    if look.ring then
        Gui:annulus(ink, 1.5, false)
        Gui:setFixedSize(10, 10)
    end
    Gui:text(text, look.font, ink)
    Gui:endContainer()
    Gui:endContainer()
end

local function chipFont(s) return Cache.Font("Unageo-Medium", math.max(10, math.floor(13 * s + 0.5))) end

--- Each element: drawn as it is in the mode (hidden ones dimmed) from the
--- made-up feeds, as much as its opacity says.
local function drawElements(s, dt)
    local layout = ed.layout
    drawScale = s
    makeElements()
    HudProfile.keep(elementList, layout.mode)
    for _, id in ipairs(layout.ids) do
        local element = elements[id]
        if element then element:update(feeds, dt) end
        if element and layout:item(id) and HudElement.placeOf(element) then
            element.shown = element.state.show() == "hidden" and HIDDEN_ALPHA or 1
            element:render()
        end
    end
end

--- The frame round element `id` (not the one picked): grey and dashed, with
--- a chip, when it's hidden in the mode; solid under the mouse; else faint.
local function drawFrame(layout, id, font, cs)
    local l, t, _, b = layout:bounds(id)
    if not l then return end
    local c = layout:corners(id)
    if layout:show(id) == "hidden" then
        quad(GREY, 1, c, { 5, 4 })
        local y = t < 34 * cs and b + 4 or t - 26 * cs
        chip(l, y, "HIDDEN HERE", { font = font, color = GREY_CHIP, ink = GREY_TEXT, h = 22 * cs, ring = true })
    elseif id == ed.hover then
        quad(HOVER, 1, c)
    else
        quad(FAINT, 1, c, { 5, 4 })
    end
end

--- The picked element's rotate handle: a dot on a stem from its frame, bigger
--- and yellow while it's dragged or under the mouse.
local function drawRotateHandle(layout, id, cs)
    local x, y, fx, fy = layout:rotateHandle(id)
    if not x then return end
    local active = (ed.drag and ed.drag.turning or ed.corner) == "rotate"
    line(BLUE, 2, fx, fy, x, y)
    if active then
        dot(x, y, 16 * cs, YELLOW)
    else
        dot(x, y, 12 * cs, WHITE, CHIP)
    end
end

--- The picked element's frame: dashed blue, with its corners (the one dragged
--- or under the mouse bigger, in yellow), its rotate handle and its name; a
--- turned one also faintly upright, where its gaps are measured to.
local function drawPicked(layout, id, font, cs)
    local l, t, r, b = layout:box(id)
    if not l then return end
    local c = layout:corners(id)
    if layout:turn(id) then frame(FAINT_BLUE, 1, l, t, r, b, { 3, 4 }) end
    quad(Color(0, 0, 0, 0.5), 4, c)
    quad(BLUE, 2, c, { 7, 5 })
    drawRotateHandle(layout, id, cs)
    local active = ed.drag and ed.drag.corner or ed.corner
    for name, p in pairs(c) do
        local d = (name == active and 16 or 12) * cs
        if name == active then
            rect(p[1] - d / 2, p[2] - d / 2, d, d, YELLOW)
        else
            rect(p[1] - d / 2, p[2] - d / 2, d, d, WHITE, 2, CHIP)
        end
    end
    local name = string.upper(HudElement.declaration(id).name)
    local left, top, _, bottom = layout:bounds(id)
    local look = { font = font, color = CHIP, ink = WHITE, h = 22 * cs }
    chip(left - 1, top < 34 * cs and bottom + 6 * cs or top - 28 * cs, name, look)
end

--- The frames: faint round each element, solid round the one under the
--- mouse, grey and dashed round those hidden in the mode (with a chip); the
--- one picked dashed blue, with its corners and its name.
local function drawFrames(s)
    local layout, cs = ed.layout, math.max(0.75, s)
    local font = chipFont(cs)
    for _, id in ipairs(layout.ids) do
        if id ~= ed.selected then drawFrame(layout, id, font, cs) end
    end
    if ed.selected then drawPicked(layout, ed.selected, font, cs) end
end

--- Where a chip `size` long goes along a dimension line from `from` (the
--- screen's edge or a centre line) to `to` (the element), on a screen `limit`
--- long: in the middle when it fits, else past `from`, away from the element,
--- or just inside the line at a screen edge.
local function chipAlong(from, to, size, limit, gap)
    if math.abs(to - from) >= size + 2 * gap then return (from + to - size) / 2 end
    if from <= to then
        return from - size - gap >= 0 and from - size - gap or from + gap
    end
    return from + gap + size <= limit and from + gap or from - size - gap
end

--- A dimension line from `from` (the screen's edge or a centre line) to `to`
--- (the element), each { x, y }, level or upright, with ticks at its ends and
--- its length in a chip beside it: `text`, above it or to its right, or below
--- or to its left when `flip`. `screen`: { W, H }, its size.
local function dimension(from, to, text, cs, screen, flip)
    local x0, y0, x1, y1 = from[1], from[2], to[1], to[2]
    local W, H = screen[1], screen[2]
    local tick, gap = 6 * cs, 4 * cs
    local h, w = 22 * cs, (#text * 8 + 16) * cs
    local look = { font = chipFont(cs), color = CHIP, ink = WHITE, h = h }
    line(Color(0, 0, 0, 0.5), 4, x0, y0, x1, y1)
    line(BLUE, 2, x0, y0, x1, y1)
    if y0 == y1 then
        line(BLUE, 2, x0, y0 - tick, x0, y0 + tick)
        line(BLUE, 2, x1, y1 - tick, x1, y1 + tick)
        chip(chipAlong(x0, x1, w, W, gap), flip and y0 + 6 * cs or y0 - h - 6 * cs, text, look)
    else
        line(BLUE, 2, x0 - tick, y0, x0 + tick, y0)
        line(BLUE, 2, x1 - tick, y1, x1 + tick, y1)
        chip(flip and x0 - 8 * cs - w or x0 + 8 * cs, chipAlong(y0, y1, h, H, gap), text, look)
    end
end

---@class HudEditorPlaceShape the picked element as its place's lines draw it
---@field l number its frame (window pixels)
---@field t number
---@field r number
---@field b number
---@field px number its point
---@field py number
---@field cs number how big the lines' chips are
---@field screen number[] { W, H }

local function say(v) return HudLayout.formatNumber(math.floor(v + 0.5)) end

local function signed(v) return (v > 0 and "+" or "") .. say(v) end

--- The picked element's point (`g`), which its numbers on a centre line measure
--- and its size grows round: a cross, joined to its frame by a faint dashed
--- line when it's outside it.
---@param g HudEditorPlaceShape
local function drawPoint(g)
    local px, py, l, t, r, b = g.px, g.py, g.l, g.t, g.r, g.b
    if px < l or px > r or py < t or py > b then
        line(FAINT_BLUE, 1, px, py, math.max(l, math.min(r, px)), math.max(t, math.min(b, py)), { 3, 4 })
    end
    local arm = 9 * g.cs
    for _, d in ipairs({ { arm, 0 }, { 0, arm } }) do
        line(Color(0, 0, 0, 0.5), 4, px - d[1], py - d[2], px + d[1], py + d[2])
        line(BLUE, 2, px - d[1], py - d[2], px + d[1], py + d[2])
    end
    dot(px, py, 6 * g.cs, WHITE)
end

--- The dimension line for `across`, the picked element's (`g`) place across
--- (HudLayout `offsets`): its gap to the left or right edge, or its point's
--- distance from the middle line, with its chip below the line when `flip`.
---@param g HudEditorPlaceShape
local function acrossLine(g, across, flip)
    local W, ym = g.screen[1], (g.t + g.b) / 2
    if across.side == "left" then
        dimension({ 0, ym }, { g.l, ym }, say(across.value), g.cs, g.screen)
    elseif across.side == "right" then
        dimension({ W, ym }, { g.r, ym }, say(across.value), g.cs, g.screen)
    elseif math.abs(across.value) >= 0.5 then
        dimension({ W / 2, g.py }, { g.px, g.py }, signed(across.value), g.cs, g.screen, flip)
    end
end

--- The dimension line for `down`, as `acrossLine` for the place down: its gap
--- to the top or bottom edge, or its point's distance from the middle line,
--- with its chip left of the line when `flip`.
---@param g HudEditorPlaceShape
local function downLine(g, down, flip)
    local H, xm = g.screen[2], (g.l + g.r) / 2
    if down.side == "top" then
        dimension({ xm, 0 }, { xm, g.t }, say(down.value), g.cs, g.screen)
    elseif down.side == "bottom" then
        dimension({ xm, H }, { xm, g.b }, say(down.value), g.cs, g.screen)
    elseif math.abs(down.value) >= 0.5 then
        dimension({ g.px, H / 2 }, { g.px, g.py }, signed(down.value), g.cs, g.screen, flip)
    end
end

--- The picked element's gaps from the screen's edges it's anchored to, or its
--- point's distance from a centre line, as dimension lines to the point's cross
--- (not while it's dragged: the readout says them). Two lines that meet at the
--- cross have their chips on the sides away from each other.
local function drawOffsets(s)
    local id, layout = ed.selected, ed.layout
    if not id or (ed.drag and ed.drag.moved) or not layout:place(id) then return end
    local l, t, r, b = layout:box(id)
    if not l then return end
    local _, W, H = layout.screen()
    local px, py = layout:point(id)
    local g = { l = l, t = t, r = r, b = b, px = px, py = py, cs = math.max(0.75, s), screen = { W, H } }
    local across, down = layout:offsets(id)
    local fromLeft = across.side == "centre" and across.value <= -0.5 -- its across line runs right of the cross
    local fromAbove = down.side == "middle" and down.value >= 0.5 -- its down line comes from above the cross
    acrossLine(g, across, fromAbove)
    downLine(g, down, fromLeft)
    if across.side == "centre" or down.side == "middle" then drawPoint(g) end
end

--- While dragging: the lines it snaps to, and what it is now.
local function drawDrag(s)
    local shown = ed.shown
    if not shown then return end
    for _, g in ipairs(shown.guides) do
        if g.axis == "x" then
            line(YELLOW, 2, g.at, g.from, g.at, g.to)
        else
            line(YELLOW, 2, g.from, g.at, g.to, g.at)
        end
    end
    local l, t, _, b = ed.layout:bounds(ed.drag.id)
    if not l then return end
    local cs = math.max(0.75, s)
    local font = Cache.Font("FiraMono", math.max(11, math.floor(14 * cs + 0.5)))
    local y = t > 80 * cs and t - 64 * cs or b + 34 * cs
    chip(math.max(8, l - 30 * cs), y, shown.readout, { font = font, color = READOUT, ink = WHITE, h = 28 * cs,
        border = YELLOW })
end

local function renderEditor()
    local now = Engine:getTime()
    local dt = lastTime and math.min(0.1, math.max(0, now - lastTime)) or 0
    lastTime = now
    local s = Window:height() / 1080 * GameState.ui.hudScale

    keys(dt)

    Gui:beginLayer()
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPercentSize(100, 100)
    Gui:setClipping(false)
    Gui:setBackgroundColor(Color(0, 0, 0, 1))
    local over = Gui:isMouseOver(FocusType.Mouse) -- the screen, not a panel: the panels take the mouse first
    if ed.picker and over and Input:mouse():isPressed(MouseControl.Left) then ed.picker = nil end
    mouse(over and not ed.picker and not HudLayoutPanels.sliding())

    drawElements(s, dt)
    drawFrames(s)
    drawOffsets(s)
    drawDrag(s)

    local ctx = MenuStyle.context()
    Gui:beginStackContainer()
    Gui:setScale(ctx.s)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPercentSize(100, 100) -- the window: percentages aren't scaled
    Gui:setClipping(false)
    local panelCtx = { s = ctx.s, ox = 0, oy = ctx.oy }
    if ed.panels then
        HudLayoutPanels.render(panelCtx, ed, Window:width() / ctx.s, ed.drag ~= nil and ed.drag.moved == true)
        HudElementPicker.render(panelCtx, ed, Window:width() / ctx.s, MenuStyle.DESIGN_HEIGHT, feeds, dt)
    else
        HudLayoutPanels.renderHidden(panelCtx, ed)
    end
    Gui:endContainer()

    Gui:endContainer()
    Gui:endLayer()
end

--- The editor, to add to a view's contents after what it covers: it draws
--- only while open.
HudLayoutEditor.widget = {
    state = { visible = HudLayoutEditor.isOpen },
    render = function()
        if ed.open then renderEditor() end
    end,
}

return HudLayoutEditor
