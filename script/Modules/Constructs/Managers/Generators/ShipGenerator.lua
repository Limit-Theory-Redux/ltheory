---Dispatches ship mesh/entity creation by Enums.ShipType.
---Fighter and Basic use ShipModels directly. Capital uses
---CapitalHullGenerator when config.generation.id is LayeredCapital and
---ShipModels directly otherwise. Every path returns a ShipEntity with
---ShipData (generated mesh + mount sockets) and, when placement config is
---given, a rigid body positioned/scaled accordingly.
local ShipEntity = require('Modules.Constructs.Entities.SpaceshipEntity')
local ShipComponents = require("Modules.Constructs.Components")
local Physics = require("Modules.Physics.Components")
local Repro = require("Shared.Tools.Repro")

-- Generator Imports
local CapitalHullGenerator = require("Modules.Constructs.Managers.Generators.CapitalHullGenerator")
local ShipModels = require("Shared.Gen.Models.ShipModels")

local Materials = require("Shared.Registries.Materials")

---@class ShipGenerator
---@overload fun(): ShipGenerator
---@class ShipGenerator
---@field meshVariants integer how many cached meshes each kind of ship has
local ShipGenerator = Class("ShipGenerator", function()
    -- hello world
end)

-- Variant mesh cache keyed by (shipType, archetype, faction, hull, variant);
-- a layered capital hull by its recipe's `variantKey` and variant (the NPC
-- gunships: GunshipRecipe), none without one.
-- Reusing the same Mesh object per variant also hits Rust's physics ShapeCache
-- inside RigidBody.CreateConvexDecompositionFromMesh, eliminating 10-100+ ms
-- mid-flight spawn hitches while preserving 6 distinct silhouettes per hull class.
local SHIP_MESH_VARIANTS = 6
---@type table<string, GeneratedShipGeometry>
local shipMeshCache = {}
ShipGenerator.meshVariants = SHIP_MESH_VARIANTS

---@class ShipGenConfig: FighterGenConfig
---@field archetype? string
---@field role? string
---@field faction? string
---@field generation? CapitalHullRecipe

---Generate mesh/model bundle based on ship type
---@param seed GameSeed
---@param shipType ShipType
---@param hull integer|nil hull variant: picks among the type's cached meshes
---@param config ShipGenConfig|FighterGenConfig|nil
---@return GeneratedShipGeometry
local function generateShipMesh(seed, shipType, hull, config)
    config = config or {}

    local isLayeredCapital = shipType == Enums.ShipType.Capital
        and config.generation and config.generation.id == Enums.ShipGeneration.LayeredCapital

    ---@type string|nil
    local cacheKey
    local effectiveSeed = seed
    local variantKey = isLayeredCapital and config.generation.variantKey
    if variantKey and not config.material then
        local variant = math.abs(math.floor(tonumber(seed) or 0)) % SHIP_MESH_VARIANTS
        cacheKey = string.format("layered|%s|%d", variantKey, variant)
        local cached = shipMeshCache[cacheKey]
        if cached then return cached end
        effectiveSeed = variant * 7919 + 17
    elseif not isLayeredCapital and not config.material then
        ---@type string|nil
        local archetype
        if shipType == Enums.ShipType.Fighter then
            archetype = config.archetype or "fighter"
        elseif shipType == Enums.ShipType.Capital then
            archetype = config.archetype or "capital"
        elseif shipType == Enums.ShipType.Basic then
            archetype = config.archetype or config.role or "trader"
        end
        if archetype then
            local variant = math.abs(math.floor(tonumber(seed) or 0)) % SHIP_MESH_VARIANTS
            cacheKey = string.format("%s|%s|%s|%s|%d",
                tostring(shipType), tostring(archetype),
                tostring(config.faction or ""), tostring(hull or ""), variant)
            local cached = shipMeshCache[cacheKey]
            if cached then
                return cached
            end
            -- Deterministic per-variant seed so the cached silhouette is stable
            effectiveSeed = variant * 7919 + 17
        end
    end

    ---@type GeneratedShipGeometry
    local result
    if shipType == Enums.ShipType.Fighter then
        Log.Debug("@@@ ShipGenerator.Fighter:(create) - hull = %s", hull)
        Profiler.Begin('Gen.ShipFighter.ShipModels')
        result = ShipModels.build(effectiveSeed, config.archetype or "fighter", {
            faction = config.faction,
            material = config.material,
        })
        Profiler.End()
    elseif shipType == Enums.ShipType.Capital then
        Log.Debug("@@@ ShipGenerator.Capital:(create) - hull = %s", hull)
        local genRecipe = config.generation
        if isLayeredCapital and genRecipe then
            Profiler.Begin('Gen.ShipCapital.Layered')
            if config.material and not genRecipe.material then
                ---@type table<string, TableValue>
                local copy = {}
                for k, v in pairs(genRecipe --[[@as table<string, TableValue>]]) do copy[k] = v end
                copy.material = config.material --[[@as TableValue]]
                genRecipe = copy --[[@as CapitalHullRecipe]]
            end
            result = CapitalHullGenerator:generate(effectiveSeed, genRecipe)
            Profiler.End()
        else
            Profiler.Begin('Gen.ShipCapital.ShipModels')
            result = ShipModels.build(effectiveSeed, config.archetype or "capital", {
                faction = config.faction,
                material = config.material,
            })
            Profiler.End()
        end
    elseif shipType == Enums.ShipType.Basic then
        Log.Debug("@@@ ShipGenerator.Basic:(create) - hull = %s", hull)
        Profiler.Begin('Gen.ShipBasic.ShipModels')
        local archetype = config.archetype or config.role or "trader"
        result = ShipModels.build(effectiveSeed, archetype, {
            faction = config.faction,
            material = config.material,
        })
        Profiler.End()
    else
        Log.Warn("Unknown ship type: %s, defaulting to Fighter", shipType)
        return generateShipMesh(seed, Enums.ShipType.Fighter, hull, config)
    end

    if cacheKey and result then
        shipMeshCache[cacheKey] = result
    end
    return result
end

--- What a ship generator that builds more than a mesh returns.
---@class GeneratedShipGeometry
---@field mesh Mesh the hull's collision and render mesh
---@field meshes MeshWithMaterial[]|nil its render parts, each with its material
---@field sockets ShipMountSocket[]|nil weapon mount sockets
---@field engines { x: number, y: number, z: number, radius?: number }[]|nil engine placements
---@field lamps { x: number, y: number, z: number, size?: number, r?: number, g?: number, b?: number }[]|nil where its glowing parts light the hull (ShipModels.lampsOf)
---@field generator table<string, unknown>|nil generation metadata
---@field dimensions { length?: number, beam?: number, height?: number }|nil

--- A generator's result as the mesh, its render parts (a single part in the
--- fallback material if it gave none) and the whole record.
---@param generated GeneratedShipGeometry
---@param fallbackMaterial MaterialInstance|nil
---@return Mesh mesh, MeshWithMaterial[] meshes, GeneratedShipGeometry record
local function unpackGeneratedGeometry(generated, fallbackMaterial)
    assert(generated and generated.mesh, "a ship generator must return its mesh")
    local meshes = generated.meshes
    if not meshes or #meshes == 0 then
        local mat = fallbackMaterial or (Materials.Metal and Materials.Metal:instance())
        meshes = { { mesh = generated.mesh, material = mat } }
    end
    return generated.mesh, meshes, generated
end

---@param entity Entity
---@param shipType ShipType
---@param config FighterGenConfig|nil
---@param generated GeneratedShipGeometry
---@param mesh Mesh
---@param meshes MeshWithMaterial[]
local function applyGeneratedShipData(entity, shipType, config, generated, mesh, meshes)
    entity._baseRenderMeshes = meshes
    local shipData = entity:get(ShipComponents.ShipData)
    if not shipData then
        return
    end
    shipData:setGeneratedMesh(mesh)
    shipData:setShipType(shipType)
    shipData:setHull(config and config.hull)
    if type(generated) == "table" then
        shipData:setGeneratedMountSockets(generated.sockets)
        shipData:setGeneratedEngines(generated.engines)
        shipData:setGeneratedLamps(generated.lamps)
        shipData:setGenerationMetadata(generated.generator or (generated.dimensions and {
            dimensions = generated.dimensions,
        }) or nil)
    end
end

--- The ship's body. Its collision shape is the hull cut into convex pieces,
--- which takes a few hundred milliseconds the first time a hull mesh is
--- seen. With `deferShape` (a ship arriving mid-flight) that work goes to a
--- worker thread instead: until it is done the ship has the hull's one
--- convex hull (a little fuller round its hollows), and its owner calls
--- `body:updateDeferredShape()` until that says it has the real shape
--- (NpcSystem does).
---@param mesh Mesh
---@param config ShipGenConfig|FighterGenConfig
---@return RigidBody
local function shipBody(mesh, config)
    if config.deferShape then return RigidBody.CreateConvexDecompositionDeferred(mesh) end
    return RigidBody.CreateConvexDecompositionFromMesh(mesh)
end

---@param entity Entity
---@param mesh Mesh
---@param config FighterGenConfig
---@param seed GameSeed
---@param shipType ShipType
local function setupShipPhysics(entity, mesh, config, seed, shipType)
    if config.position or config.scale or config.rotation or config.isKinematic ~= nil then
        local rbCmp = entity:get(Physics.RigidBody)
        if rbCmp then
            local rb = Repro.during(
                string.format("ship physics: type %s, hull %s, seed %s", tostring(shipType),
                    tostring(config.hull), tostring(seed)),
                function() return shipBody(mesh, config) end)

            if config.isKinematic then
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
end

---@class FighterGenConfig
---@field material MaterialInstance|nil
---@field hull integer|nil hull variant
---@field position Position|nil
---@field scale number|nil
---@field rotation Quat|nil
---@field isKinematic boolean|nil
---@field deferShape boolean|nil work the collision shape out off the main thread (shipBody)

---Create a Fighter ship with automatic mesh generation
---@param seed GameSeed
---@param config FighterGenConfig|nil Configuration {material, hull, position, scale, rotation, isKinematic}
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createFighter(seed, config, stats)
    config = config or {}
    local shipType = Enums.ShipType.Fighter

    local generated = generateShipMesh(seed, shipType, config.hull, config)
    local mesh, meshes, record = unpackGeneratedGeometry(generated, config.material)

    local entity = ShipEntity(seed, meshes, shipType, stats)
    setupShipPhysics(entity, mesh, config, seed, shipType)
    applyGeneratedShipData(entity, shipType, config, record, mesh, meshes)

    return entity
end

---Create a Capital ship with automatic mesh generation
---@param seed GameSeed
---@param config ShipGenConfig|nil Configuration {material, hull, position, scale, rotation, isKinematic}
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createCapital(seed, config, stats)
    config = config or {}
    local shipType = Enums.ShipType.Capital

    local generated = generateShipMesh(seed, shipType, config.hull, config)
    local mesh, meshes, record = unpackGeneratedGeometry(generated, config.material)

    local entity = ShipEntity(seed, meshes, shipType, stats)
    setupShipPhysics(entity, mesh, config, seed, shipType)
    applyGeneratedShipData(entity, shipType, config, record, mesh, meshes)

    return entity
end

---Create a Basic ship with automatic mesh generation
---@param seed GameSeed
---@param config ShipGenConfig|nil Configuration {material, hull, position, scale, rotation, isKinematic}
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createBasic(seed, config, stats)
    config = config or {}
    local shipType = Enums.ShipType.Basic

    local generated = generateShipMesh(seed, shipType, config.hull, config)
    local mesh, meshes, record = unpackGeneratedGeometry(generated, config.material)

    local entity = ShipEntity(seed, meshes, shipType, stats)
    setupShipPhysics(entity, mesh, config, seed, shipType)
    applyGeneratedShipData(entity, shipType, config, record, mesh, meshes)

    return entity
end

--- Build a ship's hull mesh ahead of time (the loading screen): the cached
--- variant `seed` picks, its collision shape started on a worker thread, so
--- a ship of it arriving mid-flight builds neither.
---@param seed GameSeed
---@param shipType ShipType
---@param config ShipGenConfig|nil
function ShipGenerator:prebuild(seed, shipType, config)
    local generated = generateShipMesh(seed, shipType, config and config.hull, config)
    if generated and generated.mesh then RigidBody.RequestConvexDecomposition(generated.mesh) end
end

---Create a ship using the reusable ship-type registry.
---@param seed GameSeed
---@param shipType ShipType
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:create(seed, shipType, config, stats)
    assert(shipType == Enums.ShipType.Fighter
        or shipType == Enums.ShipType.Capital
        or shipType == Enums.ShipType.Basic,
        "ship generator requires a known Enums.ShipType value")
    if shipType == Enums.ShipType.Fighter then
        return self:createFighter(seed, config, stats)
    elseif shipType == Enums.ShipType.Capital then
        return self:createCapital(seed, config, stats)
    end
    return self:createBasic(seed, config, stats)
end

---Create a ship of random type
---@param seed GameSeed
---@param config ShipGenConfig|nil Configuration
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createRandom(seed, config, stats)
    local rng = RNG.Create(seed)
    local shipType = rng:choose({
        Enums.ShipType.Fighter,
        Enums.ShipType.Capital,
        Enums.ShipType.Basic
    })

    if shipType == Enums.ShipType.Fighter then
        return ShipGenerator:createFighter(seed, config, stats)
    elseif shipType == Enums.ShipType.Capital then
        return ShipGenerator:createCapital(seed, config, stats)
    else
        return ShipGenerator:createBasic(seed, config, stats)
    end
end

return ShipGenerator()
