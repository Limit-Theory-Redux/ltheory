local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CoreComponents      = require("Modules.Core.Components")
local SpatialComponents   = require("Modules.Spatial.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities   = require("Modules.CelestialObjects.Entities")
local GenerationContext   = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local RuleEvaluator       = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Rules               = require("Config.Gen.Rulesets.Shared.NebulaClouds")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local OrbitMath           = require("Shared.Helpers.OrbitMath")
local EntityPosition      = require("Shared.Helpers.EntityPosition")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")

--- NebulaCloudSystem — local dust clouds (NebulaCloudComponent): generates them where dust stays or is
--- made in a star system, by the seeds of its planets and belts and the rules in
--- `Config/Gen/Rulesets/Shared/NebulaClouds`: at a planet's Lagrange points L4 and L5, some way behind
--- a small planet on its orbit, and in a star's belts where asteroids have met. A planet's clouds go
--- round with it and stay clear of every planet and moon. Gives the renderer the clouds round the eye
--- each frame, for the space fog.
---@class NebulaCloudSystem
local NebulaCloudSystem = {
    clouds = {}, -- [cloud entity id] = { entity, planetId, kind, angle, world }
    near   = {}, -- reused per frame: the clouds handed to the renderer
}

---A dust cloud as the renderer takes it (RenderCoreSystem:setDustClouds): its shape, where its middle
---is from the eye, its axes in the world (x along its orbit, y across the orbit's plane, z toward the
---body it orbits) and the way to the star from there.
---@class DustCloudNear
---@field shape DustCloudShape
---@field x number
---@field y number
---@field z number
---@field xAxis Vec3f
---@field yAxis Vec3f
---@field zAxis Vec3f
---@field sun Vec3f
---@field dist number from the eye to its middle
---@field fade number 1, down to 0 where it is as far as clouds are drawn

-- A trojan point's angle along its planet's orbit (L4 leads the planet, L5 trails it).
local POINT_ANGLE = { L4 = math.pi / 3, L5 = -math.pi / 3 }

---@param entity Entity
---@return Entity|nil
local function parentOf(entity)
    local parentCmp = entity:get(CoreComponents.Parent)
    return parentCmp and parentCmp:getParent() or nil
end

--- Whether a field of rocks is a star's belt, not the rocks of a planet's ring. A ring's are ground too
--- fine, and lie too near their planet, for a trail to last in them.
---@param belt Entity
---@return boolean
local function isStarBelt(belt)
    local parent = parentOf(belt)
    return belt:get(CelestialComponents.AsteroidBelt) ~= nil
        and not (parent and parent:get(CelestialComponents.AsteroidRing))
end

--- Forgets the clouds' records, and with them the physics world they were made in. Their
--- entities go with their scene.
function NebulaCloudSystem:clear()
    self.clouds = {}
end

--- Generate the clouds of every planet and belt in the registry that has none yet (a star system's
--- after SolarSystemVisualizer materialized them), each by its planet's or belt's seed.
---@param physicsWorld Physics the scene's (a new scene brings a new one)
function NebulaCloudSystem:populate(physicsWorld)
    -- Clouds of a scene torn down since are gone: the registry reuses ids, so a
    -- record counts only while its entity is still a cloud and it belongs to
    -- this physics world (a new scene brings a new one).
    for id, c in pairs(self.clouds) do
        if c.world ~= physicsWorld or not self:_isCloud(c.entity) then self.clouds[id] = nil end
    end
    local bodies = self:_bodies()
    for planet in Registry:view(CelestialComponents.Planet) do
        local transform = planet:get(PhysicsComponents.Transform)
        local seedCmp = planet:get(CoreComponents.Seed)
        if transform and seedCmp and not self:_hasCloudOf(planet) then
            local rng = RNG.Create(seedCmp:getSeed() + 0x4E4542ULL)
            local context = GenerationContext()
            local typeCmp = planet:get(CoreComponents.Type)
            context:set("planetType", typeCmp and typeCmp:getSubtype() or Enums.Gen.PlanetTypes.Rocky)
            if RuleEvaluator.evaluateOr(rng, Rules.trojan, context, "nebulaClouds.trojan", false) then
                local points = RuleEvaluator.evaluateOr(rng, Rules.points, context, "nebulaClouds.points", "both")
                for _, point in ipairs({ "L4", "L5" }) do
                    -- Both points draw, whichever hold a cloud, so a cloud's look does not depend on the other's
                    local cloudRng = RNG.Create(rng:get64())
                    if points == "both" or points == point then
                        local size = RuleEvaluator.evaluateOr(cloudRng, Rules.size, context, "nebulaClouds.size", 20)
                        local stretch = RuleEvaluator.evaluateOr(cloudRng, Rules.stretch, context,
                            "nebulaClouds.stretch", 2)
                        local trail = RuleEvaluator.evaluateOr(cloudRng, Rules.trail, context, "nebulaClouds.trail", 0)
                        self:_makeOnOrbit(planet, "trojan", POINT_ANGLE[point], size * transform:getScale(), stretch,
                            trail, cloudRng, bodies, physicsWorld)
                    end
                end
            end
            local wakeRng = RNG.Create(rng:get64())
            if RuleEvaluator.evaluateOr(wakeRng, Rules.wake, context, "nebulaClouds.wake", false) then
                local angle = RuleEvaluator.evaluateOr(wakeRng, Rules.wakeAngle, context, "nebulaClouds.wakeAngle", 18)
                local size = RuleEvaluator.evaluateOr(wakeRng, Rules.wakeSize, context, "nebulaClouds.wakeSize", 16)
                self:_makeOnOrbit(planet, "wake", -math.rad(angle), size * transform:getScale(), 1, 0, wakeRng, bodies,
                    physicsWorld)
            end
        end
    end
    for belt in Registry:view(CelestialComponents.AsteroidBeltData) do
        if isStarBelt(belt) and not self:_hasCloudOf(belt) then
            self:_makeCollisions(belt, physicsWorld)
        end
    end
end

---@param entity Entity
---@return boolean
function NebulaCloudSystem:_isCloud(entity)
    return entity:isValid() and entity:get(CelestialComponents.NebulaCloud) ~= nil
end

---@param body Entity a planet or a belt
---@return boolean
function NebulaCloudSystem:_hasCloudOf(body)
    for _, c in pairs(self.clouds) do
        if c.planetId == body.id then return true end
    end
    return false
end

---The planets and moons a cloud keeps clear of: where each is and its radius.
---@return { pos: Position, radius: number }[]
function NebulaCloudSystem:_bodies()
    local bodies = {}
    for _, kind in ipairs({ CelestialComponents.Planet, CelestialComponents.Moon }) do
        for body in Registry:view(kind) do
            local transform = body:get(PhysicsComponents.Transform)
            if transform then
                bodies[#bodies + 1] = { pos = transform:getPos(), radius = transform:getScale() }
            end
        end
    end
    return bodies
end

--- Where a cloud `angle` ahead of `planet` on its orbit is (relative to the planet's parent), and the
--- orbit that keeps it there: the planet's own, its phase turned by the angle. A planet with no orbit
--- gets its place turned about the parent's vertical axis, and no orbit.
---@param planet Entity
---@param angle number radians, negative behind it
---@return number x, number y, number z, OrbitComponent|nil orbit
---@return number tx, number ty, number tz the orbit's direction there
local function placeOnOrbit(planet, angle)
    local orbit = planet:get(SpatialComponents.Orbit)
    local radius = orbit and orbit:getOrbitRadius() or 0
    if radius > 0 then
        local inc, node, peri, ecc = orbit:getInclination(), orbit:getNode(), orbit:getPeriapsis(),
            orbit:getEccentricity()
        local phase = orbit:getPhase() + angle
        local x, y, z = OrbitMath.offsetAt(radius, phase, 0, inc, 0, node, peri, ecc)
        local x2, y2, z2 = OrbitMath.offsetAt(radius, phase + 1e-3, 0, inc, 0, node, peri, ecc)
        local cloudOrbit = SpatialComponents.Orbit(radius)
        cloudOrbit:setElements({ inclination = inc, node = node, periapsis = peri, eccentricity = ecc,
            meanAnomaly = phase })
        return x, y, z, cloudOrbit, x2 - x, y2 - y, z2 - z
    end
    local parent = parentOf(planet)
    local c = parent and EntityPosition.Get(parent) or Position(0, 0, 0)
    local p = EntityPosition.Get(planet)
    local dx, dz = p.x - c.x, p.z - c.z
    local ca, sa = math.cos(angle), math.sin(angle)
    local x, z = dx * ca - dz * sa, dx * sa + dz * ca
    return x, p.y - c.y, z, nil, -z, 0, x
end

--- The shape of a cloud of `kind` (Config.gen.nebulaClouds.kinds), its place in the noise drawn.
---@param kind string
---@param size number world units
---@param stretch number of its body along the orbit
---@param taper number
---@param rng RNG
---@param along Vec3f the way it moves along its orbit
---@param out Vec3f from the body it orbits to it
---@return DustCloudShape
local function makeShape(kind, size, stretch, taper, rng, along, out)
    local cfg = Config.gen.nebulaClouds.kinds[kind]
    local x = along:normalize()
    local y = x:cross(out):normalize() -- with z back toward the body, x, y and z are right-handed
    return {
        kind = kind, size = size, taper = taper, bow = cfg.bow, shear = cfg.shear, depth = cfg.depth,
        body = Vec3f(cfg.body[1] * stretch, cfg.body[2], cfg.body[3]),
        seed = Vec3f(rng:getUniform() * 8, rng:getUniform() * 8, rng:getUniform() * 8),
        normal = y, along = x,
    }
end

--- The shape of a cloud of `kind` for an entity that is one itself: it lies along `along`, away from the body
--- it orbits by `out`.
---@param kind string
---@param size number world units
---@param rng RNG
---@param along Vec3f
---@param out Vec3f
---@return DustCloudShape
function NebulaCloudSystem.shapeOf(kind, size, rng, along, out)
    return makeShape(kind, size, 1, 0, rng, along, out)
end

--- Puts a cloud of `shape` in the world: a child of `parent`, so it goes with the star system when the
--- scene is torn down (the universe is destroyed with its children) and, with an `orbit`, round it.
---@param shape DustCloudShape
---@param centre Position
---@param parent Entity
---@param orbit OrbitComponent|nil
---@param record table its record in `clouds`
---@param rng RNG
---@return Entity
function NebulaCloudSystem:_add(shape, centre, parent, orbit, record, rng)
    local cloud = CelestialEntities.NebulaCloud(rng:get31(), shape)
    cloud:get(PhysicsComponents.Transform):setPos(centre)
    if orbit then cloud:add(orbit) end
    Registry:attachEntity(parent, cloud)
    record.entity, record.kind = cloud, shape.kind
    self.clouds[cloud.id] = record
    Log.Debug("NebulaCloudSystem: a %s cloud, radius %.0f, at %s", shape.kind,
        cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius(), tostring(centre))
    return cloud
end

--- A cloud `angle` ahead of `planet` on its orbit (negative: behind it), drawn out along the orbit.
--- Shrunk to stay clear of every planet and moon (`clearRadii`), and left out if that would leave too
--- little of it.
---@param planet Entity
---@param kind string "trojan" or "wake"
---@param angle number radians
---@param size number world units
---@param stretch number
---@param taper number
---@param rng RNG
---@param bodies { pos: Position, radius: number }[]
---@param physicsWorld Physics the scene's
---@return Entity|nil
function NebulaCloudSystem:_makeOnOrbit(planet, kind, angle, size, stretch, taper, rng, bodies, physicsWorld)
    local cfg = Config.gen.nebulaClouds
    local x, y, z, orbit, tx, ty, tz = placeOnOrbit(planet, angle)
    local parent = parentOf(planet)
    local c = parent and EntityPosition.Get(parent) or Position(0, 0, 0)
    local centre = Position(c.x + x, c.y + y, c.z + z)
    if tx * tx + ty * ty + tz * tz <= 0 then return nil end
    local shape = makeShape(kind, size, stretch, taper, rng, Vec3f(tx, ty, tz), Vec3f(x, y, z))

    local reach, room = CelestialComponents.NebulaCloud.reachOf(shape), math.huge
    for _, body in ipairs(bodies) do
        room = math.min(room, centre:distance(body.pos) - cfg.clearRadii * body.radius)
    end
    local scale = math.min(1, room / reach)
    if scale < cfg.minScale then return nil end
    shape.size = shape.size * scale
    return self:_add(shape, centre, parent or planet, orbit,
        { planetId = planet.id, angle = angle, world = physicsWorld }, rng)
end

--- The trails asteroids left where they met in a star's belt: each at a place of its own in the belt's
--- middle, along it, and thin enough to lie inside it.
---@param belt Entity
---@param physicsWorld Physics the scene's
function NebulaCloudSystem:_makeCollisions(belt, physicsWorld)
    local cmp = belt:get(CelestialComponents.AsteroidBeltData)
    local seedCmp = belt:get(CoreComponents.Seed)
    if cmp:getWidth() <= 0 or not seedCmp then return end
    local rng = RNG.Create(seedCmp:getSeed() + 0x545241494CULL)
    local context = GenerationContext()
    local ox, oy, oz = AsteroidFieldSystem.originOf(belt)
    local ci, si = math.cos(cmp:getInclination()), math.sin(cmp:getInclination())
    for _ = 1, RuleEvaluator.evaluateOr(rng, Rules.collisions, context, "nebulaClouds.collisions", 0) do
        local km = RuleEvaluator.evaluateOr(rng, Rules.collisionSize, context, "nebulaClouds.collisionSize", 5e5)
        local size = math.min(ScaleConfig:toGameUnits(km * 1000, "starSystem"), 0.25 * cmp:getWidth())
        local angle = rng:getUniform() * 2 * math.pi
        local r = cmp:getOrbitRadius() + (rng:getUniform() - 0.5) * 0.4 * cmp:getWidth()
        -- The belt's plane is turned about +x by its inclination (as its rocks are)
        local ca, sa = math.cos(angle), math.sin(angle)
        local out = Vec3f(ca * r, -sa * r * si, sa * r * ci)
        local shape = makeShape("collision", size, 1, 1, rng, Vec3f(-sa, -ca * si, ca * ci), out)
        self:_add(shape, Position(ox + out.x, oy + out.y, oz + out.z), parentOf(belt) or belt, nil,
            { planetId = belt.id, world = physicsWorld }, rng)
    end
end

--- A cloud's axes in the world as it is now: its orbit carries it round the body it orbits, and its z
--- axis keeps pointing there.
---@param cloud Entity
---@return Vec3f x, Vec3f y, Vec3f z
function NebulaCloudSystem.axesOf(cloud)
    local shape = cloud:get(CelestialComponents.NebulaCloud):getShape()
    local y, x = shape.normal, shape.along
    local parent = cloud:get(SpatialComponents.Orbit) and parentOf(cloud)
    if parent then
        local inward = EntityPosition.Get(parent):relativeTo(cloud:get(PhysicsComponents.Transform):getPos())
        local across = y:cross(inward)
        if across:length() > 0 then x = across:normalize() end
    end
    return x, y, x:cross(y)
end

--- The clouds within `maxReaches` times their own reach of the eye, so each is drawn until it is as
--- small in the view as any other, fading out over the last quarter of the way.
---@param eye Position
---@param star Position
---@param maxReaches number
---@return DustCloudNear[]
function NebulaCloudSystem:cloudsNear(eye, star, maxReaches)
    local list, n = self.near, 0
    for cloud in Registry:view(CelestialComponents.NebulaCloud) do
        local pos = cloud:get(PhysicsComponents.Transform):getPos()
        local cmp = cloud:get(CelestialComponents.NebulaCloud)
        local rel = pos:relativeTo(eye)
        local dist = rel:length()
        local left = 1 - dist / (maxReaches * cmp:getBoundingRadius())
        if left > 0 then
            n = n + 1
            local o = list[n] or {}
            list[n] = o
            o.shape, o.x, o.y, o.z, o.dist = cmp:getShape(), rel.x, rel.y, rel.z, dist
            o.xAxis, o.yAxis, o.zAxis = self.axesOf(cloud)
            local sun = star:relativeTo(pos)
            o.sun = sun:length() > 0 and sun:normalize() or Vec3f(0, 1, 0)
            o.fade = math.min(1, left * 4)
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    return list
end

return NebulaCloudSystem
