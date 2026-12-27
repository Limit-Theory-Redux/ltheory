-- Frame time and frame rate from the wall-clock time between frames: the mean over the last
-- `historyLength` frames, and an exponential moving average of it. Time is measured by the caller
-- and passed in, so a paused or time-scaled simulation does not change it.

---@class FrameRateMeter
---@field historyLength integer frames in the averaging window
---@field smoothFactor number weight of the newest mean in the moving average, in (0, 1]
---@field currentFrameTime number mean frame time over the window, seconds
---@field currentFPS integer frames per second of that mean, rounded down
---@field smoothFrameTime number moving average of the mean frame time, seconds
---@field smoothFPS number moving average of `currentFPS`
---@overload fun(self: FrameRateMeter): FrameRateMeter class internal
---@overload fun(): FrameRateMeter class external
local FrameRateMeter = Class("FrameRateMeter", function(self)
    self.historyLength = 100
    self.smoothFactor = 0.035 -- smaller = smoother, slower to react
    self.frameTimes = {}
    self.lastAt = nil
    self.currentFrameTime = 0
    self.currentFPS = 0
    self.smoothFrameTime = 0
    self.smoothFPS = 0
end)

--- Notes that a frame ended at `nowS`. The first call, and a call that does not advance the clock,
--- add no sample, so the values stay finite.
---@param nowS number seconds on any clock that only moves forward
function FrameRateMeter:frame(nowS)
    local last = self.lastAt
    self.lastAt = nowS
    if not last or nowS <= last then return end

    local times = self.frameTimes
    times[#times + 1] = nowS - last
    if #times > self.historyLength then table.remove(times, 1) end

    local sum = 0
    for i = 1, #times do sum = sum + times[i] end
    self.currentFrameTime = sum / #times
    self.currentFPS = math.floor(1 / self.currentFrameTime)

    self.smoothFrameTime = self.smoothFrameTime + (self.currentFrameTime - self.smoothFrameTime) * self.smoothFactor
    self.smoothFPS = self.smoothFPS + (self.currentFPS - self.smoothFPS) * self.smoothFactor
end

return FrameRateMeter
