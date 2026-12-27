-- Hulls made on worker threads (`HullWorker.lua`): `request` sends a generator's task and returns at once, `wait`
-- hands back the hull when it has come; inside a `FrameScheduler` task the frames go on while it waits, outside one
-- it blocks. `generate` is both at once for whoever builds in a task, `cut` a hull cut into the pieces it breaks
-- into (`HullCutter`), `fit` an asteroid base's fittings. Meshes cross as files of their bytes in the user's files
-- (`hulls/`), read back and removed here (`HullTransfer`). A task that fails is made here, on the main thread; so
-- is every task while the workers are taken for broken: when a `wait` has looked for `TIMEOUT_S` with no answer
-- coming from any of them. They are given a hull again after `RETRY_S`, twice as long each further time they
-- answer nothing, and any answer shows they work.

local FrameScheduler = require("Shared.Tools.FrameScheduler")
local HullTransfer = require("Shared.Generation.Hulls.HullTransfer")

local WORKER_NAME   = "HullWorker"
local WORKER_SCRIPT = "script/Shared/Generation/Hulls/HullWorker.lua"
-- (A loading system asks for all its hulls at once; the main and the render thread need cores of their own.)
local WORKER_COUNT  = 3
-- Seconds a `wait` looks, with no worker answering, before they are taken for broken. Time the main thread was
-- busy before it looks doesn't count.
local TIMEOUT_S     = 20
-- Seconds until workers taken for broken are first given a hull again.
local RETRY_S       = 60
-- Seconds after which a mesh file left in the folder is removed.
local STALE_S       = 3600

---@class HullJobs
local HullJobs = {
    -- How many tasks failed on the workers, and were made here.
    failures = 0,
}

local workerId = nil
-- When the workers were taken for broken (nil: they are not), and how long until they are tried again.
local brokenAt, retryS = nil, RETRY_S
local folder = nil
-- Tells this process's mesh files from another's in the shared folder.
local tag = nil
local nextFile = 0
---Tasks sent and not yet taken, by task id: { request, result?, err? }.
---@type table<integer, table>
local pending = {}
-- When a worker last answered.
local answeredAt = nil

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
        tag = string.format("%x-%x", os.time(), RNG.FromTime():getInt(0, 0xFFFFFF))
        for name in lfs.dir(folder) do
            local at = name:match("^hull%-") and lfs.attributes(folder .. name, "modification")
            if at and os.time() - at > STALE_S then os.remove(folder .. name) end
        end
    end
    nextFile = nextFile + 1
    return folder .. string.format("hull-%s-%d.bin", tag, nextFile)
end

---Keeps a result that has come.
local function take(taskId, value, err)
    answeredAt = TimeStamp.Now()
    brokenAt, retryS = nil, RETRY_S
    local job = pending[taskId]
    if not job then return end
    if err then job.err = err else job.result = value or {} end
end

---Takes every result that has come.
local function collect()
    while true do
        local taskId, value, err = TaskQueue:nextTaskResult(worker())
        if not taskId then return end
        take(taskId, value, err)
    end
end

---`params` as they cross: what their metatables fall back on in them.
local function whole(params)
    if type(params) ~= "table" then return params end
    local out, meta = {}, getmetatable(params)
    for key, v in pairs(meta and type(meta.__index) == "table" and whole(meta.__index) or {}) do out[key] = v end
    for key, v in pairs(params) do out[key] = whole(v) end
    return out
end

---@param request table What a worker is asked for (`HullWorker`)
---@param here fun(): any The same made on this thread
---@return integer job
local function send(request, here)
    if brokenAt then
        -- An answer that came after all puts them back to work.
        collect()
        if brokenAt and brokenAt:getElapsed() < retryS then
            nextFile = nextFile + 1
            pending[-nextFile] = { request = request, here = here, err = "the workers are broken" }
            return -nextFile
        end
        if brokenAt then brokenAt, retryS = nil, retryS * 2 end
    end
    local taskId = TaskQueue:sendTask(worker(), request)
    assert(taskId, "HullJobs: the hull request was not sent")
    pending[taskId] = { request = request, here = here }
    return taskId
end

---Sends the generator `id`'s hull for `seed` and `params` to be made. Not blocking.
---@param id string
---@param seed integer
---@param params table|nil Plain values (numbers, strings, booleans, tables of them)
---@return integer job To `wait` on
function HullJobs.request(id, seed, params)
    return send({ id = id, seed = seed, params = HullTransfer.pack(whole(params or {}), ""), path = scratch() },
        function()
            return require("Modules.Constructs.Managers.Generators.HullGenerators"):generate(id, seed, params)
        end)
end

---Whether the job's hull has come (or failed), so `wait` would not wait.
---@param job integer
---@return boolean
function HullJobs.ready(job)
    collect()
    local j = pending[job]
    return j == nil or j.result ~= nil or j.err ~= nil
end

---Removes what a failed task left behind: the files it was sent and wrote.
local function clear(path)
    os.remove(path)
    local i = 1
    while os.remove(string.format("%s.%d", path, i)) do i = i + 1 end
end

---What `job` made: a hull (`request`), as `HullGenerators:generate` gives it. Waits for it: frame by frame inside a
---task, blocking outside one.
---@param job integer
---@return table
function HullJobs.wait(job)
    local j = assert(pending[job], "HullJobs: no such job")
    -- An answer that is there is taken, however long ago the hull was asked for.
    collect()
    local since = TimeStamp.Now()
    while not (j.result or j.err) do
        local quiet = since:getElapsed()
        if answeredAt then quiet = math.min(quiet, answeredAt:getElapsed()) end
        if brokenAt or quiet > TIMEOUT_S then
            brokenAt = brokenAt or TimeStamp.Now()
            j.err = string.format("no answer in %d s; the workers are taken for broken", TIMEOUT_S)
            break
        end
        if FrameScheduler:inTask() then
            FrameScheduler:nextFrame()
            collect()
        else
            local taskId, value, err = TaskQueue:waitTaskResult(worker(), 50)
            if taskId then take(taskId, value, err) end
        end
    end
    pending[job] = nil
    if j.err then
        HullJobs.failures = HullJobs.failures + 1
        local what = j.request.id or j.request.fit and "a base" or "a cut"
        Log.Warn("HullJobs: %s (seed %s) failed on the worker, made here: %s", what,
            tostring(j.request.seed), tostring(j.err))
        clear(j.request.path)
        return j.here()
    end
    return HullTransfer.unpack(j.result.made)
end

---The generator `id`'s hull, as `HullGenerators:generate` gives it: made on a worker if the generator can be
---(`onWorker`), while the frames go on in a task, waited for outside one; here otherwise. A hull leaves a hundred
---megabytes of tables behind: a worker drops them before its next, where here they would lie in the game's own heap,
---which a scene built in one go (outside a task) collects nothing of until it stands.
---@param id string
---@param seed integer
---@param params table|nil
---@return table
function HullJobs.generate(id, seed, params)
    local HullGenerators = require("Modules.Constructs.Managers.Generators.HullGenerators")
    local generator = HullGenerators:get(id)
    if not (generator and generator.onWorker) then
        return HullGenerators:generate(id, seed, params)
    end
    return HullJobs.wait(HullJobs.request(id, seed, params))
end

---What a worker makes of `mesh` for `request`, waited for.
local function sendMesh(mesh, request, here)
    request.path = scratch()
    mesh:save(request.path)
    return HullJobs.wait(send(request, here))
end

---The pieces `mesh` breaks into (`HullCutter.cut`, which keeps them): in a task cut on a worker while the frames go on.
---@param mesh Mesh
---@param count integer
---@param seed integer
---@return HullPiece[]
function HullJobs.cut(mesh, count, seed)
    local HullCutter = require("Shared.Generation.Hulls.HullCutter")
    if HullCutter.made(mesh, count, seed) or not FrameScheduler:inTask() then
        return HullCutter.cut(mesh, count, seed)
    end
    local pieces = sendMesh(mesh, { cut = count, seed = seed }, function() return HullCutter.cut(mesh, count, seed) end)
    return HullCutter.keep(mesh, count, seed, pieces)
end

---An asteroid base's fittings on its rock (`AsteroidBaseGenerator:fit`): in a task made on a worker while the frames
---go on, at once, here, otherwise.
---@param rock Mesh The level its modules are placed on
---@param base AsteroidBase What is drawn of it so far, plain values
---@param here fun(): any The same made on this thread
---@return any made As `here` gives it
function HullJobs.fit(rock, base, here)
    if not FrameScheduler:inTask() then return here() end
    return sendMesh(rock, { fit = HullTransfer.pack(base, ""), seed = base.seed }, here)
end

return HullJobs
