-- How smoothly things move: a series of places, one a frame with the frame's time, and how far each
-- place is off the smooth way through its neighbours, two before it and two after (the cubic through
-- them, at the place's time). A thing that moves evenly is on it whatever the frames' times, also while
-- it turns or changes its speed; one placed late, by another time than the frame's, or only every few
-- frames is off it.
--
--   local trace = MotionTrace()
--   trace:add("ship", "px", t, x, y)      -- each frame; nothing on a frame the thing isn't there
--   trace:gap("ship", "px")               -- the series starts anew (the thing jumped)
--   trace:report(function(line) ... end)

---@class MotionTrace
---@overload fun(self: MotionTrace): MotionTrace class internal
---@overload fun(): MotionTrace class external
local MotionTrace = Class("MotionTrace", function(self)
    ---@type table<string, table> by "name|unit"
    self.series = {}
    ---@type table[] the series in the order they came
    self.order = {}
end)

---@param name string
---@param unit string what the places are measured in
---@return table
function MotionTrace:seriesOf(name, unit)
    local key = name .. "|" .. unit
    local s = self.series[key]
    if not s then
        s = { name = name, unit = unit, t = {}, x = {}, y = {}, z = {}, n = 0, off = {} }
        self.series[key] = s
        self.order[#self.order + 1] = s
    end
    return s
end

-- The places a shake is worked out from: the one in the middle against the others.
local AROUND, MIDDLE = { 1, 2, 4, 5 }, 3

---Adds a frame's place of a thing.
---@param name string
---@param unit string
---@param t number the frame's time, seconds
---@param x number
---@param y number|nil
---@param z number|nil
function MotionTrace:add(name, unit, t, x, y, z)
    local s = self:seriesOf(name, unit)
    local n = s.n + 1
    s.n, s.t[n], s.x[n], s.y[n], s.z[n] = n, t, x, y or 0, z or 0
    local first = n - 5
    if first < 0 then return end
    for i = first + 2, n do
        if s.t[i] <= s.t[i - 1] then return end
    end
    local mid = first + MIDDLE
    local dx, dy, dz = s.x[mid], s.y[mid], s.z[mid]
    for _, a in ipairs(AROUND) do
        local i, share = first + a, 1
        for _, b in ipairs(AROUND) do
            if b ~= a then share = share * (s.t[mid] - s.t[first + b]) / (s.t[i] - s.t[first + b]) end
        end
        dx, dy, dz = dx - share * s.x[i], dy - share * s.y[i], dz - share * s.z[i]
    end
    s.off[#s.off + 1] = math.sqrt(dx * dx + dy * dy + dz * dz)
end

---Starts a thing's series anew: what it does next isn't held against where it was.
---@param name string
---@param unit string
function MotionTrace:gap(name, unit)
    local s = self.series[name .. "|" .. unit]
    if s then s.n = 0 end
end

---The median, 95th percentile and worst of a list, and how many there are.
---@param values number[]
---@return number median
---@return number p95
---@return number worst
---@return integer count
function MotionTrace.spread(values)
    local n = #values
    if n == 0 then return 0, 0, 0, 0 end
    local sorted = {}
    for i = 1, n do sorted[i] = values[i] end
    table.sort(sorted)
    return sorted[math.max(1, math.ceil(n * 0.5))], sorted[math.max(1, math.ceil(n * 0.95))], sorted[n], n
end

---A thing's shake: the spread of how far its places are off the smooth way through their neighbours.
---@param name string
---@param unit string
---@return number median
---@return number p95
---@return number worst
---@return integer count
function MotionTrace:shake(name, unit)
    local s = self.series[name .. "|" .. unit]
    return MotionTrace.spread(s and s.off or {})
end

---Gives `write` a line for each series, in the order they came.
---@param write fun(line: string)
function MotionTrace:report(write)
    for _, s in ipairs(self.order) do
        local median, p95, worst, n = MotionTrace.spread(s.off)
        write(string.format("%-34s %-8s median %9.4f  p95 %9.4f  worst %9.4f  (%d frames)",
            s.name, s.unit, median, p95, worst, n))
    end
end

return MotionTrace
