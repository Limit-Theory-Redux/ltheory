local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CoreComponents      = require("Modules.Core.Components")
local SpatialComponents   = require("Modules.Spatial.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities   = require("Modules.CelestialObjects.Entities")
local GenerationContext   = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local RuleEvaluator       = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Rules               = require("Config.Gen.Rulesets.Shared.NebulaClouds")
local OrbitMath           = require("Shared.Helpers.OrbitMath")
local EntityPosition      = require("Shared.Helpers.EntityPosition")

--- NebulaCloudSystem — local dust clouds (NebulaCloudComponent): generates them at the Lagrange
--- points L4 and L5 of a star system's planets, by each planet's seed and the rules in
--- `Config/Gen/Rulesets/Shared/NebulaClouds`, and gives the renderer the blobs nearest the eye each
--- frame for the space fog's froxel grid. A cloud orbits its planet's parent on the planet's orbit,
--- 60 degrees ahead of the planet or behind it, and stays clear of every planet and moon.
---@class NebulaCloudSystem
local NebulaCloudSystem = {
    clouds   = {}, -- [cloud entity id] = { entity, planetId, world }
    blobList = {}, -- reused per frame: the blobs handed to the renderer
}

---A blob as the renderer takes it: camera-relative centre, radii, signed
---density and colours (see RenderCoreSystem:setNebulaBlobs).
---@class NebulaRenderBlob
---@field x number
---@field y number
---@field z number
---@field radii Vec3f
---@field density number absolute (the cloud's density times the blob's); < 0 carves
---@field color Vec3f the gas's deep glow
---@field glow Vec3f its hot glow
---@field dist number from the eye to its surface, for keeping the nearest

local function lerp(range, t) return range[1] + (range[2] - range[1]) * t end

-- A trojan point's angle along its planet's orbit (L4 leads the planet, L5 trails it).
local POINT_ANGLE = { L4 = math.pi / 3, L5 = -math.pi / 3 }

--- Forgets the clouds' records, and with them the physics world they were made in. Their
--- entities go with their scene.
function NebulaCloudSystem:clear()
    self.clouds = {}
end

--- Generate the clouds of every planet in the registry that has none yet (the
--- star system's planets after SolarSystemVisualizer materialized them), each
--- by its planet's seed.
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
                        local cloud = self:_makeTrojan(planet, transform, point, cloudRng, context, bodies,
                            physicsWorld)
                        if cloud then
                            Log.Debug("NebulaCloudSystem: a cloud of %d blobs, radius %.0f, at %s's %s",
                                #cloud:get(CelestialComponents.NebulaCloud):getBlobs(),
                                cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius(), tostring(planet), point)
                        end
                    end
                end
            end
        end
    end
end

---@param entity Entity
---@return boolean
function NebulaCloudSystem:_isCloud(entity)
    return entity:isValid() and entity:get(CelestialComponents.NebulaCloud) ~= nil
end

---@param planet Entity
---@return boolean
function NebulaCloudSystem:_hasCloudOf(planet)
    for _, c in pairs(self.clouds) do
        if c.planetId == planet.id then return true end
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

---@param entity Entity
---@return Entity|nil
local function parentOf(entity)
    local parentCmp = entity:get(CoreComponents.Parent)
    return parentCmp and parentCmp:getParent() or nil
end

--- Where a trojan point of `planet` is (relative to the planet's parent), and the orbit that keeps a
--- body there: the planet's own, its phase turned by the point's angle. A planet with no orbit gets
--- its place turned about the parent's vertical axis, and no orbit.
---@param planet Entity
---@param point string "L4" or "L5"
---@return number x, number y, number z, OrbitComponent|nil orbit
---@return number tx, number ty, number tz the orbit's direction there
local function trojanPlace(planet, point)
    local angle = POINT_ANGLE[point]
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

--- One trojan cloud of `planet` at `point`: additive blobs drawn out along the orbit there, flattened
--- and stretched at random, and a few carving blobs for lanes and holes, all in one palette (a deep
--- and a hot glow) varied per blob. Shrunk to stay clear of every planet and moon (`clearRadii`), and
--- left out if that would leave too little of it.
---@param planet Entity
---@param transform TransformComponent the planet's
---@param point string "L4" or "L5"
---@param rng RNG
---@param context GenerationContext
---@param bodies { pos: Position, radius: number }[]
---@param physicsWorld Physics the scene's
---@return Entity|nil
function NebulaCloudSystem:_makeTrojan(planet, transform, point, rng, context, bodies, physicsWorld)
    local cfg = Config.gen.nebulaClouds
    local R = transform:getScale()
    local size = RuleEvaluator.evaluateOr(rng, Rules.size, context, "nebulaClouds.size", 20) * R
    local stretch = RuleEvaluator.evaluateOr(rng, Rules.stretch, context, "nebulaClouds.stretch", 2)
    local palette = cfg.palettes[rng:getInt(1, #cfg.palettes)]

    local x, y, z, orbit, tx, ty, tz = trojanPlace(planet, point)
    local parent = parentOf(planet)
    local c = parent and EntityPosition.Get(parent) or Position(0, 0, 0)
    local centre = Position(c.x + x, c.y + y, c.z + z)

    -- The cloud's axes: along the orbit (t), out from the parent (n) and across the orbit's plane (b)
    local tl = math.sqrt(tx * tx + ty * ty + tz * tz)
    local t = tl > 0 and Vec3f(tx / tl, ty / tl, tz / tl) or Vec3f(1, 0, 0)
    local nl = math.sqrt(x * x + y * y + z * z)
    local n = nl > 0 and Vec3f(x / nl, y / nl, z / nl) or Vec3f(0, 0, 1)
    local b = Vec3f(t.y * n.z - t.z * n.y, t.z * n.x - t.x * n.z, t.x * n.y - t.y * n.x)
    local spread = { size * 0.55 * stretch, size * 0.45, size * 0.25 }
    local function offset(share)
        local d = rng:getDir3()
        local u = rng:getUniform() ^ 0.7 * share
        -- Along the orbit, outward and across its plane
        local along, out, across = d.x * spread[1] * u, d.y * spread[2] * u, d.z * spread[3] * u
        return Vec3f(t.x * along + n.x * out + b.x * across, t.y * along + n.y * out + b.y * across,
            t.z * along + n.z * out + b.z * across)
    end

    local function radii(scale)
        local long = size * scale
        local f1 = lerp(cfg.flatten, rng:getUniform())
        local f2 = lerp(cfg.flatten, rng:getUniform())
        -- A pillar: a column a little longer, thin across
        if rng:getUniform() < (cfg.pillars or 0) then
            long, f1, f2 = long * 1.3, 0.12 + 0.08 * rng:getUniform(), 0.12 + 0.08 * rng:getUniform()
        end
        -- one long axis, two shorter, in a random order
        local r = { long, long * f1, long * f2 }
        local i = rng:getInt(1, 3)
        r[1], r[i] = r[i], r[1]
        return Vec3f(r[1], r[2], r[3])
    end

    local blobs = {}
    for _ = 1, rng:getInt(cfg.blobs[1], cfg.blobs[2]) do
        local v = 0.85 + 0.3 * rng:getUniform()
        blobs[#blobs + 1] = {
            offset  = offset(1.0),
            radii   = radii(lerp({ 0.35, 0.7 }, rng:getUniform())),
            density = lerp({ 0.6, 1.0 }, rng:getUniform()),
            color   = Vec3f(palette.deep[1] * v, palette.deep[2] * v, palette.deep[3] * v),
            glow    = Vec3f(palette.hot[1] * v, palette.hot[2] * v, palette.hot[3] * v),
        }
    end
    for _ = 1, rng:getInt(cfg.carves[1], cfg.carves[2]) do
        blobs[#blobs + 1] = {
            offset  = offset(0.8),
            radii   = radii(lerp({ 0.2, 0.45 }, rng:getUniform())),
            density = -lerp({ 0.7, 1.0 }, rng:getUniform()),
            color   = Vec3f(1, 1, 1),
            glow    = Vec3f(1, 1, 1),
        }
    end

    -- Its reach: the farthest any additive blob goes from its centre
    local reach = 0
    for _, bl in ipairs(blobs) do
        if bl.density > 0 then
            local o = bl.offset
            reach = math.max(reach, math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z)
                + math.max(bl.radii.x, bl.radii.y, bl.radii.z))
        end
    end
    -- Clear of every planet and moon: shrunk to the room left, or none if that is too little
    local room = math.huge
    for _, body in ipairs(bodies) do
        local d = centre:distance(body.pos)
        room = math.min(room, d - cfg.clearRadii * body.radius)
    end
    local scale = reach > 0 and math.min(1, room / reach) or 1
    if scale < cfg.minScale then return nil end
    if scale < 1 then
        for _, bl in ipairs(blobs) do
            bl.offset = Vec3f(bl.offset.x * scale, bl.offset.y * scale, bl.offset.z * scale)
            bl.radii = Vec3f(bl.radii.x * scale, bl.radii.y * scale, bl.radii.z * scale)
        end
    end

    local cloud = CelestialEntities.NebulaCloud(rng:get31(), blobs, cfg.density)
    cloud:get(PhysicsComponents.Transform):setPos(centre)
    -- On the planet's orbit round the planet's parent: a child of that parent, it goes with the star
    -- system when the scene is torn down (the universe is destroyed with its children), and the orbits
    -- move it with the planet
    if orbit then cloud:add(orbit) end
    Registry:attachEntity(parent or planet, cloud)

    self.clouds[cloud.id] = { entity = cloud, planetId = planet.id, world = physicsWorld }
    return cloud
end

--- The blobs of the clouds nearest the eye, camera-relative, at most `max`,
--- nearest first (the fog keeps the nearest when there are too many): the additive
--- blobs nearest by the distance to their surface, then the carving blobs of
--- the clouds those belong to (so a cloud keeps its lanes and holes), within
--- `max` together.
---@param eye Position
---@param max integer
---@param maxDistance number
---@return NebulaRenderBlob[]
function NebulaCloudSystem:blobsNear(eye, max, maxDistance)
    local adds, carves = self.addList or {}, self.carveList or {}
    self.addList, self.carveList = adds, carves
    local na, nc = 0, 0
    for cloud in Registry:view(CelestialComponents.NebulaCloud) do
        local transform = cloud:get(PhysicsComponents.Transform)
        local cmp = cloud:get(CelestialComponents.NebulaCloud)
        local rel = transform:getPos():relativeTo(eye)
        if rel:length() - cmp:getBoundingRadius() < maxDistance then
            for _, b in ipairs(cmp:getBlobs()) do
                local o
                if b.density > 0 then
                    na = na + 1; o = adds[na] or {}; adds[na] = o
                else
                    nc = nc + 1; o = carves[nc] or {}; carves[nc] = o
                end
                o.cloud = cloud.id
                o.x, o.y, o.z = rel.x + b.offset.x, rel.y + b.offset.y, rel.z + b.offset.z
                o.radii, o.color, o.glow = b.radii, b.color, b.glow or b.color
                o.density = cmp:getDensity() * b.density
                o.dist = math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z) - math.max(b.radii.x, b.radii.y, b.radii.z)
            end
        end
    end
    for i = #adds, na + 1, -1 do adds[i] = nil end
    for i = #carves, nc + 1, -1 do carves[i] = nil end
    local byDist = function(p, q) return p.dist < q.dist end
    table.sort(adds, byDist)
    table.sort(carves, byDist)

    -- Additive blobs first, leaving room for the carving blobs of their clouds
    local list = self.blobList
    for i = #list, 1, -1 do list[i] = nil end
    local picked = {}
    local addBudget = math.max(max - math.min(nc, math.floor(max / 4)), 1)
    for i = 1, math.min(na, addBudget) do
        list[#list + 1] = adds[i]
        picked[adds[i].cloud] = true
    end
    for i = 1, nc do
        if #list >= max then break end
        if picked[carves[i].cloud] then list[#list + 1] = carves[i] end
    end
    -- Room left (few carving blobs): the next additive ones
    for i = addBudget + 1, na do
        if #list >= max then break end
        list[#list + 1] = adds[i]
    end
    table.sort(list, byDist)
    return list
end

return NebulaCloudSystem
