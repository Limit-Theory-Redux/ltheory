local Physics = require("Modules.Physics.Components")
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local RenderComp = require("Modules.Rendering.Components").Render
local EconomySetup = require("Modules.Economy.Managers.EconomySetup")
local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidOre = require("Modules.CelestialObjects.Systems.AsteroidOre")
local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
local Items = require("Shared.Registries.Items")
local Materials = require("Shared.Registries.Materials")

-- Design: doc/script/big-sights.md

---Makes a comet's core: one rock of the asteroid generator's, far larger than a belt's and so of a finer grid, dark
---ground broken open to bright ice, with ore in its veins.
local CometMaker = {}

-- The grids it is made on, finest first, and the radius on screen (pixels) below which each but the first is drawn.
local GRIDS, GRID_PX = { 224, 112, 48, 16 }, { 230, 90, 26 }
-- The grid its body is made of.
local BODY_GRID = 2

---The rock `spec` asks for, as the asteroid generator reads it.
---@param spec SightSpec
---@return table rock `AsteroidProcMesh.roll`
local function rockOf(spec)
    local comet = spec.comet
    local rock = AsteroidProcMesh.roll(spec.seed % 1000003, { archetype = comet.shape, sizeClass = "large",
        composition = "D" })
    rock.resolutions = GRIDS
    local ground, own = rock.surface, comet.surface
    ground.albedo = ground.albedo * own.albedo
    ground.regolith = ground.regolith * own.regolith
    ground.ice, ground.blocks, ground.craters, ground.fresh = own.ice, own.blocks, own.craters, own.fresh
    return rock
end

---The core as an entity, with its body in `world` when given. In a task (`FrameScheduler`) the frames go on meanwhile.
---@param spec SightSpec
---@param world Physics|nil
---@return Entity
function CometMaker.make(spec, world)
    local rock = rockOf(spec)
    local ranges = {}
    for i = 1, #GRIDS do ranges[i] = { i - 1, i } end
    local lodMesh, stats = AsteroidProcMesh.generate(rock, ranges, AsteroidMeshPool.procCacheDir())
    local meshes = {}
    for i = 1, #GRIDS do meshes[i] = lodMesh:get((i - 0.5) ^ 2) end

    local itemId, richness = AsteroidOre.forComposition(rock.seed, rock.composition)
    local veins = AsteroidOre.veinsFor(rock, stats.xform)
    local material = Materials.AsteroidProc:instance()
    AsteroidProcMesh.writeSurface(material:params(), rock)
    AsteroidOre.writeMaterial(material, itemId, richness, veins)
    material:commit()

    local entity = CelestialEntities.Asteroid(rock.seed)
    local position = Position(spec.x, spec.y, spec.z)
    local rng = RNG.Create(rock.seed + 5)
    local axis = Vec3f(rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1), rng:getUniformRange(-1, 1) + 1e-3)
    local rotation = Quat.FromAxisAngle(axis:normalize(), rng:getUniform() * 2 * math.pi)
    local transform = entity:get(Physics.Transform)
    transform:setPos(position)
    transform:setRot(rotation)
    transform:setScale(spec.radius)
    entity:remove(RenderComp)
    local render = entity:add(RenderComp({ { mesh = meshes[1], material = material } }))
    render:setLods({ meshes[2], meshes[3], meshes[4] }, GRID_PX)
    render:setShadowLods(meshes)

    -- Its triangles collide: a hull round two lobes would close the gap between them.
    local body = RigidBody.CreateTrimeshFromMesh(meshes[BODY_GRID])
    body:setKinematic(true)
    body:setPos(position)
    body:setRot(rotation)
    body:setScale(spec.radius)
    entity:add(Physics.RigidBody()):setRigidBody(body)
    if world then world:addRigidBody(body) end
    EconomySetup.equipAsteroid(entity, Items:getDefinition(itemId), spec.comet.quantity, nil, rock.seed,
        veins and veins.spots)
    return entity
end

return CometMaker
