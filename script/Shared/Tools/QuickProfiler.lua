---@class (exact) QuickProfiler
---@field package name string
---@field package enabled boolean
---@field package times number[] the timings since the last print
---@field package withMovingAverage boolean|nil
---@field package disablePrints boolean|nil
---@field package startTime TimeStamp|nil
---@field package movingAverageStartTime TimeStamp|nil
---@overload fun(self: QuickProfiler, name: string, enable: boolean, withMovingAverage: boolean|nil, disablePrints: boolean|nil): QuickProfiler class internal
---@overload fun(name: string, isEnabled: boolean, withMovingAverage: boolean|nil, disablePrints: boolean|nil): QuickProfiler class external
local QuickProfiler = Class("QuickProfiler", function(self, name, enable, withMovingAverage, disablePrints)
    self.name = name or "Undefined"
    self.enabled = enable or false
    self.times = {}
    self.withMovingAverage = withMovingAverage
    self.disablePrints = disablePrints
end)

function QuickProfiler:start()
    if self.enabled then
        self.startTime = TimeStamp.Now()

        if self.withMovingAverage and not self.movingAverageStartTime then
            self.movingAverageStartTime = TimeStamp.Now()
        end
    end
end

---@return number|nil
function QuickProfiler:stop()
    if self.enabled and self.startTime then
        local stop = TimeStamp.Now()
        local diff = self.startTime:getDifference(stop)
        insert(self.times, diff)

        if not self.disablePrints then Log.Debug(format("%s, %.3f ms", self.name, diff * 1000)) end

        if self.withMovingAverage and self.movingAverageStartTime:getDifference(stop) >= 1.0 then
            local total = 0
            for _, time in ipairs(self.times) do
                total = total + time
            end

            total = total / #self.times
            local totalMS = total * 1000

            if not self.disablePrints then
                Log.Debug(self.name .. ", Moving average (1 Frame): %.3f ms", totalMS)
                Log.Debug(self.name .. ", Percentage of 60FPS (16.67 ms) goal frametime: %.2f", totalMS / 16.67 * 100)
                Log.Debug(self.name .. ", Percentage of 120FPS (8.33 ms) goal frametime: %.2f", totalMS / 8.33 * 100)
            end

            table.clear(self.times)
            self.movingAverageStartTime = nil
        end
        self.startTime = nil
        return diff * 1000
    end
end

return QuickProfiler
