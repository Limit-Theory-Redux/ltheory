-- HUD elements: the parts of the in-flight HUD (the speed tape, your ship's
-- panel, the radar, ...), each placed on its own and drawing from the HUD feeds
-- (`Modules.UI.HudFeeds`) alone.
--
-- An element is defined once, with a manifest and a constructor:
--
--   HudElement.define {
--       id = "speed-tape", name = "Speed tape", kind = "speed",
--       about = "Your speed, on a tape round the reticle.",
--       reads = { "flight" },     -- the feeds it draws from
--       anchor = "ret",           -- what its place is measured from (ANCHORS)
--       home = { 960, 540 },      -- where it sits by default, on a 1920 x 1080 screen
--       box = { -490, -214, -344, 206 }, -- where it draws round its home at size 1 (left, top, right, bottom)
--       text = true,              -- it has text, so it takes a text size
--       news = { "speed" },       -- the HUD feeds' events that give it news
--       options = {},             -- what it lets the player choose
--       new = function(options) return element end,
--   }
--
-- An element has `update(feeds, dt)`, called every frame with the feeds, and
-- `render(view)`. Elements of a kind can stand in for each other. One that follows
-- things in space (labels, markers) has the anchor "world" and no place of its own.
--
-- When it shows: always, as a popup or hidden (`presence`). A popup shows while
-- it has news (one of its `news` events, or its own `hasNews()` if it has one)
-- and the popup time after, fading in over `FADE_IN` seconds and out over
-- `FADE_OUT`. It draws at `view.alpha`, how much it shows.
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

---@class HudElementManifest
---@field id string unique, lowercase with dashes
---@field name string what the player reads
---@field about string what it shows, in a sentence for the player
---@field kind string what it shows; elements of a kind can stand in for each other
---@field reads string[] the HUD feeds it draws from
---@field anchor string a key of `HudElement.ANCHORS`, or "world" for an element that follows things in space
---@field home number[]|nil its default point on the 1920 x 1080 reference (none for "world")
---@field box number[]|nil where it draws at size 1: left, top, right, bottom from its home (none for "world")
---@field sizedBy string "size" (it draws at its size, text and all) or "text" (a line of text, drawn at its text size)
---@field drawScale (fun(s: number): number)|nil window pixels per reference pixel it draws at, given `s` (default `s`)
---@field text boolean it has text of its own
---@field news string[] the HUD feeds' events that give it news (see HudFeeds)
---@field options table what the player can choose, by name

---@class HudPlace
---@field anchor string
---@field x number
---@field y number
---@field size number
---@field text number

---@class HudComponentArgs what `HudElement.component` reads its element's state from
---@field place (fun(): HudPlace|nil)|nil the element's place; nil (or returning nil) for its default place
---@field scale fun(): number window pixels per reference pixel
---@field visible (fun(): boolean)|nil whether it may show at all (always, without it)
---@field opacity (fun(): number)|nil how much it shows, 0 to 1 (1 without it)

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

-- When an element shows
HudElement.SHOWS = { "always", "popup", "hidden" }
-- Seconds a popup takes to fade in, and to fade out after the popup time
HudElement.FADE_IN, HudElement.FADE_OUT = 0.25, 1.2

local registry, order = {}, {}

--- Defines an element. Its manifest fields and `new(options)`, the constructor.
---@param def table
function HudElement.define(def)
    assert(type(def.id) == "string" and not registry[def.id], "HudElement: missing or repeated id")
    assert(type(def.new) == "function", "HudElement " .. def.id .. ": no constructor")
    assert(def.anchor == "world" or (ANCHORS[def.anchor] and def.home),
        "HudElement " .. def.id .. ": no anchor or home")
    def.reads, def.options, def.text = def.reads or {}, def.options or {}, def.text == true
    def.news, def.about = def.news or {}, def.about or def.name
    def.sizedBy = def.sizedBy == "text" and "text" or "size"
    registry[def.id] = def
    order[#order + 1] = def.id
end

--- The definition of element `id` (manifest and constructor), or nil.
---@param id string
---@return table|nil
function HudElement.get(id) return registry[id] end

--- Every defined element's id, in the order they were defined.
---@return string[]
function HudElement.ids()
    local ids = {}
    for i, id in ipairs(order) do ids[i] = id end
    return ids
end

--- A new element `id`, its manifest as `element.manifest`.
---@param id string
---@param options table|nil
function HudElement.create(id, options)
    local def = assert(registry[id], "HudElement: no element " .. tostring(id))
    local element = def.new(options or {})
    element.manifest = def
    element.shown = 0
    return element
end

--- Seconds since `element` last had news: since the latest of its `news`
--- events, or 0 while its own `hasNews()` says so; `math.huge` if never.
---@param element table from `HudElement.create`
---@param feeds HudFeeds
---@return number
function HudElement.newsAge(element, feeds)
    if element.hasNews and element:hasNews() then return 0 end
    local age = math.huge
    for _, name in ipairs(element.manifest.news) do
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

--- Where an element sits by default: its anchor and home, size and text size 1.
---@param manifest HudElementManifest
---@return HudPlace|nil nil for an element that follows things in space
function HudElement.defaultPlace(manifest)
    if manifest.anchor == "world" then return nil end
    return { anchor = manifest.anchor, x = manifest.home[1], y = manifest.home[2], size = 1, text = 1 }
end

--- A place's point in window pixels, for `s` window pixels per reference pixel.
---@param place HudPlace
---@param s number
---@param W number
---@param H number
---@return number x, number y
function HudElement.resolve(place, s, W, H)
    local a = ANCHORS[place.anchor]
    return a[1] * W + (place.x - a[1] * REF_W) * s, a[2] * H + (place.y - a[2] * REF_H) * s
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
---@param manifest HudElementManifest
---@param place HudPlace
---@return number
function HudElement.sizeOf(manifest, place)
    return manifest.sizedBy == "text" and place.text or place.size
end

--- Where an element at `place` draws, in window pixels: the left, top, right
--- and bottom of its `box` round the place's point, grown by its size
--- (`sizeOf`). Nil for an element without a box.
---@param manifest HudElementManifest
---@param place HudPlace|nil
---@param s number window pixels per reference pixel
---@param W number window width
---@param H number window height
---@param drawS number|nil the scale it draws at (default: its `drawScale` at `s`, which reads the UI Scale)
---@return number|nil left, number top, number right, number bottom
function HudElement.boxOf(manifest, place, s, W, H, drawS)
    local box = manifest.box
    if not (box and place) then return nil end
    local x, y = HudElement.resolve(place, s, W, H)
    drawS = drawS or manifest.drawScale and manifest.drawScale(s) or s
    local k = drawS * HudElement.sizeOf(manifest, place)
    return x + box[1] * k, y + box[2] * k, x + box[3] * k, y + box[4] * k
end

--- What an element at `place` draws with this frame (see `HudView`).
---@param manifest HudElementManifest
---@param place HudPlace|nil nil: its default place
---@param s number
---@param alpha number|nil how much it shows; default 1
---@return HudView
function HudElement.view(manifest, place, s, alpha)
    local W, H = Window:width(), Window:height()
    local home = HudElement.defaultPlace(manifest)
    place = place or home
    local x, y, dx, dy = nil, nil, 0, 0
    if place then
        x, y = HudElement.resolve(place, s, W, H)
        if place ~= home then
            local x0, y0 = HudElement.resolve(home, s, W, H)
            dx, dy = x - x0, y - y0
        end
    end
    return { x = x, y = y, dx = dx, dy = dy, size = place and place.size or 1, textSize = place and place.text or 1,
        alpha = alpha or 1, s = s, W = W, H = H }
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

--- A view component for `element`: it renders the element at its place, as
--- much as it shows (`element.shown`, see `presence`) times its `opacity`, and
--- not at all while that is 0.
---@param element table from `HudElement.create`
---@param args HudComponentArgs
---@return table component with `state` and `render`, for `UIView:addContent`
function HudElement.component(element, args)
    local placeOf = args.place or function() return nil end
    local visible = args.visible or function() return true end
    local opacity = args.opacity or function() return 1 end
    return {
        state = UICore.ComponentState {
            visible = function() return element.shown * opacity() > 0 and visible() end,
        },
        render = function()
            element:render(HudElement.view(element.manifest, placeOf(), args.scale(), element.shown * opacity()))
        end,
    }
end

return HudElement
