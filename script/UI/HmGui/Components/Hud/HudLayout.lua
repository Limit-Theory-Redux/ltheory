-- Editing where the HUD's elements sit in one of its modes, and how big they
-- draw: what the HUD layout editor (Settings > HUD > Edit HUD) does, without
-- the drawing, so it can be tested on its own.
--
--   local layout = HudLayout.new("combat")
--   local id = layout:hit(mx, my)                -- the element under a window point
--   local drag = layout:beginDrag(id, mx, my)    -- a move; or a size from a corner (`corner`)
--   layout:dragTo(drag, mx, my, snap)            -- each frame: snaps, places, and says where
--   layout:undo()                                -- each drag or change is one step back
--
-- A drag can also turn the element: round its middle from the handle above
-- its frame (`grip` "rotate", `rotateHandle`), or tilt it in perspective
-- ("tilt": up and down tips its top away, left and right takes a side away).
--
-- Only elements with a place are edited (those that follow things in space
-- have none). An element's box is where it draws (HudElement.boxOf), in
-- window pixels on the screen given (`screen`, by default the window and the
-- HUD's scale). Where an element sits is shown the way CSS places a box
-- (`offsets`): across, the gap from the screen's left or right edge to the
-- element's, or how far its point is off the middle line; down, the same from
-- the top or bottom edge, or the middle line. Which ones follow from its anchor.
-- A move snaps to the screen's centre lines, its margin and the edges and
-- middles of the other elements' boxes; a size keeps the gaps to the anchored
-- edges (an element anchored to a centre line grows round its point there), in
-- steps. A turned element (HudTurn: its place's `rotate`, `tiltBack` and
-- `turnIn`) keeps its box, the offsets and the size as they are upright; its
-- frame, corners and handle are where it shows, a move snaps by the box round
-- it (`bounds`) and the mouse finds it where it shows. While an element is
-- "linked" (on at first while its place is the same in every mode that lists
-- it), a new place goes to every mode. Undo and Redo keep the HUD profile as it was before each change
-- (HudProfile.snapshot).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local HudProfileItems = require("UI.HmGui.Components.Hud.HudProfileItems")
local HudTurn = require("UI.HmGui.Components.Hud.HudTurn")

local HudLayout = {}

HudLayout.SNAP = 8                     -- window pixels within which a move snaps
HudLayout.MARGIN = 24                  -- the screen's margin, reference pixels from its edges
HudLayout.HANDLE = 10                  -- window pixels round a corner that grab it
HudLayout.ROTATE_REACH = 28            -- window pixels the rotate handle sits off the frame
HudLayout.ROTATE_STEP = 5              -- degrees a snapped rotation goes in, and `[` `]` turn
HudLayout.TILT_PER_PIXEL = 0.25        -- degrees a tilt drag turns per reference pixel
-- The editor's ranges, narrower than what hud.toml keeps (HudElement.LIMITS):
-- a dragged corner and the sliders stay within them
HudLayout.MIN_SIZE, HudLayout.MAX_SIZE = 0.5, 2
HudLayout.MIN_OPACITY, HudLayout.MAX_OPACITY = 0.1, 1
HudLayout.SIZE_STEP, HudLayout.FINE_STEP = 0.05, 0.01
HudLayout.UNDO_STEPS = 100

HudLayout.CORNERS = { "tl", "tr", "bl", "br" }

--- The elements with a place in mode `modeId` (default: the mode in use):
--- the built-ins in the order the HUD profile lists them, then the mods'
--- elements the mode lists that are on (HudMods).
---@param modeId string|nil
---@return string[]
function HudLayout.placedIds(modeId)
    local ids = {}
    for _, id in ipairs(HudProfile.ELEMENTS) do
        local def = HudElement.declaration(id)
        if def and def.anchor ~= "world" then ids[#ids + 1] = id end
    end
    local mode = HudProfile.mode(modeId)
    for _, item in ipairs(mode and mode.items or {}) do
        local id = item.element
        local def = not HudProfileItems.isBuiltIn(id) and HudElement.declaration(id)
        if def and def.anchor ~= "world" then ids[#ids + 1] = id end
    end
    return ids
end

HudLayout.TURNS = { "rotate", "tiltBack", "turnIn" }

--- Whether two places are the same: anchor, point, size, text size and turn.
---@param a HudPlace
---@param b HudPlace
---@return boolean
function HudLayout.samePlace(a, b)
    for _, key in ipairs(HudLayout.TURNS) do
        if (a[key] or 0) ~= (b[key] or 0) then return false end
    end
    return a.anchor == b.anchor and a.x == b.x and a.y == b.y and a.size == b.size and a.text == b.text
end

--- Whether element `id` sits in the same place in every mode that lists it.
---@param id string
---@return boolean
function HudLayout.sameEverywhere(id)
    local first
    for _, modeId in ipairs(HudProfile.modeIds()) do
        local item = HudProfile.item(id, modeId)
        local place = item and HudProfile.placeOf(item)
        if place then
            if not first then
                first = place
            elseif not HudLayout.samePlace(first, place) then
                return false
            end
        end
    end
    return true
end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function round(v, step) return math.floor(v / step + 0.5) * step end

--- A point's coordinate as the editor shows it: whole, or to two decimals.
---@param v number
---@return string
function HudLayout.formatNumber(v)
    if v == math.floor(v) then return string.format("%d", v) end
    return (string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", ""))
end

--- The screen the HUD draws on in flight: window pixels per reference pixel,
--- and the window's size.
local function windowScreen()
    return Window:height() / 1080 * GameState.ui.hudScale, Window:width(), Window:height()
end

---@class HudLayout
local Layout = {}
Layout.__index = Layout

--- A layout editor on mode `modeId`. `screen()` gives the screen to edit on
--- (scale, width, height); by default the window's, as the HUD draws in flight.
---@param modeId string
---@param screen (fun(): number, number, number)|nil
---@return HudLayout
function HudLayout.new(modeId, screen)
    local layout = setmetatable({
        mode = modeId,
        screen = screen or windowScreen,
        ids = HudLayout.placedIds(modeId),
        linked = {},
        undoList = {},
        redoList = {},
        lastKey = nil,
        drags = 0,
        nudges = 0,
        opened = HudProfile.snapshot(),
    }, Layout)
    for _, id in ipairs(layout.ids) do layout.linked[id] = HudLayout.sameEverywhere(id) end
    return layout
end

-- READING

--- Whether element `id` is one the layout edits (in `ids`).
---@param id string
---@return boolean
function Layout:lists(id)
    for _, listed in ipairs(self.ids) do
        if listed == id then return true end
    end
    return false
end

--- Element `id`'s item in the mode, or nil.
---@param id string
---@return table|nil
function Layout:item(id)
    return HudProfile.item(id, self.mode)
end

--- Element `id`'s place in the mode, or nil.
---@param id string
---@return HudPlace|nil
function Layout:place(id)
    local item = self:item(id)
    return item and HudProfile.placeOf(item)
end

--- When element `id` shows in the mode: one of `HudElement.SHOWS`.
---@param id string
---@return string
function Layout:show(id)
    return HudProfile.show(id, self.mode)
end

--- Element `id`'s box in window pixels, at `place` (default: its place in the mode).
---@param id string
---@param place HudPlace|nil
---@return number|nil left, number top, number right, number bottom
function Layout:box(id, place)
    local s, W, H = self.screen()
    return HudElement.boxOf(HudElement.declaration(id), place or self:place(id), s, W, H)
end

--- Element `id`'s place's point in window pixels.
---@param id string
---@return number x, number y
function Layout:point(id, place)
    local s, W, H = self.screen()
    return HudElement.resolve(place or self:place(id), s, W, H)
end

--- How element `id` at `place` (default: its place in the mode) is turned
--- (HudTurn.of), or nil while it's upright.
---@param id string
---@param place HudPlace|nil
---@return table|nil
function Layout:turn(id, place)
    local s, W, H = self.screen()
    return HudElement.turnOf(HudElement.declaration(id), place or self:place(id), s, W, H)
end

--- The upright box round element `id` as it shows, turned (its box while it's upright).
---@param id string
---@param place HudPlace|nil
---@return number|nil left, number top, number right, number bottom
function Layout:bounds(id, place)
    local l, t, r, b = self:box(id, place)
    if not l then return nil end
    return HudTurn.bounds(self:turn(id, place), l, t, r, b)
end

--- The element that shows at window point x, y: `prefer` (the one picked)
--- when it does, else the one drawn last; nil for none.
---@param x number
---@param y number
---@param prefer string|nil
---@return string|nil
function Layout:hit(x, y, prefer)
    local function inside(id)
        local l, t, r, b = self:box(id)
        if not l then return false end
        local px, py = HudTurn.unproject(self:turn(id), x, y)
        return px ~= nil and px >= l and px <= r and py >= t and py <= b
    end
    if prefer and inside(prefer) then return prefer end
    for i = #self.ids, 1, -1 do
        if inside(self.ids[i]) then return self.ids[i] end
    end
    return nil
end

--- Element `id`'s corners in window pixels where they show, by name (`CORNERS`).
---@param id string
---@param place HudPlace|nil
---@return table<string, number[]>
function Layout:corners(id, place)
    local l, t, r, b = self:box(id, place)
    if not l then return {} end
    return HudTurn.corners(self:turn(id, place), l, t, r, b)
end

--- Where element `id`'s rotate handle shows, in window pixels: `ROTATE_REACH`
--- above the middle of its frame's top (below its bottom when that's off the
--- screen), turned with it; and the middle of that edge, its stem's foot.
---@param id string
---@param place HudPlace|nil
---@return number|nil x, number y, number footX, number footY
function Layout:rotateHandle(id, place)
    local l, t, r, b = self:box(id, place)
    if not l then return nil end
    local turn, cx = self:turn(id, place), (l + r) / 2
    local x, y = HudTurn.project(turn, cx, t - HudLayout.ROTATE_REACH)
    local fx, fy = HudTurn.project(turn, cx, t)
    if not (x and y >= 0) then
        x, y = HudTurn.project(turn, cx, b + HudLayout.ROTATE_REACH)
        fx, fy = HudTurn.project(turn, cx, b)
    end
    if not (x and fx) then return nil end
    return x, y, fx, fy
end

--- What of element `id` is within `HANDLE` of window point x, y: a corner
--- (its name), its rotate handle ("rotate"), or nil.
---@param id string
---@param x number
---@param y number
---@return string|nil
function Layout:corner(id, x, y)
    local function near(px, py) return math.abs(x - px) <= HudLayout.HANDLE and math.abs(y - py) <= HudLayout.HANDLE end
    for name, p in pairs(self:corners(id)) do
        if near(p[1], p[2]) then return name end
    end
    local hx, hy = self:rotateHandle(id)
    if hx and near(hx, hy) then return "rotate" end
    return nil
end

--- How element `id` at `place` (default: its place in the mode) sits from its
--- anchor, in reference pixels on this screen, as CSS places a box. Across:
--- the gap from the screen's left edge to the element's left edge (side
--- "left"), from its right edge to the screen's ("right"), or how far its
--- point is right of the middle line ("centre"). Down: "top", "bottom" or
--- "middle" (below the middle line) the same way. A gap is negative past the
--- edge. On every screen size the numbers are the same for an element sized
--- by its size.
---@param id string
---@param place HudPlace|nil
---@return { side: string, value: number } across
---@return { side: string, value: number } down
function Layout:offsets(id, place)
    place = place or self:place(id)
    local s, W, H = self.screen()
    local a = HudElement.ANCHORS[place.anchor]
    local px, py = HudElement.resolve(place, s, W, H)
    local l, t, r, b = self:box(id, place)
    l, t, r, b = l or px, t or py, r or px, b or py
    local across, down
    if a[1] == 0 then
        across = { side = "left", value = l / s }
    elseif a[1] == 1 then
        across = { side = "right", value = (W - r) / s }
    else
        across = { side = "centre", value = (px - W / 2) / s }
    end
    if a[2] == 0 then
        down = { side = "top", value = t / s }
    elseif a[2] == 1 then
        down = { side = "bottom", value = (H - b) / s }
    else
        down = { side = "middle", value = (py - H / 2) / s }
    end
    return across, down
end

--- The point (reference pixels) that puts element `id`, at `place`'s anchor
--- and size, `across` and `down` from its anchor (see `offsets`). Either may
--- be nil: that axis keeps `place`'s point.
local function pointAt(self, id, place, across, down)
    local s, W, H = self.screen()
    local px, py = HudElement.resolve(place, s, W, H)
    local l, t, r, b = self:box(id, place)
    l, t, r, b = l or px, t or py, r or px, b or py
    local nx, ny = px, py
    if across then
        if across.side == "left" then
            nx = px + across.value * s - l
        elseif across.side == "right" then
            nx = px + (W - across.value * s) - r
        else
            nx = W / 2 + across.value * s
        end
    end
    if down then
        if down.side == "top" then
            ny = py + down.value * s - t
        elseif down.side == "bottom" then
            ny = py + (H - down.value * s) - b
        else
            ny = H / 2 + down.value * s
        end
    end
    local x, y = HudElement.unresolve(place.anchor, nx, ny, s, W, H)
    return across and x or place.x, down and y or place.y
end

--- What a size keeps still, in window pixels: on each axis the anchored edge
--- of element `id`'s box, or its point for an anchor on a centre line.
---@param id string
---@param place HudPlace|nil
---@return number x, number y
function Layout:fixedPoint(id, place)
    place = place or self:place(id)
    local a = HudElement.ANCHORS[place.anchor]
    local px, py = self:point(id, place)
    local l, t, r, b = self:box(id, place)
    l, t, r, b = l or px, t or py, r or px, b or py
    local x = a[1] == 0 and l or a[1] == 1 and r or px
    local y = a[2] == 0 and t or a[2] == 1 and b or py
    return x, y
end

--- Offsets as the editor says them: "right 60  ·  bottom 50".
---@param across { side: string, value: number }
---@param down { side: string, value: number }
---@return string
function HudLayout.offsetText(across, down)
    return string.format("%s %s  ·  %s %s", across.side, HudLayout.formatNumber(round(across.value, 0.01)),
        down.side, HudLayout.formatNumber(round(down.value, 0.01)))
end

--- Whether element `id` draws by its size (false: a line of text, by its text size).
---@param id string
---@return boolean
function HudLayout.sizedBySize(id)
    return HudElement.declaration(id).sizedBy ~= "text"
end

-- UNDO

local function trim(list)
    while #list > HudLayout.UNDO_STEPS do table.remove(list, 1) end
end

--- Does `fn`, a change to the HUD profile, as one step that Undo takes back.
--- Changes with the same `key` one after another are one step (a drag, typing
--- in a field).
---@param key string|nil
---@param fn fun()
function Layout:change(key, fn)
    if key and key == self.lastKey then
        fn()
        return
    end
    local before = HudProfile.snapshot()
    fn()
    if HudProfile.differsFrom(before) then
        self.undoList[#self.undoList + 1] = before
        trim(self.undoList)
        self.redoList, self.lastKey = {}, key
    end
end

---@return boolean
function Layout:canUndo() return #self.undoList > 0 end

---@return boolean
function Layout:canRedo() return #self.redoList > 0 end

--- Lists the mode's elements again (after one was added, removed or
--- replaced, or the profile put back), keeping each one's link.
function Layout:refresh()
    self.ids = HudLayout.placedIds(self.mode)
    for _, id in ipairs(self.ids) do
        if self.linked[id] == nil then self.linked[id] = HudLayout.sameEverywhere(id) end
    end
end

--- Takes back the last change. Returns whether there was one.
---@return boolean
function Layout:undo()
    if #self.undoList == 0 then return false end
    self.redoList[#self.redoList + 1] = HudProfile.snapshot()
    HudProfile.restore(table.remove(self.undoList))
    self.lastKey = nil
    self:refresh()
    return true
end

--- Does again the last change taken back. Returns whether there was one.
---@return boolean
function Layout:redo()
    if #self.redoList == 0 then return false end
    self.undoList[#self.undoList + 1] = HudProfile.snapshot()
    HudProfile.restore(table.remove(self.redoList))
    self.lastKey = nil
    self:refresh()
    return true
end

--- Puts the HUD profile back as it was when the editor opened.
function Layout:cancel()
    HudProfile.restore(self.opened)
    self:refresh()
end

-- CHANGING

--- Sets element `id`'s place: in the mode, or in every mode that lists it
--- while it's linked. Its point is kept to hundredths of a reference pixel.
---@param id string
---@param place table a `HudPlace`, or some of its fields
function Layout:setPlace(id, place)
    local new = {}
    for key, value in pairs(self:place(id) or {}) do new[key] = place[key] ~= nil and place[key] or value end
    if not new.anchor then return end
    new.x, new.y = round(new.x, 0.01), round(new.y, 0.01)
    if not self.linked[id] then
        HudProfile.setPlace(id, new, self.mode)
        return
    end
    for _, modeId in ipairs(HudProfile.modeIds()) do HudProfile.setPlace(id, new, modeId) end
end

--- Links element `id`'s place in every mode, or unlinks it. Linking gives
--- every mode its place in this one.
---@param id string
---@param on boolean
function Layout:setLinked(id, on)
    self.linked[id] = on == true
    if on then
        self:change(nil, function() self:setPlace(id, self:place(id)) end)
    end
end

--- Sets when element `id` shows in the mode.
---@param id string
---@param show string one of `HudElement.SHOWS`
function Layout:setShow(id, show)
    self:change(nil, function() HudProfile.setShow(id, show, self.mode) end)
end

--- Sets how much element `id` shows at most in the mode, 0 to 1 (`key`: see `change`).
---@param id string
---@param opacity number
---@param key string|nil
function Layout:setOpacity(id, opacity, key)
    self:change(key, function() HudProfile.setOpacity(id, round(opacity, 0.01), self.mode) end)
end

--- Sets element `id`'s size or text size (`which`: "size" or "text"), within
--- the editor's limits, to whole percents (`key`: see `change`). Its gaps to
--- the anchored edges stay as they are (see `offsets`).
---@param id string
---@param which string
---@param value number
---@param key string|nil
function Layout:setSize(id, which, value, key)
    value = clamp(round(value, 0.01), HudLayout.MIN_SIZE, HudLayout.MAX_SIZE)
    local place = self:place(id)
    if not place then return end
    local across, down = self:offsets(id, place)
    local new = {}
    for k, v in pairs(place) do new[k] = v end
    new[which] = value
    local x, y = pointAt(self, id, new, across.side ~= "centre" and across or nil,
        down.side ~= "middle" and down or nil)
    self:change(key, function() self:setPlace(id, { [which] = value, x = x, y = y }) end)
end

--- Moves element `id` by dx, dy reference pixels (the arrow keys): each press
--- is a step Undo takes back; `held`, a held key's repeat, joins the last one.
---@param id string
---@param dx number
---@param dy number
---@param held boolean|nil
function Layout:nudge(id, dx, dy, held)
    local place = self:place(id)
    if not place then return end
    if not held then self.nudges = self.nudges + 1 end
    self:change("nudge:" .. self.nudges, function() self:setPlace(id, { x = place.x + dx, y = place.y + dy }) end)
end

--- Sets how element `id` is turned (`which`: "rotate", "tiltBack" or
--- "turnIn"), in whole degrees within `HudElement.LIMITS` (`key`: see `change`).
---@param id string
---@param which string
---@param degrees number
---@param key string|nil
function Layout:setTurn(id, which, degrees, key)
    local limits = HudElement.LIMITS[which]
    if not (limits and self:place(id)) then return end
    if which == "rotate" then degrees = HudTurn.wrap(degrees) end
    degrees = clamp(round(degrees, 1), limits[1], limits[2])
    self:change(key, function() self:setPlace(id, { [which] = degrees }) end)
end

--- Rotates element `id` by `degrees` (the `[` `]` keys): each press is a step
--- Undo takes back; `held`, a held key's repeat, joins the last one.
---@param id string
---@param degrees number
---@param held boolean|nil
function Layout:rotateBy(id, degrees, held)
    local place = self:place(id)
    if not place then return end
    if not held then self.nudges = self.nudges + 1 end
    self:setTurn(id, "rotate", (place.rotate or 0) + degrees, "nudge:" .. self.nudges)
end

--- Sets element `id`'s point, in reference pixels (`key`: see `change`).
---@param id string
---@param x number|nil nil: as it is
---@param y number|nil
---@param key string|nil
function Layout:setPoint(id, x, y, key)
    self:change(key, function() self:setPlace(id, { x = x, y = y }) end)
end

--- Sets how far element `id` sits from its anchor on one axis (`axis`:
--- "across" or "down"; see `offsets`), in reference pixels (`key`: see `change`).
---@param id string
---@param axis string
---@param value number
---@param key string|nil
function Layout:setOffset(id, axis, value, key)
    local place = self:place(id)
    if not place then return end
    local across, down = self:offsets(id, place)
    if axis == "across" then
        across.value = value
        self:setPoint(id, (pointAt(self, id, place, across, nil)), nil, key)
    else
        down.value = value
        self:setPoint(id, nil, select(2, pointAt(self, id, place, nil, down)), key)
    end
end

--- Measures element `id`'s place from another anchor, keeping where it is on
--- this screen.
---@param id string
---@param anchor string a key of `HudElement.ANCHORS`
function Layout:setAnchor(id, anchor)
    local place = self:place(id)
    if not (place and HudElement.ANCHORS[anchor]) or place.anchor == anchor then return end
    local s, W, H = self.screen()
    local px, py = HudElement.resolve(place, s, W, H)
    local x, y = HudElement.unresolve(anchor, px, py, s, W, H)
    self:change(nil, function() self:setPlace(id, { anchor = anchor, x = x, y = y }) end)
end

--- Puts element `id` back at its default place, upright.
---@param id string
function Layout:resetPlace(id)
    local home = HudElement.defaultPlace(HudElement.declaration(id))
    if home then self:change(nil, function() self:setPlace(id, home) end) end
end

-- THE MODE'S ELEMENTS AND THEIR OPTIONS (HudProfileItems)

--- Does `fn` (a change to which elements the mode lists) as one step, then
--- lists them again. Returns what `fn` returned.
local function listChange(layout, fn)
    local done
    layout:change(nil, function() done = fn() end)
    layout:refresh()
    return done
end

--- Adds element `id` to the mode, at its default place. Returns whether it did.
---@param id string
---@return boolean
function Layout:add(id)
    return listChange(self, function() return HudProfileItems.add(id, self.mode) end)
end

--- Takes element `id` (not a built-in) out of the mode. Returns whether it did.
---@param id string
---@return boolean
function Layout:remove(id)
    return listChange(self, function() return HudProfileItems.remove(id, self.mode) end)
end

--- Puts element `by` where element `id` draws, in its stead (HudProfileItems.replace).
--- Returns whether it did.
---@param id string
---@param by string
---@return boolean
function Layout:replace(id, by)
    return listChange(self, function() return HudProfileItems.replace(id, by, self.mode) end)
end

--- Sets element `id`'s option `key` to `value` in the mode (`undoKey`: see `change`).
---@param id string
---@param key string
---@param value any
---@param undoKey string|nil
function Layout:setOption(id, key, value, undoKey)
    self:change(undoKey, function() HudProfileItems.setOption(id, key, value, self.mode) end)
end

--- Puts element `id`'s options in the mode back to their defaults.
---@param id string
function Layout:resetOptions(id)
    self:change(nil, function() HudProfileItems.resetOptions(id, self.mode) end)
end

-- DRAGGING

--- Starts a drag on element `id` from window point x, y: by `grip`, a size
--- from one of its corners (`CORNERS`), a rotation from its rotate handle
--- ("rotate") or a tilt ("tilt"); else a move.
---@param id string
---@param x number
---@param y number
---@param grip string|nil
---@return table drag
function Layout:beginDrag(id, x, y, grip)
    self.drags = self.drags + 1
    local drag = { id = id, x = x, y = y, place = self:place(id), key = "drag:" .. self.drags }
    if grip == "rotate" or grip == "tilt" then
        drag.turning = grip
    else
        drag.corner = grip
    end
    return drag
end

--- Where a move by dx, dy window pixels lands with snapping: the move, and
--- the guides that show what it lines up with ({ axis, at, from, to, what }).
local function snapMove(self, id, place, dx, dy)
    local s, W, H = self.screen()
    local l, t, r, b = self:bounds(id, place)
    l, t, r, b = l + dx, t + dy, r + dx, b + dy
    local m = HudLayout.MARGIN * s
    local targets = {
        x = { { W / 2, 0, H, "the centre" }, { m, 0, H, "the margin" }, { W - m, 0, H, "the margin" } },
        y = { { H / 2, 0, W, "the centre" }, { m, 0, W, "the margin" }, { H - m, 0, W, "the margin" } },
    }
    for _, other in ipairs(self.ids) do
        local ol, ot, or_, ob = self:bounds(other)
        if other ~= id and ol then
            local name = HudElement.declaration(other).name
            for _, x in ipairs({ ol, (ol + or_) / 2, or_ }) do
                table.insert(targets.x, { x, math.min(t, ot), math.max(b, ob), name, true })
            end
            for _, y in ipairs({ ot, (ot + ob) / 2, ob }) do
                table.insert(targets.y, { y, math.min(l, ol), math.max(r, or_), name, true })
            end
        end
    end
    local function best(edges, list)
        local found, by = nil, HudLayout.SNAP + 1
        for _, edge in ipairs(edges) do
            for _, target in ipairs(list) do
                local d = target[1] - edge
                if math.abs(d) < math.abs(by) then found, by = target, d end
            end
        end
        return found, found and by or 0
    end
    local gx, sx = best({ l, (l + r) / 2, r }, targets.x)
    local gy, sy = best({ t, (t + b) / 2, b }, targets.y)
    local guides = {}
    if gx then
        guides[#guides + 1] = { axis = "x", at = gx[1], from = gx[2], to = gx[3], what = gx[4], other = gx[5] }
    end
    if gy then
        guides[#guides + 1] = { axis = "y", at = gy[1], from = gy[2], to = gy[3], what = gy[4], other = gy[5] }
    end
    -- an element's guide runs over both boxes, with the move
    for _, g in ipairs(guides) do
        if g.other then
            if g.axis == "x" then g.from, g.to = math.min(g.from, t + sy), math.max(g.to, b + sy) end
            if g.axis == "y" then g.from, g.to = math.min(g.from, l + sx), math.max(g.to, r + sx) end
        end
    end
    return dx + sx, dy + sy, guides
end

--- The size a corner dragged to window point x, y gives: the corner moves
--- along the line from what the size keeps still (`fixedPoint`; the box's
--- middle, for a corner near it) and the size goes with it, in steps (`fine`:
--- smaller ones). A turned element's are measured upright, the mouse turned
--- back to where it is on the element.
local function sizeAt(self, drag, x, y, fine)
    local id, place = drag.id, drag.place
    local k0 = HudElement.sizeOf(HudElement.declaration(id), place)
    x, y = HudTurn.unproject(self:turn(id, place), x, y)
    if not x then return k0 end
    local l, t, r, b = self:box(id, place)
    local c = ({ tl = { l, t }, tr = { r, t }, bl = { l, b }, br = { r, b } })[drag.corner]
    local ox, oy = self:fixedPoint(id, place)
    local diag = math.sqrt((r - l) ^ 2 + (b - t) ^ 2)
    if math.sqrt((c[1] - ox) ^ 2 + (c[2] - oy) ^ 2) < 0.4 * diag then ox, oy = (l + r) / 2, (t + b) / 2 end
    local ux, uy = c[1] - ox, c[2] - oy
    local len = math.sqrt(ux * ux + uy * uy)
    if len < 1 then return k0 end
    local along = ((x - ox) * ux + (y - oy) * uy) / len
    local k = k0 * along / len
    k = round(k, fine and HudLayout.FINE_STEP or HudLayout.SIZE_STEP)
    return clamp(k, HudLayout.MIN_SIZE, HudLayout.MAX_SIZE)
end

--- The turn a rotate or tilt drag to window point x, y gives. A rotation
--- follows the mouse round the element's middle; a tilt goes `TILT_PER_PIXEL`
--- degrees per reference pixel the mouse moves (up tips its top away, right
--- takes its right side away). Whole degrees, or `ROTATE_STEP`s while `snap`.
local function turnAt(self, drag, x, y, snap)
    local place, step = drag.place, snap and HudLayout.ROTATE_STEP or 1
    if drag.turning == "tilt" then
        local k = HudLayout.TILT_PER_PIXEL / self.screen()
        return {
            tiltBack = round((place.tiltBack or 0) - (y - drag.y) * k, step),
            turnIn = round((place.turnIn or 0) + (x - drag.x) * k, step),
        }
    end
    local l, t, r, b = self:box(drag.id, place)
    local cx, cy = (l + r) / 2, (t + b) / 2
    local by = math.deg(math.atan2(y - cy, x - cx) - math.atan2(drag.y - cy, drag.x - cx))
    return { rotate = round(HudTurn.wrap((place.rotate or 0) + by), step) }
end

--- A turn as the editor says it: "rotate 15°", "tilt back 10°  ·  turn in -5°".
local function turnText(turn)
    if turn.rotate then return string.format("rotate %d°", turn.rotate) end
    return string.format("tilt back %d°  ·  turn in %d°", turn.tiltBack, turn.turnIn)
end

--- Carries a drag on to window point x, y: moves the element there (snapping
--- unless `snap` is false; to whole reference pixels of its offsets where it
--- doesn't snap), sizes it or turns it. Returns what to show: `guides` (see
--- `snapMove`) and `readout`, a line of what it is now.
---@param drag table from `beginDrag`
---@param x number
---@param y number
---@param snap boolean
---@return { guides: table[], readout: string }
function Layout:dragTo(drag, x, y, snap)
    local id, s = drag.id, self.screen()
    if drag.turning then
        local turn = turnAt(self, drag, x, y, snap)
        for which, degrees in pairs(turn) do self:setTurn(id, which, degrees, drag.key) end
        local place = self:place(id) or {}
        for which in pairs(turn) do turn[which] = place[which] or 0 end
        return { guides = {}, readout = turnText(turn) }
    end
    if drag.corner then
        local which = HudLayout.sizedBySize(id) and "size" or "text"
        local k = sizeAt(self, drag, x, y, not snap)
        local place = self:place(id)
        if place and place[which] ~= k then self:setSize(id, which, k, drag.key) end
        return { guides = {}, readout = string.format("%s %d %%", which, math.floor(k * 100 + 0.5)) }
    end
    local dx, dy, guides = x - drag.x, y - drag.y, {}
    if snap then dx, dy, guides = snapMove(self, id, drag.place, dx, dy) end
    local snapped = {}
    for _, g in ipairs(guides) do snapped[g.axis] = true end
    local moved = {}
    for k, v in pairs(drag.place) do moved[k] = v end
    moved.x, moved.y = drag.place.x + dx / s, drag.place.y + dy / s
    local across, down = self:offsets(id, moved)
    across.value, down.value = round(across.value, 1), round(down.value, 1)
    local nx, ny = pointAt(self, id, moved, not snapped.x and across or nil, not snapped.y and down or nil)
    nx, ny = round(nx, 0.01), round(ny, 0.01)
    local place = self:place(id)
    if place and (place.x ~= nx or place.y ~= ny) then self:setPoint(id, nx, ny, drag.key) end
    local said = {}
    for _, g in ipairs(guides) do
        if not said[g.what] then
            said[g.what], said[#said + 1] = true, g.other and "lined up with " .. g.what or "on " .. g.what
        end
    end
    local readout = HudLayout.offsetText(self:offsets(id))
    if #said > 0 then readout = readout .. "  ·  " .. table.concat(said, ", ") end
    return { guides = guides, readout = readout }
end

return HudLayout
