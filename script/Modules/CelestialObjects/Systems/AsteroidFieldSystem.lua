local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities   = require("Modules.CelestialObjects.Entities")
local RenderComp          = require("Modules.Rendering.Components").Render
local Materials           = require("Shared.Registries.Materials")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local AsteroidMeshPool    = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidOre         = require("Modules.CelestialObjects.Systems.AsteroidOre")
local AsteroidSpinSystem  = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local Items               = require("Shared.Registries.Items")
local EconomySetup        = require("Modules.Economy.Managers.EconomySetup")

--- AsteroidFieldSystem — spawns/despawns asteroid entities based on player distance.
--- Nearby asteroids become real entities (physics, selectable, mineable).
--- Distant asteroids are batch-rendered by AsteroidBeltRenderer.
---@class AsteroidFieldSystem
local AsteroidFieldSystem = {}

local SPAWN_RADIUS    = 50000    -- Spawn entities within this distance
local DESPAWN_RADIUS  = 80000    -- Remove beyond this (wide hysteresis)
local TRIMESH_RADIUS  = 1000     -- Upgrade to trimesh collider within this distance
local MAX_SPAWNED_TOTAL = 100    -- Max concurrent spawned entities ACROSS ALL belts/rings
local MAX_SPAWN_PER_UPDATE = 5   -- Max new entities to spawn per update
local UPDATE_INTERVAL = 1.0      -- Seconds between spawn checks

--- Allow benchmarks/tests to raise the spawn caps (module-local).
---@param total number Max concurrent spawned entities
---@param perUpdate number Max new entities per update
function AsteroidFieldSystem.setSpawnCaps(total, perUpdate)
    MAX_SPAWNED_TOTAL = total or 100
    MAX_SPAWN_PER_UPDATE = perUpdate or 5
end

--- Resolve the RENDER ORIGIN of a belt/ring entity: rings attach to a
--- parent body (planet) that ORBITS, so their own transform goes stale as
--- the parent moves. The world position of the belt's asteroids is
--- (origin + baked offset), with origin = the PARENT's current transform
--- when one exists, else the entity's own transform. This must match the
--- renderer's origin resolution or spawned entities would sit at a
--- different place than the drawn rocks.
---@param beltEntity Entity
---@return number, number, number origin x, y, z
local function getRenderOrigin(beltEntity)
    local originEntity = beltEntity
    local parentCmp = beltEntity:get(CoreComponents.Parent)
    if parentCmp then
        local p = parentCmp:getParent()
        if p and p:get(PhysicsComponents.Transform) then
            originEntity = p
        end
    end
    local t = originEntity:get(PhysicsComponents.Transform)
    if t then
        local p = t:getPos()
        return p.x, p.y, p.z
    end
    return 0, 0, 0
end

local spawnedAsteroids = {}  -- [beltEntity] = { [asteroidIndex] = entity }
-- Spawned rocks' levels of detail: [entity id] = { lods = Mesh[], meshmat, scale, lod }
local spawnedLods = {}


-- A LodMesh's meshes by level of detail, made once (LodMesh:get makes a new mesh each call)
local lodListOf = setmetatable({}, { __mode = "k" })
local function lodsOf(lodMesh)
    local lods = lodListOf[lodMesh]
    if not lods then
        lods = {}
        for i, r in ipairs(AsteroidMeshPool.getLodRanges()) do
            local mid = (r[1] + r[2]) * 0.5
            lods[i] = lodMesh:get(mid * mid)
        end
        lodListOf[lodMesh] = lods
    end
    return lods
end
local timeSinceUpdate = 0
local totalSpawned = 0       -- Global count across all belts/rings

-- Reused across calls (and across belts within one `update()`, since each
-- belt's collect immediately follows the previous belt's fully-drained
-- consumer loop below - never concurrent): holds the `n` nearest
-- candidates found by the most recent `collectNearCandidates` call,
-- ascending by distance, in candidateIdx[1..n]/candidateDistSq[1..n].
local candidateIdx = {}
local candidateDistSq = {}

--- Find the `MAX_SPAWN_PER_UPDATE` nearest in-range, not-yet-spawned
--- candidates, via a bounded insertion sort, so the spawn cap is spent on
--- the rocks actually near the player instead of whichever appear first in
--- data - without collecting or sorting the full in-range set first.
---
--- The consumer loop below never uses more than `MAX_SPAWN_PER_UPDATE`
--- candidates, but the belt itself can hold ~100k asteroids; collecting
--- every in-range one into a fresh `{idx, distSq}` table and running
--- `table.sort` over all of them (the previous approach) cost ~60ms and
--- ~100k throwaway tables per call on a 100k-asteroid belt, once per
--- second (UPDATE_INTERVAL) - a visible stutter, to pick 5. Keeping only
--- the current best `MAX_SPAWN_PER_UPDATE` via insertion is O(1) amortized
--- per candidate once the window fills (insertion only fires when a
--- candidate beats the current worst, which gets rare fast), so this is a
--- single allocation-free O(n) scan instead.
---@param asteroids table
---@param beltPosX number
---@param beltPosY number
---@param beltPosZ number
---@param refX number
---@param refY number
---@param refZ number
---@param spawned table
---@return integer n candidateIdx[1..n]/candidateDistSq[1..n] are valid, ascending by distance
local function collectNearCandidates(asteroids, beltPosX, beltPosY, beltPosZ, refX, refY, refZ, spawned)
    local k = MAX_SPAWN_PER_UPDATE
    local spawnDistSq = SPAWN_RADIUS * SPAWN_RADIUS
    local n = 0

    for idx, a in ipairs(asteroids) do
        if spawned[idx] == nil then
            local dx = beltPosX + a.px - refX
            local dy = beltPosY + a.py - refY
            local dz = beltPosZ + a.pz - refZ
            local distSq = dx * dx + dy * dy + dz * dz
            if distSq < spawnDistSq and (n < k or distSq < candidateDistSq[n]) then
                -- Insert into the sorted window, dropping the current
                -- worst (position n) when it's already full.
                local i = n < k and n + 1 or n
                while i > 1 and candidateDistSq[i - 1] > distSq do
                    candidateIdx[i], candidateDistSq[i] = candidateIdx[i - 1], candidateDistSq[i - 1]
                    i = i - 1
                end
                candidateIdx[i], candidateDistSq[i] = idx, distSq
                if n < k then n = n + 1 end
            end
        end
    end

    return n
end

--- Find the currently-spawned rock farthest from the reference point
--- (across all belts) so the cap can make room for closer candidates.
---@param asteroids table
---@param beltPosX number
---@param beltPosY number
---@param beltPosZ number
---@param refX number
---@param refY number
---@param refZ number
---@param spawned table
---@return integer|nil idx, number farthestDistSq
local function findFarthestSpawned(asteroids, beltPosX, beltPosY, beltPosZ, refX, refY, refZ, spawned)
    local farthestIdx, farthestDistSq = nil, -1
    for idx, entity in pairs(spawned) do
        local a = asteroids[idx]
        if a then
            local dx = beltPosX + a.px - refX
            local dy = beltPosY + a.py - refY
            local dz = beltPosZ + a.pz - refZ
            local distSq = dx*dx + dy*dy + dz*dz
            if distSq > farthestDistSq then
                farthestDistSq = distSq
                farthestIdx = idx
            end
        end
    end
    return farthestIdx, farthestDistSq
end

-- Eviction gap: only evict when the candidate is at least this much
-- closer than the farthest currently-spawned rock (avoids churn).
local EVICT_GAP_SQ = 0.25

--- Despawn a spawned asteroid entity (removes body from the world).
---@param entity Entity
---@param physicsWorld Physics|nil
local function despawnAsteroid(entity, physicsWorld)
    spawnedLods[entity.id] = nil
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if rbCmp and rbCmp:getRigidBody() and physicsWorld then
        physicsWorld:removeRigidBody(rbCmp:getRigidBody())
    end
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

--- Update: check distances, spawn/despawn asteroid entities
---@param dt number
---@param beltEntities table Array of belt entities with AsteroidBeltComponent
---@param physicsWorld Physics
---@param refEntity Entity|nil Entity to measure distance from (player ship).
---        Falls back to the active camera eye. A stable reference (ship,
---        not camera) prevents the map camera from despawning everything
---        when it activates and re-spawning it on return.
function AsteroidFieldSystem:update(dt, beltEntities, physicsWorld, refEntity)
    if not beltEntities or #beltEntities == 0 then return end

    timeSinceUpdate = timeSinceUpdate + dt
    if timeSinceUpdate < UPDATE_INTERVAL then return end
    timeSinceUpdate = 0

    local refX, refY, refZ
    if refEntity then
        local rbCmp = refEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            local p = rb:getPos()
            refX, refY, refZ = p.x, p.y, p.z
        end
    end
    if not refX then
        local eye = CameraManager:getEye()
        if not eye then return end
        refX, refY, refZ = eye.x, eye.y, eye.z
    end

    for _, beltEntity in ipairs(beltEntities) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if not beltCmp then goto next_belt end

        local asteroids = beltCmp:getAsteroidData()
        if not spawnedAsteroids[beltEntity] then
            spawnedAsteroids[beltEntity] = {}
        end

        -- Belt/ring render origin: rings are offset from their parent
        -- planet, whose position changes as it orbits (see getRenderOrigin)
        local beltPosX, beltPosY, beltPosZ = getRenderOrigin(beltEntity)
        local spawned = spawnedAsteroids[beltEntity]

        -- Despawn distant, update positions for rings
        for idx, entity in pairs(spawned) do
            local a = asteroids[idx]
            if a then
                local dx = beltPosX + a.px - refX
                local dy = beltPosY + a.py - refY
                local dz = beltPosZ + a.pz - refZ
                local distSq = dx*dx + dy*dy + dz*dz

                if distSq > DESPAWN_RADIUS * DESPAWN_RADIUS then
                    despawnAsteroid(entity, physicsWorld)
                    spawned[idx] = nil
                    totalSpawned = totalSpawned - 1
                    a.spawned = false
                end
                -- Position updates handled by updatePositions() every frame
            end
        end

        -- Spawn nearby asteroids (rate-limited, global cap), nearest first:
        -- the cap is spent on the closest candidates, and when the cap is
        -- full the farthest spawned rock is evicted (with a hysteresis gap)
        -- so the real-entity set tracks the player's near field instead of
        -- leaving close rocks rendered as fake instanced ones.
        local candidateCount = collectNearCandidates(asteroids, beltPosX, beltPosY, beltPosZ, refX, refY, refZ, spawned)
        local spawnedThisUpdate = 0
        for c = 1, candidateCount do
            if spawnedThisUpdate >= MAX_SPAWN_PER_UPDATE then break end

            if totalSpawned >= MAX_SPAWNED_TOTAL then
                -- Make room: evict the farthest currently-spawned rock if
                -- the candidate is meaningfully closer (4x in distSq).
                local farthestIdx, farthestDistSq = findFarthestSpawned(
                    asteroids, beltPosX, beltPosY, beltPosZ, refX, refY, refZ, spawned)
                if farthestIdx and farthestDistSq > candidateDistSq[c] * (1.0 / EVICT_GAP_SQ) then
                    local farEntity = spawned[farthestIdx]
                    if farEntity then
                        despawnAsteroid(farEntity, physicsWorld)
                        spawned[farthestIdx] = nil
                        totalSpawned = totalSpawned - 1
                        local farA = asteroids[farthestIdx]
                        if farA then farA.spawned = false end
                    end
                else
                    break -- cap reached, no meaningful room: stop
                end
            end

            local idx = candidateIdx[c]
            local a = asteroids[idx]
            if not a then goto next_candidate end

            -- Simple static asteroid entity
            local worldX = beltPosX + a.px
            local worldY = beltPosY + a.py
            local worldZ = beltPosZ + a.pz

            local entity = CelestialEntities.Asteroid(a.rotSeed)

            local transform = entity:get(PhysicsComponents.Transform)
            transform:setPos(Position(worldX, worldY, worldZ))
            transform:setScale(a.scale)

            -- Mesh from pool + asteroid material. The constructor's render component holds no
            -- mesh, so it is removed first: a component added over another would leave the old
            -- one in the registry's dense storage.
            entity:remove(RenderComp)
            -- A belt drawn from a variant set shows the variant the set picks for
            -- this rock (the same one its instanced draw showed)
            local meshes = beltCmp:getLodMesh() or AsteroidMeshPool:getFromSeed(a.rotSeed)
            local mesh, material, spots
            -- The rotation its instanced draw showed: procedural belts spin (this system
            -- keeps turning it, from the same clock), legacy ones only keep their start
            local spin
            local rotation = AsteroidSpinSystem.baseRotation(a.rotSeed)
            -- Its meshes by level of detail; the one drawn follows its size on screen
            -- (updateLods), starting coarse
            local lods
            if rawtype(meshes) == "table" and meshes.pick then
                spin = entity:add(AsteroidSpinSystem.spinFor(a.rotSeed, a.scale, true))
                rotation = spin:rotationAt(AsteroidSpinSystem.clock())
                local variant = meshes:pick(a.rotSeed, a.scale, a.ore)
                lods = lodsOf(variant.lodMesh)
                material = meshes:material(variant, a.ore, a.richness)
                spots = variant.veins and variant.veins.spots
            else
                lods = meshes and lodsOf(meshes)
                material = Materials.Asteroid:instance()
            end
            mesh = lods and lods[#lods]
            if mesh then
                local meshmat = { mesh = mesh, material = material }
                local render = entity:add(RenderComp({ meshmat }))
                render:setShadowLods(lods)
                spawnedLods[entity.id] = { lods = lods, meshmat = meshmat, scale = a.scale, lod = #lods }
            end

            -- Sphere collider
            local rb = RigidBody.CreateSphere()
            rb:setKinematic(true)
            rb:setPos(Position(worldX, worldY, worldZ))
            rb:setRot(rotation)
            rb:setScale(a.scale)
            local rbCmp = entity:add(PhysicsComponents.RigidBody())
            rbCmp:setRigidBody(rb)
            if physicsWorld then
                physicsWorld:addRigidBody(rb)
            end

            -- Mineable when configured: its ore, as much as its size and richness hold,
            -- worked at its deposit sites
            if a.ore and Config.gen.asteroids.ore.mineableBelts then
                local quantity = math.max(10, math.floor(200 * a.scale * (0.3 + a.richness)))
                EconomySetup.equipAsteroid(entity, Items:getDefinition(a.ore), quantity, 0, a.rotSeed,
                    spots)
            end

            -- Attach to belt entity so map/label systems find it
            Registry:attachEntity(beltEntity, entity)

            spawned[idx] = entity
            a.spawned = true
            totalSpawned = totalSpawned + 1
            spawnedThisUpdate = spawnedThisUpdate + 1

            if totalSpawned <= 5 then
                Log.Info("AsteroidField: spawned entity %d at (%.0f, %.0f, %.0f) scale=%.1f",
                    idx, beltPosX + a.px, beltPosY + a.py, beltPosZ + a.pz, a.scale)
            end

            ::next_candidate::
        end

        ::next_belt::
    end
end

--- Get all currently spawned asteroid entities (for map, labels, etc.)
---@return table Array of { entity, label, pos }
--- Update all spawned asteroid positions every frame (follows parent movement)
--- Also handles trimesh collider upgrade/downgrade based on distance
function AsteroidFieldSystem:updatePositions()
    self:updateLods()
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if not beltCmp then goto next_pos end
        local asteroids = beltCmp:getAsteroidData()
        local bx, by, bz = getRenderOrigin(beltEntity)
        local clock = AsteroidSpinSystem.clock()
        for idx, entity in pairs(spawned) do
            local a = asteroids[idx]
            if a then
                local worldPos = Position(bx + a.px, by + a.py, bz + a.pz)
                local t = entity:get(PhysicsComponents.Transform)
                if t then t:setPos(worldPos) end
                local rbCmp = entity:get(PhysicsComponents.RigidBody)
                local rb = rbCmp and rbCmp:getRigidBody()
                if rb then
                    -- A kinematic target, so physics sees the asteroid's velocity as the belt
                    -- moves and as it spins (the rotation its instanced draw had, turning on)
                    local spin = entity:get(CelestialComponents.Spin)
                    rb:setKinematicTarget(worldPos, spin and spin:rotationAt(clock) or rb:getRot())
                end
            end
        end
        ::next_pos::
    end
end

-- Reused by updateLods: the rocks that would draw the finest LOD, and their distances
local finest, finestD2 = {}, {}

--- Each spawned rock draws the coarsest LOD whose grid still has a cell every
--- `lodPixelsPerCell` pixels across the rock on screen (at 720 lines, as the
--- belt's rocks measure it), with at most `fieldFinestMax` at the finest at once,
--- the nearest first.
function AsteroidFieldSystem:updateLods()
    local eye = CameraManager:getEye()
    if not eye then return end
    local fov = CameraManager:getFov() * 0.5 * (math.pi / 180)
    local ppu = 720 / (2 * math.tan(fov))
    local resolutions = Config.gen.asteroids.lodResolutions
    local perCell = Config.gen.asteroids.lodPixelsPerCell or 1.5
    local nFinest = 0
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = getRenderOrigin(beltEntity)
            for idx, entity in pairs(spawned) do
                local l, a = spawnedLods[entity.id], asteroids[idx]
                if l and a then
                    local dx, dy, dz = bx + a.px - eye.x, by + a.py - eye.y, bz + a.pz - eye.z
                    local d2 = dx * dx + dy * dy + dz * dz
                    -- Its width on screen (pixels), in grid cells of `perCell` pixels
                    local cells = 2 * l.scale * ppu / math.sqrt(math.max(d2, 1e-12)) / perCell
                    local li = #l.lods
                    while li > 1 and (resolutions[li] or 0) < cells do li = li - 1 end
                    if li == 1 then
                        nFinest = nFinest + 1
                        finest[nFinest], finestD2[nFinest] = l, d2
                        li = 2
                    end
                    l.lod = li
                end
            end
        end
    end
    -- The nearest few of those that would draw the finest do
    local cap = Config.gen.asteroids.fieldFinestMax or 4
    for k = 1, math.min(cap, nFinest) do
        local best = k
        for j = k + 1, nFinest do
            if finestD2[j] < finestD2[best] then best = j end
        end
        finest[k], finest[best] = finest[best], finest[k]
        finestD2[k], finestD2[best] = finestD2[best], finestD2[k]
        finest[k].lod = 1
    end
    for i = 1, nFinest do finest[i] = nil end
    for _, l in pairs(spawnedLods) do
        local mesh = l.lods[l.lod]
        if mesh and l.meshmat.mesh ~= mesh then l.meshmat.mesh = mesh end
    end
end

function AsteroidFieldSystem:getSpawnedEntities()
    local result = {}
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = getRenderOrigin(beltEntity)
            for idx, entity in pairs(spawned) do
                local a = asteroids[idx]
                if a then
                    table.insert(result, {
                        entity = entity,
                        label = "Asteroid " .. idx,
                        pos = Position(bx + a.px, by + a.py, bz + a.pz),
                        scale = a.scale,
                    })
                end
            end
        end
    end
    return result
end

--- Spawned asteroid indices for a belt (small set: capped by MAX_SPAWNED_TOTAL).
--- The belt renderer uses this to build a flat spawned-flag array once per
--- frame instead of reading a per-asteroid table field in its hot loop.
---@param beltEntity Entity
---@return table indices Array of asteroid indices (1-based into asteroid data)
function AsteroidFieldSystem:getSpawnedIndices(beltEntity)
    local spawned = spawnedAsteroids[beltEntity]
    if not spawned then return {} end
    local result = {}
    for idx in pairs(spawned) do
        result[#result + 1] = idx
    end
    return result
end

---@class AsteroidDustField
---@field x number the field's origin relative to the point
---@field y number
---@field z number
---@field nx number the normal of its plane
---@field ny number
---@field nz number
---@field radius number its band's mid radius
---@field halfWidth number half its band's width
---@field plane number how far the point is from its plane
---@field r number its distance from the field's axis, in the plane
---@field entity Entity the belt or ring

--- The asteroid fields (rings, belts) whose band comes within `reach` of a
--- point, nearest plane first, at most `maxCount`: the dust the rocks'
--- shafts show in (RenderCoreSystem:setDustFields). Their layout follows
--- AsteroidBeltDataComponent:densityAt.
---@param pos Position
---@param maxCount integer
---@param reach number world units
---@return AsteroidDustField[]
function AsteroidFieldSystem:dustFieldsNear(pos, maxCount, reach)
    local fields = {}
    for beltEntity in Registry:view(CelestialComponents.AsteroidBeltData) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        local w = beltCmp:getWidth()
        if w > 0 then
            local ox, oy, oz = getRenderOrigin(beltEntity)
            local x, y, z = pos.x - ox, pos.y - oy, pos.z - oz
            local h, r, nx, ny, nz = AsteroidFieldSystem.bandFrame(beltCmp, x, y, z)
            local R = beltCmp:getOrbitRadius()
            if math.abs(h) < 4 * 0.08 * w + reach and math.abs(r - R) < 0.5 * w + reach then
                fields[#fields + 1] = {
                    x = -x, y = -y, z = -z, nx = nx, ny = ny, nz = nz,
                    radius = R, halfWidth = 0.5 * w, plane = math.abs(h), r = r, entity = beltEntity,
                }
            end
        end
    end
    table.sort(fields, function(a, b) return a.plane < b.plane end)
    for i = #fields, maxCount + 1, -1 do fields[i] = nil end
    return fields
end

---@class AsteroidNearRock
---@field belt Entity the belt or ring the rock is in
---@field rock table its entry in the field's asteroid data (px, py, pz relative to the field's origin, scale)
---@field distSq number its centre's squared distance from the point, when picked

--- The spawned rocks (the belt rocks nearest the player) nearest a point, at
--- most `maxCount`, nearest first, into `out` (reused; entries past the count
--- are left as they were).
---@param x number @param y number @param z number the point
---@param maxCount integer
---@param out AsteroidNearRock[]
---@return integer count
function AsteroidFieldSystem:nearestRocks(x, y, z, maxCount, out)
    local n = 0
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local ox, oy, oz = getRenderOrigin(beltEntity)
            for idx in pairs(spawned) do
                local a = asteroids[idx]
                if a then
                    local dx, dy, dz = ox + a.px - x, oy + a.py - y, oz + a.pz - z
                    local d = dx * dx + dy * dy + dz * dz
                    if n < maxCount or d < out[n].distSq then
                        -- Insert into the sorted window, dropping the farthest once it is full
                        local i = n < maxCount and n + 1 or n
                        if n < maxCount then n = n + 1 end
                        local slot = out[i] or {}
                        while i > 1 and out[i - 1].distSq > d do
                            out[i] = out[i - 1]
                            i = i - 1
                        end
                        slot.belt, slot.rock, slot.distSq = beltEntity, a, d
                        out[i] = slot
                    end
                end
            end
        end
    end
    return n
end

--- A point relative to a field's origin in its band's frame: how far off the
--- field's plane it is (signed), its distance from the field's axis within the
--- plane, and the plane's normal (its rocks lie turned about +x by the field's
--- inclination).
---@param beltCmp AsteroidBeltDataComponent
---@param x number @param y number @param z number
---@return number h, number r, number nx, number ny, number nz
function AsteroidFieldSystem.bandFrame(beltCmp, x, y, z)
    local incl = beltCmp:getInclination()
    local nx, ny, nz = 0, math.cos(incl), math.sin(incl)
    local h = x * nx + y * ny + z * nz
    local px, py, pz = x - h * nx, y - h * ny, z - h * nz
    return h, math.sqrt(px * px + py * py + pz * pz), nx, ny, nz
end

--- How dense a field's band is (0..1) at `h` off its plane and `r` from its axis
--- (bandFrame), laid out as its rocks are: a triangle across the band's width and
--- a gaussian across its plane, with a sigma of 8% of the width (include/field_band
--- in the shaders). With `reach`, the most anywhere within that of the point.
---@param h number @param r number
---@param radius number the band's mid radius
---@param halfWidth number
---@param reach number|nil
---@return number
function AsteroidFieldSystem.bandDensity(h, r, radius, halfWidth, reach)
    reach = reach or 0
    local across = 1 - math.max(0, math.abs(r - radius) - reach) / halfWidth
    if across <= 0 then return 0 end
    local off = math.max(0, math.abs(h) - reach) / (0.16 * halfWidth)
    return across * math.exp(-0.5 * off * off)
end

--- The point the rocks of a belt or ring are placed from (see getRenderOrigin).
---@param beltEntity Entity
---@return number, number, number
function AsteroidFieldSystem.originOf(beltEntity)
    return getRenderOrigin(beltEntity)
end

--- Clean up all spawned entities (on regenerate, etc.)
---@param physicsWorld Physics

function AsteroidFieldSystem:cleanup(physicsWorld)
    spawnedLods = {}
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        for idx, entity in pairs(spawned) do
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() and physicsWorld then
                physicsWorld:removeRigidBody(rbCmp:getRigidBody())
            end
            Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    spawnedAsteroids = {}
    totalSpawned = 0
end

return AsteroidFieldSystem
