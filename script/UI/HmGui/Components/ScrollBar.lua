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
---@class ScrollBar
local ScrollBar = {}

local TRACK = Color(1, 1, 1, 0.07)
local THUMB = Color(0.66, 0.86, 0.84, 0.55)
local THUMB_HELD = Color(0.66, 0.86, 0.84, 0.9)
local MIN_THUMB = 18 -- the thumb's shortest, in the bar's units

-- The bars being dragged, by id: the offset from the thumb's top to where it was taken
---@type table<string, number>
local held = {}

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
---@return number|nil
function ScrollBar.drag(id, x, y, w, h, frac, shown)
    local mouse = Input:mouse()
    local m = mouse:position()
    local thumb = thumbLength(h, shown)
    local travel = h - thumb
    if travel <= 0 then
        held[id] = nil
        return nil
    end
    if held[id] == nil then
        if not mouse:isPressed(MouseControl.Left) then return nil end
        if m.x < x or m.x > x + w or m.y < y or m.y > y + h then return nil end
        local top = y + travel * math.max(0, math.min(1, frac))
        held[id] = (m.y >= top and m.y <= top + thumb) and (m.y - top) or thumb / 2
    elseif not mouse:isDown(MouseControl.Left) then
        held[id] = nil
        return nil
    end
    return math.max(0, math.min(1, (m.y - y - held[id]) / travel))
end

--- Whether the bar `id` is being dragged.
---@param id string
---@return boolean
function ScrollBar.dragging(id) return held[id] ~= nil end

--- Draw the bar in the current container: `width` x `height`, its thumb at
--- `frac`. Aligned to the right and top of a stack container it sits over
--- the list's right edge.
---@param width number
---@param height number
---@param frac number
---@param shown number
---@param bright boolean|nil the thumb lit (held)
function ScrollBar.draw(width, height, frac, shown, bright)
    local thumb = thumbLength(height, shown)
    local top = math.floor((height - thumb) * math.max(0, math.min(1, frac)) + 0.5)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, height)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Top)
    Gui:setBackgroundColor(TRACK)
    Gui:beginStackContainer()
    Gui:setFixedSize(width, thumb)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMarginEx(0, top, 0, 0)
    Gui:setBackgroundColor(bright and THUMB_HELD or THUMB)
    Gui:endContainer()
    Gui:endContainer()
end

return ScrollBar
