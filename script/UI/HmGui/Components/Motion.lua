--- Small motion for the UI, by key: a value easing to its target, a panel
--- fading in when it opens, a figure flashing when it changes. Each is
--- keyed by a string the caller picks; what was not drawn for a moment is
--- treated as new (a window reopened shows its values at once and fades in
--- again, rather than easing from where it was left).
---
--- `Motion.beginFrame()` is called once per UI frame (UIRouter); a key used
--- more than once in a frame is told apart by `Motion.key`.
local Motion = {}

--- Not drawn for this long, a key starts over.
local GAP = 0.25
--- How long a panel takes to fade in, seconds.
Motion.APPEAR = 0.12
--- How long a changed figure stays lit, seconds.
Motion.FLASH = 0.6

---@class (exact) MotionState
---@field v number the eased value
---@field seen number when it was last drawn (Motion clock)
---@field born number when it was first drawn in this run
---@field last number|string|boolean|nil the value last seen (flash)
---@field lit number when it last changed (flash); -1 never

---@type table<string, MotionState>
local states = {}
---@type table<string, integer>
local uses = {}
local origin = TimeStamp and TimeStamp.Now() or nil
local now = 0
local dt = 1 / 60
local pruned = 0

--- Seconds since the UI started (this frame's).
---@return number
function Motion.now() return now end

--- This frame's step, seconds (clamped to 0..0.1).
---@return number
function Motion.dt() return dt end

--- Start a UI frame: the clock steps and per-frame key counts reset.
function Motion.beginFrame()
    if not origin and TimeStamp then
        origin = TimeStamp.Now()
    end
    if not origin then return end
    local t = origin:getElapsed()
    dt = math.max(0, math.min(0.1, t - now))
    now = t
    for k in pairs(uses) do uses[k] = nil end
    if now - pruned > 5 then
        pruned = now
        for k, s in pairs(states) do
            if now - s.seen > 5 then states[k] = nil end
        end
    end
end

--- `base` made unique within this frame: the second "price" drawn this
--- frame is "price#2". Draw order is stable, so rows keep their keys.
---@param base string
---@return string
function Motion.key(base)
    local n = (uses[base] or 0) + 1
    uses[base] = n
    return n == 1 and base or (base .. "#" .. n)
end

---@param key string
---@param value number
---@return MotionState state
---@return boolean fresh new, or not drawn for a while
local function touch(key, value)
    local s = states[key]
    local fresh = not s or now - s.seen > GAP
    if fresh then
        s = { v = value, seen = now, born = now, last = value, lit = -1 }
        states[key] = s
    end
    ---@cast s MotionState
    s.seen = now
    return s, fresh
end

--- Ease out: fast, then settling.
---@param u number 0..1
---@return number
function Motion.easeOut(u)
    u = math.max(0, math.min(1, u))
    local i = 1 - u
    return 1 - i * i * i
end

--- `target`, eased: the value moves towards it, half the way in `halfLife`
--- seconds (default 0.08), whatever the frame rate.
---@param key string
---@param target number
---@param halfLife number|nil
---@return number
function Motion.ease(key, target, halfLife)
    local s = touch(key, target)
    local k = 1 - 0.5 ^ (dt / (halfLife or 0.08))
    s.v = s.v + (target - s.v) * k
    if math.abs(target - s.v) < 1e-4 then s.v = target end
    return s.v
end

--- How far in a panel is (0..1): 0 the frame it opens, 1 after
--- `duration` (default `Motion.APPEAR`), eased out.
---@param key string
---@param duration number|nil
---@return number
function Motion.appear(key, duration)
    local s = touch(key, 0)
    return Motion.easeOut((now - s.born) / (duration or Motion.APPEAR))
end

--- How lit a figure is (1 the frame its `value` changed, fading to 0 over
--- `duration`, default `Motion.FLASH`); never on its first frame.
---@param key string
---@param value number|string|boolean|nil what it shows (a number or its text)
---@param duration number|nil
---@return number
function Motion.flash(key, value, duration)
    local s, fresh = touch(key, 0)
    if fresh then s.last = value end
    if value ~= s.last then
        s.last = value
        s.lit = now
    end
    if s.lit < 0 then return 0 end
    local u = (now - s.lit) / (duration or Motion.FLASH)
    if u >= 1 then return 0 end
    local i = 1 - u
    return i * i
end

--- How long a clicked button stays lit, seconds.
Motion.PRESS = 0.32

--- How lit a button is from being pressed (0..1): full while the left
--- button is held on it, then a pulse that fades over `Motion.PRESS` after
--- the click. Call with the button's key and whether the mouse is on it,
--- before its colours are set.
---@param key string
---@param hover boolean
---@return number
function Motion.press(key, hover)
    local s = touch("press|" .. key, 0)
    local mouse = Input:mouse()
    if hover and mouse:isPressed(MouseControl.Left) then s.lit = now end
    local glow = (hover and mouse:isDown(MouseControl.Left)) and 1 or 0
    if s.lit >= 0 then
        local u = (now - s.lit) / Motion.PRESS
        if u < 1 then glow = math.max(glow, (1 - u) * (1 - u)) end
    end
    return glow
end

--- `a` towards `b` by `k` (0..1).
---@param a Color
---@param b Color
---@param k number
---@return Color
function Motion.mix(a, b, k)
    if k <= 0 then return a end
    if k >= 1 then return b end
    return Color(a.r + (b.r - a.r) * k, a.g + (b.g - a.g) * k, a.b + (b.b - a.b) * k, a.a + (b.a - a.a) * k)
end

return Motion
