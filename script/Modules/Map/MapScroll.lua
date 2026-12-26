--- Rows of a map panel that may not all fit (doc/script/map.md, "Panels"): a panel no taller than the
--- room it has, its rows scrolled by the wheel while the pointer is over it, a bar at its edge showing
--- where they are. Rows scroll whole, so no row is ever cut.
local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")

local MapScroll = {}

-- Panel id -> its first row shown.
local firsts = {}
-- The panels drawn this frame and last: id -> { x, y, w, h, rows, shown }.
local hits, lastHits = {}, {}

---The first row shown of panel `id` (1 at the top).
---@param id string
---@return integer
function MapScroll.first(id)
    return firsts[id] or 1
end

---Shows panel `id` from its first row again.
---@param id string
function MapScroll.reset(id)
    firsts[id] = nil
end

---Its view of `heights` (each row's height) in `room` at most: the first row shown, how many rows,
---and their height together.
---@param id string
---@param heights number[]
---@param room number
---@return integer first, integer count, number height
function MapScroll.window(id, heights, room)
    local total = 0
    for _, h in ipairs(heights) do total = total + h end
    if total <= room then
        firsts[id] = 1
        return 1, #heights, total
    end
    -- The last row is shown at the bottom at most.
    local tail, last = 0, #heights
    while last > 1 and tail + heights[last] <= room do
        tail = tail + heights[last]
        last = last - 1
    end
    local first = math.max(1, math.min(firsts[id] or 1, last + 1))
    firsts[id] = first
    local used, count = 0, 0
    for i = first, #heights do
        if used + heights[i] > room then break end
        used, count = used + heights[i], count + 1
    end
    return first, count, used
end

---Marks panel `id`'s rows, drawn at `x`, `y`, `w` x `h`, as scrollable (the wheel over them scrolls
---them) and draws its bar: `first`, `count` of `rows` shown.
function MapScroll.bar(id, x, y, w, h, first, count, rows)
    hits[id] = { x, y, w, h, rows, count }
    if count >= rows then return end
    local k = MapStyle.scale
    -- A hairline track, its thumb a little wider, both close to the panel's edge.
    local bw = math.max(1, math.floor(1.5 * k))
    local bx = x + w - 3 * k - bw
    DrawEx.SimpleRect(bx + bw - 1, y, 1, h, MapStyle.color(MapStyle.Color.Line3))
    local th = math.max(12 * k, h * count / rows)
    local ty = y + (h - th) * (first - 1) / math.max(1, rows - count)
    DrawEx.SimpleRect(bx, ty, bw, th, MapStyle.color(MapStyle.Color.Ink2))
end

---Where panel `id`'s rows were drawn last frame ({ x, y, w, h, rows, shown }), or nil.
---@param id string
---@return table|nil
function MapScroll.rect(id)
    return lastHits[id]
end

---Begins a frame of the map's panels.
function MapScroll.frame()
    lastHits, hits = hits, {}
end

---Scrolls the panel under the pointer (`px`, `py`) by `steps` rows (wheel up is negative: the rows
---go down). Whether one took it: the map then does not zoom.
---@return boolean
function MapScroll.wheel(px, py, steps)
    for id, r in pairs(lastHits) do
        if px >= r[1] and px <= r[1] + r[3] and py >= r[2] and py <= r[2] + r[4] then
            if r[6] >= r[5] then return false end
            firsts[id] = math.max(1, math.min((firsts[id] or 1) + steps, r[5] - r[6] + 1))
            return true
        end
    end
    return false
end

return MapScroll
