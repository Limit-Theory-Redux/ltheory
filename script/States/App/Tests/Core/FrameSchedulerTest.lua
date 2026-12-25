-- Work spread over frames (`FrameScheduler`): a task stops at its checkpoints, and what it does in `whole` is done
-- within one frame. Logs each failed check and ends with a failure exit code.
--
--   ltr Core/FrameSchedulerTest

local Application    = require('States.Application')
local FrameScheduler = require('Shared.Tools.FrameScheduler')

---@class FrameSchedulerTest: Application
local FrameSchedulerTest = Subclass("FrameSchedulerTest", Application)

---@param ok boolean
---@param what string
function FrameSchedulerTest:check(ok, what)
    self.passed, self.failed = (self.passed or 0) + (ok and 1 or 0), (self.failed or 0) + (ok and 0 or 1)
    if ok then Log.Info("FrameSchedulerTest: ok - %s", what) else Log.Warn("FrameSchedulerTest: FAILED - %s", what) end
end

function FrameSchedulerTest:onInit()
    Application.onInit(self)
    local done = 0
    local function three()
        for _ = 1, 3 do
            done = done + 1
            FrameScheduler:nextFrame()
        end
        return done
    end
    local task = FrameScheduler:spawn("spread", three)
    FrameScheduler:run()
    self:check(done == 1 and not task:isDone(), "a task stops where it waits for the next frame")
    for _ = 1, 3 do FrameScheduler:run() end
    self:check(task:isDone() and task:getResult() == 3, "and goes on there")

    done = 0
    local inside
    task = FrameScheduler:spawn("whole", function()
        local result = FrameScheduler:whole(function()
            inside = FrameScheduler:inTask()
            return three()
        end)
        FrameScheduler:nextFrame()
        return result
    end)
    FrameScheduler:run()
    self:check(done == 3 and inside == false, "what must be whole is done within one frame")
    self:check(not task:isDone(), "the task stops again after it")
    FrameScheduler:run()
    self:check(task:isDone() and task:getResult() == 3, "and gets its result")

    done = 0
    self:check(FrameScheduler:whole(three) == 3, "outside a task it just runs")
    FrameScheduler:spawn("broken", function() FrameScheduler:whole(function() error("on purpose, by the test") end) end)
    FrameScheduler:run()
    done = 0
    FrameScheduler:spawn("after", three)
    FrameScheduler:run()
    self:check(done == 1, "an error in it leaves the other tasks as they were")

    Log.Info("FrameSchedulerTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return FrameSchedulerTest
