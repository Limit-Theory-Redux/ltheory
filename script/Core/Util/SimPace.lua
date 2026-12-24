-- How fast the world runs while the frame rate is very low: a little slower instead of in long steps.
--
-- The simulation does one step a frame, as long as the frame took. At a very low frame rate such a step carries a
-- ship past its turn, and nobody can steer or aim. So the world slows down with the frame rate then, which keeps the
-- steps short. Full speed is the goal: only a rate that stays below `SLOW_FPS` slows the world, by no more than
-- `LEAST`, and it is back at full speed once the rate holds `FULL_FPS`. A frame costs nearly the same either way.
--
-- The rate is that of the typical frame (the median) of the last `FRAMES`, so a stutter doesn't count, however long.

-- Frames a second: below the first the world begins to slow down; from the second on it runs at full speed again.
local SLOW_FPS, FULL_FPS = 15, 18
-- The slowest the world runs.
local LEAST = 0.5
-- How many frames the typical one is taken from, and how many pass before it is taken again.
local FRAMES, EVERY = 24, 6
-- The speed's change a second of the clock: slowing down, and back up.
local DOWN, UP = 0.5, 0.2
-- A change of the speed smaller than this isn't followed (coming back to full speed always is).
local DEAD = 0.04
-- A frame longer than this (s) is a load or a window held by the system, not a frame rate.
local LOAD_S = 1
-- The longest step the simulation does in a frame (s, the engine's): the rest of a longer frame is lost to the world.
local STEP_S = 0.25

---@class SimPace
---@overload fun(self: SimPace): SimPace class internal
---@overload fun(): SimPace class external
local SimPace = Class("SimPace", function(self)
    self.times, self.sorted = {}, {}
    self:reset()
end)

---Back to full speed, with no frames seen.
function SimPace:reset()
    -- The world's speed, 1 = the clock's, and the speed it eases to
    self.speed, self.goal = 1, 1
    self.count = 0
end

---The typical frame of the last ones (s); nil until there are enough.
---@return number|nil
function SimPace:typical()
    if self.count < FRAMES then return nil end
    local sorted = self.sorted
    for i = 1, FRAMES do sorted[i] = self.times[i] end
    table.sort(sorted)
    return sorted[FRAMES / 2]
end

---The world's speed over the clock's when it runs at `speed` with frames of `frameS`: the same down to 4 frames a
---second, slower below, where the step is cut off.
---@param speed number
---@param frameS number|nil The typical frame (s), if known
---@return number
function SimPace.ofClock(speed, frameS)
    return frameS and frameS > STEP_S and speed * STEP_S / frameS or speed
end

---Takes a frame into account.
---@param frameS number The clock's seconds since the last frame
---@return number speed The speed the world runs at now
function SimPace:frame(frameS)
    if frameS > LOAD_S then return self.speed end
    self.times[self.count % FRAMES + 1] = frameS
    self.count = self.count + 1
    if self.count % EVERY == 0 then
        local typical = self:typical()
        if typical and (self.goal < 1 or typical > 1 / SLOW_FPS) then
            local goal = math.max(LEAST, math.min(1, 1 / (FULL_FPS * typical)))
            if goal ~= self.goal and (goal == 1 or math.abs(goal - self.goal) > DEAD) then
                Log.Info("SimPace: %.1f frames a second, the world goes to %.0f%% speed", 1 / typical, 100 * goal)
                self.goal = goal
            end
        end
    end
    if self.speed > self.goal then
        self.speed = math.max(self.goal, self.speed - DOWN * frameS)
    elseif self.speed < self.goal then
        self.speed = math.min(self.goal, self.speed + UP * frameS)
    end
    return self.speed
end

return SimPace
