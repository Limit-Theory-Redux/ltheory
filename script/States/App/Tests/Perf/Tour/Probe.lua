-- What the benchmark tour measures of the game at a moment: its memory (the process's, the Lua
-- heap's, the entities, the renderer's resources), the world's state (ships, stations, wrecks,
-- debris, rocks) and a checksum of the bodies' state, which two runs of a deterministic tour share.
local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CoreComponents      = require("Modules.Core.Components")
local SpawnerSystem       = require("Modules.Spawning.Systems.SpawnerSystem")
local WreckSystem         = require("Modules.Salvage.Systems.WreckSystem")
local DebrisFieldSystem   = require("Modules.Salvage.Systems.DebrisFieldSystem")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local Presence            = require("Modules.Presence")

local Probe = {}

local MB = 1024 * 1024

---@return integer
local function entityCount()
    local n = 0
    for _ in pairs(Registry.entities) do n = n + 1 end
    return n
end

---The memory in use, after a full collection: the heap's live objects, not the garbage waiting for
---the collector's next steps. The collection takes a long frame; the tour makes it between legs.
---@return table
function Probe.memory()
    collectgarbage("collect")
    -- The second pass runs the finalizers the first one queued (and frees what they held).
    collectgarbage("collect")
    -- A full collection starts the collector again; the application steps it by hand (`Application`).
    GC.Stop()
    -- The renderer counts textures' bytes where it can; the most a u64 holds where it can't.
    local textureBytes = tonumber(Renderer:statsTextureBytes())
    return {
        processMb = tonumber(ProcessMemory.ResidentBytes()) / MB,
        peakMb = tonumber(ProcessMemory.PeakResidentBytes()) / MB,
        heapMb = collectgarbage("count") / 1024,
        entities = entityCount(),
        textures = tonumber(Renderer:statsTextures()),
        textureMb = textureBytes < 2 ^ 60 and textureBytes / MB or nil,
        meshes = tonumber(Renderer:statsMeshes()),
        pipelines = tonumber(Renderer:statsPipelines()),
        bindGroups = tonumber(Renderer:statsBindGroups()),
    }
end

---What the world holds: the spawner's ships (and how many of them are virtual), stations, wrecks,
---debris fields and their pieces, asteroids spawned as bodies, and the star system it is.
---@param game table The game state
---@return table
function Probe.world(game)
    local pieces, _, fields = DebrisFieldSystem:stats()
    return {
        system = game.galaxySystem,
        ships = #SpawnerSystem:getAgents(),
        virtual = Presence.DormantShips:count(),
        stations = #SpawnerSystem:getStations(),
        wrecks = #WreckSystem:getWrecks(),
        debrisFields = fields,
        debrisPieces = pieces,
        rocks = #AsteroidFieldSystem:getSpawnedEntities(),
    }
end

-- The checksum's numbers in fixed point: hundredths of a game unit (a metre), within the 2^51 that
-- `bit.tobit` takes exactly for a star system's distances.
local SCALE = 100
local FNV_OFFSET = bit.tobit(2166136261)

---Mixes a number into a 32-bit hash, FNV-1a style: the multiply by FNV's prime (2^24 + 403) is
---split so that no product passes 2^53, where a double would round it.
---@param h integer
---@param v number
---@return integer
local function mix(h, v)
    h = bit.bxor(h, bit.tobit(math.floor(v * SCALE + 0.5)))
    return bit.tobit(bit.lshift(h, 24) + h * 403)
end

---A checksum of every body's place and every hull's health, and how many bodies there are. Each
---body's hash is summed, so the order bodies are listed in, and their ids, don't count: two runs
---that put the same things in the same places get the same checksum.
---@return integer sum, integer bodies
function Probe.checksum()
    local sum, bodies = 0, 0
    for entity, rbc in Registry:view(PhysicsComponents.RigidBody) do
        local body = rbc:getRigidBody()
        if body then
            local p = body:getPos()
            local h = mix(mix(mix(FNV_OFFSET, p.x), p.y), p.z)
            local health = entity:get(CoreComponents.Health)
            if health then h = mix(h, health:getCurrentHealth()) end
            sum = bit.tobit(sum + h)
            bodies = bodies + 1
        end
    end
    return sum, bodies
end

return Probe
