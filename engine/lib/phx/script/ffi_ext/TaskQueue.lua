local libphx = require('libphx').lib
local PayloadConverter = require('Core.Util.PayloadConverter')

-- Convert a TaskResult pointer into (taskId, value, errorMessage). It is
-- freed by the GC once the values are read out.
---@param result TaskResult|nil
---@return integer|nil taskId
---@return PayloadValue|nil value the task's result: any Lua value a worker returns
---@return string|nil errorMessage
local function unpackTaskResult(result)
    local taskResult = Core.ManagedObject(result, libphx.TaskResult_Free)
    if taskResult == nil then
        return nil, nil, nil
    end
    -- a usize
    local taskId = tonumber(taskResult:taskId()) --[[@as integer]]
    local payload = taskResult:payload()
    if payload ~= nil then
        return taskId, PayloadConverter:payloadToValue(payload), nil
    end
    local err = taskResult:error()
    if err ~= nil then
        return taskId, nil, ffi.string(err)
    end
    -- worker function returned nil
    return taskId, nil, nil
end

-- The id the next script worker gets; set on first use, as the WorkerId
-- table may load after this file.
---@type integer|nil
local nextFreeWorkerId

-- A script worker's id: the one it has, else the next free one, which goes
-- into the WorkerId table by name.
---@param workerName string
---@return integer
local function workerIdFor(workerName)
    ---@type integer|nil
    local id = WorkerId[workerName]
    if id == nil then
        ---@type integer
        local fresh = nextFreeWorkerId or WorkerId.EngineWorkersCount
        WorkerId[workerName] = fresh
        nextFreeWorkerId = fresh + 1
        return fresh
    end
    return id
end

---@param _t TaskQueue
---@param mt FfiMetatable<TaskQueue>
function onDef_TaskQueue_t(_t, mt)
    ---@param workerName string
    ---@param scriptPath string
    ---@param instancesCount integer
    ---@return integer? workerId nil if the worker could not be started
    mt.__index.startWorker = function(self, workerName, scriptPath, instancesCount)
        local workerId = workerIdFor(workerName)
        if not libphx.TaskQueue_StartWorker(self, workerId, workerName, scriptPath, instancesCount) then
            Log.Warn("Cannot start worker '" .. tostring(workerName) .. "' (script: " .. tostring(scriptPath) ..
                "). See the log above for the reason.")
            return nil
        end
        return workerId
    end

    ---@param workerId integer|nil from startWorker
    ---@param data PayloadValue|nil the task's input: any value PayloadConverter can carry
    ---@return integer? taskId nil if the task could not be sent
    mt.__index.sendTask = function(self, workerId, data)
        if workerId == nil then
            Log.Warn("Cannot send task: worker id is nil (was the worker started successfully?)")
            return nil
        end
        local payload = PayloadConverter:valueToPayload(data, true)
        if payload == nil then
            Log.Warn("Cannot send task to worker " .. tostring(workerId) .. ": unsupported or nil task data")
            return nil
        end
        -- Call ffi.gc here to avoid double free issue. See conversation here:
        -- https://discord.com/channels/695088786702336000/1265576869856542760/1280255882038607972
        ---@type integer[]?
        local taskIdPtr = libphx.TaskQueue_SendTask(self, workerId, ffi.gc(payload --[[@as ffi.cdata*]], nil))
        if taskIdPtr == nil then
            Log.Warn("Cannot send task to worker " .. tostring(workerId))
            return nil
        end
        return tonumber(taskIdPtr[0]) --[[@as integer]] -- a usize
    end

    -- Non-blocking: returns nothing when no result is ready.
    ---@param workerId integer
    ---@return integer? taskId
    ---@return PayloadValue? value task result, or the error message string when the task failed (see errorMessage)
    ---@return string? errorMessage set when the worker function raised an error
    mt.__index.nextTaskResult = function(self, workerId)
        local taskId, value, err = unpackTaskResult(libphx.TaskQueue_NextTaskResult(self, workerId) --[[@as TaskResult|nil]])
        if err ~= nil then
            return taskId, err, err
        end
        return taskId, value, nil
    end

    -- Like nextTaskResult but waits up to timeoutMs for a result.
    ---@param workerId integer
    ---@param timeoutMs? integer
    ---@return integer? taskId
    ---@return PayloadValue? value task result, or the error message string when the task failed (see errorMessage)
    ---@return string? errorMessage set when the worker function raised an error
    mt.__index.waitTaskResult = function(self, workerId, timeoutMs)
        local taskId, value, err = unpackTaskResult(libphx.TaskQueue_WaitTaskResult(self, workerId, timeoutMs or 0) --[[@as TaskResult|nil]])
        if err ~= nil then
            return taskId, err, err
        end
        return taskId, value, nil
    end
end
