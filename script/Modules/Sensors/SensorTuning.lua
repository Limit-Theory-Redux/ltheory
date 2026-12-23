-- The dials a tuning panel can change, with their ranges and steps, and the
-- scales its bars use for the model's numbers.
--
--   local spec = SensorTuning.dials[2]                      -- resolution
--   dials[spec.key] = SensorTuning.step(spec, dials[spec.key], 1)
--   local x = SensorTuning.position(spec, dials[spec.key])   -- 0 to 1 along its slider

local SensorText = require("Modules.Sensors.SensorText")

local SensorTuning = {}

local LOG_STEPS = 10 -- steps per factor of ten on a log dial

--- A dial's setting: a number, or on/off for a toggle.
---@alias SensorDialValue number|boolean

---@class (exact) SensorDialSpec
---@field key string the dial's key in `SensorDials`
---@field name string
---@field min number|nil
---@field max number|nil
---@field log boolean|nil steps multiply instead of add
---@field step number|nil the step of a dial that adds
---@field toggle boolean|nil on or off
---@field format fun(value: SensorDialValue): string

--- The dials, in the panel's order.
---@type SensorDialSpec[]
SensorTuning.dials = {
    { key = "sensitivity", name = "SENS", min = 0.1, max = 10, log = true,
        format = function(v) return string.format("×%.3g", v) end },
    { key = "resolution", name = "RES", min = 0.005, max = 2, log = true,
        format = function(v) return string.format("%.3g°", v) end },
    { key = "heatBand", name = "HEAT", toggle = true,
        format = function(v) return v and "on" or "off" end },
    { key = "power", name = "POWER", min = 50, max = 2e4, log = true, format = SensorText.power },
    { key = "scanTime", name = "SCAN", min = 0.5, max = 10, step = 0.5,
        format = function(v) return string.format("%.1f s", v) end },
    { key = "ownMw", name = "OWN", min = 1, max = 2000, log = true, format = SensorText.power },
}

---@param x number
---@param lo number
---@param hi number
---@return number
local function clamp(x, lo, hi) return math.min(hi, math.max(lo, x)) end

--- A slider dial's range (a toggle has none).
---@param spec SensorDialSpec
---@return number lo, number hi
local function range(spec)
    return (assert(spec.min, spec.key .. " has no minimum")), (assert(spec.max, spec.key .. " has no maximum"))
end

--- A dial's value one step up (`direction` 1) or down (-1), within its range;
--- a toggle flips.
---@param spec SensorDialSpec
---@param value SensorDialValue
---@param direction integer
---@return SensorDialValue
function SensorTuning.step(spec, value, direction)
    if spec.toggle then return not value end
    local lo, hi = range(spec)
    if spec.log then
        return clamp(value * 10 ^ (direction / LOG_STEPS), lo, hi)
    end
    return clamp(value + direction * assert(spec.step, spec.key .. " has no step"), lo, hi)
end

--- Where a value sits along its dial's slider, 0 to 1 (a toggle: 0 or 1).
---@param spec SensorDialSpec
---@param value SensorDialValue
---@return number
function SensorTuning.position(spec, value)
    if spec.toggle then return value and 1 or 0 end
    local lo, hi = range(spec)
    if spec.log then
        return clamp(math.log(value / lo) / math.log(hi / lo), 0, 1)
    end
    return clamp((value - lo) / (hi - lo), 0, 1)
end

--- Where a positive number sits on a log bar from 10^lo to 10^hi, 0 to 1.
---@param x number
---@param lo number
---@param hi number
---@return number
function SensorTuning.logBar(x, lo, hi)
    if x ~= x or x <= 0 then return 0 end
    return clamp((math.log10(x) - lo) / (hi - lo), 0, 1)
end

return SensorTuning
