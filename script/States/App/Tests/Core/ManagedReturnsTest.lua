-- Checks that the hand-written FFI bindings which return an owned object give it its free
-- function, so it doesn't outlive its last Lua reference. Logs each failed check and ends
-- with a failure exit code.
local Application = require("States.Application")
local libphx = require("libphx").lib

---@class CoreManagedReturnsTest: Application
local ManagedReturnsTest = Subclass("CoreManagedReturnsTest", Application)

local WORKER_NAME = "ManagedReturnsWorker"
local WORKER_SCRIPT = "script/States/App/Tests/Workers/TestWorkerFunction.lua"
-- Safety limits: they only turn a hang into a failure.
local WAIT_LIMIT_MS = 10000
local POLL_LIMIT_S = 10

function ManagedReturnsTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("CoreManagedReturnsTest: %s failed", what)
    end
end

-- Whether `Core.ManagedObject` attached `free` since the last `forget`.
function ManagedReturnsTest:managedBy(free)
    for _, attached in ipairs(self.attached) do
        if attached == free then return true end
    end
    return false
end

function ManagedReturnsTest:forget()
    self.attached = {}
end

function ManagedReturnsTest:checkManaged(free, what, call)
    self:forget()
    local result = call()
    self:check(result ~= nil and self:managedBy(free), what)
end

function ManagedReturnsTest:checkTaskResults()
    local workerId = TaskQueue:startWorker(WORKER_NAME, WORKER_SCRIPT, 1)
    self:check(workerId ~= nil, "starting the worker")
    if workerId == nil then return end

    TaskQueue:sendTask(workerId, "wait")
    self:forget()
    local _, value = TaskQueue:waitTaskResult(workerId, WAIT_LIMIT_MS)
    self:check(value == "wait_OUT", "the value of a waited result")
    self:check(self:managedBy(libphx.TaskResult_Free), "a waited task result is freed")

    TaskQueue:sendTask(workerId, "poll")
    self:forget()
    local deadline = os.clock() + POLL_LIMIT_S
    local taskId
    repeat
        taskId, value = TaskQueue:nextTaskResult(workerId)
    until taskId ~= nil or os.clock() > deadline
    self:check(value == "poll_OUT", "the value of a polled result")
    self:check(self:managedBy(libphx.TaskResult_Free), "a polled task result is freed")
end

function ManagedReturnsTest:onInit()
    self.passed, self.failed = 0, 0

    self.managedObject = Core.ManagedObject
    Core.ManagedObject = function(instance, free)
        self.attached[#self.attached + 1] = free
        return self.managedObject(instance, free)
    end
    self:forget()

    local quat = Quat.Identity()
    -- Quat is a copy type: a product is a plain value, with no free function to attach.
    self:forget()
    local product = quat * quat
    self:check(ffi.istype("Quat", product) and #self.attached == 0, "a quaternion product is a plain value")
    local matrix = Matrix.Identity()
    self:checkManaged(libphx.Matrix_Free, "a matrix sum is freed", function() return matrix + matrix end)
    self:checkManaged(libphx.Matrix_Free, "a matrix product is freed", function() return matrix * matrix end)
    -- One triangle without zero components, which mesh validation reports as errors.
    local mesh = Mesh.Create()
    mesh:addVertex(1, 1, 1, 1, 1, 1, 1, 1)
    mesh:addVertex(2, 1, 1, 1, 1, 1, 2, 1)
    mesh:addVertex(1, 2, 1, 1, 1, 1, 1, 2)
    mesh:addTri(0, 1, 2)
    self:checkManaged(libphx.BSP_Free, "a BSP is freed", function() return BSP.Create(mesh) end)
    self:checkTaskResults()

    -- Event data only arrives through the frame loop.
    self:forget()
    EventBus:subscribe(Event.PreRender, self, self.onFirstFrame)
end

function ManagedReturnsTest:onFirstFrame()
    if self.done then return end
    self.done = true
    self:check(self:managedBy(libphx.EventData_Free), "event data is freed")
    Core.ManagedObject = self.managedObject

    Log.Info("CoreManagedReturnsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ManagedReturnsTest
