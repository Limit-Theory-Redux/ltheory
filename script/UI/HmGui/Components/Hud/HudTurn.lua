-- Rotating and tilting a HUD element: its place's `rotate` (degrees clockwise),
-- `tiltBack` (degrees, positive tips its top away) and `turnIn` (degrees,
-- positive takes its right side away). HmGui draws it so (Gui:setRotation,
-- Gui:setTilt), round the middle of its box, seen from PERSPECTIVE reference
-- pixels; this is the same transform in Lua, so the layout editor can put an
-- element's frame and handles where it shows and find the mouse on it.
--
--   local turn = HudTurn.of(place, cx, cy, s)   -- nil for an upright place
--   local x, y = HudTurn.project(turn, px, py)   -- where a point of it shows
--   local px, py = HudTurn.unproject(turn, x, y) -- the point of it that shows there

local HudTurn = {}

-- reference pixels from the eye: HmGui's default, TILT_PERSPECTIVE in
-- engine/lib/phx/src/ui/hmgui/transform.rs, which this must stay equal to
HudTurn.PERSPECTIVE = 1100

local function rad(degrees) return degrees * math.pi / 180 end

--- Whether `place` is upright: no rotation and no tilt.
---@param place table|nil a HudPlace
---@return boolean
function HudTurn.upright(place)
    return not place or ((place.rotate or 0) == 0 and (place.tiltBack or 0) == 0 and (place.turnIn or 0) == 0)
end

--- The transform of an element at `place` that turns round window point
--- cx, cy, at `s` window pixels per reference pixel; nil for an upright one.
---@param place table a HudPlace
---@param cx number
---@param cy number
---@param s number
---@return table|nil
function HudTurn.of(place, cx, cy, s)
    if HudTurn.upright(place) then return nil end
    local rotate, back, turn = place.rotate or 0, place.tiltBack or 0, place.turnIn or 0
    local cr, sr = math.cos(rad(rotate)), math.sin(rad(rotate))
    local cb, sb = math.cos(rad(back)), math.sin(rad(back))
    local ct, st = math.cos(rad(turn)), math.sin(rad(turn))
    -- Where the rotation, then the tilt back, then the turn, take the
    -- element's x and y axes (y down, z towards you, as in CSS)
    return {
        rotate = rotate, tiltBack = back, turnIn = turn, x = cx, y = cy, perspective = HudTurn.PERSPECTIVE * s,
        r11 = ct * cr + st * sb * sr, r21 = cb * sr, r31 = -st * cr + ct * sb * sr,
        r12 = -ct * sr + st * sb * cr, r22 = cb * cr, r32 = st * sr + ct * sb * cr,
    }
end

--- Where window point x, y of an upright element shows once turned (`turn`
--- nil: where it is); nil when it passes the eye.
---@param turn table|nil from `of`
---@param x number
---@param y number
---@return number|nil x, number|nil y
function HudTurn.project(turn, x, y)
    if not turn then return x, y end
    local dx, dy = x - turn.x, y - turn.y
    local w = 1 - (turn.r31 * dx + turn.r32 * dy) / turn.perspective
    if w <= 1e-6 then return nil, nil end
    return turn.x + (turn.r11 * dx + turn.r12 * dy) / w, turn.y + (turn.r21 * dx + turn.r22 * dy) / w
end

--- The point of an upright element that shows at window point x, y once
--- turned (`project` turned round); nil when none does.
---@param turn table|nil from `of`
---@param x number
---@param y number
---@return number|nil x, number|nil y
function HudTurn.unproject(turn, x, y)
    if not turn then return x, y end
    local u, v, d = x - turn.x, y - turn.y, turn.perspective
    -- u * w = r11 dx + r12 dy and v * w = r21 dx + r22 dy, with w = 1 - (r31 dx + r32 dy) / d
    local a, b = turn.r11 + u * turn.r31 / d, turn.r12 + u * turn.r32 / d
    local c, e = turn.r21 + v * turn.r31 / d, turn.r22 + v * turn.r32 / d
    local det = a * e - b * c
    if math.abs(det) < 1e-9 then return nil, nil end
    local dx, dy = (u * e - b * v) / det, (a * v - u * c) / det
    if 1 - (turn.r31 * dx + turn.r32 * dy) / d <= 1e-6 then return nil, nil end -- behind the eye
    return turn.x + dx, turn.y + dy
end

--- The corners of box l, t, r, b (window pixels) once turned, by name: tl, tr,
--- br, bl. A corner that passes the eye stays where it was.
---@param turn table|nil from `of`
---@return table<string, number[]>
function HudTurn.corners(turn, l, t, r, b)
    local corners = { tl = { l, t }, tr = { r, t }, br = { r, b }, bl = { l, b } }
    for _, p in pairs(corners) do
        local x, y = HudTurn.project(turn, p[1], p[2])
        if x then p[1], p[2] = x, y end
    end
    return corners
end

--- The upright box round box l, t, r, b once turned.
---@param turn table|nil from `of`
---@return number left, number top, number right, number bottom
function HudTurn.bounds(turn, l, t, r, b)
    if not turn then return l, t, r, b end
    local c = HudTurn.corners(turn, l, t, r, b)
    local xs, ys = { c.tl[1], c.tr[1], c.br[1], c.bl[1] }, { c.tl[2], c.tr[2], c.br[2], c.bl[2] }
    return math.min(unpack(xs)), math.min(unpack(ys)), math.max(unpack(xs)), math.max(unpack(ys))
end

--- An angle in degrees brought into -180 to 180.
---@param degrees number
---@return number
function HudTurn.wrap(degrees)
    degrees = (degrees + 180) % 360 - 180
    return degrees == -180 and 180 or degrees
end

return HudTurn
