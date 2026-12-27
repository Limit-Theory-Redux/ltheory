-- The dials a tuning panel can change, with their ranges and steps, and the
-- scales its bars use for the model's numbers.
--
--   local spec = SensorTuning.dials[2]                      -- resolution
--   dials[spec.key] = SensorTuning.step(spec, dials[spec.key], 1)
--   local x = SensorTuning.position(spec, dials[spec.key])   -- 0 to 1 along its slider

local SensorModel = require("Modules.Sensors.SensorModel")
local SensorText = require("Modules.Sensors.SensorText")
local Spectrum = require("Modules.Sensors.Spectrum")

local SensorTuning = {}

local LOG_STEPS = 10 -- steps per factor of ten on a log dial

---@class SensorDialSpec
---@field key string the dial's key in `SensorDials`
---@field name string
---@field min number|nil
---@field max number|nil
---@field log boolean|nil steps multiply instead of add
---@field step number|nil the step of a dial that adds
---@field choices table|nil the two values of a dial that flips between them
---@field format fun(value: any): string

--- The dials, in the panel's order.
---@type SensorDialSpec[]
SensorTuning.dials = {
    { key = "sensitivity", name = "SENS", min = 0.1, max = 10, log = true,
        format = function(v) return string.format("×%.3g", v) end },
    { key = "resolution", name = "RES", min = 0.005, max = 2, log = true,
        format = function(v) return string.format("%.3g°", v) end },
    { key = "response", name = "RESP", choices = { SensorModel.responses.gapped, SensorModel.responses.whole },
        format = function(v) return v.name end },
    { key = "power", name = "POWER", min = 50, max = 2e4, log = true, format = SensorText.power },
    { key = "scanTime", name = "SCAN", min = 0.5, max = 10, step = 0.5,
        format = function(v) return string.format("%.1f s", v) end },
    { key = "ownMw", name = "OWN", min = 1, max = 2000, log = true, format = SensorText.power },
}

local function clamp(x, lo, hi) return math.min(hi, math.max(lo, x)) end

--- A dial's value one step up (`direction` 1) or down (-1), within its range;
--- one of two choices flips.
---@param spec SensorDialSpec
---@param value any
---@param direction integer
---@return any
function SensorTuning.step(spec, value, direction)
    if spec.choices then return value == spec.choices[1] and spec.choices[2] or spec.choices[1] end
    if spec.log then
        return clamp(value * 10 ^ (direction / LOG_STEPS), spec.min, spec.max)
    end
    return clamp(value + direction * spec.step, spec.min, spec.max)
end

--- Where a value sits along its dial's slider, 0 to 1 (of two choices: 0 or 1).
---@param spec SensorDialSpec
---@param value any
---@return number
function SensorTuning.position(spec, value)
    if spec.choices then return value == spec.choices[2] and 1 or 0 end
    if spec.log then
        return clamp(math.log(value / spec.min) / math.log(spec.max / spec.min), 0, 1)
    end
    return clamp((value - spec.min) / (spec.max - spec.min), 0, 1)
end

--- Where a positive number sits on a log bar from 10^lo to 10^hi, 0 to 1.
---@param x number
---@param lo number
---@param hi number
---@return number
function SensorTuning.logBar(x, lo, hi)
    if not (x > 0) then return 0 end
    return clamp((math.log10(x) - lo) / (hi - lo), 0, 1)
end

---@class SensorStrip a reading along the axis, bin by bin, times the sensor's own noise in a bin
---@field arrives number[] the object's spectrum at the sensor, if nothing were in the way
---@field heard number[] what the sensor hears of it
---@field noise number[]
---@field peak number the highest of `arrives`

--- What a reading is made of along the axis. In the stretch the sensor hears
--- the object by, `heard` against `noise` is the reading's SNR.
---@param dials SensorDials
---@param p SensorPassive
---@return SensorStrip
function SensorTuning.strip(dials, p)
    local M = SensorModel.constants
    local own = M.noise / Spectrum.WINDOW
    local gains, through = dials.response.gains, p.surroundings.through
    local strip = { arrives = {}, heard = {}, noise = {}, peak = 0 }
    for i = 1, Spectrum.BINS do
        local arrives = p.spectrum[i] * dials.sensitivity * p.near * p.dimmed / own
        strip.arrives[i] = arrives
        strip.heard[i] = arrives * gains[i] * through[i]
        strip.noise[i] = math.max(1, dials.sensitivity * gains[i] * SensorModel.floor[i] / own) * p.backgroundFactor
        strip.peak = math.max(strip.peak, arrives)
    end
    return strip
end

return SensorTuning
