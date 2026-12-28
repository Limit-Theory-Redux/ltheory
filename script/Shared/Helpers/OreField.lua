-- Ore fields: rocks that yield an item for miners (`YieldComponent`), as `Asteroid` entities with a
-- mesh from the asteroid pool and a kinematic sphere body. Sizes are in game units.

local PhysicsComponents = require("Modules.Physics.Components")
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local RenderComp        = require("Modules.Rendering.Components").Render
local AsteroidMeshPool  = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local EconomySetup      = require("Modules.Economy.Managers.EconomySetup")
local DenseFieldLayout  = require("Modules.CelestialObjects.Managers.DenseFieldLayout")

local OreField = {}

---@class OreFieldSpec
---@field centre Position
---@field halfExtent gameunit Half the field's width; its height is `flatten` of that
---@field flatten number|nil The field's height over its width, 0.25 when nil
---@field count integer
---@field minRadius gameunit
---@field maxRadius gameunit
---@field gap gameunit The least space between two rocks' surfaces
---@field item ItemDefinition
---@field quantity integer What each rock holds, and grows back to
---@field regrowPerSecond number|nil
---@field keepOut gameunit|nil No rock comes within this of the centre
---@field lane table|nil Nor into this way out from it (`DenseFieldSpec.lane`)

---A rock that yields `item`, with its body in `world`.
---@param world Physics
---@param seed integer
---@param position Position
---@param radius gameunit
---@param item ItemDefinition
---@param quantity integer
---@param regrowPerSecond number|nil
---@return Entity
function OreField.createRock(world, seed, position, radius, item, quantity, regrowPerSecond)
    local entity = CelestialEntities.Asteroid(seed)
    local transform = entity:get(PhysicsComponents.Transform)
    transform:setPos(position)
    transform:setScale(radius)
    -- The constructor's render component holds no mesh; it is removed before the one with a mesh is added.
    entity:remove(RenderComp)
    -- A rock that looks like its ore, mined where its veins break the surface
    local set = AsteroidMeshPool:variantSet()
    local variant = set:pick(seed, nil, item.id)
    local richness = 0.4 + 0.6 * RNG.Create(seed + 11):getUniform()
    local mesh = variant.lodMesh:get(0)
    local material = set:material(variant, item.id, richness)
    local spots = variant.veins and variant.veins.spots
    entity:add(RenderComp({ { mesh = mesh, material = material } }))

    -- The hull of the drawn mesh, so that rays (a mining laser) and contacts meet the surface seen.
    local rb = RigidBody.CreateConvexHullFromMesh(mesh)
    rb:setKinematic(true)
    rb:setPos(position)
    rb:setScale(radius)
    entity:add(PhysicsComponents.RigidBody()):setRigidBody(rb)
    world:addRigidBody(rb)
    EconomySetup.equipAsteroid(entity, item, quantity, regrowPerSecond, seed, spots)
    return entity
end

---@class OreFieldLayout
---@field halfExtent gameunit
---@field flatten number|nil
---@field count integer
---@field minRadius gameunit
---@field maxRadius gameunit
---@field gap gameunit
---@field keepOut gameunit|nil No rock comes within this of the middle
---@field lane DenseFieldLane|nil Nor into this way out from it

---Where a field's rocks are: spread through a flat box around its middle, not touching.
---@param rng RNG
---@param spec OreFieldLayout
---@return { x: number, y: number, z: number, r: number, seed: integer }[] rocks Relative to the middle; up to
---`count`, fewer when the box has no room for more
function OreField.layOut(rng, spec)
    local flatten = spec.flatten or 0.25
    local clear = spec.keepOut and { { 0, 0, 0, spec.keepOut } }
    local free = (clear or spec.lane) and { clear = clear, lane = spec.lane }
    local placed = {}
    for _ = 1, spec.count * 50 do
        if #placed >= spec.count then break end
        local r = rng:getUniformRange(spec.minRadius, spec.maxRadius)
        local p = {
            x = rng:getUniformRange(-1, 1) * spec.halfExtent,
            y = rng:getUniformRange(-flatten, flatten) * spec.halfExtent,
            z = rng:getUniformRange(-1, 1) * spec.halfExtent,
            r = r,
        }
        local alone = not free or DenseFieldLayout.isFree(free, p.x, p.y, p.z, r)
        for _, q in ipairs(placed) do
            local dx, dy, dz = p.x - q.x, p.y - q.y, p.z - q.z
            if math.sqrt(dx * dx + dy * dy + dz * dz) < p.r + q.r + spec.gap then
                alone = false
                break
            end
        end
        if alone then
            p.seed = rng:get31()
            placed[#placed + 1] = p
        end
    end
    return placed
end

-- Where a field with a free middle is marked, relative to it, by its spec: the rocks are laid out once.
---@type table<table, { x: number, y: number, z: number }>
local marks = setmetatable({}, { __mode = "k" })

---Where to fly to for a field's ore: its middle, or, where the middle is kept free (a mine stands there, and
---its rocks may be further off than a pulse carries), the rock nearest it.
---@param spec table One of `SpawnerSystem.fields`
---@return Position
function OreField.mark(spec)
    local c = spec.centre
    if not spec.keepOut then return Position(c[1], c[2], c[3]) end
    local at = marks[spec]
    if not at then
        local least = math.huge
        at = { x = 0, y = 0, z = 0 }
        for _, p in ipairs(OreField.layOut(RNG.Create(spec.seed), spec)) do
            local d = p.x * p.x + p.y * p.y + p.z * p.z
            if d < least then at, least = p, d end
        end
        marks[spec] = at
    end
    return Position(c[1] + at.x, c[2] + at.y, c[3] + at.z)
end

---The rocks of a field (`layOut`), with their bodies in `world`.
---@param world Physics
---@param rng RNG
---@param spec OreFieldSpec
---@return Entity[] rocks
function OreField.build(world, rng, spec)
    local rocks, c = {}, spec.centre
    for i, p in ipairs(OreField.layOut(rng, spec)) do
        rocks[i] = OreField.createRock(world, p.seed, Position(c.x + p.x, c.y + p.y, c.z + p.z), p.r, spec.item,
            spec.quantity, spec.regrowPerSecond)
    end
    return rocks
end

return OreField
