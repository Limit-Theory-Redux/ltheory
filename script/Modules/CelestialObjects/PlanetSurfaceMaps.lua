--- The size of each drawn world's surface map (`gen/planet`): a full one (Texture Quality) takes 64 MB
--- and hundreds of milliseconds of GPU time at High, and most of a system's planets and moons are dots.
--- So a world gets a small map when it is made, and its full one while it is large on screen, drawn a few
--- rows a frame and swapped in when it is done; once it is well below that size again the full one goes.
---
--- Nothing but the drawing reads the map: a world's heights, climate and seas come from its look.
--- Design: doc/script/planets.md (The surface)
local CameraManager   = require("Modules.Cameras.Managers.CameraManager")
local FrameScheduler  = require("Shared.Tools.FrameScheduler")
local PlanetLook      = require("Modules.CelestialObjects.PlanetLook")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")
local PhysicsComponents = require("Modules.Physics.Components")

local PlanetSurfaceMaps = {}

-- Texels a side of a small map's faces. One lies across a pixel when the world's radius takes half as many.
local SMALL = 256
-- The world's radius on screen (pixels) from which it wants its full map, and below which it gives it back.
local FULL_PX, SMALL_PX = 90, 45
-- GPU seconds a frame a full map's rows may take in play, and in a load.
local PLAY_SECONDS, LOAD_SECONDS = 0.002, 0.025
-- Seconds a full map takes in play at most, whatever its rows are thought to cost: a player closes in on a world
-- within some seconds, and the first small map's time holds its shader's compile.
local PLAY_LONGEST = 3
---Worlds drawn: { entity, look, material, full, small, large, cost }, `cost` the GPU's seconds a texel.
---@type table[]
local worlds = {}
---The full map being drawn: { world, job, opts }.
local running
local subscribed = false

---Gives a new world its small map (its full one when Texture Quality is no larger).
---@param entity Entity
---@param material Material its `PlanetSurface` instance
---@param look PlanetLookValues
function PlanetSurfaceMaps.start(entity, material, look)
    local full = PlanetLook.mapSize()
    local clock = TimeStamp.Now()
    local size = math.min(SMALL, full)
    local small, rowSeconds = PlanetLook.bake(look, size)
    -- (Baked at once, it was waited for.)
    rowSeconds = rowSeconds or clock:getElapsed() / (6 * size)
    material:setTexture("surface", small)
    if full <= size then return end
    worlds[#worlds + 1] = { entity = entity, look = look, material = material, full = full, small = small,
        cost = rowSeconds / size }
    if not subscribed then
        EventBus:subscribe(Event.PreRender, PlanetSurfaceMaps, PlanetSurfaceMaps.update)
        subscribed = true
    end
end

---A world's radius on screen from `eye` (pixels).
---@param world table
---@param eye Position
---@param pxPerRadian number
---@return number
local function sizeOf(world, eye, pxPerRadian)
    local rbc = world.entity:get(PhysicsComponents.RigidBody)
    local rb = rbc and rbc:getRigidBody()
    if not rb then return 0 end
    local pos, r = rb:getPos(), rb:getScale()
    local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    return dist > r and math.asin(r / dist) * pxPerRadian or math.huge
end

---Goes through the worlds as seen from `eye`: forgets those gone, gives back full maps no longer wanted.
---@param eye Position
---@return table|nil next The largest world that wants a full map and has none
local function survey(eye)
    local fov = CameraManager:getFov() * math.pi / 180
    local pxPerRadian = Window:height() * 0.5 / math.tan(fov * 0.5)
    local next, nextPx
    for i = #worlds, 1, -1 do
        local world = worlds[i]
        if not world.entity:isValid() then
            table.remove(worlds, i)
            if running and running.world == world then running = nil end
        else
            local px = sizeOf(world, eye, pxPerRadian)
            local kept = world.large or (running and running.world == world)
            if px > (kept and SMALL_PX or FULL_PX) then
                if not world.large and (not nextPx or px > nextPx) then next, nextPx = world, px end
            elseif world.large then
                world.large = nil
                PlanetMaterials.surface(world.material, world.small)
            elseif kept then
                running = nil
            end
        end
    end
    return next
end

---Begins a world's full map.
local function begin(world)
    local job, opts = PlanetLook.bakeJob(world.look, world.full)
    running = { world = world, job = job, opts = opts }
end

---Swaps the finished map in.
local function finish()
    local world = running.world
    world.large = TexGen.FinishCubeJob(running.job, running.opts)
    PlanetMaterials.surface(world.material, world.large)
    running = nil
end

---Once a frame: the full map being drawn gets its next rows, without waiting for them; how many comes from
---what the world's small map took, and from how long the full one may take (`PLAY_LONGEST`).
function PlanetSurfaceMaps:update()
    if #worlds == 0 then return end
    local next = survey(CameraManager:getEye())
    if not running and next then begin(next) end
    if not running then return end
    local world = running.world
    local now = Engine:getTime()
    running.rows = (running.rows or 0) + 6 * world.full * (now - (running.at or now)) / PLAY_LONGEST
    running.at = now
    local due = math.floor(running.rows)
    running.rows = running.rows - due
    local rows = math.max(1, due, math.floor(PLAY_SECONDS / math.max(world.cost * world.full, 1e-9)))
    if running.job:drawRows(Renderer, rows) then finish() end
end

---Draws, now, the full maps the view from `eye` wants: a start's, before the player sees it. In a task it
---does so over frames (`FrameScheduler`).
---@param eye Position
function PlanetSurfaceMaps.settle(eye)
    local world = survey(eye)
    while world do
        if not running or running.world ~= world then begin(world) end
        while running and not running.job:step(Renderer, LOAD_SECONDS) do
            if FrameScheduler:inTask() then FrameScheduler:nextFrame() end
        end
        if running then finish() end
        world = survey(eye)
    end
end

---The full maps held and whether one is being drawn (for tests).
---@return integer held
---@return boolean busy
function PlanetSurfaceMaps.state()
    local held = 0
    for _, world in ipairs(worlds) do held = held + (world.large and 1 or 0) end
    return held, running ~= nil
end

return PlanetSurfaceMaps
