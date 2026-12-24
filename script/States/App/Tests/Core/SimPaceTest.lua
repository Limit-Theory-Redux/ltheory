-- Checks the world's speed at made-up frame rates (`Core/Util/SimPace`): full speed at any playable one and through
-- stutters and loads, slower while the rate stays very low, never below half, and back again without flickering.
-- Logs each failed check and ends with a failure exit code.
local Application = require("States.Application")
local SimPace     = require("Core.Util.SimPace")

---@class CoreSimPaceTest: Application
local SimPaceTest = Subclass("CoreSimPaceTest", Application)

function SimPaceTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("CoreSimPaceTest: %s failed", what)
    end
end

---Runs `seconds` of the clock at `fps`; `each`, if given, sees the speed after every frame.
local function run(pace, fps, seconds, each)
    for _ = 1, math.ceil(seconds * fps) do
        local speed = pace:frame(1 / fps)
        if each then each(speed) end
    end
    return pace.speed
end

local function near(a, b) return math.abs(a - b) < 0.045 end

function SimPaceTest:onInit()
    self.passed, self.failed = 0, 0

    for _, fps in ipairs({ 240, 60, 30, 20, 16 }) do
        local least = 1
        run(SimPace(), fps, 20, function(speed) least = math.min(least, speed) end)
        self:check(least == 1, fps .. " frames a second keep full speed")
    end

    self:check(near(run(SimPace(), 12, 10), 12 / 18), "12 frames a second slow the world with them")
    self:check(run(SimPace(), 5, 20) == 0.5, "5 frames a second run at half speed")
    self:check(run(SimPace(), 1.5, 40) == 0.5, "never below half speed")

    self:check(SimPace.ofClock(0.5, 0.2) == 0.5 and SimPace.ofClock(1, nil) == 1, "a whole step runs at its speed")
    self:check(near(SimPace.ofClock(0.5, 0.5), 0.25), "2 frames a second at half speed run at a quarter of the clock")

    -- Stutters: every eighth frame at 60 a second takes 200 ms. A load: one frame of 5 s.
    local pace, least = SimPace(), 1
    for i = 1, 800 do least = math.min(least, pace:frame(i % 8 == 0 and 0.2 or 1 / 60)) end
    for _ = 1, 30 do least = math.min(least, pace:frame(5)) end
    self:check(least == 1, "stutters and loads don't slow the world")

    -- Down and back: eased both ways, and full speed again within seconds.
    pace = SimPace()
    local last, jump = 1, 0
    local function eased(speed) last, jump = speed, math.max(jump, math.abs(speed - last)) end
    run(pace, 8, 10, eased)
    self:check(pace.speed < 0.55, "8 frames a second slow the world")
    self:check(run(pace, 40, 6, eased) == 1, "back at full speed within 6 s of a good rate")
    self:check(jump < 0.08, "the speed changes a little a frame")

    -- A rate that wavers round the threshold doesn't make the speed swing.
    pace = SimPace()
    run(pace, 13, 10)
    local low, high = 1, 0
    for i = 1, 20 do
        run(pace, i % 2 == 0 and 14 or 15.5, 1, function(speed)
            low, high = math.min(low, speed), math.max(high, speed)
        end)
    end
    self:check(high - low < 0.2, "a wavering rate keeps the speed steady")

    Log.Info("CoreSimPaceTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return SimPaceTest
