# Meridian Lua Workers

Lua Worker is based on the engine worker and allows to run Lua code in the new Lua state in a separate thread.

[TaskQueue](../../engine/lib/phx/script/meta/TaskQueue.lua)([ext](../../engine/lib/phx/script/ffi_ext/TaskQueue.lua)) object is used to create and manage workers. To send data between workers and main thread [Payload](../../engine/lib/phx/script/meta/Payload.lua) object is used.

Steps to create a new worker and run it:
1. Create a new worker function in a separate file, see [TestWorkerFunction](../../script/States/App/Tests/Workers/TestWorkerFunction.lua) for example.
   - Use `WorkerFunction.Create()` to create a worker function. As an input parameter it accepts a callback function with a single input parameter that can be either a simple type (integer, string, etc.) or **Payload**, and that returns an optional output of the same type (simple or **Payload**).
2. Create and run worker, see [WorkerTest](../../script/States/App/Tests/Workers/WorkerTest.lua) and [SaveGame](../../script/Shared/Save/SaveGame.lua) for examples.
   1. Create and start a worker with a new worker name and a path relative to the current working directory (checked by `TaskQueue::start_worker`):
        ```lua
        local workerId = TaskQueue:startWorker(
            "MyWorker",
            "script/States/App/Tests/Workers/TestWorkerFunction.lua",
            1
        )
        if workerId == nil then
            Log.Error("Failed to start worker")
            return
        end
        ```
        It is possible to run multiple instances of the worker for load balancing purposes.
        Creation of the worker adds a new element to the `WorkerId` table: `WorkerId.MyWorker`.
        `startWorker` returns `nil` if the script file does not exist or a worker with that ID is already running, so callers should always check for `nil`.
   2. To send a message to the worker use `TaskQueue:sendTask()`:
        ```lua
        local taskId = TaskQueue:sendTask(workerId, payload)
        if taskId == nil then
            Log.Warn("Failed to send task to worker")
        end
        ```
        `sendTask` returns `nil` on failure (for example, if `workerId` is `nil` or unknown, or if `payload` is `nil` or unsupported).
   3. To read a message from the worker without blocking, unpack all three return values from `TaskQueue:nextTaskResult()`:
        ```lua
        local taskId, payload, errorMessage = TaskQueue:nextTaskResult(workerId)
        if taskId ~= nil then
            if errorMessage ~= nil then
                Log.Error("Worker task %d failed: %s", taskId, errorMessage)
            else
                -- handle payload (may be nil if the worker function returned nil)
            end
        end
        ```
        Return value contract:
        - Empty queue: returns `(nil, nil, nil)`.
        - Worker function returned `nil`: returns `(taskId, nil, nil)`.
        - Worker function raised an error: returns `(taskId, err, err)`. Because the error string is also returned in the second slot (`payload`), callers must unpack all three values and check `taskId ~= nil` before checking `errorMessage ~= nil` so errors are not mistaken for normal payloads.

    In the main game loop, send messages to corresponding workers and then poll each frame with `nextTaskResult` for responses.

## Additional `TaskQueue` helpers

- **Blocking wait:** `local taskId, payload, errorMessage = TaskQueue:waitTaskResult(workerId, timeoutMs)` waits up to `timeoutMs` milliseconds for a finished task result and uses the same three-value return contract as `nextTaskResult`. If `timeoutMs` is omitted, it defaults to `0`. Avoid blocking the main loop with `waitTaskResult` except during explicit flushes or tests.
- **Stopping workers:**
  - `TaskQueue:stopWorker(workerId)` stops a single Lua worker and removes it from the queue (returns `true` on success, `false` otherwise).
  - `TaskQueue:stopAllWorkers()` stops all workers (including the built-in echo worker) and removes all Lua workers from the queue.
- **Queue depth inspection:**
  - `TaskQueue:tasksInWork(workerId)`: tasks sent to the worker whose results have not been retrieved yet.
  - `TaskQueue:tasksWaiting(workerId)`: tasks queued and waiting to be picked up by a worker instance.
  - `TaskQueue:tasksInProgress(workerId)`: tasks currently being executed by worker instances.
  - `TaskQueue:tasksReady(workerId)`: finished tasks whose results are ready to retrieve.

  Each queue-depth helper returns the count (as a LuaJIT `uint64`) or `nil` if `workerId` is unknown.
