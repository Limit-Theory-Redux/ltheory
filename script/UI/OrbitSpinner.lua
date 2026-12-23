local Cache = require("Render.Cache")

--- The orbit spinner: the busy cursor's moon going round the path it
--- traces, without the pointer. The moon rises at the bottom of the
--- orbit, the orbit fades in round it, and the moon circles it clockwise.
---
--- The same orbit, moon and timing as the busy cursor
--- (Input/CursorManager.lua), so the two look like one thing; the layers
--- are drawn by tools/cursors/make_cursors.js
--- (res/tex2d/cursor/meridian_spinner_*). Drawn immediately (Imm): call
--- `draw` each frame inside a UI pass.
---@class (exact) OrbitSpinner
---@field draw fun(x: number, y: number, size: number, t: number, alpha?: number)
local OrbitSpinner = {}

local RISE = 0.12      -- seconds for the moon to rise
local FADE_IN = 0.12   -- then for the orbit to fade in
local TURN = 1.6       -- seconds a full orbit takes

-- In the cursors' units: the ring layer is SPAN across, centred on the
-- orbit; the moon layer MOON_BOX across, centred on the moon
local SPAN = 22
local ORBIT = 8.5
local MOON_BOX = 6

local white = Color(1, 1, 1, 1)

---@param name string
---@return Tex2D
local function layer(name)
    return Cache.Texture("cursor/meridian_spinner_" .. name, true)
end

---@param v number
---@return number
local function clamp01(v)
    return math.max(0, math.min(1, v))
end

--- Draw the spinner `t` seconds after it appeared (the moon rises first),
--- centred on x, y, `size` pixels across, at `alpha` (default 1).
---@param x number
---@param y number
---@param size number
---@param t number
---@param alpha number|nil
function OrbitSpinner.draw(x, y, size, t, alpha)
    alpha = alpha or 1
    if alpha <= 0 then return end
    local u = size / SPAN

    local rise = clamp01(t / RISE)
    local ringIn = clamp01((t - RISE) / FADE_IN)
    local turn = (math.max(0, t - RISE - FADE_IN) / TURN) % 1

    -- The orbit
    if ringIn > 0 then
        white.a = alpha * ringIn
        Imm.Image(layer("ring"), Samplers.LinearMipClamp, x - size / 2, y - size / 2, size, size,
            0, 0, 1, 1, white)
    end

    -- The moon, round from the bottom
    local a = turn * 2 * math.pi
    local mx, my = x - ORBIT * u * math.sin(a), y + ORBIT * u * math.cos(a)
    local moon = MOON_BOX * u * rise
    if moon > 0 then
        white.a = alpha
        Imm.Image(layer("moon"), Samplers.LinearMipClamp, mx - moon / 2, my - moon / 2, moon, moon,
            0, 0, 1, 1, white)
    end
end

return OrbitSpinner
