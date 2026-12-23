--- A slim vertical scroll bar for a list that shows part of itself: a faint
--- track as tall as the list and a brighter thumb as long as the share shown,
--- where the shown part is. Pressing on the track and dragging moves the list.
---
---     local f = ScrollBar.drag("market", x, y, w, h, frac, shown) -- screen rect, last frame's
---     if f then frac = f end
---     ...
---     ScrollBar.draw(width, height, frac, shown)                  -- in the container's units
---
--- `frac` is how far down the list is scrolled (0 the top, 1 the bottom),
--- `shown` the share of the list in view (0..1).
---@class (exact) ScrollBar
---@field drag fun(id: string, x: number, y: number, w: number, h: number, frac: number, shown: number, across?: boolean|nil): number|nil
---@field dragging fun(id: string): boolean
---@field hovered fun(id: string): boolean
---@field anyHovered fun(): boolean
---@field draw fun(width: number, height: number, frac: number, shown: number, bright?: boolean|nil, hover?: boolean|nil, across?: boolean|nil)
local ScrollBar = {}

local Motion = require("UI.HmGui.Components.Motion")

local MIN_THUMB = 18 -- the thumb's shortest, in the bar's units

---@type Color|nil, Color|nil, Color|nil, Color|nil, Color|nil
local TRACK, TRACK_HOVER, THUMB, THUMB_HOVER, THUMB_HELD

local function ensureColors()
    if TRACK then return end
    local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")
    local C = EdgeStyle.color
    TRACK = EdgeStyle.alpha(C.white, 0.07)
    TRACK_HOVER = EdgeStyle.alpha(C.white, 0.14)
    THUMB = EdgeStyle.alpha(C.value, 0.55)
    THUMB_HOVER = EdgeStyle.alpha(C.value, 0.78)
    THUMB_HELD = EdgeStyle.alpha(C.value, 0.95)
end

-- The bars being dragged, by id: the offset from the thumb's top to where it was taken
---@type table<string, number>
local held = {}
-- The bars the mouse is on (or holds), by id: the frame time it was
-- seen there (Motion.now)
---@type table<string, number>
local hotAt = {}
-- The frame time the mouse was last on any bar
local anyHotAt = -1
-- This frame's time and the last one's: a bar read after what lies under it
-- (the drawer's, after its page) counts from the frame before
local frameNow, framePrev = -1, -2

local function roll()
    local now = Motion.now()
    if now ~= frameNow then frameNow, framePrev = now, frameNow end
end

---@param height number
---@param shown number
---@return number
local function thumbLength(height, shown)
    return math.min(height, math.max(MIN_THUMB, height * math.max(0, math.min(1, shown))))
end

--- Follow the mouse on the bar `id`, whose track is (x, y, w, h) in screen
--- pixels (as HmGui laid it out last frame). A press inside the track takes
--- the thumb (a press off the thumb first centres it there); while the button
--- is held it follows. Returns the new `frac`, or nil when not dragging.
---@param id string
---@param x number
---@param y number
---@param w number
---@param h number
---@param frac number
---@param shown number
---@param across boolean|nil the bar lies along the bottom of a row, and moves it sideways
---@return number|nil
function ScrollBar.drag(id, x, y, w, h, frac, shown, across)
    local mouse = Input:mouse()
    local m = mouse:position()
    -- How far along the track the mouse and the track's start are
    local at, start, long = m.y, y, h
    if across then at, start, long = m.x, x, w end
    local thumb = thumbLength(long, shown)
    local travel = long - thumb
    if travel <= 0 then
        held[id] = nil
        return nil
    end
    local inside = m.x >= x and m.x <= x + w and m.y >= y and m.y <= y + h
    if inside or held[id] ~= nil then
        roll()
        hotAt[id], anyHotAt = frameNow, frameNow
    end
    if held[id] == nil then
        if not mouse:isPressed(MouseControl.Left) then return nil end
        if not inside then return nil end
        local top = start + travel * math.max(0, math.min(1, frac))
        held[id] = (at >= top and at <= top + thumb) and (at - top) or thumb / 2
    elseif not mouse:isDown(MouseControl.Left) then
        held[id] = nil
        return nil
    end
    return math.max(0, math.min(1, (at - start - held[id]) / travel))
end

--- Whether the bar `id` is being dragged.
---@param id string
---@return boolean
function ScrollBar.dragging(id) return held[id] ~= nil end

--- Whether the mouse is on the bar `id` (or holds it) this frame: what is
--- under the bar's strip (the list's rows) should not light up or take a
--- click then.
---@param id string
---@return boolean
function ScrollBar.hovered(id)
    roll()
    local t = hotAt[id]
    return t == frameNow or t == framePrev
end

--- Whether the mouse is on any bar (or holds one), this frame or the last.
---@return boolean
function ScrollBar.anyHovered()
    roll()
    return anyHotAt == frameNow or anyHotAt == framePrev
end

--- Draw the bar in the current container: `width` x `height`, its thumb at
--- `frac`. Aligned to the right and top of a stack container it sits over
--- the list's right edge.
---@param width number
---@param height number
---@param frac number
---@param shown number
---@param bright boolean|nil the thumb lit (held)
---@param hover boolean|nil the mouse on it: the track and thumb brighter
---@param across boolean|nil lying down: the thumb runs left to right
function ScrollBar.draw(width, height, frac, shown, bright, hover, across)
    ensureColors()
    local long = across and width or height
    local thumb = thumbLength(long, shown)
    local top = math.floor((long - thumb) * math.max(0, math.min(1, frac)) + 0.5)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    Gui:setAlignment(across and AlignHorizontal.Left or AlignHorizontal.Right,
        across and AlignVertical.Bottom or AlignVertical.Top)
    local trackColor = hover and TRACK_HOVER or TRACK
    ---@cast trackColor -nil
    Gui:setBackgroundColor(trackColor)
    Gui:beginStackContainer()
    Gui:setFixedSize(across and thumb or width, across and height or thumb)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMarginEx(across and top or 0, across and 0 or top, 0, 0)
    local thumbColor = bright and THUMB_HELD or (hover and THUMB_HOVER or THUMB)
    ---@cast thumbColor -nil
    Gui:setBackgroundColor(thumbColor)
    Gui:endContainer()
    Gui:endContainer()
end

return ScrollBar
