local Registry            = require("Core.ECS.Registry")
local PhysicsComponents   = require("Modules.Physics.Components")
local CoreComponents      = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities   = require("Modules.CelestialObjects.Entities")

--- NebulaCloudSystem — local nebula and dust clouds (NebulaCloudComponent):
--- generates them round the planets of a star system from its seed, keeps a
--- sensor trigger round each in the physics world (which bodies are near or
--- inside one), answers the clouds' density at a point, and gives the renderer
--- the blobs nearest the eye each frame for the volumetric fog pass.
---@class NebulaCloudSystem
local NebulaCloudSystem = {
    clouds   = {}, -- [cloud entity id] = { entity = Entity, trigger = Trigger, planetId = EntityId }
    blobList = {}, -- reused per frame: the blobs handed to the renderer
}

---A blob as the renderer takes it: camera-relative centre, radii, signed
---density and tint (see RenderCoreSystem:setNebulaBlobs).
---@class NebulaRenderBlob
---@field x number
---@field y number
---@field z number
---@field radii Vec3f
---@field density number absolute (the cloud's density times the blob's); < 0 carves
---@field color Vec3f
---@field dist number from the eye to its surface, for keeping the nearest

local function lerp(range, t) return range[1] + (range[2] - range[1]) * t end

--- Generate the clouds of every planet in the registry that has none yet (the
--- star system's planets after SolarSystemVisualizer materialized them), each
--- by its planet's seed, and add their triggers to the physics world.
---@param physicsWorld Physics
function NebulaCloudSystem:populate(physicsWorld)
    local cfg = Config.gen.nebulaClouds
    -- Clouds of a system torn down since (the registry cleared) are gone
    for id, c in pairs(self.clouds) do
        if not c.entity:isValid() then self.clouds[id] = nil end
    end
    for planet in Registry:view(CelestialComponents.Planet) do
        local transform = planet:get(PhysicsComponents.Transform)
        local seedCmp = planet:get(CoreComponents.Seed)
        if transform and seedCmp and not self:_hasCloudOf(planet) then
            local rng = RNG.Create(seedCmp:getSeed() + 0x4E4542ULL)
            if rng:getUniform() < cfg.chancePerPlanet then
                local cloud = self:_makeCloud(planet, transform, rng, physicsWorld)
                Log.Debug("NebulaCloudSystem: a cloud of %d blobs, radius %.0f, by %s",
                    #cloud:get(CelestialComponents.NebulaCloud):getBlobs(),
                    cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius(), tostring(planet))
            end
        end
    end
end

---@param planet Entity
---@return boolean
function NebulaCloudSystem:_hasCloudOf(planet)
    for _, c in pairs(self.clouds) do
        if c.planetId == planet.id then return true end
    end
    return false
end

--- One cloud beside a planet: additive blobs scattered round its centre,
--- flattened and stretched at random, and a few carving blobs for lanes and
--- holes, all in one tint varied per blob.
---@param planet Entity
---@param transform TransformComponent
---@param rng RNG
---@param physicsWorld Physics
function NebulaCloudSystem:_makeCloud(planet, transform, rng, physicsWorld)
    local cfg = Config.gen.nebulaClouds
    local R = transform:getScale()
    local size = lerp(cfg.size, rng:getUniform()) * R
    local tint = cfg.tints[rng:getInt(1, #cfg.tints)]

    local function radii(scale)
        local long = size * scale
        local f1 = lerp(cfg.flatten, rng:getUniform())
        local f2 = lerp(cfg.flatten, rng:getUniform())
        -- one long axis, two shorter, in a random order
        local r = { long, long * f1, long * f2 }
        local i = rng:getInt(1, 3)
        r[1], r[i] = r[i], r[1]
        return Vec3f(r[1], r[2], r[3])
    end

    local blobs = {}
    for _ = 1, rng:getInt(cfg.blobs[1], cfg.blobs[2]) do
        local dir = rng:getDir3()
        local d = size * 0.55 * rng:getUniform() ^ 0.7
        local v = 0.85 + 0.3 * rng:getUniform()
        blobs[#blobs + 1] = {
            offset  = Vec3f(dir.x * d, dir.y * d, dir.z * d),
            radii   = radii(lerp({ 0.35, 0.7 }, rng:getUniform())),
            density = lerp({ 0.6, 1.0 }, rng:getUniform()),
            color   = Vec3f(tint[1] * v, tint[2] * v, tint[3] * v),
        }
    end
    for _ = 1, rng:getInt(cfg.carves[1], cfg.carves[2]) do
        local dir = rng:getDir3()
        local d = size * 0.45 * rng:getUniform()
        blobs[#blobs + 1] = {
            offset  = Vec3f(dir.x * d, dir.y * d, dir.z * d),
            radii   = radii(lerp({ 0.2, 0.45 }, rng:getUniform())),
            density = -lerp({ 0.7, 1.0 }, rng:getUniform()),
            color   = Vec3f(1, 1, 1),
        }
    end

    local cloud = CelestialEntities.NebulaCloud(rng:get31(), blobs, cfg.density)

    local dir = rng:getDir3()
    local dist = lerp(cfg.distance, rng:getUniform()) * R
    local c = transform:getPos()
    local pos = Position(c.x + dir.x * dist, c.y + dir.y * dist * 0.3, c.z + dir.z * dist)
    cloud:get(PhysicsComponents.Transform):setPos(pos)

    local trigger = Trigger.CreateSphere(cloud:get(CelestialComponents.NebulaCloud):getBoundingRadius())
    trigger:setPos(pos)
    if physicsWorld then physicsWorld:addTrigger(trigger) end
    self.clouds[cloud.id] = { entity = cloud, trigger = trigger, planetId = planet.id }
    return cloud
end

--- Forget the clouds (with their triggers) when the star system is torn down.
---@param physicsWorld Physics|nil
function NebulaCloudSystem:clear(physicsWorld)
    for _, c in pairs(self.clouds) do
        if physicsWorld then physicsWorld:removeTrigger(c.trigger) end
        if c.entity:isValid() then Registry:destroyEntity(c.entity) end
    end
    self.clouds = {}
end

--- The density of all clouds at a point, relative to the space haze's (0 outside every cloud).
---@param pos Position
---@return number
function NebulaCloudSystem:densityAt(pos)
    local total = 0
    for cloud in Registry:view(CelestialComponents.NebulaCloud) do
        local c = cloud:get(PhysicsComponents.Transform):getPos()
        local cmp = cloud:get(CelestialComponents.NebulaCloud)
        local rel = Vec3f(pos.x - c.x, pos.y - c.y, pos.z - c.z)
        if rel:length() < cmp:getBoundingRadius() then
            total = total + cmp:densityAt(rel)
        end
    end
    return total
end

--- Whether a body is inside a cloud: among the bodies the clouds' triggers hold
--- (Rapier's broad phase), the cloud's density where the body is.
---@param rb RigidBody
---@return boolean
function NebulaCloudSystem:isInside(rb)
    for _, entry in pairs(self.clouds) do
        local trigger, cloud = entry.trigger, entry.entity
        for i = 0, trigger:getContentsCount() - 1 do
            if trigger:getContents(i) == rb then
                local c = cloud:get(PhysicsComponents.Transform):getPos()
                local p = rb:getPos()
                local rel = Vec3f(p.x - c.x, p.y - c.y, p.z - c.z)
                if cloud:get(CelestialComponents.NebulaCloud):densityAt(rel) > 0.05 then return true end
            end
        end
    end
    return false
end

--- The blobs of the clouds nearest the eye, camera-relative, at most `max`
--- (the nearest by distance to their surface), for the volumetric fog pass.
---@param eye Position
---@param max integer
---@param maxDistance number
---@return NebulaRenderBlob[]
function NebulaCloudSystem:blobsNear(eye, max, maxDistance)
    local list, n = self.blobList, 0
    for cloud in Registry:view(CelestialComponents.NebulaCloud) do
        local transform = cloud:get(PhysicsComponents.Transform)
        local cmp = cloud:get(CelestialComponents.NebulaCloud)
        local rel = transform:getPos():relativeTo(eye)
        if rel:length() - cmp:getBoundingRadius() < maxDistance then
            for _, b in ipairs(cmp:getBlobs()) do
                n = n + 1
                local o = list[n] or {}
                list[n] = o
                o.x, o.y, o.z = rel.x + b.offset.x, rel.y + b.offset.y, rel.z + b.offset.z
                o.radii, o.color = b.radii, b.color
                o.density = cmp:getDensity() * b.density
                o.dist = math.sqrt(o.x * o.x + o.y * o.y + o.z * o.z) - math.max(b.radii.x, b.radii.y, b.radii.z)
            end
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    if n > max then
        table.sort(list, function(a, b) return a.dist < b.dist end)
        for i = n, max + 1, -1 do list[i] = nil end
    end
    return list
end

return NebulaCloudSystem
