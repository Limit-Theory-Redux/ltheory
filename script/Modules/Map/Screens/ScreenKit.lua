local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")

-- The pieces the game menu's screens (`GameMenu`) are drawn of, in the map's style: panels with a head,
-- rows, gauges and buttons whose clicks go into the overlay's list (`MapOverlay`), which the map's
-- input reads. Sizes are design pixels, times `MapStyle.scale`.

local ScreenKit = {}

local C, F = MapStyle.Color, MapStyle.Font

ScreenKit.ROW = 30

---Whether the cursor is in the box.
function ScreenKit.over(x, y, w, h)
    local mp = Input:mouse():position()
    return mp.x >= x and mp.x <= x + w and mp.y >= y and mp.y <= y + h
end

---A button in one of `MapStyle.Button`'s looks that does `action` when clicked.
---@param overlay MapOverlay
function ScreenKit.button(overlay, x, y, w, h, title, look, action, size)
    MapStyle.button(x, y, w, h, title, look, ScreenKit.over(x, y, w, h), size or 11)
    overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = w, h = h, action = action }
end

---A plus or a minus before a line `h` high.
---@param plus boolean
function ScreenKit.sign(x, y, h, plus, color)
    local k = MapStyle.scale
    local long, thick = math.floor(9 * k), math.max(1, math.floor(2 * k))
    local cy, tint = math.floor(y + h * 0.5), MapStyle.color(color)
    DrawEx.SimpleRect(x, cy - math.floor(thick * 0.5), long, thick, tint)
    if plus then
        DrawEx.SimpleRect(x + math.floor((long - thick) * 0.5), cy - math.floor(long * 0.5), thick, long, tint)
    end
end

---A clickable area without a look of its own (a row to select).
---@param overlay MapOverlay
function ScreenKit.hotspot(overlay, x, y, w, h, action)
    overlay.ui.buttons[#overlay.ui.buttons + 1] = { x = x, y = y, w = w, h = h, action = action }
end

---A panel `w` x `h` with its head; returns the inner x, the y under the head and the inner width.
---@return number ix, number iy, number iw
function ScreenKit.panel(x, y, w, h, title, note, accent)
    local k = MapStyle.scale
    MapStyle.panel(x, y, w, h, 0.94)
    local iy = MapStyle.head(x, y, w - 14 * k, title, note, accent)
    return x + 14 * k, iy, w - 28 * k
end

---A row of a dim label and a value; returns the y under it.
function ScreenKit.row(x, y, w, label, value, color)
    local k = MapStyle.scale
    local h = ScreenKit.ROW * k
    MapStyle.row(x, y, w, h, label, value, color)
    DrawEx.SimpleRect(x, y + h - 1, w, 1, MapStyle.color(C.Line3))
    return y + h
end

---A row with a bar filled to `value / max`, the numbers at its right; returns the y under it.
function ScreenKit.gauge(x, y, w, label, value, max, color)
    local k = MapStyle.scale
    local h = ScreenKit.ROW * k
    MapStyle.text(label, 13, x, y, w * 0.35, h, C.Ink2, 1, F.Regular)
    if value and max and max > 0 then
        local share = math.max(0, math.min(1, value / max))
        local bx, bw = x + w * 0.35, w * 0.38
        DrawEx.SimpleRect(bx, y + h * 0.5 - 3 * k, bw, 6 * k, MapStyle.color(C.Raise))
        DrawEx.SimpleRect(bx, y + h * 0.5 - 3 * k, bw * share, 6 * k, MapStyle.color(color or C.Holo))
        MapStyle.text(string.format("%d / %d", math.floor(value), math.floor(max)), 12, x, y, w, h, C.Ink, 1,
            F.Number, 1)
    else
        MapStyle.text("none", 12, x, y, w, h, C.Ink3, 1, F.Regular, 1)
    end
    DrawEx.SimpleRect(x, y + h - 1, w, 1, MapStyle.color(C.Line3))
    return y + h
end

local BADGE = 18

---How wide the badge of `n` is, in pixels.
---@param n integer
---@return number
function ScreenKit.badgeWidth(n)
    return math.floor((BADGE + 7 * (#tostring(n) - 1)) * MapStyle.scale)
end

---A number on a bright ground, `x` its left side and `cy` its middle: how much is unread.
---@param n integer
function ScreenKit.badge(x, cy, n)
    local w, h = ScreenKit.badgeWidth(n), math.floor(BADGE * MapStyle.scale)
    local y = math.floor(cy - h * 0.5)
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Cyan))
    MapStyle.text(tostring(n), 13, x, y, w, h, C.Void, 1, F.Number, 0.5)
end

---Whether a box lies on none of those in `taken`; it is added to them then.
---@param taken number[][]
---@return boolean
function ScreenKit.free(taken, x, y, w, h)
    for _, t in ipairs(taken) do
        if x < t[1] + t[3] and x + w > t[1] and y < t[2] + t[4] and y + h > t[2] then return false end
    end
    taken[#taken + 1] = { x, y, w, h }
    return true
end

---A name on a dark ground with a border, its middle at `cx`, kept between `x0` and `x1`; not drawn where one of
---`taken` lies.
---@param taken number[][]
function ScreenKit.tag(text, size, cx, y, x0, x1, color, taken)
    local k = MapStyle.scale
    local w, h = MapStyle.font(F.Semibold, size):getSize2(text).x + 16 * k, (size + 10) * k
    local x = math.floor(math.max(x0 + 6 * k, math.min(cx - w * 0.5, x1 - w - 6 * k)))
    if not ScreenKit.free(taken, x, y, w, h) then return end
    DrawEx.SimpleRect(x, y, w, h, MapStyle.color(C.Void, 0.85))
    DrawEx.SimpleBorder(1, x, y, w, h, MapStyle.color(color))
    MapStyle.text(text, size, x, y, w, h, color, 1, F.Semibold, 0.5)
end

---A dim line of text, in italics: what a list shows when it is empty.
function ScreenKit.empty(x, y, w, text)
    local k = MapStyle.scale
    MapStyle.text(text, 13, x, y, w, ScreenKit.ROW * k, C.Ink3, 1, F.Italic)
    return y + ScreenKit.ROW * k
end

---A number with thousands separated.
---@param n number
---@return string
function ScreenKit.thousands(n)
    local s = tostring(math.floor(n + 0.5))
    local sign, digits = s:match("^(-?)(%d+)$")
    if not digits then return s end
    return sign .. digits:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
end

return ScreenKit
