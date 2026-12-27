-- How a hull glows with the heat its modules give off (`ShipHeat`), as a sensor
-- hears it: a narrow hump that grows in step with the hull's heat level, and
-- moves up the axis as the level rises.
--
-- The level, 0 to 1, is the heat against what a hull of that size sheds. A bigger
-- hull sheds more, so for the same heat it runs cooler, and glows less.
--
-- Every figure here is a starting value, to tune.

local Spectrum = require("Modules.Sensors.Spectrum")

local HullGlow = {}

---@class HullGlowConstants
local C = {
    -- Metres: a hull of this radius is at level 1 with `heat` and then as strong as `strength`, at 10 km.
    -- Both grow with the radius, by these powers of it; the strength's is the smaller one, or a bigger hull
    -- would glow as much for the same heat, or more.
    size = 15,
    heat = 45,
    heatPower = 0.8,
    strength = 2,
    strengthPower = 0.5,
    -- Where the hump's middle is on the axis at level 0 and at level 1. All of it lies below light: what a
    -- hull is seen by is the light it reflects.
    cold = 12.5,
    hot = 13.4,
    width = 0.15,
    -- Seconds in which what is seen covers most (1 - 1/e) of the way to a new level, so that a throttle or
    -- a trigger that comes and goes doesn't make the glow flicker.
    follow = 3,
}
HullGlow.constants = C

local STEPS = 50 -- of the level, for the hump's place on the axis: each moves it by a tenth of a bin

---@type table<integer, number[]>
local shapes = {}

---How hot a hull runs that gives off `heat`.
---@param heat number
---@param radius number metres
---@return number level 0 to 1
function HullGlow.levelOf(heat, radius)
    return math.min(1, heat / (C.heat * (math.max(1, radius) / C.size) ^ C.heatPower))
end

---The level seen `dt` seconds after it was seen at `seen`, of a hull that is at `level`.
---@param seen number
---@param level number
---@param dt number
---@return number
function HullGlow.follow(seen, level, dt)
    return level + (seen - level) * math.exp(-dt / C.follow)
end

---How strong a hull's glow is, at 10 km.
---@param level number 0 to 1
---@param radius number metres
---@return number
function HullGlow.strength(level, radius)
    return C.strength * (math.max(1, radius) / C.size) ^ C.strengthPower * level
end

---Where on the axis the middle of the glow is, a power of ten.
---@param level number 0 to 1
---@return number
function HullGlow.decadeOf(level)
    return C.cold + (C.hot - C.cold) * level
end

---The shape of the glow. The shapes are shared, so don't write to one.
---@param level number 0 to 1
---@return number[]
function HullGlow.shape(level)
    local step = math.floor(level * STEPS + 0.5)
    local row = shapes[step]
    if not row then
        row = Spectrum.hump(HullGlow.decadeOf(step / STEPS), C.width)
        shapes[step] = row
    end
    return row
end

return HullGlow
