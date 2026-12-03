-- Fits a test app's time scale to its frame rate. Navigation and the agents act once a frame, so the
-- simulated time a frame advances changes how ships fly: at a fixed time scale a run flies differently
-- on a machine below its frame rate. The pacing lowers the scale while frames are slower than its step
-- allows, and raises it again up to its most, so a slow machine makes the run slower, not different.
--
--   onInit:  self.pacing = SimPacing(8); self.pacing:start()
--   onSim:   self.pacing:fit(data:deltaTime()) before stepping, with the app's step capped at
--            `self.pacing.maxStepS`
--   onInput: after the app's input handling (which sets the clock to real time), self.pacing:apply()

---@class SimPacing
---@field maxScale number Simulated seconds per second of the clock, at most
---@field maxStepS number The simulated time a frame advances, at most
---@field scale number The time scale now
local SimPacing = Class("SimPacing", function(self, maxScale, maxStepS)
    self.maxScale = maxScale
    -- A frame at 60 frames a second and the most scale.
    self.maxStepS = maxStepS or maxScale / 60
    self.scale = maxScale
end)

---Starts at the most scale and sets the clock to it.
function SimPacing:start()
    self.scale = self.maxScale
    EventBus:setTimeScale(self.scale)
end

---Fits the scale to a frame's simulated time `dt` (taken at the scale of the frame before): lower while
---it is longer than `maxStepS`, higher again, a little a frame, while it is well within it.
---@param dt number
function SimPacing:fit(dt)
    if dt > self.maxStepS * 1.05 then
        self.scale = math.max(1, self.scale * self.maxStepS / dt)
    elseif dt < self.maxStepS * 0.8 and self.scale < self.maxScale then
        self.scale = math.min(self.maxScale, self.scale * 1.05)
    end
end

---Sets the clock to the scale.
function SimPacing:apply()
    EventBus:setTimeScale(self.scale)
end

return SimPacing
