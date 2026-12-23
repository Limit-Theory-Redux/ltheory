local SpaceStationEntity = require('Modules.Constructs.Entities.SpaceStationEntity')
local Physics = require("Modules.Physics.Components")
local Repro = require("Shared.Tools.Repro")

-- Model Generator
local StationModels = require('Shared.Gen.Models.StationModels')

---@class (exact) StationGenerator
---@overload fun(): StationGenerator
local StationGenerator = Class("StationGenerator", function()
    -- Station generator initialization
end)

-- Variant mesh cache keyed by (archetype, variant).
-- Reusing the same Mesh object per variant also hits Rust's physics ShapeCache
-- inside RigidBody.CreateConvexDecompositionFromMesh, speeding up system loads
-- and jumps while preserving 3 distinct silhouettes per station archetype.
local STATION_MESH_VARIANTS = 3
---@type table<string, { mesh: Mesh, meshes: MeshWithMaterial[], archetype: string, parts?: { meshes: MeshWithMaterial[], pivot: Vec3f, axis: Vec3f, sign?: number, phase?: number, rate?: number }[] }>
local stationMeshCache = {}

---Generate station model bundle
---@param seed GameSeed
---@param config StationGenConfig|nil
---@return { mesh: Mesh, meshes: MeshWithMaterial[], archetype: string, parts?: { meshes: MeshWithMaterial[], pivot: Vec3f, axis: Vec3f, sign?: number, phase?: number, rate?: number }[] }
local function generateStationModel(seed, config)
    config = config or {}
    ---@type string|nil
    local cacheKey
    local effectiveSeed = seed
    if not config.material and not config.paintColor then
        local variant = math.abs(math.floor(tonumber(seed) or 0)) % STATION_MESH_VARIANTS
        cacheKey = string.format("%s|%d", tostring(config.archetype or "default"), variant)
        local cached = stationMeshCache[cacheKey]
        if cached then
            return cached
        end
        effectiveSeed = variant * 104729 + 31
    end

    Log.Debug("@@@ StationGenerator:(create) - seed = %s", effectiveSeed)

    Profiler.Begin('Gen.Station')
    local result = StationModels.generate(effectiveSeed, config)
    Profiler.End()

    if cacheKey and result then
        stationMeshCache[cacheKey] = result
    end
    return result
end

---@class (exact) StationGenConfig
---@field archetype string|nil "tradeHub"|"refinery"|"shipyard"|"outpost"|"hideout"
---@field material MaterialInstance|nil
---@field paintColor number[]|Color|nil
---@field position Position|nil
---@field scale number|nil
---@field rotation Quat|nil
---@field isKinematic boolean|nil

---Create a Station with automatic mesh generation
---@param seed GameSeed
---@param config StationGenConfig|nil Configuration {archetype, material, position, scale, rotation, isKinematic}
---@param stats StationStats|nil
---@return Entity
function StationGenerator:createStation(seed, config, stats)
    config = config or {}

    -- Generate multi-mesh station model (metallic structure + emissive bays/beacons)
    local model = generateStationModel(seed, config)
    local mesh = model.mesh
    local meshes = model.meshes

    -- Create entity
    local entity = SpaceStationEntity(seed, meshes, stats)
    entity.stationArchetype = model.archetype

    -- Setup physics if configured
    if config.position or config.scale or config.rotation or config.isKinematic ~= nil then
        local rbCmp = entity:get(Physics.RigidBody)
        if rbCmp then
            local rb = Repro.during(
                string.format("station physics: %s, seed %s", tostring(model.archetype), tostring(seed)),
                function() return RigidBody.CreateConvexDecompositionFromMesh(mesh) end)

            if config.isKinematic ~= nil then
                rb:setKinematic(config.isKinematic)
            else
                -- Stations are typically kinematic (stationary)
                rb:setKinematic(true)
            end

            if config.position then
                rb:setPos(config.position)
            end

            if config.scale then
                rb:setScale(config.scale)
            end

            if config.rotation then
                rb:setRot(config.rotation)
            end

            rbCmp:setRigidBody(rb)
        end
    end

    -- Spawn any animated station parts (spinning habitat rings, rotating radar dishes)
    -- and ensure the motion + ambient logistics drone systems are active.
    if model.parts and #model.parts > 0 then
        local StationPartEntity = require("Modules.Constructs.Entities.StationPartEntity")
        for _, part in ipairs(model.parts) do
            StationPartEntity(entity, part.meshes, part)
        end
    end
    require("Modules.Constructs.Systems.StationMotionSystem"):init()
    require("Modules.Constructs.Systems.StationDroneSystem"):init()

    return entity
end

---Create multiple stations in a cluster
---@param baseSeed integer
---@param count integer
---@param config StationGenConfig|nil
---@return Entity[]
function StationGenerator:createCluster(baseSeed, count, config)
    config = config or {}
    local stations = {}
    local rng = RNG.Create(baseSeed)

    for i = 1, count do
        local seed = baseSeed + i
        local stationConfig = {
            material = config.material,
            isKinematic = config.isKinematic
        }

        -- Generate positions in a cluster if base position provided
        if config.position then
            local offset = Vec3f(
                rng:getUniformRange(-100, 100),
                rng:getUniformRange(-100, 100),
                rng:getUniformRange(-100, 100)
            )
            stationConfig.position = config.position + offset
        end

        -- Vary scale slightly
        if config.scale then
            local scaleVariation = rng:getUniformRange(0.8, 1.2)
            if type(config.scale) == "number" then
                stationConfig.scale = config.scale * scaleVariation
            else
                stationConfig.scale = config.scale * scaleVariation
            end
        end

        -- Random rotation
        stationConfig.rotation = Quat.FromAxisAngle(
            Vec3f(rng:getUniform(), rng:getUniform(), rng:getUniform()):normalize(),
            rng:getUniformRange(0, math.pi * 2)
        )

        table.insert(stations, self:createStation(seed, stationConfig))
    end

    return stations
end

return StationGenerator()
