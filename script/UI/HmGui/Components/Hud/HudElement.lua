-- HUD elements: the parts of the in-flight HUD (the speed tape, your ship's
-- panel, the radar, ...), each placed on its own and drawing from the HUD feeds
-- (`Modules.UI.HudFeeds`) alone.
--
-- An element type is defined once. Its definition is the declaration of the
-- elements made from it (see UICore.ComponentState): what the player reads
-- about it, where it sits, and the fields an editor shows.
--
--   HudElement.define {
--       id = "speed-tape", name = "Speed tape", kind = "speed",
--       about = "Your speed, on a tape round the reticle.",
--       reads = { "flight" },     -- the feeds it draws from
--       anchor = "ret",           -- what its place is measured from (ANCHORS)
--       home = { 960, 540 },      -- where it sits by default, on a 1920 x 1080 screen
--       box = { -490, -214, -344, 206 }, -- where it draws round its home at size 1 (left, top, right, bottom)
--       text = true,              -- it has text of its own
--       news = { "speed" },       -- the HUD feeds' events that give it news
--       fields = {},              -- its options: its own fields, each with a `default` (HudOptions)
--       new = function(options) return element end,
--   }
--
-- `define` puts the fields every element has in front of its own: when it shows
-- (`show`), its place (`anchor`, `x`, `y`; not for an element that follows
-- things in space), its size or, for a line of text, its text size (`size`,
-- `text`), its turn (`rotate`, `tiltBack`, `turnIn`, also not for one that
-- follows things), and its `opacity`. The argument `options` of `new` is what
-- the code that makes an element passes, not the player's. An element type's
-- own fields are its options, which the player sets: hud.toml keeps them in
-- its items and Edit HUD's inspector shows them. `kind` groups element types
-- for the player (Edit HUD's Add and Replace); `reads` and `text` describe the
-- element. A mod's element types are defined and forgotten (`undefine`) while
-- the game runs, as the player turns them on and off (HudMods).
--
-- An element (`create`) is a component for a view (UIView:addContent): its id is
-- its type's, its state holds those fields, and the HUD profile's mode sets them
-- (HudProfile.keep, from hud.toml). It has `update(feeds, dt)`, called every
-- frame with the feeds, and `draw(view)`, which `render` calls with where and how
-- it draws (`viewOf`). One that follows things in space (labels, markers) has
-- the anchor "world" and no place of its own.
--
-- When it shows: always, as a popup or hidden (`presence`). A popup shows while
-- it has news (one of its `news` events, or its own `hasNews()` if it has one)
-- and the popup time after, fading in over `FADE_IN` seconds and out over
-- `FADE_OUT`. It draws at `view.alpha`: how much it shows times its opacity.
--
-- A place is an anchor and a point on the 1920 x 1080 reference, plus a size and
-- a text size: { anchor = "bc", x = 960, y = 978, size = 1, text = 1 }. On a
-- wider or narrower screen the point keeps its distance from its anchor. An
-- element draws where it always has, moved by the difference between its place
-- and its default place: `view.dx`, `view.dy` (window pixels, 0 at the default
-- place). Size and text size are numbers it draws at (`view.size`,
-- `view.textSize`), not a scaling of what it drew, so lines stay sharp and its
-- text can keep its size while the element grows. It grows round its place's
-- point: what it draws at its home stays there. A line of text (`sizedBy` "text")
-- has no size of its own: its text size is how big it draws. Its `box` is
-- where it draws at size 1, in reference pixels from its home, for what has to
-- know (an editor's frames and clicks): `HudElement.boxOf`.
--
-- A place can turn its element too: `rotate` degrees clockwise, `tiltBack`
-- degrees with its top away from you and `turnIn` degrees with its right side
-- away, round the middle of its box (HudTurn). The element draws upright as
-- ever; `render` turns what it drew (Gui:setRotation, Gui:setTilt), so it
-- needs to do nothing for it.

local ComponentState = require('UI.HmGui.UICore.ComponentState')
local HudTurn = require('UI.HmGui.Components.Hud.HudTurn')
-- Makes elements again after an edit, while Lua hot reloading is on.
local HudReload = package.loaded['Core.Reload.LuaReload'] and require('UI.HmGui.Components.Hud.HudReload') or nil

local HudElement = {}

-- Each anchor's point: fractions of the window, and the same point on the
-- reference screen. "ret" is the reticle, in the middle of the screen.
local ANCHORS = {
    tl = { 0, 0 }, tc = { 0.5, 0 }, tr = { 1, 0 },
    ml = { 0, 0.5 }, mc = { 0.5, 0.5 }, mr = { 1, 0.5 },
    bl = { 0, 1 }, bc = { 0.5, 1 }, br = { 1, 1 },
    ret = { 0.5, 0.5 },
}
HudElement.ANCHORS = ANCHORS
local REF_W, REF_H = 1920, 1080

---@class HudElementDeclaration
---@field id string unique, lowercase with dashes; a mod's element's is "<mod>.<element>" (HudMods)
---@field name string what the player reads
---@field about string what it shows, in a sentence for the player
---@field kind string what it shows, in a word: Edit HUD's Add and Replace group element types by it
---@field reads string[] the HUD feeds it draws from (it describes the element)
---@field anchor string a key of `HudElement.ANCHORS`, or "world" for an element that follows things in space
---@field home number[]|nil its default point on the 1920 x 1080 reference (none for "world")
---@field box number[]|nil where it draws at size 1: left, top, right, bottom from its home (none for "world")
---@field sizedBy string "size" (it draws at its size, text and all) or "text" (a line of text, drawn at its text size)
---@field drawScale (fun(s: number): number)|nil window pixels per reference pixel it draws at, given `s` (default `s`)
---@field text boolean it has text of its own (it describes the element)
---@field marks boolean it marks things in the view the free cursor picks: it shows while the cursor is free
---@field news string[] the HUD feeds' events that give it news (see HudFeeds)
---@field fields table[] the fields an editor shows, in order (see UICore.ComponentState)
---@field options table[] its own fields, the last of `fields` (see HudOptions)

---@class HudPlace
---@field anchor string
---@field x number
---@field y number
---@field size number
---@field text number
---@field rotate number degrees clockwise
---@field tiltBack number degrees, its top away from you
---@field turnIn number degrees, its right side away from you

---@class HudView
---@field x number|nil its place's point in window pixels (nil for an element that follows things in space)
---@field y number|nil
---@field dx number window pixels from where it draws at its default place
---@field dy number
---@field size number its size, 1 by default
---@field textSize number its text size, 1 by default
---@field alpha number how much it shows, 0 to 1 (fading in or out as a popup)
---@field s number window pixels per reference pixel (window height / 1080 times the UI Scale)
---@field W number window width
---@field H number window height
---@field turn table|nil how `render` turns what it draws (HudTurn.of), nil while it's upright

-- When an element shows, as an editor offers it
local SHOW_CHOICES = {
    { value = "always", name = "Always" }, { value = "popup", name = "Popup" }, { value = "hidden", name = "Hidden" },
}
-- When an element shows
HudElement.SHOWS = {}
for i, choice in ipairs(SHOW_CHOICES) do HudElement.SHOWS[i] = choice.value end
-- Seconds a popup takes to fade in, and to fade out after the popup time
HudElement.FADE_IN, HudElement.FADE_OUT = 0.25, 1.2
-- What a place, a size, a text size, a turn and an opacity can be, as hud.toml keeps them;
-- opacity starts at 0.1, so only an element's show hides it
HudElement.LIMITS = {
    x = { -1920, 3840 }, y = { -1080, 2160 }, size = { 0.25, 4 }, text = { 0.25, 4 }, opacity = { 0.1, 1 },
    rotate = { -180, 180 }, tiltBack = { -60, 60 }, turnIn = { -60, 60 },
}

local ANCHOR_CHOICES = { "tl", "tc", "tr", "ml", "mc", "mr", "bl", "bc", "br", "ret" }

local function limited(field, key)
    field.min, field.max = HudElement.LIMITS[key][1], HudElement.LIMITS[key][2]
    return field
end

-- The fields every element of `def`'s type has, in the order an editor shows them.
local function standardFields(def)
    local fields = { { key = "show", name = "Shows", type = "choice", choices = SHOW_CHOICES } }
    if def.anchor ~= "world" then
        fields[#fields + 1] = { key = "anchor", name = "Anchor", type = "choice", choices = ANCHOR_CHOICES }
        fields[#fields + 1] = limited({ key = "x", name = "X", type = "number", step = 1 }, "x")
        fields[#fields + 1] = limited({ key = "y", name = "Y", type = "number", step = 1 }, "y")
        if def.sizedBy == "text" then
            fields[#fields + 1] = limited({ key = "text", name = "Text size", type = "number", step = 0.01 }, "text")
        else
            fields[#fields + 1] = limited({ key = "size", name = "Size", type = "number", step = 0.01 }, "size")
        end
        fields[#fields + 1] = limited({ key = "rotate", name = "Rotate", type = "number", step = 1 }, "rotate")
        fields[#fields + 1] = limited({ key = "tiltBack", name = "Tilt back", type = "number", step = 1 }, "tiltBack")
        fields[#fields + 1] = limited({ key = "turnIn", name = "Turn in", type = "number", step = 1 }, "turnIn")
    end
    fields[#fields + 1] = limited({ key = "opacity", name = "Opacity", type = "number", step = 0.01 }, "opacity")
    return fields
end

local registry, order = {}, {}

--- Defines an element type: its declaration, with `new(options)`, the
--- constructor of what it draws. Its own fields (`fields`) are its options
--- (`options` after this; see HudOptions), after the fields every element has.
---@param def table
function HudElement.define(def)
    assert(type(def.id) == "string" and not registry[def.id], "HudElement: missing or repeated id")
    assert(type(def.new) == "function", "HudElement " .. def.id .. ": no constructor")
    assert(def.anchor == "world" or (ANCHORS[def.anchor] and def.home),
        "HudElement " .. def.id .. ": no anchor or home")
    def.reads, def.text = def.reads or {}, def.text == true
    def.news, def.about = def.news or {}, def.about or def.name
    def.marks = def.marks == true
    def.sizedBy = def.sizedBy == "text" and "text" or "size"
    local fields, standard = standardFields(def), {}
    for _, field in ipairs(fields) do standard[field.key] = true end
    def.options = def.fields or {}
    for _, field in ipairs(def.options) do
        assert(not standard[field.key], "HudElement " .. def.id .. ": its option " .. field.key .. " is taken")
        fields[#fields + 1] = field
    end
    def.fields = fields
    registry[def.id] = def
    order[#order + 1] = def.id
end

--- Forgets element type `id` (a mod's element turned off): elements made from
--- it still draw, but no new ones are made and a HUD profile keeps its items
--- without drawing them (HudProfileCheck).
---@param id string
function HudElement.undefine(id)
    if not registry[id] then return end
    registry[id] = nil
    for i, other in ipairs(order) do
        if other == id then
            table.remove(order, i)
            break
        end
    end
end

--- The declaration of element type `id` (with its constructor), or nil.
---@param id string
---@return HudElementDeclaration|nil
function HudElement.declaration(id) return registry[id] end

--- Every defined element type's id, in the order they were defined.
---@return string[]
function HudElement.ids()
    local ids = {}
    for i, id in ipairs(order) do ids[i] = id end
    return ids
end

--- Field `key` of `declaration`, or nil when it doesn't declare one: what an
--- editor offers for it (its name, range or choices).
---@param declaration HudElementDeclaration
---@param key string
---@return table|nil
function HudElement.field(declaration, key)
    for _, field in ipairs(declaration.fields) do
        if field.key == key then return field end
    end
    return nil
end

--- Sized like the rest of the HUD: to the window height, times the UI Scale setting.
---@return number
function HudElement.scale()
    return Window:height() / 1080 * GameState.ui.hudScale
end

-- (Apart from `render`: a closure made there would keep LuaJIT from compiling it.)
local function drawTurned(element, view)
    HudElement.turned(view.turn, function() element:draw(view) end)
end

--- A new element of type `id`: a component for a view, at its default place and
--- shown always until its fields are set (HudProfile.keep). It draws at `scale`
--- (window pixels per reference pixel; default `HudElement.scale`), while
--- `visible` (default always) and it shows (see `presence`).
---@param id string
---@param args { scale: (fun(): number)|nil, visible: (fun(): boolean)|nil, options: table|nil }|nil
---@return table element
function HudElement.create(id, args)
    args = args or {}
    local def = assert(registry[id], "HudElement: no element " .. tostring(id))
    local scale = args.scale or HudElement.scale
    local visible = args.visible or function() return true end
    local element = def.new(args.options or {})
    element.shown = 0

    local fields = {
        id = def.id, declaration = def, show = "always", opacity = 1,
        visible = function() return element.shown * element.state.opacity() > 0 and visible() end,
    }
    local home = HudElement.defaultPlace(def)
    for key, value in pairs(home or {}) do fields[key] = value end
    for _, field in ipairs(def.fields) do
        if fields[field.key] == nil then fields[field.key] = field.default end
    end
    element.state = UICore.ComponentState(fields)

    local kept = {} -- the view it draws with, written again each frame
    function element:render()
        local view = HudElement.viewOf(self, scale(), kept)
        if view.turn then
            drawTurned(self, view)
        else
            self:draw(view)
        end
    end
    if HudReload then HudReload.track(element, id, args) end
    return element
end

--- The declaration of `element`'s type.
---@param element table from `HudElement.create`
---@return HudElementDeclaration
function HudElement.declarationOf(element)
    return ComponentState.declaration(element.state)
end

--- Where `element` sits now: its place fields, or nil for one that follows
--- things in space.
---@param element table from `HudElement.create`
---@param into table|nil a table to write it into, instead of a new one
---@return HudPlace|nil
function HudElement.placeOf(element, into)
    local state = element.state
    if not state.anchor then return nil end
    local place = into or {}
    place.anchor, place.x, place.y = state.anchor(), state.x(), state.y()
    place.size, place.text = state.size(), state.text()
    place.rotate, place.tiltBack, place.turnIn = state.rotate(), state.tiltBack(), state.turnIn()
    return place
end

--- What `element` draws with this frame, at `s` window pixels per reference
--- pixel: at its place, as much as it shows times its opacity.
---@param element table from `HudElement.create`
---@param s number
---@param into table|nil a view of an earlier call to write into, instead of a new one
---@return HudView
function HudElement.viewOf(element, s, into)
    local place = into and into.place
    if into and not place then
        place = {}
        into.place = place
    end
    return HudElement.view(HudElement.declarationOf(element), HudElement.placeOf(element, place), s,
        element.shown * element.state.opacity(), into)
end

--- Seconds since `element` last had news: since the latest of its `news`
--- events, or 0 while its own `hasNews()` says so; `math.huge` if never.
---@param element table from `HudElement.create`
---@param feeds HudFeeds
---@return number
function HudElement.newsAge(element, feeds)
    if element.hasNews and element:hasNews() then return 0 end
    local age = math.huge
    for _, name in ipairs(HudElement.declarationOf(element).news) do
        age = math.min(age, feeds:since(name))
    end
    return age
end

--- Moves on how much `element` shows (`element.shown`, 0 to 1) by `dt`
--- seconds and returns it: 1 "always", 0 "hidden"; a "popup" fades in while
--- its news is at most `popupTime` old, and out after.
---@param element table from `HudElement.create`
---@param show string one of `SHOWS`
---@param feeds HudFeeds
---@param popupTime number seconds a popup stays after its news
---@param dt number seconds since the last call, on the feeds' clock
---@return number
function HudElement.presence(element, show, feeds, popupTime, dt)
    local shown = element.shown or 0
    if show == "always" then
        shown = 1
    elseif show ~= "popup" then
        shown = 0
    else
        local age = HudElement.newsAge(element, feeds)
        if age <= popupTime then
            shown = math.min(1, shown + dt / HudElement.FADE_IN)
        else
            shown = math.min(shown, math.max(0, 1 - (age - popupTime) / HudElement.FADE_OUT))
        end
    end
    element.shown = shown
    return shown
end

--- Where an element sits by default: its anchor and home, size and text size 1, upright.
---@param declaration HudElementDeclaration
---@return HudPlace|nil nil for an element that follows things in space
function HudElement.defaultPlace(declaration)
    if declaration.anchor == "world" then return nil end
    return { anchor = declaration.anchor, x = declaration.home[1], y = declaration.home[2], size = 1, text = 1,
        rotate = 0, tiltBack = 0, turnIn = 0 }
end

--- A place's point in window pixels, for `s` window pixels per reference pixel.
---@param place HudPlace
---@param s number
---@param W number
---@param H number
---@return number x, number y
function HudElement.resolve(place, s, W, H)
    return HudElement.resolveAt(place.anchor, place.x, place.y, s, W, H)
end

--- The same (`resolve`) for the point `x`, `y` of the reference, measured from `anchor`.
---@param anchor string a key of `ANCHORS`
---@param x number
---@param y number
---@param s number
---@param W number
---@param H number
---@return number x, number y
function HudElement.resolveAt(anchor, x, y, s, W, H)
    local a = ANCHORS[anchor]
    return a[1] * W + (x - a[1] * REF_W) * s, a[2] * H + (y - a[2] * REF_H) * s
end

--- The point on the 1920 x 1080 reference that a window point is, measured
--- from `anchor`: the place point that resolves to it (`resolve` turned round).
---@param anchor string a key of `ANCHORS`
---@param x number window pixels
---@param y number
---@param s number window pixels per reference pixel
---@param W number window width
---@param H number window height
---@return number x, number y
function HudElement.unresolve(anchor, x, y, s, W, H)
    local a = ANCHORS[anchor]
    return (x - a[1] * W) / s + a[1] * REF_W, (y - a[2] * H) / s + a[2] * REF_H
end

--- How big an element at `place` draws: its size, or for a line of text its text size.
---@param declaration HudElementDeclaration
---@param place HudPlace
---@return number
function HudElement.sizeOf(declaration, place)
    return declaration.sizedBy == "text" and place.text or place.size
end

--- Where an element at `place` draws, in window pixels: the left, top, right
--- and bottom of its `box` round the place's point, grown by its size
--- (`sizeOf`). Nil for an element without a box.
---@param declaration HudElementDeclaration
---@param place HudPlace|nil
---@param s number window pixels per reference pixel
---@param W number window width
---@param H number window height
---@param drawS number|nil the scale it draws at (default: its `drawScale` at `s`, which reads the UI Scale)
---@return number|nil left, number top, number right, number bottom
function HudElement.boxOf(declaration, place, s, W, H, drawS)
    local box = declaration.box
    if not (box and place) then return nil end
    local x, y = HudElement.resolve(place, s, W, H)
    drawS = drawS or declaration.drawScale and declaration.drawScale(s) or s
    local k = drawS * HudElement.sizeOf(declaration, place)
    return x + box[1] * k, y + box[2] * k, x + box[3] * k, y + box[4] * k
end

--- The top for a panel of window pixels (`x`, `y`, `w`, `h`) that must not lie over the box of an element:
--- `y` while they are apart, else `gap` above the box, or below it where there is no room above.
---@param gap number
---@param left number|nil The box; nil when there is none to keep off
---@param top number|nil
---@param right number|nil
---@param bottom number|nil
---@return number y
function HudElement.keptOff(x, y, w, h, gap, left, top, right, bottom)
    if not left or x >= right or x + w <= left or y >= bottom or y + h <= top then return y end
    local above = math.floor(top - h - gap)
    return above >= 0 and above or math.floor(bottom + gap)
end

--- What an element at `place` draws with this frame (see `HudView`).
---@param declaration HudElementDeclaration
---@param place HudPlace|nil nil: its default place
---@param s number
---@param alpha number|nil how much it shows; default 1
---@param into table|nil a view to write it into, instead of a new one
---@return HudView
function HudElement.view(declaration, place, s, alpha, into)
    local W, H = Window:width(), Window:height()
    place = place or HudElement.defaultPlace(declaration)
    local x, y, dx, dy, turn = nil, nil, 0, 0, nil
    if place then
        x, y = HudElement.resolve(place, s, W, H)
        local home = declaration.home
        local x0, y0 = HudElement.resolveAt(declaration.anchor, home[1], home[2], s, W, H)
        dx, dy = x - x0, y - y0
        turn = HudElement.turnOf(declaration, place, s, W, H)
    end
    local view = into or {}
    view.x, view.y, view.dx, view.dy = x, y, dx, dy
    view.size, view.textSize = place and place.size or 1, place and place.text or 1
    view.alpha, view.s, view.W, view.H, view.turn = alpha or 1, s, W, H, turn
    return view
end

--- How an element at `place` is turned (HudTurn.of): round the middle of its
--- box (`boxOf`), or its place's point without one. Nil while it's upright.
---@param declaration HudElementDeclaration
---@param place HudPlace|nil
---@param s number window pixels per reference pixel
---@param W number window width
---@param H number window height
---@return table|nil
function HudElement.turnOf(declaration, place, s, W, H)
    if HudTurn.upright(place) then return nil end
    local l, t, r, b = HudElement.boxOf(declaration, place, s, W, H)
    local cx, cy
    if l then
        cx, cy = (l + r) / 2, (t + b) / 2
    else
        cx, cy = HudElement.resolve(place, s, W, H)
    end
    return HudTurn.of(place, cx, cy, s)
end

--- Calls `draw` inside a full-window layer drawn turned by `turn` (HudTurn.of):
--- the element draws upright, and HmGui turns what it drew.
---@param turn table
---@param draw fun()
function HudElement.turned(turn, draw)
    Gui:beginStackContainer()
    Gui:setClipping(false)
    draw()
    Gui:endContainer()
    Gui:setPosition(0, 0)
    Gui:setPercentSize(100, 100)
    Gui:setRotation(turn.rotate)
    Gui:setTilt(turn.tiltBack, turn.turnIn)
    Gui:setTransformOrigin(turn.x, turn.y)
    Gui:setPerspective(turn.perspective)
end

--- Calls `draw` inside a full-window layer moved by dx, dy: for an element laid
--- out by containers, which can't take an offset themselves. At 0, 0 it calls
--- `draw` as it is.
---@param dx number
---@param dy number
---@param draw fun()
function HudElement.shifted(dx, dy, draw)
    if dx == 0 and dy == 0 then
        draw()
        return
    end
    Gui:beginStackContainer()
    Gui:setClipping(false)
    draw()
    Gui:endContainer()
    Gui:setPosition(dx, dy)
    Gui:setPercentSize(100, 100)
end

return HudElement
