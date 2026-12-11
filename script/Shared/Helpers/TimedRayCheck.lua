---A ray check kept for a while: what a cast toward a target found, taken as known for `periodS` while
---the caller aims at the same target, so a check every frame for every mount or beam doesn't cast a
---ray every frame.
---@class TimedRayCheck
---@field periodS number How long a cast's result is kept, in the caller's seconds
---@overload fun(self: TimedRayCheck, periodS: number): TimedRayCheck class internal
---@overload fun(periodS: number): TimedRayCheck class external
local TimedRayCheck = Class("TimedRayCheck", function(self, periodS)
    self.periodS = periodS
    self.target = nil
    self.untilTime = -math.huge
    self.a, self.b, self.c = nil, nil, nil
end)

---The kept result for `target`, or a new one from `cast(...)` (up to three values), kept from `now`.
---@param target any What the ray is cast toward: a new target casts again
---@param now number
---@param cast fun(...): any, any, any
---@return boolean fresh Whether it was cast now, and the cast's results
function TimedRayCheck:get(target, now, cast, ...)
    if self.target == target and now < self.untilTime then return false, self.a, self.b, self.c end
    self.a, self.b, self.c = cast(...)
    self.target, self.untilTime = target, now + self.periodS
    return true, self.a, self.b, self.c
end

return TimedRayCheck
