local Registry = require("Core.ECS.Registry")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities = require("Modules.CelestialObjects.Entities")
local RenderComp = require("Modules.Rendering.Components").Render
local DenseFieldLayout = require("Modules.CelestialObjects.Managers.DenseFieldLayout")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local FrameScheduler = require("Shared.Tools.FrameScheduler")

-- Design: doc/script/dense-places.md

---Puts dense fields (`DenseFieldComponent`) into the scene and takes them out: their rocks as an
---`AsteroidBeltData` of no width, drawn, made entities near the player and hit like a belt's, and the dust
---along their orbit as a dust cloud (`NebulaCloudComponent`) round the field.
---@class DenseFields
local DenseFields = {}

---How a field's rocks are drawn (`AsteroidBeltRenderer.createRenderFn`'s options); nil for a belt or ring.
---@param entity Entity
---@return table|nil
function DenseFields.drawOptions(entity)
    local dense = entity:get(CelestialComponents.DenseField)
    if not dense then return nil end
    local cfg = Config.gen.denseFields
    local spec = dense:getSpec()
    return { cell = math.max(cfg.cell, ScaleConfig:toGameUnits(spec.radiusM, "starSystem") / 2),
        reach = spec.reach or cfg.reach }
end

---The dust along a field's orbit, or nil without any.
---@param spec DenseFieldSpec
---@return DustCloudShape|nil
local function trailOf(spec)
    local trail = spec.trail
    if not trail then return nil end
    local NebulaCloudSystem = require("Modules.CelestialObjects.Systems.NebulaCloudSystem")
    local body = Config.gen.nebulaClouds.kinds.trail.body
    local size = ScaleConfig:toGameUnits(trail.km * 1000, "starSystem") / (2 * body[1])
    local c = spec.centre
    return NebulaCloudSystem.shapeOf("trail", size, RNG.Create(spec.seed + 1), Vec3f(trail.x, trail.y, trail.z),
        Vec3f(c[1], c[2], c[3]))
end

---@param spec DenseFieldSpec
---@return Entity
function DenseFields.create(spec)
    local AsteroidMeshPool = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
    local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
    local rocks, knots = DenseFieldLayout.build(spec)
    FrameScheduler:checkpoint()
    local set = AsteroidMeshPool:beltSet(spec.profile or Config.gen.denseFields.profile, spec.seed)
    local entity = CelestialEntities.DenseField(spec.seed,
        CelestialComponents.DenseField(spec, knots, DenseFieldLayout.driveOff(spec)))
    entity:get(PhysicsComponents.Transform):setPos(Position(spec.centre[1], spec.centre[2], spec.centre[3]))
    entity:add(CelestialComponents.AsteroidBeltData(rocks, ScaleConfig:toGameUnits(spec.radiusM, "starSystem"), 0, set))
    local trail = trailOf(spec)
    if trail then entity:add(CelestialComponents.NebulaCloud(trail)) end
    local render = RenderComp()
    entity:add(render)
    FrameScheduler:checkpoint()
    local renderFn, shadowFn = AsteroidBeltRenderer.createRenderFn(rocks, set, DenseFields.drawOptions(entity))
    render:setRenderFn(renderFn, { BlendMode.Disabled })
    render:setShadowFn(shadowFn)
    render:setVisible(true)
    Log.Info("Dense field: %d rocks, %d knots, at (%.0f, %.0f, %.0f)", #rocks, #knots, spec.centre[1], spec.centre[2],
        spec.centre[3])
    return entity
end

---The dense field whose rocks come within `reach` of a point, the nearest one for its size; nil without any.
---@param x number
---@param y number
---@param z number
---@param reach number
---@return Entity|nil entity
---@return number dx Its middle relative to the point
---@return number dy
---@return number dz
function DenseFields.near(x, y, z, reach)
    local best, least, bx, by, bz = nil, math.huge, 0, 0, 0
    for entity in Registry:view(CelestialComponents.DenseField) do
        local transform = entity:get(PhysicsComponents.Transform)
        local data = entity:get(CelestialComponents.AsteroidBeltData)
        if transform and data then
            local p, radius = transform:getPos(), data:getOrbitRadius()
            local dx, dy, dz = p.x - x, p.y - y, p.z - z
            local off = math.sqrt(dx * dx + dy * dy + dz * dz) - radius
            if off < reach and off / radius < least then
                best, least, bx, by, bz = entity, off / radius, dx, dy, dz
            end
        end
    end
    return best, bx, by, bz
end

---Takes a field out of the scene, with those of its rocks that are entities.
---@param entity Entity
---@param physicsWorld Physics
function DenseFields.remove(entity, physicsWorld)
    if not Registry:hasEntity(entity) then return end
    require("Modules.CelestialObjects.Systems.AsteroidFieldSystem"):dropField(entity, physicsWorld)
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

return DenseFields
