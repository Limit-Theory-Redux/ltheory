local Registry = require("Core.ECS.Registry")
local SpaceStationEntity = require('Modules.Constructs.Entities.SpaceStationEntity')
local StationPartEntity = require('Modules.Constructs.Entities.StationPartEntity')
local Physics = require("Modules.Physics.Components")

local HullGenerators = require("Modules.Constructs.Managers.Generators.HullGenerators")
local HullJobs = require("Shared.Generation.Hulls.HullJobs")
local HullMaterials = require("Shared.Helpers.HullMaterials")
local Docking = require("Modules.Docking.Components")
local Rendering = require("Modules.Rendering.Components")

local Materials = require("Shared.Registries.Materials")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local StationFit = require("Modules.Fitting.StationFit")
local StationBodies = require("Shared.Generation.Hulls.StationBodies")

-- A test may build every station in one form (`LTHEORY_STATION_FORM=crystalline`): in the style whose
-- stations have that form, its paint included, not only its shapes.
local FORCED_FORM = os.getenv("LTHEORY_STATION_FORM")

---The generation a station is built from: `generation`, or under `LTHEORY_STATION_FORM` the same kind in
---the style of that form.
local function generationOf(generation)
    if not FORCED_FORM or not (generation and generation.params and generation.params.kind) then return generation end
    local HullStyleDefs = require("Shared.Definitions.HullStyleDefs")
    local names = {}
    for name in pairs(HullStyleDefs.styles) do names[#names + 1] = name end
    table.sort(names) -- the first style of that form, the same on every run
    for _, name in ipairs(names) do
        local style = HullStyleDefs.styles[name]
        local params = style.stations and style.stations.params
        if params and params.form == FORCED_FORM then
            return HullStyleDefs.stationGenerationOf(style, generation.params.kind) or generation
        end
    end
    return generation
end

---@class StationGenerator
---@overload fun(): StationGenerator
local StationGenerator = Class("StationGenerator", function()
    -- Station generator initialization
end)

-- The station hulls made so far, by design, while a station uses one (weak), and what each came with.
local stationMeshes = setmetatable({}, { __mode = "v" })
local stationResults = setmetatable({}, { __mode = "k" })

-- The designs a task is making now, by key.
local making = {}

---Makes the hull of a design: in a task (New Game's) its geometry on a worker (`HullJobs`), and the frames are drawn
---between the other steps.
---@return Mesh mesh, table result
local function makeHull(id, seed, params)
    local result = HullJobs.generate(id, seed, params)
    FrameScheduler:checkpoint()
    local mesh = result.mesh
    if not (result.generator and result.generator.normals) then mesh:computeNormals() end
    -- A station sprawls: occlusion over a third of its radius would darken its whole core.
    GenUtil.ComputeAO(mesh, (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius())
    FrameScheduler:checkpoint()
    local albedo = result.generator and result.generator.albedo
    if albedo and albedo ~= 1 then
        HullMaterials.scaleAlbedo(mesh, albedo)
    end
    -- Coarser levels, shaded as the mesh they stand in for and as light on the whole (`ShipGenerator`).
    local function shadeLods(of, lods)
        local shade = lods and HullMaterials.meanShade(of)
        for _, lod in ipairs(lods or {}) do
            GenUtil.ComputeAO(lod, (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius())
            HullMaterials.scaleAlbedo(lod, shade / math.max(HullMaterials.meanShade(lod), 1e-3))
            FrameScheduler:checkpoint()
        end
    end
    shadeLods(mesh, result.lods)
    -- Its moving parts (habitat rings) shaded alike, and the body it collides as: the hull with its
    -- parts at rest (a ring is round: where it turns it fills the same space).
    local parts = result.parts or {}
    local reach = (result.generator and result.generator.aoReach or 0.3) * mesh:getRadius()
    for _, part in ipairs(parts) do
        GenUtil.ComputeAO(part.mesh, reach)
        if albedo and albedo ~= 1 then HullMaterials.scaleAlbedo(part.mesh, albedo) end
        shadeLods(part.mesh, part.lods)
        FrameScheduler:checkpoint()
    end
    if #parts > 0 and not result.collision then
        -- Copies (`addMesh` copies vertices): `Mesh:clone` hands back the same mesh data.
        local whole = Mesh.Create()
        whole:addMesh(mesh)
        for _, part in ipairs(parts) do
            local at = Mesh.Create()
            at:addMesh(part.mesh)
            at:translate(part.pivot.x, part.pivot.y, part.pivot.z)
            whole:addMesh(at)
        end
        result.collision = whole
    end
    return mesh, result
end

---A station's hull: from its generation (`HullGenerators`, a style's station generator) or the old
---station generator; made once per design.
---@param seed integer
---@param generation table|nil {id, params, material, features}
---@return Mesh mesh, table result {ports, generator, parts, collision}
local function hullOf(seed, generation)
    local id = generation and generation.id and HullGenerators:get(generation.id) and generation.id or "legacy-station"
    local key = id .. "|" .. tostring(seed) .. "|" .. HullMaterials.signature(generation and generation.params)
    -- Another task is at it: its hull will do.
    while making[key] and FrameScheduler:inTask() do FrameScheduler:nextFrame() end
    local mesh = stationMeshes[key]
    if mesh then return mesh, stationResults[mesh] end
    making[key] = true
    local ok, made, result = pcall(makeHull, id, seed, generation and generation.params or {})
    making[key] = nil
    if not ok then error(made, 0) end
    -- The record must not refer to its key: LuaJIT would then never free the mesh.
    result.mesh = nil
    stationMeshes[key], stationResults[made] = made, result
    return made, result
end

---Waits for the convex decomposition of a hull's collision shape: a new design's is built on a thread of its own
---while the frames go on. Only in a task.
---@param shape Mesh
local function awaitShape(shape)
    if not FrameScheduler:inTask() then return end
    local job = shape:collisionJob()
    while not job:poll() do FrameScheduler:nextFrame() end
end

---The station's docking ports from its hull's bays: each a mouth and the way out, in station radii
---along its axes (right, up, forward; the mesh's forward is -z). None when the hull marked none.
---A ship comes straight in at the mouth from the ring round the station (`StationBodies.RING`). In a station laid
---flat (`flat`) its back is to the hull's own up, its z.
---@param entity Entity
---@param ports table[]|nil
---@param flat boolean|nil
local function applyPorts(entity, ports, flat)
    if not ports or #ports == 0 then return end
    local component = entity:get(Docking.DockingPorts)
    if not component then return end
    component.ports = {}
    local ring = StationBodies.RING
    for i, p in ipairs(ports) do
        -- How far out along its way the mouth's line meets the ring.
        local along = p.x * p.dx + p.y * p.dy + p.z * p.dz
        local out = math.sqrt(math.max(along * along + ring * ring - p.x * p.x - p.y * p.y - p.z * p.z, 0)) - along
        component.ports[i] = {
            offsetRadii = { right = p.x, up = p.y, forward = -p.z },
            approachRadii = { right = p.x + p.dx * out, up = p.y + p.dy * out, forward = -(p.z + p.dz * out) },
            upRadii = flat and { right = 0, up = 0, forward = -1 } or nil,
            occupant = nil,
        }
    end
end

---The station's large berths, where its hull ends above and below (`DockingPortsComponent:setBerths`),
---clear of its moving parts as far as they reach turning.
---@param entity Entity
---@param mesh Mesh The hull's
---@param parts table[]|nil Its moving parts (mesh, pivot, axis)
local function applyBerths(entity, mesh, parts)
    local component = entity:get(Docking.DockingPorts)
    local radius = mesh:getRadius()
    if not component or radius <= 0 then return end
    local bound = mesh:getBound()
    local top, bottom = bound.uppery, -bound.lowery
    for _, part in ipairs(parts or {}) do
        -- How far up and down its box's corners reach, turning about its axis (no farther round it than
        -- the part's radius: a ring's box corners lie beyond the ring).
        local b, a, reach = part.mesh:getBound(), part.axis, part.mesh:getRadius()
        local al = math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z)
        local ax, ay, az = a.x / al, a.y / al, a.z / al
        local side = math.sqrt(math.max(0, 1 - ay * ay))
        for _, x in ipairs({ b.lowerx, b.upperx }) do
            for _, y in ipairs({ b.lowery, b.uppery }) do
                for _, z in ipairs({ b.lowerz, b.upperz }) do
                    local along = x * ax + y * ay + z * az
                    local px, py, pz = x - along * ax, y - along * ay, z - along * az
                    local round = math.min(math.sqrt(px * px + py * py + pz * pz), reach) * side
                    top = math.max(top, part.pivot.y + along * ay + round)
                    bottom = math.max(bottom, -(part.pivot.y + along * ay - round))
                end
            end
        end
    end
    component:setBerths(math.max(0.2, top / radius), math.max(0.2, bottom / radius))
end

---@class StationGenConfig
---@field material Material|nil
---@field generation table|nil {id, params, material, features}: the station's hull generator and its
---params (a style's, `HullStyleDefs.stationGenerationOf`), its hull material and feature rules; the
---old station generator without one
---@field position Position|nil
---@field scale number|nil
---@field rotation Quat|nil
---@field isKinematic boolean|nil

---Create a Station with automatic mesh generation
---@param seed integer
---@param config StationGenConfig|nil Configuration {material, stationType, position, scale, rotation, isKinematic}
---@param stats StationStats|nil
---@return Entity
function StationGenerator:createStation(seed, config, stats)
    config = config or {}
    if FORCED_FORM then
        local copy = {}
        for k, v in pairs(config) do copy[k] = v end
        copy.generation, config = generationOf(config.generation), copy
    end

    local mesh, result = hullOf(seed, config.generation)
    -- The style's hull material when it has one (as its ships'), else plain metal.
    local material = config.material
        or HullMaterials.of(seed, config.generation)
        or (Materials.Metal and Materials.Metal:instance())

    local meshes = { { mesh = mesh, material = material } }

    -- Create entity
    local entity = SpaceStationEntity(seed, meshes, stats)
    if result and result.lods then entity:get(Rendering.Render):setLods(result.lods, result.lodPx) end
    applyPorts(entity, result and result.ports, result and result.flat)
    applyBerths(entity, mesh, result and result.parts)
    local docks, params = entity:get(Docking.DockingPorts), config.generation and config.generation.params
    if docks then docks.form = params and params.form end
    -- Its moving parts, each an entity of its own in the station's material (`StationMotionSystem`)
    for i, part in ipairs(result and result.parts or {}) do
        local info = part.info or {}
        local child = StationPartEntity(entity, { { mesh = part.mesh, material = material } }, {
            pivot = Vec3f(part.pivot.x, part.pivot.y, part.pivot.z),
            axis = Vec3f(part.axis.x, part.axis.y, part.axis.z),
            radius = part.mesh:getRadius(),
            gravity = info.gravity or 0.5,
            sign = info.sign or 1,
            phase = ((tonumber(seed) or 0) * 0.618034 + i * 2.399963) % (2 * math.pi),
            rate = info.rate,
            swing = info.swing,
            slide = info.slide,
            fold = info.fold,
            load = info.load,
        })
        if part.lods then child:get(Rendering.Render):setLods(part.lods, result.lodPx) end
        Registry:attachEntity(entity, child)
    end

    -- Setup physics if configured
    if config.position or config.scale or config.rotation or config.isKinematic ~= nil then
        local rbCmp = entity:get(Physics.RigidBody)
        if rbCmp then
            local collision = result and result.collision or mesh
            awaitShape(collision)
            FrameScheduler:checkpoint()
            local rb = RigidBody.CreateConvexDecompositionFromMesh(collision)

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

            -- A station grown flat (`flat`: a flight deck) lies in its system's plane, its orbits' (xz):
            -- its axis (the hull's z) up, turned round it by its seed. A rotation given wins.
            local rotation = config.rotation
            if not rotation and result and result.flat then
                local yaw = ((tonumber(seed) or 0) * 0.618034 % 1) * math.pi * 2
                rotation = Quat.FromLookUp(Vec3f(0, -1, 0), Vec3f(math.cos(yaw), 0, math.sin(yaw)))
            end
            if rotation then
                rb:setRot(rotation)
            end

            rbCmp:setRigidBody(rb)
        end
    end
    -- Its slots: its hardpoints and internal slots (a station has no engines or maneuvering thrusters), and
    -- the modules in them.
    entity:add(StationFit.slotsOf(mesh, result, config.scale, seed))

    return entity
end

---A station's hull as `createStation` builds it (made once per design): its mesh, and its generator's
---result (`sockets`, its weapon hardpoints: `StationHull`'s; none on the old generator's).
---@param seed integer
---@param generation table|nil {id, params, material, features}
---@return Mesh mesh, table|nil result {sockets, ports, generator}
function StationGenerator:hull(seed, generation)
    return hullOf(seed, generation)
end

---What a hull made here came with: its moving parts, whether it lies flat; nil for another mesh.
---@param mesh Mesh
---@return table|nil result
function StationGenerator:madeOf(mesh) return stationResults[mesh] end

---Makes all that a design's first station would wait for, its hull and its collision shape. For a task, ahead of
---the stations; the design stays made while something holds the mesh.
---@param seed integer
---@param generation table|nil {id, params, material, features}
---@return Mesh mesh
function StationGenerator:prepare(seed, generation)
    local mesh, result = hullOf(seed, generationOf(generation))
    awaitShape(result and result.collision or mesh)
    return mesh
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
