-- Following a moving target with a lag, evenly whatever the frames' lengths.
--
-- The plain step, `y = y + (target - y) * (1 - exp(-rate * dt))`, takes the target as standing where it
-- is now for the whole frame. Behind a target that moves steadily, its lag then depends on the frame's
-- length, and what follows shakes with uneven frames. These shares take the target as moving evenly from
-- where it was a frame ago to where it is: a steady target is followed at a steady distance, `speed / rate`.

local Follow = {}

---The shares of the follower's new place: where it was, where the target was a frame ago, and where the
---target is now. They add up to 1.
---@param rate number how fast the follower closes on the target, 1/s
---@param dt number seconds
---@return number was
---@return number from
---@return number to
function Follow.shares(rate, dt)
    local x = rate * dt
    if x < 1e-6 then return 1, 0, 0 end
    local was = math.exp(-x)
    local mean = (1 - was) / x
    return was, mean - was, 1 - mean
end

---A follower's new rotation: `was` turned towards where the target was a frame ago and where it is now.
---@param was Quat
---@param from Quat
---@param to Quat
---@param rate number 1/s
---@param dt number seconds
---@return Quat
function Follow.rotation(was, from, to, rate, dt)
    local kWas, kFrom, kTo = Follow.shares(rate, dt)
    return was:slerp(from, kFrom / (kWas + kFrom)):slerp(to, kTo)
end

return Follow
