-- Spectra: how strong a signal is along one axis of frequency, 10^0 to 10^21 on
-- a log scale, as a row of 128 numbers (six bins to the power of ten). A row
-- says what an object gives off and reflects, or (as a curve) how much of each
-- bin gets through something or is heard.
--
--   local row = Spectrum.new()
--   Spectrum.add(row, Spectrum.thermal(5772), 3e10)    -- a black body's hump, 3e10 in all
--   Spectrum.add(row, Spectrum.hump(9, 0.15), 50)      -- a narrow hump round 10^9
--   local heard = Spectrum.listen(row, ear, 1)         -- its loudest stretch, and the noise there
--
-- A signal is heard by its loudest stretch of the axis, WINDOW bins wide
-- (about a power of ten and a half): a hump of heat or light fits in one whole.
-- What lies elsewhere on the axis doesn't add to it, nor does the noise there.

local Spectrum = {}

Spectrum.DECADES = 21
Spectrum.BINS = 128
Spectrum.WINDOW = 9

local BINS, WINDOW = Spectrum.BINS, Spectrum.WINDOW
local WIDTH = Spectrum.DECADES / BINS -- of a bin, in powers of ten
local HUMP_REACH = (WINDOW - 1) / 2   -- bins to each side of a narrow hump's middle one
local PLANCK = 4.799243e-11           -- h / k: a frequency over a temperature, as exp's power
local THERMAL_STEPS = 50              -- shapes kept per factor of ten of temperature

--- The power of ten in the middle of a bin.
---@param bin integer 1 to BINS
---@return number
function Spectrum.decadeOf(bin)
    return (bin - 0.5) * WIDTH
end

--- The bin a power of ten falls in, the nearest one off the axis' ends.
---@param decade number
---@return integer
function Spectrum.binOf(decade)
    return math.min(BINS, math.max(1, math.floor(decade / WIDTH) + 1))
end

local SUPERSCRIPTS = { [0] = "⁰", "¹", "²", "³", "⁴", "⁵", "⁶", "⁷", "⁸", "⁹" }

--- A power of ten as the axis shows it: 10⁹.
---@param decade number rounded to a whole one
---@return string
function Spectrum.label(decade)
    local digits = string.format("%d", math.floor(decade + 0.5)):gsub("%d", function(d)
        return SUPERSCRIPTS[tonumber(d)]
    end)
    return "10" .. digits
end

--- A row of zeros.
---@return number[]
function Spectrum.new()
    local row = {}
    for i = 1, BINS do row[i] = 0 end
    return row
end

--- Empties a row.
---@param row number[]
function Spectrum.clear(row)
    for i = 1, BINS do row[i] = 0 end
end

--- Adds `strength` of a shape to a row.
---@param row number[]
---@param shape number[] a row that adds up to 1
---@param strength number
function Spectrum.add(row, shape, strength)
    if strength == 0 then return end
    for i = 1, BINS do row[i] = row[i] + shape[i] * strength end
end

--- Scales a row so that it adds up to 1, a shape.
---@param row number[] written over
---@return number[] row
function Spectrum.normalise(row)
    local sum = 0
    for i = 1, BINS do sum = sum + row[i] end
    for i = 1, BINS do row[i] = row[i] / sum end
    return row
end

--- The shape of a narrow hump: a bell round a power of ten, whole within one
--- stretch of WINDOW bins.
---@param decade number its middle
---@param width number its standard deviation, in powers of ten
---@param within number|nil the power of ten in the middle of that stretch; its own middle by default
---@return number[]
function Spectrum.hump(decade, width, within)
    local row, middle = Spectrum.new(), Spectrum.binOf(within or decade)
    for i = math.max(1, middle - HUMP_REACH), math.min(BINS, middle + HUMP_REACH) do
        local x = (Spectrum.decadeOf(i) - decade) / width
        row[i] = math.exp(-0.5 * x * x)
    end
    return Spectrum.normalise(row)
end

local thermals = {}

--- The shape of a black body's hump at a temperature: its power per stretch of
--- the log axis, highest at about 8.2e10 x T (the Sun's at 10^14.7, a planet's at
--- 300 K at 10^13.4). The shapes are shared, so don't write to one; they are
--- kept at steps of some 5 % of temperature.
---@param kelvin number above 0
---@return number[]
function Spectrum.thermal(kelvin)
    local step = math.floor(math.log10(kelvin) * THERMAL_STEPS + 0.5)
    local row = thermals[step]
    if row then return row end
    local scale = PLANCK / 10 ^ (step / THERMAL_STEPS)
    row = {}
    for i = 1, BINS do
        local x = scale * 10 ^ Spectrum.decadeOf(i)
        -- Below a thousandth exp(x) - 1 is x; past 500 the hump is long over
        row[i] = x > 500 and 0 or x ^ 4 / (x < 1e-3 and x or math.exp(x) - 1)
    end
    thermals[step] = Spectrum.normalise(row)
    return row
end

--- A curve that is `inside` from one power of ten up to another and `outside`
--- elsewhere.
---@param from number
---@param to number
---@param inside number
---@param outside number
---@return number[]
function Spectrum.band(from, to, inside, outside)
    local row = {}
    for i = 1, BINS do
        local decade = Spectrum.decadeOf(i)
        row[i] = decade >= from and decade < to and inside or outside
    end
    return row
end

--- Two curves one after the other.
---@param a number[]
---@param b number[]
---@return number[]
function Spectrum.times(a, b)
    local row = {}
    for i = 1, BINS do row[i] = a[i] * b[i] end
    return row
end

--- A row that is even along the axis.
---@param strength number what a stretch of WINDOW bins of it adds up to
---@return number[]
function Spectrum.even(strength)
    local row = {}
    for i = 1, BINS do row[i] = strength / WINDOW end
    return row
end

--- How something listens. What it makes of a bin is `sensitivity` x `gains` x
--- (what gets `through` of the signal, and the `floor`). Its own noise is the
--- same in every bin, and the louder of that and the floor it hears is what a
--- signal has to beat: more sensitivity helps until it hears the floor.
---@class SpectrumEar
---@field gains number[] its response curve
---@field through number[] what gets through to it of each bin
---@field floor number[] the background noise of space
---@field sensitivity number
---@field own number its own noise, in a stretch of WINDOW bins

---@class SpectrumHeard
---@field signal number
---@field noise number in the same bins
---@field decade number where the signal is strongest in them
---@field first integer the first of those bins

-- What the ear makes of each bin of the row it listens to: kept between calls.
local signals, noises = {}, {}

--- The stretch of a row that stands out most from the noise.
---@param row number[]
---@param ear SpectrumEar
---@param from integer the first bin it may start at
---@return SpectrumHeard
function Spectrum.listen(row, ear, from)
    local gains, through, floor = ear.gains, ear.through, ear.floor
    local own = ear.own / WINDOW
    local signal, noise = 0, 0
    for i = from, BINS do
        local gain = ear.sensitivity * gains[i]
        signals[i] = row[i] * gain * through[i]
        noises[i] = math.max(own, gain * floor[i])
        if i < from + WINDOW then signal, noise = signal + signals[i], noise + noises[i] end
    end
    local start, bestSignal, bestNoise = from, signal, noise
    for i = from + 1, BINS - WINDOW + 1 do
        signal = signal + signals[i + WINDOW - 1] - signals[i - 1]
        noise = noise + noises[i + WINDOW - 1] - noises[i - 1]
        if signal * bestNoise > bestSignal * noise then start, bestSignal, bestNoise = i, signal, noise end
    end
    -- Summed afresh: the running sums carry the rounding of every bin before
    local peak = start
    bestSignal, bestNoise = 0, 0
    for i = start, start + WINDOW - 1 do
        bestSignal, bestNoise = bestSignal + signals[i], bestNoise + noises[i]
        if signals[i] > signals[peak] then peak = i end
    end
    return { signal = bestSignal, noise = bestNoise, decade = Spectrum.decadeOf(peak), first = start }
end

--- The noise an ear has in the stretch round a power of ten.
---@param ear SpectrumEar
---@param decade number
---@return number
function Spectrum.noiseAt(ear, decade)
    local noise, own, middle = 0, ear.own / WINDOW, Spectrum.binOf(decade)
    for i = middle - HUMP_REACH, middle + HUMP_REACH do
        noise = noise + math.max(own, ear.sensitivity * ear.gains[i] * ear.floor[i])
    end
    return noise
end

return Spectrum
