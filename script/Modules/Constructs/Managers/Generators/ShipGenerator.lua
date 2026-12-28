---Makes ships: the hull from a hull generator (`HullGenerators`) by `config.generation.id`, or by the
---ship type's legacy generator when the config names none (a fighter's, a basic ship's, a capital's;
---a capital whose generation is `layered-capital` the layered hull's). Every path returns a ShipEntity
---with ShipData (the generated mesh, its mount sockets and generator record), its slots (`SlotLayout`)
---with their modules (`Loadouts`) and, when placement config is given, a rigid body (a convex
---decomposition of the mesh, or of the generator's coarser collision shape) placed and scaled accordingly;
---a generator's coarser levels draw the hull small on screen. A hull is made once per design (generator,
---seed, params, hull size): ships of one design share the mesh, its collision shape (cached by mesh) and
---its sockets.
---Design: doc/script/ship-generators.md

local ShipEntity     = require('Modules.Constructs.Entities.SpaceshipEntity')
local StationPartEntity = require('Modules.Constructs.Entities.StationPartEntity')
local Registry       = require('Core.ECS.Registry')
local HullField      = require('Shared.Helpers.HullField')
local FrameScheduler = require('Shared.Tools.FrameScheduler')
local ShipComponents = require("Modules.Constructs.Components")
local Physics        = require("Modules.Physics.Components")
local Rendering      = require("Modules.Rendering.Components")
local HullGenerators = require("Modules.Constructs.Managers.Generators.HullGenerators")
local HullJobs       = require("Shared.Generation.Hulls.HullJobs")
local GenUtil        = require("Core.ECS.Mesh.Util.GenUtil")
-- Draws the engine plumes of the ships made here (their exhausts ride in the generator record).
local _ = require("Modules.Constructs.Systems.EngineExhaustSystem")

local Materials             = require("Shared.Registries.Materials")
local HullMaterials         = require("Shared.Helpers.HullMaterials")
local FlightProfileRegistry = require("Shared.Registries.FlightProfileRegistry")
local FlightProfileHelper   = require("Shared.Helpers.FlightProfileHelper")
local FittingComponents     = require("Modules.Fitting.Components")
local SlotLayout            = require("Modules.Fitting.SlotLayout")
local Loadouts              = require("Modules.Fitting.Loadouts")
local ShipFit               = require("Modules.Fitting.ShipFit")
local ShipPower             = require("Modules.Fitting.ShipPower")
-- Keep the ships' mass by their cargo, and their modules by their reactors' output; they run from their first
-- `require` on.
require("Modules.Fitting.Systems.ModuleHealthSystem")
require("Modules.Fitting.Systems.RepairSystem")
require("Modules.Fitting.Systems.ShipLoadSystem")
require("Modules.Fitting.Systems.ShipPowerSystem")

-- The hulls made so far, by design, while a ship still uses one (weak: a mesh goes with its last
-- ship), and what each mesh came with (its sockets and generator record).
local hullMeshes = setmetatable({}, { __mode = "v" })
local hullResults = setmetatable({}, { __mode = "k" })
-- The designs a task is making now, by key.
local making = {}

---@class ShipGenerator
---@overload fun(): ShipGenerator
local ShipGenerator = Class("ShipGenerator", function() end)

-- The generator a ship type uses when its config names none.
local TYPE_GENERATORS = {
    [Enums.ShipType.Fighter] = HullGenerators.Legacy.Fighter,
    [Enums.ShipType.Basic] = HullGenerators.Legacy.Basic,
    [Enums.ShipType.Capital] = HullGenerators.Legacy.Capital,
}

local signature = HullMaterials.signature

---The generator id and its params for a ship: the config's generation, else the type's legacy one.
---@param shipType ShipType
---@param config table
---@return string id, table params
local function generationOf(shipType, config)
    local generation = config.generation
    if generation and generation.id and HullGenerators:get(generation.id) then
        -- A layered capital's generation is its own recipe; the others carry `params`.
        local params = generation.params or generation
        if params.hull == nil then
            params = setmetatable({ hull = config.hull }, { __index = params })
        end
        return generation.id, params
    end
    if generation and generation.id then
        Log.Warn("ShipGenerator: no hull generator %s; the ship type's own instead", tostring(generation.id))
    end
    return TYPE_GENERATORS[shipType] or HullGenerators.Legacy.Fighter, { hull = config.hull }
end

---Makes the hull of a design: in a task (a system's build) its geometry on a worker (`HullJobs`), and the frames
---are drawn between the other steps.
---@return Mesh mesh, table result
local function makeHull(id, seed, params, config)
    local result = HullJobs.generate(id, seed, params)
    FrameScheduler:checkpoint()
    local mesh = result.mesh
    -- Its engines' exhausts ride in its generator record (the ship data keeps it).
    if result.exhausts and result.generator then result.generator.exhausts = result.exhausts end
    -- And the look of their plumes, from the hull's style (`HullStyleDefs`).
    if result.generator and config.generation then result.generator.plume = config.generation.plume end
    -- A generator that set its normals (a faceted or auto-smoothed hull) keeps them.
    if not (result.generator and result.generator.normals) then mesh:computeNormals() end
    -- Occlusion over a share of the hull's radius: its generator's own on a long hull (`aoReach`), whose
    -- middle a long reach would darken.
    GenUtil.ComputeAO(mesh, (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius())
    FrameScheduler:checkpoint()
    -- The metal shader scales the hull's albedo by the occlusion (the first texture coordinate): a
    -- generator's `albedo` darkens its hull there.
    local albedo = result.generator and result.generator.albedo
    if albedo and albedo ~= 1 then
        HullMaterials.scaleAlbedo(mesh, albedo)
    end
    -- Its coarser levels (and the collision shape among them), shaded as the hull is and then as light on
    -- the whole as the hull: a level has fewer nooks to darken it, and would brighten as it takes over.
    local shade = result.lods and HullMaterials.meanShade(mesh)
    for _, lod in ipairs(result.lods or {}) do
        GenUtil.ComputeAO(lod, (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius())
        if albedo and albedo ~= 1 then HullMaterials.scaleAlbedo(lod, albedo) end
        HullMaterials.scaleAlbedo(lod, shade / math.max(HullMaterials.meanShade(lod), 1e-3))
        FrameScheduler:checkpoint()
    end
    -- Its moving parts (a big ship's cranes, boom and drill) shaded as the hull is.
    for _, part in ipairs(result.parts or {}) do
        GenUtil.ComputeAO(part.mesh, (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius())
        if albedo and albedo ~= 1 then HullMaterials.scaleAlbedo(part.mesh, albedo) end
        FrameScheduler:checkpoint()
    end
    -- Its distance field, for the travel drive's gas: baked once for the design, ready before a
    -- ship of it ever spools up.
    HullField.of(mesh)
    FrameScheduler:checkpoint()
    return mesh, result
end

---The hull of a design, made once while ships use it.
---@param seed integer
---@param shipType ShipType
---@param config table
---@return Mesh mesh, table result {sockets, generator}
local function hullOf(seed, shipType, config)
    local id, params = generationOf(shipType, config)
    local key = table.concat({ id, tostring(seed), tostring(config.hull), tostring(config.res),
        signature(config.generation) }, "|")
    -- Another task is at it: its hull will do.
    while making[key] and FrameScheduler:inTask() do FrameScheduler:nextFrame() end
    local mesh = hullMeshes[key]
    if mesh then return mesh, hullResults[mesh] end
    making[key] = true
    local ok, made, result = pcall(makeHull, id, seed, params, config)
    making[key] = nil
    if not ok then error(made, 0) end
    -- The record must not refer to its key: LuaJIT would then never free the mesh.
    result.mesh = nil
    hullMeshes[key], hullResults[made] = made, result
    return made, result
end

---A design's hull as a ship of it is built, without the ship (made once while something uses it): its
---mesh and its material. What a wreck breaks into is cut from it (`DebrisFieldSystem:breakUp`).
---@param seed integer
---@param shipType ShipType
---@param config table `hull`, `generation` (and `material`) as `create` takes them
---@return Mesh mesh, Material material
function ShipGenerator:hull(seed, shipType, config)
    local mesh = hullOf(seed, shipType, config)
    local material = config.material
        or HullMaterials.of(seed, config.generation)
        or (Materials.Metal and Materials.Metal:instance())
    return mesh, material
end

---Waits for the convex decomposition of a hull's collision shape: a new design's is built on a thread of
---its own while the frames go on; a design built before has it already. Only in a task.
---@param mesh Mesh
---@param generated table|nil
---@return Mesh shape Its generator's collision shape (a coarser one of the hull), else the hull's
local function collisionOf(mesh, generated)
    local shape = generated and generated.collision or mesh
    if FrameScheduler:inTask() then
        local job = shape:collisionJob()
        while not job:poll() do FrameScheduler:nextFrame() end
    end
    return shape
end

---Makes all that a design's first ship would make in its frame, its hull and its collision shape. For a task,
---ahead of the ships; the design stays made while something holds the mesh.
---@param seed integer
---@param shipType ShipType
---@param config table As `hull` takes it
---@return Mesh mesh
function ShipGenerator:prepare(seed, shipType, config)
    local mesh, generated = hullOf(seed, shipType, config)
    collisionOf(mesh, generated)
    return mesh
end

---A hull's slots, from its sockets and nozzles at its size and its blueprint (its loadout's name), with
---its loadout's modules in them.
---@return SlotsComponent
local function slotsOf(mesh, generated, config)
    local slots = FittingComponents.Slots(SlotLayout.ofHull(mesh, generated, config.scale, "ship", config.loadout))
    Loadouts.fit(slots, config.loadout)
    if config.loadout then
        slots:setBuilt(Loadouts.classStats(slots, config.loadout))
        slots:setPower(ShipPower(slots, config.loadout))
    end
    return slots
end

---A design's slots and their modules as a ship of it is built, without the ship (its hull made once
---while something uses it, as `hull`).
---@param seed integer
---@param shipType ShipType
---@param config table As `hull` takes it, with `scale` and `loadout`
---@return SlotsComponent
function ShipGenerator:slotsOf(seed, shipType, config)
    local mesh, generated = hullOf(seed, shipType, config)
    return slotsOf(mesh, generated, config)
end

local function applyGeneratedShipData(entity, shipType, config, generated, mesh)
    local shipData = entity:get(ShipComponents.ShipData)
    if not shipData then
        return
    end
    shipData:setGeneratedMesh(mesh)
    shipData:setShipType(shipType)
    shipData:setHull(config and config.hull)
    shipData:setRes(config and config.res)
    if type(generated) == "table" then
        shipData:setGeneratedMountSockets(generated.sockets)
        shipData:setGenerationMetadata(generated.generator)
    end
end

---Give the ship its flight profile and set its rigid body to match. The body must exist, so
---the config also has to place it (position, scale, rotation or isKinematic).
---@param entity Entity
---@param flightProfileId FlightProfileId|nil
local function applyFlightProfile(entity, flightProfileId)
    if flightProfileId == nil then return end
    local rbCmp = entity:get(Physics.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    assert(rb, "a flight profile needs a rigid body: give the config a position, scale, rotation or isKinematic")

    local profile = FlightProfileRegistry:get(flightProfileId)
    FlightProfileHelper.applyToRigidBody(profile, rb)
    entity:add(ShipComponents.FlightProfile(profile))
end

---@class ShipGenConfig
---@field material Material|nil
---@field hull any
---@field res any
---@field generation table|nil {id, params, material, features}: the hull generator (`HullGenerators`), its
---params, the hull's `Materials.ShipHull` colours (`MaterialParams` fields as `{x, y, z, w}`; else metal)
---and the feature rules its design rolls (`Config.Gen.ShipRulesets`)
---@field position Position|nil
---@field scale number|nil
---@field rotation Quat|nil
---@field isKinematic boolean|nil
---@field flightProfile FlightProfileId|nil
---@field loadout string|nil Its blueprint, which gives its slots (`SlotLayout`) and its default loadout
---(`Loadouts`): a ship kind's name, or `Player`

---A ship of `shipType`: its hull, its entity, and its rigid body when the config places it.
---@param seed integer
---@param shipType ShipType
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
local function build(seed, shipType, config, stats)
    config = config or {}
    local mesh, generated = hullOf(seed, shipType, config)
    local material = config.material
        or HullMaterials.of(seed, config.generation)
        or (Materials.Metal and Materials.Metal:instance())
    local entity = ShipEntity(seed, { { mesh = mesh, material = material } }, shipType, stats)
    -- A hull with coarser levels draws them small on screen.
    local render = generated and generated.lods and entity:get(Rendering.Render)
    if render then render:setLods(generated.lods, generated.lodPx) end
    if config.position or config.scale or config.rotation or config.isKinematic ~= nil then
        local rbCmp = entity:get(Physics.RigidBody)
        if rbCmp then
            local shape = collisionOf(mesh, generated)
            FrameScheduler:checkpoint()
            local rb = RigidBody.CreateConvexDecompositionFromMesh(shape)
            if config.isKinematic then rb:setKinematic(true) end
            if config.position then rb:setPos(config.position) end
            if config.scale then rb:setScale(config.scale) end
            if config.rotation then rb:setRot(config.rotation) end
            rbCmp:setRigidBody(rb)
        end
    end
    -- Its moving parts, each an entity of its own in the hull's material, moved while the ship works
    -- (`StationMotionSystem`).
    for _, part in ipairs(generated and generated.parts or {}) do
        local info = part.info or {}
        local child = StationPartEntity(entity, { { mesh = part.mesh, material = material } }, {
            pivot = Vec3f(part.pivot.x, part.pivot.y, part.pivot.z),
            axis = Vec3f(part.axis.x, part.axis.y, part.axis.z),
            radius = part.mesh:getRadius(),
            gravity = 0,
            sign = info.sign or 1,
            phase = 0,
            rate = info.rate or 0.2,
            swing = info.swing,
            slide = info.slide,
            when = info.when,
        })
        Registry:attachEntity(entity, child)
    end
    applyGeneratedShipData(entity, shipType, config, generated, mesh)
    -- Its slots, from its hull's sockets and nozzles, at its size, and the modules in them.
    entity:add(slotsOf(mesh, generated, config))
    applyFlightProfile(entity, config.flightProfile)
    ShipFit.refresh(entity)
    return entity
end

---@param seed integer
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createFighter(seed, config, stats)
    return build(seed, Enums.ShipType.Fighter, config, stats)
end

---@param seed integer
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createCapital(seed, config, stats)
    return build(seed, Enums.ShipType.Capital, config, stats)
end

---@param seed integer
---@param config ShipGenConfig|nil
---@param stats ShipStats|nil
---@return Entity
function ShipGenerator:createBasic(seed, config, stats)
    return build(seed, Enums.ShipType.Basic, config, stats)
end

---Create a ship using the reusable ship-type registry.
---@param seed integer
---@param shipType ShipType
---@param config table|nil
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
---@param seed integer
---@param config table|nil Configuration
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
