---Which of the things near a line of sight a lock goes to. Plain numbers in, one candidate out.
---
---A candidate is { key, off, distance, rank }: the angle from the line to its edge (radians, 0 on it), how far
---it is, and what it gives way to: 1 a thing, 2 a belt's rock, 3 a world's surface.
---@class LockPick
local LockPick = {}

-- Angles that fall in the same step of this count as equally in the middle: then the nearer one goes first.
local STEP = math.rad(1)

---The angle from the line of sight to the edge of a ball, 0 when the line meets it.
---@param cos number the cosine of the angle between the line and the way to its middle
---@param radius number
---@param distance number to its middle
---@return number radians
function LockPick.offOf(cos, radius, distance)
    if distance <= radius then return 0 end
    local angle = math.acos(math.max(-1, math.min(1, cos)))
    return math.max(0, angle - math.asin(radius / distance))
end

---Whether `a` goes before `b` for one look.
local function before(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local sa, sb = math.floor(a.off / STEP), math.floor(b.off / STEP)
    if sa ~= sb then return sa < sb end
    if a.distance ~= b.distance then return a.distance < b.distance end
    return a.key < b.key
end

---Whether `a` lies behind `b`.
local function behind(a, b)
    if a.distance ~= b.distance then return a.distance > b.distance end
    return a.key > b.key
end

---The candidate within `cone` to lock: the one most in the middle of the view. Asked again while that one is
---locked, the next one behind it, and after the last one the first again.
---@param candidates table[]
---@param cone number radians
---@param current string|nil the key of what is locked
---@param from string|nil what the last call returned second: the front one a walk into depth began at
---@return table|nil pick nil: what is locked stays
---@return string|nil from to hand to the next call
function LockPick.choose(candidates, cone, current, from)
    local front, held
    local near = {}
    for _, c in ipairs(candidates) do
        if c.off <= cone then
            near[#near + 1] = c
            if not front or before(c, front) then front = c end
            if c.key == current then held = c end
        end
    end
    if not front then return nil, nil end
    if not held or (held ~= front and from ~= front.key) then return front, nil end
    local following
    for _, c in ipairs(near) do
        if behind(c, held) and (not following or behind(following, c)) then following = c end
    end
    if following then return following, front.key end
    if held ~= front then return front, nil end
    return nil, nil
end

return LockPick
