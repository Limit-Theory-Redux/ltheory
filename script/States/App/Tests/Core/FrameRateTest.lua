-- Checks FrameRateMeter: no samples give zeros, a steady rate is read back, a clock that stands
-- still (a paused frame) leaves the values finite and unchanged, and the readout recovers after it.
-- Logs each failed check and ends with a failure exit code.
local Application    = require("States.Application")
local FrameRateMeter = require("Shared.Tools.FrameRateMeter")

---@class CoreFrameRateTest: Application
local FrameRateTest = Subclass("CoreFrameRateTest", Application)

function FrameRateTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("CoreFrameRateTest: %s failed", what)
    end
end

--- True for a real number: not NaN, not infinite.
local function finite(x)
    return x == x and x > -math.huge and x < math.huge
end

--- Feeds `count` frames `step` seconds apart, starting at `from`; returns the last time.
local function run(meter, from, step, count)
    local t = from
    for _ = 1, count do
        t = t + step
        meter:frame(t)
    end
    return t
end

function FrameRateTest:onInit()
    self.passed, self.failed = 0, 0

    local meter = FrameRateMeter()
    self:check(meter.currentFPS == 0 and meter.smoothFPS == 0, "no frames: zero rate")
    meter:frame(5)
    self:check(meter.currentFPS == 0 and meter.smoothFPS == 0, "the first frame adds no sample")

    local t = run(meter, 5, 0.01, 200)
    self:check(math.abs(meter.currentFrameTime - 0.01) < 1e-9 and meter.currentFPS == 100,
        "a steady 100 Hz reads 100 FPS")
    self:check(meter.smoothFPS > 90 and meter.smoothFPS <= 100, "the moving average approaches the rate")

    -- A paused game: the clock reads the same time again and again, or only barely moves.
    local before = meter.smoothFPS
    for _ = 1, 500 do meter:frame(t) end
    self:check(finite(meter.currentFPS) and finite(meter.smoothFPS) and finite(meter.smoothFrameTime),
        "frames with no elapsed time keep every value finite")
    self:check(meter.smoothFPS == before, "frames with no elapsed time leave the readout unchanged")

    -- It recovers: new frames at 50 Hz take the readout there.
    run(meter, t, 0.02, 2000)
    self:check(math.abs(meter.currentFPS - 50) <= 1 and math.abs(meter.smoothFPS - 50) < 1, "the readout recovers after a stall")

    -- A meter that never gets a moving clock stays at zero and finite.
    local still = FrameRateMeter()
    for _ = 1, 300 do still:frame(7) end
    self:check(still.currentFPS == 0 and finite(still.smoothFPS), "a clock that never moves reads zero")

    Log.Info("CoreFrameRateTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return FrameRateTest
