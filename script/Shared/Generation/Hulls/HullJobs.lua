-- Hulls made on worker threads (`HullWorker.lua`): `request` sends a generator's task and returns at
-- once, `wait` hands back the hull when it has come; inside a `FrameScheduler` task the frames go on
-- while it waits, outside one it blocks. The mesh crosses as a file of its bytes in the user's files
-- (`hulls/`), read back and removed here. A task that fails is made here, on the main thread; so is
-- every task once the workers have not answered one for `TIMEOUT_S` (they are taken for broken).

local FrameScheduler = require("Shared.Tools.FrameScheduler")

local WORKER_NAME   = "HullWorker"
local WORKER_SCRIPT = "script/Shared/Generation/Hulls/HullWorker.lua"
local WORKER_COUNT  = 2
-- Seconds a hull may take on a worker before the workers are taken for broken.
local TIMEOUT_S     = 20

---@class HullJobs
local HullJobs = {}

local workerId = nil
local broken = false
local folder = nil
local nextFile = 0
---Tasks sent and not yet taken, by task id: { request, result?, err? }.
---@type table<integer, table>
local pending = {}

---Starts the workers once. The engine stops them at shutdown.
local function worker()
    if not workerId then
        workerId = TaskQueue:startWorker(WORKER_NAME, WORKER_SCRIPT, WORKER_COUNT)
        assert(workerId, "HullJobs: the hull workers did not start")
    end
    return workerId
end

---Where meshes cross, made once.
local function scratch()
    if not folder then
        folder = (Config.paths and Config.paths.files or './') .. 'hulls/'
        Directory.Create(folder)
    end
    nextFile = nextFile + 1
    return folder .. string.format("hull-%d.bin", nextFile)
end

---Takes every result that has come.
local function collect()
    while true do
        local taskId, value, err = TaskQueue:nextTaskResult(worker())
        if not taskId then return end
        local job = pending[taskId]
        if job then
            if err then job.err = err else job.result = value or {} end
        end
    end
end

---@param flat number[]|nil
---@return table[]
local function points(flat)
    local out = {}
    for i = 1, flat and #flat or 0, 3 do out[#out + 1] = { x = flat[i], y = flat[i + 1], z = flat[i + 2] } end
    return out
end

---Sends the generator `id`'s hull for `seed` and `params` to be made. Not blocking.
---@param id string
---@param seed integer
---@param params table|nil Plain values (numbers, strings, booleans, tables of them)
---@return integer job To `wait` on
function HullJobs.request(id, seed, params)
    if broken then
        nextFile = nextFile + 1
        pending[-nextFile] = { request = { id = id, seed = seed, params = params }, err = "the workers are broken" }
        return -nextFile
    end
    local request = { id = id, seed = seed, params = params, path = scratch() }
    local taskId = TaskQueue:sendTask(worker(), request)
    assert(taskId, "HullJobs: the hull request was not sent")
    pending[taskId] = { request = request, sentAt = TimeStamp.Now() }
    return taskId
end

---Whether the job's hull has come (or failed), so `wait` would not wait.
---@param job integer
---@return boolean
function HullJobs.ready(job)
    collect()
    local j = pending[job]
    return j == nil or j.result ~= nil or j.err ~= nil
end

---The hull of `job` (`request`), as `HullGenerators:generate` gives it: { mesh, generator, mouth,
---slots, sockets }. Waits for it: frame by frame inside a task, blocking outside one.
---@param job integer
---@return table
function HullJobs.wait(job)
    local j = assert(pending[job], "HullJobs: no such job")
    while not (j.result or j.err) do
        if j.sentAt and j.sentAt:getElapsed() > TIMEOUT_S then
            broken = true
            j.err = string.format("no answer in %d s; the workers are taken for broken", TIMEOUT_S)
            break
        end
        if FrameScheduler:inTask() then
            FrameScheduler:nextFrame()
            collect()
        else
            local taskId, value, err = TaskQueue:waitTaskResult(worker(), 50)
            local other = taskId and pending[taskId]
            if other then
                if err then other.err = err else other.result = value or {} end
            end
        end
    end
    pending[job] = nil
    local request = j.request
    if j.err then
        Log.Warn("HullJobs: %s (seed %s) failed on the worker, made here: %s", request.id, tostring(request.seed),
            tostring(j.err))
        if request.path then os.remove(request.path) end
        return require("Modules.Constructs.Managers.Generators.HullGenerators"):generate(request.id, request.seed,
            request.params)
    end
    local bytes = Bytes.Load(request.path)
    local mesh = Mesh.FromBytes(bytes)
    os.remove(request.path)
    local r = j.result
    return { mesh = mesh, generator = r.generator, mouth = r.mouth, slots = points(r.slots), sockets = {} }
end

return HullJobs
