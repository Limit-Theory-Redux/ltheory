--- A drawn world's climate map (`ClimateMap`) for its surface's shading: its heights read back from the
--- GPU (`PlanetHeight`), its cells' land and heights found a face a frame, its seasons, winds and rain
--- solved on a worker (`ClimateWorker.lua`), then its temperatures and rain given to its material
--- (`PlanetSurface`'s `climate`, `PlanetMaterials.climate`; the winds' cube stays with its climate).
--- Until they come, and for a world without a map, its material shades it without one.
---
--- A world has a map when it has a climate (`CelestialComponents.Climate`: a planet with a surface) and
--- a terrain; a tidally locked world's waits until its drawing faces its star the way its map does. Its
--- cubes are kept with its climate, so drawing it again reuses them.
--- Design: doc/script/climate.md
local ClimateMap = require("Modules.CelestialObjects.ClimateMap")
local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")

local PlanetClimate = {}

local WORKER_NAME   = "ClimateWorker"
local WORKER_SCRIPT = "script/Modules/CelestialObjects/ClimateWorker.lua"
local WORKER_COUNT  = 1

local workerId, folder
local nextFile = 0
local subscribed = false
---Worlds whose maps are under way: { entity, climate, material, look, reads, faces, land, elevation,
---task, path }.
---@type table[]
local jobs = {}
---Jobs sent to the worker, by task id.
---@type table<integer, table>
local sent = {}

local function worker()
    if not workerId then
        workerId = TaskQueue:startWorker(WORKER_NAME, WORKER_SCRIPT, WORKER_COUNT)
        assert(workerId, "PlanetClimate: the climate worker did not start")
    end
    return workerId
end

---Where a map's texels cross from the worker, a file each.
local function scratch()
    if not folder then
        folder = (Config.paths and Config.paths.files or './') .. 'climate/'
        Directory.Create(folder)
    end
    nextFile = nextFile + 1
    return folder .. string.format("climate-%d.bin", nextFile)
end

---Gives a world's material its cubes.
local function give(material, climate, look)
    local cubes = climate.cubes
    PlanetMaterials.climate(material, cubes.climate,
        ClimateMap.relief(look, climate:getInputs().radius))
end

---Starts a drawn world's map, or gives its material the cubes it has: nothing for a world without one.
---@param entity Entity
---@param material Material its `PlanetSurface` instance
---@param look PlanetLookValues
function PlanetClimate.start(entity, material, look)
    local climate = entity:get(require("Modules.CelestialObjects.Components").Climate)
    if not climate or look.style ~= PlanetLook.Styles.Terrain or climate:getSummary().locked then return end
    if climate.cubes then
        give(material, climate, look)
        return
    end
    for _, job in ipairs(jobs) do
        if job.climate == climate then
            job.material = material
            return
        end
    end
    local request = ClimateMap.request(look, climate:getInputs(), climate:getSummary())
    jobs[#jobs + 1] = {
        entity = entity, climate = climate, material = material, look = look, reads = request.reads,
        n = request.n, faces = 0, land = {}, elevation = {},
    }
    if not subscribed then
        EventBus:subscribe(Event.PreRender, PlanetClimate, PlanetClimate.update)
        subscribed = true
    end
end

---Advances a job by a step: its reads, a face's land, or its task's sending. True once it is sent.
local function advance(job)
    local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")
    local face = job.faces + 1
    local read = job.reads[face]
    local heights = PlanetHeight.poll(read)
    if heights == false then
        Log.Warn("PlanetClimate: a world's heights could not be read; it is shaded without a climate map")
        job.dropped = true
        return true
    end
    if not heights then return false end
    local radius = job.climate:getInputs().radius
    ClimateMap.landFace(job.look, heights.heights, face, job.n, radius, job.land, job.elevation)
    job.faces = face
    job.reads[face] = nil
    if face < 6 then return false end
    job.path = scratch()
    local taskId = TaskQueue:sendTask(worker(), {
        inputs = job.climate:getInputs(), summary = job.climate:getSummary(), land = job.land,
        elevation = job.elevation, n = job.n, path = job.path,
    })
    sent[taskId] = job
    return true
end

---Takes a map that has come: its cubes kept with its climate and given to its material.
local function take(job, value)
    local ffi = require("ffi")
    local file = io.open(job.path, "rb")
    local data = file and file:read("a")
    if file then file:close() end
    os.remove(job.path)
    if not data or type(value) ~= "table" or #data ~= value.bytes then
        Log.Warn("PlanetClimate: a world's climate map did not come; it is shaded without one")
        return
    end
    local bytes = ffi.new("uint8_t[?]", #data)
    ffi.copy(bytes, data, #data)
    local climate, wind = ClimateMap.cubes(bytes, job.n)
    job.climate.cubes = { climate = climate, wind = wind }
    give(job.material, job.climate, job.look)
end

---Once a frame: a step of each job until one has found a face's land (a face a frame), and the maps
---that have come.
function PlanetClimate:update()
    local faceDone = false
    for i = #jobs, 1, -1 do
        local job = jobs[i]
        if not faceDone then
            local before = job.faces
            if advance(job) then table.remove(jobs, i) end
            faceDone = faceDone or job.faces > before
        end
    end
    if not workerId then return end
    while true do
        local taskId, value, err = TaskQueue:nextTaskResult(workerId)
        if not taskId then break end
        local job = sent[taskId]
        sent[taskId] = nil
        if job then
            if err then
                Log.Warn("PlanetClimate: a world's climate map failed: %s", tostring(err))
                os.remove(job.path)
            else
                take(job, value)
            end
        end
    end
end

---Whether any world's map is still under way.
---@return boolean
function PlanetClimate.busy()
    return #jobs > 0 or next(sent) ~= nil
end

return PlanetClimate
