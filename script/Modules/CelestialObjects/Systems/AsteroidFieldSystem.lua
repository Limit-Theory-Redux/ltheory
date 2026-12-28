local Registry            = require("Core.ECS.Registry")
local CoreComponents      = require("Modules.Core.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CelestialEntities   = require("Modules.CelestialObjects.Entities")
local RenderComp          = require("Modules.Rendering.Components").Render
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local AsteroidMeshPool    = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local AsteroidOre         = require("Modules.CelestialObjects.Systems.AsteroidOre")
local AsteroidSpinSystem  = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local Items               = require("Shared.Registries.Items")
local EconomySetup        = require("Modules.Economy.Managers.EconomySetup")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local Economy             = require("Modules.Economy.Components")
local FrameScheduler      = require("Shared.Tools.FrameScheduler")

--- AsteroidFieldSystem — spawns/despawns asteroid entities based on player distance.
--- Nearby asteroids become real entities (physics, selectable, mineable).
--- Distant asteroids are batch-rendered by AsteroidBeltRenderer.
---@class AsteroidFieldSystem
local AsteroidFieldSystem = {}

-- A rock becomes an entity when its surface is within SPAWN_RADIUS of the player (beyond the
-- pick range, `Config.game.playerAim.pickRangeM`), and leaves the scene past DESPAWN_RADIUS.
local SPAWN_RADIUS    = ScaleConfig:toGameUnits(50e3, "starSystem")
local DESPAWN_RADIUS  = ScaleConfig:toGameUnits(80e3, "starSystem")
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

--- The point the rocks of a belt or ring are placed from: a rock is at
--- (origin + its baked offset). Rings attach to a parent body (a planet) that
--- orbits, so their own transform goes stale as it moves: the origin is the
--- parent's current position when there is one, else the field's own. The
--- belt's draw, its shadow casters and the rocks spawned as entities all place
--- from it, so they meet.
---@param beltEntity Entity
---@return number, number, number origin x, y, z
function AsteroidFieldSystem.originOf(beltEntity)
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

-- A field's spawned rocks (index -> entity), found by the field's id: an Entity is a wrapper, and
-- another wrapper of the same field is another table key.
local function spawnedOf(beltEntity)
    for field, spawned in pairs(spawnedAsteroids) do
        if field.id == beltEntity.id then return spawned end
    end
    return nil
end

-- Spawned rocks' levels of detail: [entity id] = { lods = Mesh[], meshmat, render, scale, lod }
local spawnedLods = {}


-- A LodMesh's meshes by level of detail, made once (LodMesh:get makes a new mesh each call)
local lodListOf = setmetatable({}, { __mode = "k" })
local function lodsOf(lodMesh)
    local lods = lodListOf[lodMesh]
    if not lods then
        lods = {}
        for i = 1, #AsteroidMeshPool.getLodRanges() do lods[i] = AsteroidMeshPool.meshAt(lodMesh, i) end
        lodListOf[lodMesh] = lods
    end
    return lods
end
local timeSinceUpdate = 0
-- The seconds to the next look for rocks to make entities (`UPDATE_INTERVAL`, less in a dense field).
local interval = UPDATE_INTERVAL
local totalSpawned = 0       -- Global count across all belts/rings, without the held ones

-- Reused across calls (and across belts within one `update()`, since each
-- belt's collect immediately follows the previous belt's fully-drained
-- consumer loop below - never concurrent): holds the `n` nearest
-- candidates found by the most recent `collectNearCandidates` call,
-- ascending by distance, in candidateIdx[1..n]/candidateDistSq[1..n].
local candidateIdx = {}
local candidateDistSq = {}

---The squared distance from a point to a sphere's surface, from the squared distance to its centre (0
---inside it): the rocks are ranked by it, so a big rock whose surface is near gets its body before
---small ones whose centres are nearer.
---@param centreDistSq number
---@param radius number
---@return number
local function shrunkSq(centreDistSq, radius)
    local d = math.max(0, math.sqrt(centreDistSq) - radius)
    return d * d
end

---The largest rock radius of a field, kept on its angular index.
---@param index table
---@param asteroids table
---@return number
local function largestRadius(index, asteroids)
    if not index.maxScale then
        local m = 0
        for i = 1, #asteroids do m = math.max(m, asteroids[i].scale or 0) end
        index.maxScale = m
    end
    return index.maxScale
end

--- Find the `MAX_SPAWN_PER_UPDATE` nearest in-range, not-yet-spawned rocks of a
--- field, nearest first, via a bounded insertion sort (no per-rock tables, no
--- full sort), so the spawn cap is spent on the rocks actually near the player.
---
--- A field can hold 100k rocks and a system several fields, checked once a
--- second, so only rocks that can matter are looked at: the field's angular
--- buckets are walked outwards from the reference point's angle, and the walk
--- stops once no rock that far round could be in range or nearer than the
--- farthest candidate kept. A field out of range costs one test.
---@param beltCmp AsteroidBeltDataComponent
---@param beltPosX number
---@param beltPosY number
---@param beltPosZ number
---@param refX number
---@param refY number
---@param refZ number
---@param spawned table
---@return integer n candidateIdx[1..n]/candidateDistSq[1..n] are valid, ascending by distance to the rocks' surfaces
local function collectNearCandidates(beltCmp, beltPosX, beltPosY, beltPosZ, refX, refY, refZ, spawned)
    local asteroids = beltCmp:getAsteroidData()
    if #asteroids == 0 then return 0 end
    local k = MAX_SPAWN_PER_UPDATE
    local spawnDistSq = SPAWN_RADIUS * SPAWN_RADIUS
    local n = 0

    -- The reference point in the field's frame: its angle, distance from the
    -- axis and how far it is above the highest rock
    local index = beltCmp:angularIndex()
    local x, y, z = refX - beltPosX, refY - beltPosY, refZ - beltPosZ
    local v = -y * index.sin + z * index.cos
    local rho = math.sqrt(x * x + v * v)
    local above = math.max(0, math.abs(y * index.cos + z * index.sin) - index.maxH)
    local count = index.count
    local width = 2 * math.pi / count
    local home = math.floor((math.atan2(v, x) + math.pi) / width) % count
    local maxRadius = largestRadius(index, asteroids)

    for off = 0, math.floor(count / 2) do
        -- No rock `off` buckets round is nearer than this: more than off - 1
        -- buckets of angle away, between the band's radii
        local c = math.cos(math.max(0, off - 1) * width)
        local r = math.min(index.maxR, math.max(index.minR, rho * c))
        local least = rho * rho + r * r - 2 * rho * r * c + above * above
        -- The nearest any rock's surface can be: its centre's bound, less the largest radius.
        least = shrunkSq(math.max(0, least), maxRadius)
        if least >= spawnDistSq or (n == k and least >= candidateDistSq[n]) then break end

        local sides = (off == 0 or off * 2 == count) and 1 or 2
        for side = 1, sides do
            local bucket = index.buckets[(side == 1 and home + off or home - off) % count + 1]
            for j = 1, #bucket do
                local idx = bucket[j]
                if spawned[idx] == nil then
                    local a = asteroids[idx]
                    local dx = beltPosX + a.px - refX
                    local dy = beltPosY + a.py - refY
                    local dz = beltPosZ + a.pz - refZ
                    local radius = a.scale or 0
                    local centreSq = dx * dx + dy * dy + dz * dz
                    -- Out of reach by its centre less its radius: no root to take.
                    local reach = SPAWN_RADIUS + radius
                    local distSq = centreSq < reach * reach and shrunkSq(centreSq, radius) or spawnDistSq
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
        end
    end

    return n
end

--- Find the currently-spawned rock whose surface is farthest from the reference point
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
        if a and not a.holders then
            local dx = beltPosX + a.px - refX
            local dy = beltPosY + a.py - refY
            local dz = beltPosZ + a.pz - refZ
            local distSq = shrunkSq(dx * dx + dy * dy + dz * dz, a.scale or 0)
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
-- Simulated seconds now (the economy's clock, which regrowth runs on).
local function simNow()
    return require("Modules.Economy.Systems.MarketplaceSystem"):now()
end

--- What a field rock holds when full: its ore's units by its size and richness.
---@param a table its entry in the field's asteroid data
---@return integer
function AsteroidFieldSystem.fullOf(a)
    local radiusM = ScaleConfig:toRealMeters(a.scale, "starSystem")
    return (math.max(10, math.floor(Config.gen.asteroids.ore.unitsPerMetre * radiusM * (0.3 + (a.richness or 0)))))
end

--- What a field rock holds at `now`: full unless it was mined, else what was left when its entity
--- went, grown back since at the rate a rock grows back (`regrowSeconds` from empty to full).
---@param a table its entry in the field's asteroid data
---@param now number simulated seconds
---@return integer
function AsteroidFieldSystem.leftOf(a, now)
    local full = AsteroidFieldSystem.fullOf(a)
    if not a.left then return full end
    local grown = a.left + full / Config.gen.asteroids.ore.regrowSeconds * math.max(0, now - (a.leftAt or now))
    if grown >= full then
        a.left, a.leftAt = nil, nil
        return full
    end
    return (math.floor(grown))
end

-- Keeps what is left in a rock's entity on its entry in the field's data, before the entity goes.
local function keepMined(entity, a)
    local quantity = a and entity:get(Economy.Quantity)
    if not quantity then return end
    local left = quantity:getQuantity()
    if left < AsteroidFieldSystem.fullOf(a) then
        a.left, a.leftAt = left, simNow()
    else
        a.left, a.leftAt = nil, nil
    end
end

-- The physics world the spawned rocks are in (the last `update`'s).
local lastPhysicsWorld = nil

local function despawnAsteroid(entity, physicsWorld, a)
    keepMined(entity, a)
    spawnedLods[entity.id] = nil
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if rbCmp and rbCmp:getRigidBody() and physicsWorld then
        physicsWorld:removeRigidBody(rbCmp:getRigidBody())
    end
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

--- Makes a rock of a field an entity: seen, with a body, and mineable when it holds ore.
---@param beltEntity Entity
---@param beltCmp AsteroidBeltDataComponent
---@param idx integer
---@param a table its entry in the field's asteroid data
---@param beltPosX number the field's origin
---@param beltPosY number
---@param beltPosZ number
---@param physicsWorld Physics|nil
---@return Entity
local function spawnAsteroid(beltEntity, beltCmp, idx, a, beltPosX, beltPosY, beltPosZ, physicsWorld)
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
    -- The variant the belt's set picks for this rock (the one its instanced draw
    -- showed), turning from the rotation it showed there, on the same clock
    local set = beltCmp:getLodMesh()
    local spin = entity:add(AsteroidSpinSystem.spinFor(a.rotSeed, a.scale, true))
    local rotation = spin:rotationAt(AsteroidSpinSystem.clock())
    local variant = set:pick(a.rotSeed, a.scale, a.ore)
    local _, stream = AsteroidSpinSystem.baseRotation(a.rotSeed)
    local material = set:material(variant, a.ore, a.richness, AsteroidSpinSystem.ownOf(stream))
    local spots = variant.veins and variant.veins.spots
    -- Its meshes by level of detail; the one drawn follows its size on screen
    -- (updateLods), starting coarse
    local lods = lodsOf(variant.lodMesh)
    local mesh = lods[#lods]
    if mesh then
        local meshmat = { mesh = mesh, material = material }
        local render = entity:add(RenderComp({ meshmat }))
        render:setShadowLods(lods)
        -- It takes the place of the field's instance of it: no fade in.
        render:appearAtOnce()
        spawnedLods[entity.id] = { lods = lods, meshmat = meshmat, render = render, scale = a.scale, lod = #lods }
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

    -- Mineable when configured: its ore, as much as its size and richness hold, less
    -- what was mined from it before (grown back since), worked at its deposit sites
    if a.ore and Config.gen.asteroids.ore.mineableBelts then
        local full = AsteroidFieldSystem.fullOf(a)
        EconomySetup.equipAsteroid(entity, Items:getDefinition(a.ore), full,
            full / Config.gen.asteroids.ore.regrowSeconds, a.rotSeed, spots)
        entity:get(Economy.Quantity):setQuantity(AsteroidFieldSystem.leftOf(a, simNow()))
    end
    entity:add(CelestialComponents.FieldRock(beltEntity, idx))

    -- Attach to belt entity so map/label systems find it
    Registry:attachEntity(beltEntity, entity)
    return entity
end

--- Whether a ship still holds a rock (`hold`); a ship that is gone holds nothing any more, and a rock
--- let go counts among the player's again.
---@param a table its entry in the field's asteroid data
---@return boolean
local function stillHeld(a)
    if not a.holders then return false end
    for shipId in pairs(a.holders) do
        if not Registry:alive(shipId) then a.holders[shipId] = nil end
    end
    if next(a.holders) then return true end
    a.holders = nil
    totalSpawned = totalSpawned + 1
    return false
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
    lastPhysicsWorld = physicsWorld or lastPhysicsWorld

    timeSinceUpdate = timeSinceUpdate + dt
    if timeSinceUpdate < interval then return end
    timeSinceUpdate, interval = 0, UPDATE_INTERVAL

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
        if not spawnedOf(beltEntity) then spawnedAsteroids[beltEntity] = {} end

        -- Belt/ring render origin: rings are offset from their parent
        -- planet, whose position changes as it orbits (see originOf)
        local beltPosX, beltPosY, beltPosZ = AsteroidFieldSystem.originOf(beltEntity)
        local spawned = spawnedOf(beltEntity)

        -- Despawn distant, update positions for rings
        for idx, entity in pairs(spawned) do
            local a = asteroids[idx]
            if a then
                local dx = beltPosX + a.px - refX
                local dy = beltPosY + a.py - refY
                local dz = beltPosZ + a.pz - refZ
                local distSq = dx*dx + dy*dy + dz*dz

                local away = distSq > DESPAWN_RADIUS * DESPAWN_RADIUS
                if stillHeld(a) then
                    a.away = away or nil
                elseif away then
                    despawnAsteroid(entity, physicsWorld, a)
                    spawned[idx] = nil
                    totalSpawned = totalSpawned - 1
                    a.spawned, a.away = false, nil
                end
                -- Position updates handled by updatePositions() every frame
            end
        end

        -- Spawn nearby asteroids (rate-limited, global cap), nearest first:
        -- the cap is spent on the closest candidates, and when the cap is
        -- full the farthest spawned rock is evicted (with a hysteresis gap)
        -- so the real-entity set tracks the player's near field instead of
        -- leaving close rocks rendered as fake instanced ones.
        local candidateCount = collectNearCandidates(beltCmp, beltPosX, beltPosY, beltPosZ, refX, refY, refZ, spawned)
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
                        despawnAsteroid(farEntity, physicsWorld, asteroids[farthestIdx])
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

            local entity = spawnAsteroid(beltEntity, beltCmp, idx, a, beltPosX, beltPosY, beltPosZ, physicsWorld)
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
        -- Among more rocks than one look makes entities, a dense field has the next one sooner.
        if spawnedThisUpdate >= MAX_SPAWN_PER_UPDATE and beltEntity:get(CelestialComponents.DenseField) then
            interval = Config.gen.denseFields.spawnInterval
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
        local bx, by, bz = AsteroidFieldSystem.originOf(beltEntity)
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
    -- No camera (a headless test, a start not yet past its loading): no screen to measure on.
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    local fov = CameraManager:getFov() * 0.5 * (math.pi / 180)
    local ppu = 720 / (2 * math.tan(fov))
    local perCell = Config.gen.asteroids.lodPixelsPerCell or 1.5
    local nFinest = 0
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = AsteroidFieldSystem.originOf(beltEntity)
            for idx, entity in pairs(spawned) do
                local l, a = spawnedLods[entity.id], asteroids[idx]
                if l and a then
                    local dx, dy, dz = bx + a.px - eye.x, by + a.py - eye.y, bz + a.pz - eye.z
                    local d2 = dx * dx + dy * dy + dz * dz
                    -- Its width on screen (pixels), in grid cells of `perCell` pixels
                    local cells = 2 * l.scale * ppu / math.sqrt(math.max(d2, 1e-12)) / perCell
                    local li = AsteroidMeshPool.lodFor(cells, #l.lods)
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
        if mesh and l.meshmat.mesh ~= mesh then l.render:swapMesh(l.meshmat, mesh) end
    end
end

function AsteroidFieldSystem:getSpawnedEntities()
    local result = {}
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = AsteroidFieldSystem.originOf(beltEntity)
            for idx, entity in pairs(spawned) do
                local a = asteroids[idx]
                if a and not a.away then
                    table.insert(result, {
                        entity = entity,
                        label = AsteroidFieldSystem.rockName(idx),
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
    local spawned = spawnedOf(beltEntity)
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
---@field sigma number its band's spread across its plane (`AsteroidBeltData:getSigma`)
---@field plane number how far the point is from its plane
---@field r number its distance from the field's axis, in the plane
---@field entity Entity the belt or ring

--- The planet's ring a field is the rocks of: a ring's rocks are a field of their own, a child of the ring,
--- which holds the density and the optics. Nil for a star's belt.
---@param beltEntity Entity
---@return Entity|nil ring
local function ringOf(beltEntity)
    if beltEntity:get(CelestialComponents.Density) then return nil end
    local parentCmp = beltEntity:get(CoreComponents.Parent)
    return parentCmp and parentCmp:getParent() or nil
end

local function byPlane(a, b) return a.plane < b.plane end
local function byNear(a, b) return a.near < b.near end

--- The asteroid fields (rings, belts) whose band comes within `reach` of a
--- point, nearest plane first, at most `maxCount`. With `ringsOnly` the planets' rings alone: those have
--- dust the rocks' shafts show in (RenderCoreSystem:setDustFields, laid out as light/fog_fill's
--- `fieldDust` reads them), the space between a belt's rocks is clear.
---@param pos Position
---@param maxCount integer
---@param reach number world units
---@param ringsOnly boolean|nil
---@return AsteroidDustField[]
function AsteroidFieldSystem:dustFieldsNear(pos, maxCount, reach, ringsOnly)
    local fields = {}
    for beltEntity in Registry:view(CelestialComponents.AsteroidBeltData) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        local w = beltCmp:getWidth()
        if w > 0 then
            local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
            local x, y, z = pos.x - ox, pos.y - oy, pos.z - oz
            local h, r, nx, ny, nz = AsteroidFieldSystem.bandFrame(beltCmp, x, y, z)
            local R, sigma = beltCmp:getOrbitRadius(), beltCmp:getSigma()
            if math.abs(h) < 4 * sigma + reach and math.abs(r - R) < 0.5 * w + reach
                and not (ringsOnly and not ringOf(beltEntity)) then
                fields[#fields + 1] = {
                    x = -x, y = -y, z = -z, nx = nx, ny = ny, nz = nz,
                    radius = R, halfWidth = 0.5 * w, sigma = sigma, plane = math.abs(h), r = r, entity = beltEntity,
                }
            end
        end
    end
    table.sort(fields, byPlane)
    for i = #fields, maxCount + 1, -1 do fields[i] = nil end
    return fields
end

---@class AsteroidGravelDust
---@field x number @field y number @field z number the field's middle, relative to the point
---@field radius number how far out its dust reaches
---@field height number how far up and down
---@field seed number
---@field share number how thick it is, 0..1
---@field dist number

-- A dense field of this many rocks and more has all its dust.
local FULL_DUST_ROCKS = 3000

--- The dust of the dense fields of rocks (`DenseFieldLayout`) near a point, nearest first, at most `maxCount`: the
--- space fog draws it (light/fog_fill's `gravelDust`).
---@param pos Position
---@param maxCount integer
---@param reach number world units from a field's edge
---@return AsteroidGravelDust[]
function AsteroidFieldSystem:gravelDust(pos, maxCount, reach)
    local list = {}
    for entity, field in Registry:view(CelestialComponents.DenseField) do
        local spec = field:getSpec()
        local ox, oy, oz = AsteroidFieldSystem.originOf(entity)
        local x, y, z = ox - pos.x, oy - pos.y, oz - pos.z
        local radius = ScaleConfig:toGameUnits(spec.radiusM, "starSystem")
        local dist = math.sqrt(x * x + y * y + z * z) - radius
        -- As thick as its rocks are many: a handful round a station raise none
        local share = math.min(1, spec.count / FULL_DUST_ROCKS)
        if dist < reach and share > 0.1 then
            list[#list + 1] = { x = x, y = y, z = z, radius = 1.25 * radius, seed = spec.seed % 97, dist = dist,
                share = share, height = 1.6 * ScaleConfig:toGameUnits(spec.thickM, "starSystem") }
        end
    end
    table.sort(list, function(a, b) return a.dist < b.dist end)
    for i = #list, maxCount + 1, -1 do list[i] = nil end
    return list
end

---@class AsteroidDustBand
---@field x number @field y number @field z number the field's origin, relative to the point
---@field nx number @field ny number @field nz number its plane's normal
---@field radius number its band's mid radius
---@field halfWidth number
---@field sigma number its spread across its plane (`AsteroidBeltData:getSigma`)
---@field density number its ring's Density (0..1), 0.5 without one
---@field depth number|nil its ring's densest bands' normal optical depth (`RingOptics`)
---@field albedo number|nil its ring's particles' albedo (`RingOptics`)
---@field entity Entity

--- Every planet's ring's band as the space fog draws its dust from afar (light/fog_detail), at
--- most `maxCount`, those nearest `pos` for their size first: the distance to the band over the
--- band's outer radius.
---@param pos Position
---@param maxCount integer
---@return AsteroidDustBand[]
function AsteroidFieldSystem:dustBands(pos, maxCount)
    local bands = {}
    for beltEntity in Registry:view(CelestialComponents.AsteroidBeltData) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
        local w = beltCmp:getWidth()
        local ring = ringOf(beltEntity)
        if ring and w > 0 then
            local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
            local x, y, z = pos.x - ox, pos.y - oy, pos.z - oz
            local h, r, nx, ny, nz = AsteroidFieldSystem.bandFrame(beltCmp, x, y, z)
            local R = beltCmp:getOrbitRadius()
            local off = math.max(0, math.abs(r - R) - 0.5 * w)
            local densityCmp, optics = ring:get(CelestialComponents.Density), ring:get(CelestialComponents.RingOptics)
            bands[#bands + 1] = {
                x = -x, y = -y, z = -z, nx = nx, ny = ny, nz = nz,
                radius = R, halfWidth = 0.5 * w, sigma = beltCmp:getSigma(),
                density = densityCmp and densityCmp:getDensity() or 0.5,
                depth = optics and optics:getOpticalDepth(), albedo = optics and optics:getAlbedo(),
                near = math.sqrt(off * off + h * h) / (R + 0.5 * w), entity = beltEntity,
            }
        end
    end
    table.sort(bands, byNear)
    for i = #bands, maxCount + 1, -1 do bands[i] = nil end
    return bands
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
            local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
            for idx in pairs(spawned) do
                local a = asteroids[idx]
                if a and not a.away then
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
--- a gaussian across its plane, of the field's sigma (`AsteroidBeltData:getSigma`;
--- include/field_band in the shaders). With `reach`, the most anywhere within that
--- of the point.
---@param h number @param r number
---@param radius number the band's mid radius
---@param halfWidth number
---@param sigma number
---@param reach number|nil
---@return number
function AsteroidFieldSystem.bandDensity(h, r, radius, halfWidth, sigma, reach)
    reach = reach or 0
    local across = 1 - math.max(0, math.abs(r - radius) - reach) / halfWidth
    if across <= 0 then return 0 end
    local off = math.max(0, math.abs(h) - reach) / sigma
    return across * math.exp(-0.5 * off * off)
end

--- A rock's entry in its field's data by its index (it keeps it), whether or not it is an entity now.
---@param beltEntity Entity
---@param index integer
---@return table|nil rock Nil when the field is gone or the rock was cleared
function AsteroidFieldSystem.rockOf(beltEntity, index)
    local beltCmp = Registry:hasEntity(beltEntity) and beltEntity:get(CelestialComponents.AsteroidBeltData)
    local a = beltCmp and beltCmp:getAsteroidData()[index]
    return a and not a.cleared and a or nil
end

--- Where a rock of a field is now (it goes along with the field's planet).
---@param beltEntity Entity
---@param index integer
---@return Position|nil Nil as in `rockOf`
function AsteroidFieldSystem.rockPosition(beltEntity, index)
    local a = AsteroidFieldSystem.rockOf(beltEntity, index)
    if not a then return nil end
    local x, y, z = AsteroidFieldSystem.originOf(beltEntity)
    return (Position(x + a.px, y + a.py, z + a.pz))
end

--- The entity a rock of a field is now, while the player is near it.
---@param beltEntity Entity
---@param index integer
---@return Entity|nil
function AsteroidFieldSystem:rockEntity(beltEntity, index)
    local spawned = spawnedOf(beltEntity)
    local entity = spawned and spawned[index]
    return entity and Registry:hasEntity(entity) and entity or nil
end

--- Has a rock of a field be an entity for as long as a ship works it, wherever the player is: made now
--- if it is none, and kept until every ship that holds it lets go (`release`) or is gone. Held rocks don't
--- count against `MAX_SPAWNED_TOTAL`, and one far from the player (`away`) is none of the rocks around them.
---@param beltEntity Entity
---@param index integer
---@param ship Entity
---@return Entity|nil rock Nil as in `rockOf`
function AsteroidFieldSystem:hold(beltEntity, index, ship)
    local a = AsteroidFieldSystem.rockOf(beltEntity, index)
    if not a then return nil end
    local entity = self:rockEntity(beltEntity, index)
    if not entity then
        local spawned = spawnedOf(beltEntity)
        if not spawned then
            spawned = {}
            spawnedAsteroids[beltEntity] = spawned
        end
        local x, y, z = AsteroidFieldSystem.originOf(beltEntity)
        entity = spawnAsteroid(beltEntity, beltEntity:get(CelestialComponents.AsteroidBeltData), index, a, x, y, z,
            lastPhysicsWorld)
        spawned[index] = entity
        a.spawned, a.away = true, true
        a.holders = {}
    elseif not a.holders then
        a.holders = {}
        totalSpawned = totalSpawned - 1
    end
    a.holders[ship.id] = true
    return entity
end

--- Lets go of a rock a ship holds (`hold`): with no other ship on it and the player far, it leaves the
--- scene at the next `update`, what is left in it kept on its field.
---@param beltEntity Entity
---@param index integer
---@param ship Entity
function AsteroidFieldSystem:release(beltEntity, index, ship)
    local a = AsteroidFieldSystem.rockOf(beltEntity, index)
    if not a or not a.holders then return end
    a.holders[ship.id] = nil
    stillHeld(a)
end

--- Calls `each` with every rock of a field whose surface is within `reach` of a point. Only the rocks at
--- the angles round the field that can be are looked at (`angularIndex`).
---@param beltEntity Entity
---@param at Position
---@param reach number
---@param each fun(index: integer, rock: table, gap: number) `gap`: from the point to its surface, 0 inside it
---@return integer looked How many rocks it looked at
function AsteroidFieldSystem.eachWithin(beltEntity, at, reach, each)
    local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
    local asteroids = beltCmp and beltCmp:getAsteroidData()
    if not asteroids or #asteroids == 0 then return 0 end
    local index = beltCmp:angularIndex()
    local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
    local x, y, z = at.x - ox, at.y - oy, at.z - oz
    local far = reach + largestRadius(index, asteroids)
    local v, h = -y * index.sin + z * index.cos, y * index.cos + z * index.sin
    local rho = math.sqrt(x * x + v * v)
    if rho - far > index.maxR or rho + far < index.minR or math.abs(h) - far > index.maxH then return 0 end
    local count = index.count
    local width = 2 * math.pi / count
    local home = math.floor((math.atan2(v, x) + math.pi) / width) % count
    -- A rock within `far` of the point is at most this much round the axis from it.
    local span = rho > far and math.ceil(math.asin(far / rho) / width) or count
    span = math.min(span, math.floor(count / 2))
    local looked = 0
    for off = -span, span do
        -- Half way round is one bucket, not two.
        if not (off == -span and span * 2 == count) then
            for _, i in ipairs(index.buckets[(home + off) % count + 1]) do
                local a = asteroids[i]
                looked = looked + 1
                local dx, dy, dz = a.px - x, a.py - y, a.pz - z
                local gap = math.sqrt(dx * dx + dy * dy + dz * dz) - (a.scale or 0)
                if gap <= reach then each(i, a, math.max(0, gap)) end
            end
        end
    end
    return looked
end

--- The mesh a rock of a field shows, by level of detail (1 the finest), as its field's draw and its entity
--- pick it, and how it turns.
---@param beltEntity Entity
---@param index integer
---@return Mesh[]|nil lods Nil as in `rockOf`, or when the field draws from no variants
---@return SpinComponent|nil spin
function AsteroidFieldSystem.rockShape(beltEntity, index)
    local a = AsteroidFieldSystem.rockOf(beltEntity, index)
    local set = a and beltEntity:get(CelestialComponents.AsteroidBeltData):getLodMesh()
    if rawtype(set) ~= "table" or not set.variants then return nil end
    return lodsOf(set:pick(a.rotSeed, a.scale, a.ore).lodMesh), AsteroidSpinSystem.spinFor(a.rotSeed, a.scale)
end

--- The rock of a field a ray meets, the nearest, or else the one it passes closest beside.
---
--- Only rocks near enough to show are looked at: the field's angular buckets are walked outwards from the
--- ray's origin as in `collectNearCandidates`, until none that far round could span `least`.
---@param beltEntity Entity
---@param from Position
---@param dir Vec3f The ray's direction, a unit vector
---@param least number The least a rock spans: its radius over its distance
---@param beside number How far beside a rock the ray may pass, over the rock's distance
---@return integer|nil index
---@return number|nil off 0 when the ray meets it, else how far beside its surface, over its distance
---@return number|nil along How far along the ray it is
function AsteroidFieldSystem.rockAlong(beltEntity, from, dir, least, beside)
    local beltCmp = Registry:hasEntity(beltEntity) and beltEntity:get(CelestialComponents.AsteroidBeltData)
    local asteroids = beltCmp and beltCmp:getAsteroidData()
    if not asteroids or #asteroids == 0 then return nil end
    local index = beltCmp:angularIndex()
    local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
    local x, y, z = from.x - ox, from.y - oy, from.z - oz
    local ux, uy, uz = dir.x, dir.y, dir.z
    local v = -y * index.sin + z * index.cos
    local rho = math.sqrt(x * x + v * v)
    local above = math.max(0, math.abs(y * index.cos + z * index.sin) - index.maxH)
    local count, width = index.count, 2 * math.pi / index.count
    local home = math.floor((math.atan2(v, x) + math.pi) / width) % count
    -- The farthest its largest rock still spans `least`.
    local far = largestRadius(index, asteroids) / least
    local far2, least2 = far * far, least * least

    local best, bestOff, bestAlong = nil, beside, math.huge
    for away = 0, math.floor(count / 2) do
        local c = math.cos(math.max(0, away - 1) * width)
        local r = math.min(index.maxR, math.max(index.minR, rho * c))
        if rho * rho + r * r - 2 * rho * r * c + above * above > far2 then break end
        for side = 1, (away == 0 or away * 2 == count) and 1 or 2 do
            local bucket = index.buckets[(side == 1 and home + away or home - away) % count + 1]
            for j = 1, #bucket do
                local a = asteroids[bucket[j]]
                local dx, dy, dz = a.px - x, a.py - y, a.pz - z
                local along = dx * ux + dy * uy + dz * uz
                if along > 0 and not a.cleared then
                    local radius, d2 = a.scale or 0, dx * dx + dy * dy + dz * dz
                    local reach = radius + beside * along
                    local off2 = d2 - along * along
                    if off2 <= reach * reach and radius * radius >= least2 * d2 then
                        local off = math.max(0, math.sqrt(math.max(0, off2)) - radius) / along
                        if off < bestOff or (off == bestOff and along < bestAlong) then
                            best, bestOff, bestAlong = bucket[j], off, along
                        end
                    end
                end
            end
        end
    end
    if not best then return nil end
    return best, bestOff, bestAlong
end

--- What a rock of a field is called.
---@param index integer
---@return string
function AsteroidFieldSystem.rockName(index)
    return "Asteroid " .. index
end

--- The planet or moon a ring goes along with; nil for a belt round the star, which stands still.
---@param beltEntity Entity
---@return Entity|nil
function AsteroidFieldSystem.carrierOf(beltEntity)
    local entity = beltEntity
    for _ = 1, 4 do
        local parent = entity:get(CoreComponents.Parent)
        entity = parent and parent:getParent()
        if not entity then return nil end
        if entity:get(CelestialComponents.Planet) or entity:get(CelestialComponents.Moon) then
            local rb = entity:get(PhysicsComponents.RigidBody)
            return rb and rb:getRigidBody() and entity or nil
        end
    end
    return nil
end

--- Clears the rocks of a field whose surface comes within `radius` of `centre` (world): they are
--- marked `cleared` (`AsteroidBeltDataComponent:setCleared`, so every rock keeps its index and what was
--- mined from it), are not made entities, and a rock that is one now leaves the scene. With `redraw`, a
--- field whose rocks went has its draw built again without them (its draw is built after a clearance
--- applied as it is rolled). How many rocks went.
---@param beltEntity Entity
---@param centre Position
---@param radius number
---@param redraw boolean|nil
---@return integer cleared
function AsteroidFieldSystem:clearSphere(beltEntity, centre, radius, redraw)
    local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
    if not beltCmp or radius <= 0 then return 0 end
    local asteroids = beltCmp:getAsteroidData()
    local ox, oy, oz = AsteroidFieldSystem.originOf(beltEntity)
    local cx, cy, cz = centre.x - ox, centre.y - oy, centre.z - oz
    local spawned = spawnedOf(beltEntity) or {}
    local cleared = 0
    for idx, a in ipairs(asteroids) do
        if not a.cleared then
            local reach = radius + (a.scale or 0)
            local dx, dy, dz = a.px - cx, a.py - cy, a.pz - cz
            if dx * dx + dy * dy + dz * dz < reach * reach then
                beltCmp:setCleared(idx)
                cleared = cleared + 1
                local entity = spawned[idx]
                if entity then
                    if Registry:hasEntity(entity) then despawnAsteroid(entity, lastPhysicsWorld, a) end
                    spawned[idx] = nil
                    if a.holders then a.holders, a.away = nil, nil else totalSpawned = math.max(0, totalSpawned - 1) end
                end
            end
        end
    end
    if cleared > 0 and redraw then
        -- In a task, the field's draw is built again in a frame of its own.
        FrameScheduler:checkpoint()
        local render = beltEntity:get(RenderComp)
        if render and render:getRenderFn() then
            local AsteroidBeltRenderer = require("Modules.CelestialObjects.Systems.AsteroidBeltRenderer")
            local renderFn, shadowFn = AsteroidBeltRenderer.createRenderFn(asteroids, beltCmp:getLodMesh(),
                require("Modules.CelestialObjects.Managers.DenseFields").drawOptions(beltEntity))
            render:setRenderFn(renderFn, { BlendMode.Disabled })
            render:setShadowFn(shadowFn)
        end
    end
    if cleared > 0 then
        Log.Info("AsteroidFieldSystem: cleared %d rocks of a field round (%.0f, %.0f, %.0f)", cleared, centre.x,
            centre.y, centre.z)
    end
    return cleared
end

--- Takes the rocks of a field that are entities out of the scene, before the field itself goes.
---@param beltEntity Entity
---@param physicsWorld Physics
function AsteroidFieldSystem:dropField(beltEntity, physicsWorld)
    for field, spawned in pairs(spawnedAsteroids) do
        if field.id == beltEntity.id then
            local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
            local asteroids = beltCmp and beltCmp:getAsteroidData() or {}
            for idx, entity in pairs(spawned) do
                local a = asteroids[idx]
                if Registry:hasEntity(entity) then despawnAsteroid(entity, physicsWorld, a) end
                if not (a and a.holders) then totalSpawned = math.max(0, totalSpawned - 1) end
            end
            spawnedAsteroids[field] = nil
            return
        end
    end
end

--- Clean up all spawned entities (on regenerate, etc.)
---@param physicsWorld Physics

function AsteroidFieldSystem:cleanup(physicsWorld)
    spawnedLods = {}
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = Registry:hasEntity(beltEntity) and beltEntity:get(CelestialComponents.AsteroidBeltData)
        local asteroids = beltCmp and beltCmp:getAsteroidData()
        for idx, entity in pairs(spawned) do
            keepMined(entity, asteroids and asteroids[idx])
            if asteroids and asteroids[idx] then asteroids[idx].holders, asteroids[idx].away = nil, nil end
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

--- The rocks of a field that were mined: { index, left, leftAt, ... } (flat, by index), what its
--- spawned rocks hold now included.
---@param beltEntity Entity
---@return number[]
function AsteroidFieldSystem:minedOf(beltEntity)
    local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
    if not beltCmp then return {} end
    local asteroids = beltCmp:getAsteroidData()
    for idx, entity in pairs(spawnedOf(beltEntity) or {}) do
        if Registry:hasEntity(entity) then keepMined(entity, asteroids[idx]) end
    end
    local out = {}
    for idx, a in ipairs(asteroids) do
        if a.left then
            out[#out + 1], out[#out + 2], out[#out + 3] = idx, a.left, a.leftAt or 0
        end
    end
    return out
end

--- Sets what was mined from a field's rocks (`minedOf`'s list), on the field's data and on the
--- rocks that are entities now.
---@param beltEntity Entity
---@param mined number[]
function AsteroidFieldSystem:setMined(beltEntity, mined)
    local beltCmp = beltEntity:get(CelestialComponents.AsteroidBeltData)
    if not beltCmp then return end
    local asteroids = beltCmp:getAsteroidData()
    for _, a in ipairs(asteroids) do a.left, a.leftAt = nil, nil end
    for i = 1, #mined - 2, 3 do
        local a = asteroids[mined[i]]
        if a then a.left, a.leftAt = mined[i + 1], mined[i + 2] end
    end
    local now = simNow()
    for idx, entity in pairs(spawnedOf(beltEntity) or {}) do
        local quantity = Registry:hasEntity(entity) and entity:get(Economy.Quantity)
        if quantity and asteroids[idx] then quantity:setQuantity(AsteroidFieldSystem.leftOf(asteroids[idx], now)) end
    end
end

return AsteroidFieldSystem
