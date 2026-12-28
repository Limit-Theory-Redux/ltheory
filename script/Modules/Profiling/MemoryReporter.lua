-- MemoryReporter — Lua-side memory analysis for the stats dashboard.
--
-- Counts the live objects of the ECS registry once per sample interval and pushes a per-category
-- object census (name, count, bytes) into the Rust MemoryReport store,
-- served live at /memory.json by the stats server. Sampling the ACTUAL
-- object counts (entities by class, rigid bodies, meshes, textures,
-- asteroid data arrays) shows what is growing over time — the leak
-- signature — instead of one opaque RSS number.
--
-- The registry knows how many components of a type there are; only the names of the entities and the
-- meshes of the render components are walked, a slice a frame, so a system of thousands of entities
-- has no long frame each second.
--
-- The Lua VM's own heap is reported via collectgarbage('count'); the rest
-- are counted objects with per-object byte estimates.

local Registry = require('Core.ECS.Registry')
local NameComponent = require('Modules.Core.Components.NameComponent')

local MemoryReporter = {}

local SAMPLE_INTERVAL = 1.0  -- seconds from the start of a census to the start of the next, at least
local FRAMES = 30            -- a census is spread over about this many frames
local LEAST = 200            -- and walks at least this many components in each

-- Rough per-object byte estimates (Lua tables + component payloads).
local BYTES = {
    entity       = 128,   -- Entity + component index entry
    rigidBody    = 256,   -- rapier RigidBody + collider (Rust-side)
    transform    = 64,
    render       = 96,    -- RenderComponent + mesh list
    mesh         = 4096,  -- GPU mesh + CPU vertex data (avg, varies)
    asteroidData = 64,    -- per-asteroid Lua struct {px,py,pz,scale,rotSeed}
    unknown      = 64,
}

local lastSample = 0
---@class MemoryCensus
---@field names Component[] The name components, as they are kept
---@field renders Component[] The render components, as they are kept
---@field nameAt integer How many names are walked; the render components' turn comes after them
---@field renderAt integer How many render components are
---@field slice integer How many a frame
---@field byClass table<string, integer>
---@field meshes integer
---@type MemoryCensus|nil The census that runs
local census = nil

-- What a component type counts as, by its class's name; false for one that isn't reported.
local kinds = {}
local function kindOf(componentType)
    local kind = kinds[componentType]
    if kind == nil then
        local name = tostring(componentType):lower()
        kind = name:find('rigidbody') and 'rigidBody' or name:find('render') and 'render'
            or name:find('transform') and 'transform' or false
        kinds[componentType] = kind
    end
    return kind
end

---The render components as they are kept, and how many there are.
---@return Component[], integer
local function rendersNow()
    local renders, count = Registry:arraysOf(require('Modules.Rendering.Components').Render)
    return renders, count
end

---@return MemoryCensus
local function begin()
    local names, named = Registry:arraysOf(NameComponent)
    local renders, drawn = rendersNow()
    return { names = names, renders = renders, nameAt = 0, renderAt = 0,
        slice = math.max(LEAST, math.ceil((named + drawn) / FRAMES)), byClass = {}, meshes = 0 }
end

---Walks the census's next slice.
---@param c MemoryCensus
---@return boolean done
local function step(c)
    local byClass, left = c.byClass, c.slice
    local names, named = Registry:arraysOf(NameComponent)
    local last = math.min(c.nameAt + left, named)
    for i = c.nameAt + 1, last do
        -- The first word of what the entity is called.
        local class = names[i]:getName():match('^(%w+)') or 'Entity'
        byClass[class] = (byClass[class] or 0) + 1
    end
    left = left - math.max(0, last - c.nameAt)
    c.nameAt = math.max(c.nameAt, last)
    if c.nameAt < named or left <= 0 then return false end
    local renders, drawn = rendersNow()
    last = math.min(c.renderAt + left, drawn)
    for i = c.renderAt + 1, last do
        local list = renders[i]:getMeshes()
        if list then c.meshes = c.meshes + #list end
    end
    c.renderAt = math.max(c.renderAt, last)
    return c.renderAt >= drawn
end

---Reports a census that is through into the Rust store.
---@param c MemoryCensus
local function report(c)
    local counts = { rigidBody = 0, render = 0, transform = 0 }
    for componentType in pairs(Registry.components) do
        local kind = kindOf(componentType)
        if kind then
            local _, count = Registry:arraysOf(componentType)
            counts[kind] = counts[kind] + count
        end
    end
    local _, named = Registry:arraysOf(NameComponent)
    local unnamed = Registry:getEntityCount() - named
    if unnamed > 0 then c.byClass.unnamed = (c.byClass.unnamed or 0) + unnamed end

    -- MemoryReport is the ffi_gen-generated binding (injected into the
    -- global namespace at Init, like Profiler). Static functions bind
    -- WITHOUT self - dot-call, not colon-call.
    MemoryReport.BeginFrame()

    -- Lua VM heap (KB -> bytes)
    local luaKb = collectgarbage('count')
    MemoryReport.Add('Lua heap (collectgarbage)', 1, math.floor(luaKb * 1024))

    -- Entity classes
    local totalEntities = 0
    for name, count in pairs(c.byClass) do
        totalEntities = totalEntities + count
        MemoryReport.Add('entities/' .. name, count, count * BYTES.entity)
    end
    MemoryReport.Add('entities total', totalEntities, totalEntities * BYTES.entity)

    -- Component-level counts
    MemoryReport.Add('components/RigidBody', counts.rigidBody, counts.rigidBody * BYTES.rigidBody)
    MemoryReport.Add('components/Render', counts.render, counts.render * BYTES.render)
    MemoryReport.Add('components/Transform', counts.transform, counts.transform * BYTES.transform)
    MemoryReport.Add('meshes', c.meshes, c.meshes * BYTES.mesh)
end

--- Walks the census that runs, or begins one, and reports it when it is through.
---@return boolean done
function MemoryReporter.sample()
    local c = census or begin()
    -- The registry was cleared since: another one has begun.
    if c.names ~= Registry:arraysOf(NameComponent) or c.renders ~= rendersNow() then c = begin() end
    -- (Kept again only once its slice went through: one that failed is not taken up again.)
    census = nil
    if not step(c) then
        census = c
        return false
    end
    report(c)
    return true
end

--- Per-frame hook: a census on a fixed interval, a slice of it a frame.
--- Uses wall-clock time (Engine:getTime) - sim dt can be 0 (paused/
--- frame-locked states) and must not stall the census.
---@param dt number|table (ignored; kept for call-site compatibility)
function MemoryReporter.update(dt)
    if not census then
        local now = Engine:getTime()
        if now - lastSample < SAMPLE_INTERVAL then return end
        lastSample = now
    end
    local ok, err = pcall(MemoryReporter.sample)
    if not ok then
        Log.Warn('MemoryReporter: sample failed: %s', tostring(err))
    end
end

return MemoryReporter
