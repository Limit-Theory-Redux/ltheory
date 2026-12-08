-- Simulated seconds since the start: the frames' scaled time added up, so it stands still while the
-- game is paused and runs with the time scale. What happens over simulated time (a death's stages,
-- debris drifting apart, embers cooling, fires burning out) is timed on it, not `Engine:getTime`.

---@class SimClock
---@overload fun(self: SimClock): SimClock class internal
---@overload fun(): SimClock class external
local SimClock = Class("SimClock", function(self)
    self.time = 0
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
end)

---@param e EventData
function SimClock:onPreSim(e)
    self.time = self.time + e:deltaTime()
end

---@return number Simulated seconds
function SimClock:now()
    return self.time
end

return SimClock()
