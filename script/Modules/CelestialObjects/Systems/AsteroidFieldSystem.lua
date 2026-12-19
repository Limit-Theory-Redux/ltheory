local Registry          = require("Core.ECS.Registry")
local Entity            = require("Core.ECS.Entity")
local CoreComponents    = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local RenderComp        = require("Modules.Rendering.Components").Render
local Materials         = require("Shared.Registries.Materials")
local CameraManager     = require("Modules.Cameras.Managers.CameraManager")
local AsteroidMeshPool  = require("Modules.CelestialObjects.Systems.AsteroidMeshPool")
local EconomyComponents = require("Modules.Economy.Components")
local AsteroidOre       = require("Shared.Helpers.AsteroidOre")
local AsteroidMotion    = require("Modules.CelestialObjects.Systems.AsteroidMotion")
local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
local ConstructComponents = require("Modules.Constructs.Components")
local Units             = require("Shared.Units")

--- AsteroidFieldSystem — spawns/despawns asteroid entities based on player distance.
--- Nearby asteroids become real entities (physics, selectable, mineable).
--- Distant asteroids are batch-rendered by AsteroidBeltRenderer.
---
--- While the player's travel drive is engaged the rocks are only drawn:
--- every entity goes but those within `travelDrive.asteroidKeepRadius` of
--- where the autopilot is taking the ship, which are kept and spawned round
--- the destination instead, so nothing on the way is there to hit or to
--- steer round. Back at normal speed they spawn round the ship again, but
--- never one overlapping it (`asteroidClearance` beyond its hull).
---@class AsteroidFieldSystem
local AsteroidFieldSystem = {}

local SPAWN_RADIUS    = Units.km(1200) -- Spawn entities within this distance (past the overview's radar)
local DESPAWN_RADIUS  = Units.km(1600) -- Remove beyond this (hysteresis)
local MAX_SPAWNED_TOTAL = 150    -- Max concurrent spawned entities ACROSS ALL belts/rings
local MAX_SPAWN_PER_UPDATE = 12  -- Max new entities to spawn per update
-- Just out of warp (or the first check in a system) the ship may be in
-- among the rocks already: this many at once, so the near ones are solid
-- and targetable straight away rather than over the next few seconds
local LANDING_SPAWN_BURST = 48
local UPDATE_INTERVAL = 0.5      -- Seconds between spawn checks

--- Allow benchmarks/tests to raise the spawn caps (module-local).
---@param total number Max concurrent spawned entities
---@param perUpdate number Max new entities per update
function AsteroidFieldSystem.setSpawnCaps(total, perUpdate)
    MAX_SPAWNED_TOTAL = total or 150
    MAX_SPAWN_PER_UPDATE = perUpdate or 12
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

---@class RockIndexEntry
---@field asteroids table the belt's rock list it was built from
---@field index RockIndex
---@field reach number the largest rock's size plus its drift: how much wider than its own reach to ask

-- Each belt's rocks in a grid (RockIndex, Rust): built once per rock list,
-- at the rocks' resting places relative to the belt's origin
---@type table<Entity, RockIndexEntry>
local rockIndexes = setmetatable({}, { __mode = "k" })

--- The grid of a belt's rocks.
---@param beltEntity Entity
---@param asteroids table
---@return RockIndexEntry
local function rockIndexOf(beltEntity, asteroids)
    local entry = rockIndexes[beltEntity]
    if entry and entry.asteroids == asteroids then return entry end
    local index = entry and entry.index or RockIndex.Create()
    index:clear(SPAWN_RADIUS)
    local maxScale = 0
    for _, a in ipairs(asteroids) do
        index:add(a.px, a.py, a.pz)
        if (a.scale or 0) > maxScale then maxScale = a.scale end
    end
    entry = { asteroids = asteroids, index = index, reach = maxScale * (1.15 + AsteroidMotion.DRIFT_SHARE) }
    rockIndexes[beltEntity] = entry
    return entry
end

--- A place `r` clear of every rock of the belts (drawn or solid): `pos`
--- itself when nothing is in the way, else moved out from the rocks it is
--- in, a few passes over for rocks it is pushed into.
---@param beltEntities Entity[]
---@param x number
---@param y number
---@param z number
---@param r number
---@return number x, number y, number z, boolean moved
local function clearOfRocks(beltEntities, x, y, z, r)
    local moved = false
    for _ = 1, 6 do
        local hit = false
        for _, beltEntity in ipairs(beltEntities) do
            local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
            if beltCmp then
                local bx, by, bz = getRenderOrigin(beltEntity)
                local asteroids = beltCmp:getAsteroidData()
                -- Only the rocks that could reach the place (the grid's)
                local rocks = rockIndexOf(beltEntity, asteroids)
                local index = rocks.index
                for f = 0, index:within(x - bx, y - by, z - bz, r + rocks.reach) - 1 do
                    local a = asteroids[index:getFound(f) + 1]
                    local mx, my, mz = AsteroidMotion.offset(a)
                    local dx, dy, dz = x - (bx + a.px + mx), y - (by + a.py + my), z - (bz + a.pz + mz)
                    local reach = r + (a.scale or 0) * 1.15
                    local d2 = dx * dx + dy * dy + dz * dz
                    if d2 < reach * reach then
                        local d = math.sqrt(d2)
                        if d < 1e-6 then dx, dy, dz, d = 0, 1, 0, 1 end
                        -- Out along the line from the rock's heart
                        local push = (reach - d) * 1.05
                        x, y, z = x + dx / d * push, y + dy / d * push, z + dz / d * push
                        hit, moved = true, true
                    end
                end
            end
        end
        if not hit then break end
    end
    return x, y, z, moved
end

local spawnedAsteroids = {}  -- [beltEntity] = { [asteroidIndex] = entity }
local timeSinceUpdate = 0
local wasWarping = false     -- the drive engaged at the last update
local clearedFor = nil       -- the warp destination already moved clear of the rocks
local totalSpawned = 0       -- Global count across all belts/rings

-- Reused across calls (and across belts within one `update()`, since each
-- belt's collect immediately follows the previous belt's fully-drained
-- consumer loop below - never concurrent): holds the `n` nearest
-- candidates found by the most recent `collectNearCandidates` call,
-- ascending by distance, in candidateIdx[1..n]/candidateDistSq[1..n].
local candidateIdx = {}
local candidateDistSq = {}

--- Find the `k` nearest in-range, not-yet-spawned candidates of a belt,
--- nearest first, so the spawn cap is spent on the rocks actually near the
--- player. The belt's grid (RockIndex) hands over the nearest few; the
--- real ones and any in the `clear` sphere are passed over.
---@param beltEntity Entity
---@param asteroids table
---@param beltPosX number
---@param beltPosY number
---@param beltPosZ number
---@param refX number
---@param refY number
---@param refZ number
---@param spawned table
---@param spawnedCount integer how many of the belt's rocks are real
---@param spawnRadius number
---@param clear { x: number, y: number, z: number, r: number }|nil no rock within `r` of this point (beyond the rock's own size)
---@param k integer how many to find at most
---@return integer n candidateIdx[1..n]/candidateDistSq[1..n] are valid, ascending by distance
local function collectNearCandidates(beltEntity, asteroids, beltPosX, beltPosY, beltPosZ, refX, refY, refZ,
                                     spawned, spawnedCount, spawnRadius, clear, k)
    local index = rockIndexOf(beltEntity, asteroids).index
    -- Enough that `k` are left after the real ones (or, while a place is
    -- kept clear, any number of them may be passed over: every one in range)
    local lx, ly, lz = refX - beltPosX, refY - beltPosY, refZ - beltPosZ
    local found = clear and index:within(lx, ly, lz, spawnRadius)
        or index:nearest(lx, ly, lz, spawnRadius, k + spawnedCount)
    local n = 0
    for f = 0, found - 1 do
        if n >= k then break end
        local idx = index:getFound(f) + 1
        if spawned[idx] == nil then
            local a = asteroids[idx]
            local blocked = false
            if clear then
                local cx = beltPosX + a.px - clear.x
                local cy = beltPosY + a.py - clear.y
                local cz = beltPosZ + a.pz - clear.z
                local reach = clear.r + (a.scale or 0)
                blocked = cx * cx + cy * cy + cz * cz < reach * reach
            end
            if not blocked then
                n = n + 1
                candidateIdx[n], candidateDistSq[n] = idx, index:getFoundDistSq(f)
            end
        end
    end
    return n
end

--- The real rock farthest from the reference point, across all belts, so
--- the cap can make room for closer ones.
---@param refX number
---@param refY number
---@param refZ number
---@return Entity|nil belt
---@return integer|nil idx
---@return number farthestDistSq
local function findFarthestSpawned(refX, refY, refZ)
    local farBelt, farIdx, farDistSq = nil, nil, -1
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = getRenderOrigin(beltEntity)
            for idx in pairs(spawned) do
                local a = asteroids[idx]
                if a then
                    local dx, dy, dz = bx + a.px - refX, by + a.py - refY, bz + a.pz - refZ
                    local distSq = dx * dx + dy * dy + dz * dz
                    if distSq > farDistSq then farBelt, farIdx, farDistSq = beltEntity, idx, distSq end
                end
            end
        end
    end
    return farBelt, farIdx, farDistSq
end

-- Eviction gap: only evict when the candidate is at least this much
-- closer than the farthest currently-spawned rock (avoids churn).
local EVICT_GAP_SQ = 0.25

--- Despawn a spawned asteroid entity (removes body from the world).
---@param entity Entity
---@param physicsWorld Physics|nil
local function despawnAsteroid(entity, physicsWorld)
    local rbCmp = entity:get(PhysicsComponents.RigidBody)
    if rbCmp and rbCmp:getRigidBody() and physicsWorld then
        physicsWorld:removeRigidBody(rbCmp:getRigidBody())
    end
    Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
end

--- Make one rock of a belt real: solid, targetable and mineable.
---@param beltEntity Entity
---@param idx integer
---@param physicsWorld Physics|nil
---@return boolean spawned
local function spawnAsteroid(beltEntity, idx, physicsWorld)
    local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
    local a = beltCmp and beltCmp:getAsteroidData()[idx]
    if not beltCmp or not a then return false end
    local spawned = spawnedAsteroids[beltEntity]
    local beltPosX, beltPosY, beltPosZ = getRenderOrigin(beltEntity)
    -- Simple static asteroid entity
    local worldX = beltPosX + a.px
    local worldY = beltPosY + a.py
    local worldZ = beltPosZ + a.pz

    -- What the rock holds, so it can be asked (a prospecting scanner
    -- reads these components): the same answer MiningField gives for
    -- this asteroid of this field.
    local ore, units = AsteroidOre.forAsteroid(beltEntity, a)

    local entity = Entity.Create("AsteroidEntity",
        CoreComponents.Seed(a.rotSeed),
        CoreComponents.Type("Asteroid"),
        PhysicsComponents.Transform(),
        EconomyComponents.Item(ore.id),
        EconomyComponents.Quantity(units)
    )

    -- Where its drift has it now, turned as the far rock was drawn
    local mx, my, mz, rot = AsteroidMotion.at(a)
    worldX, worldY, worldZ = worldX + mx, worldY + my, worldZ + mz
    local transform = assert(entity:get(PhysicsComponents.Transform))
    transform:setPos(Position(worldX, worldY, worldZ))
    transform:setRot(rot)
    transform:setScale(a.scale)

    -- Mesh from pool + asteroid material
    local lodMesh = beltCmp:getLodMesh() or AsteroidMeshPool:getFromSeed(a.rotSeed)
    local mesh = lodMesh and lodMesh:get(0)
    if mesh then
        -- Its mineral tint from the same seed the far rock's shader used
        local material = Materials.Asteroid:instance()
        material:params().tintSeed = AsteroidMotion.of(a).phase / (2 * math.pi)
        material:commit()
        local render = entity:add(RenderComp({ { mesh = mesh, material = material } }))
        -- It takes the place of the rock the field drew: no fade in
        if render then render:appearAtOnce() end
    end

    -- Sphere collider
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setPos(Position(worldX, worldY, worldZ))
    rb:setRot(rot)
    rb:setScale(a.scale)
    -- Something to bump against, not a trampoline: no friction to
    -- twist a hull scraping past, little bounce
    rb:setFriction(0)
    rb:setRestitution(0.1)
    local rbCmp = assert(entity:add(PhysicsComponents.RigidBody()))
    rbCmp:setRigidBody(rb)
    if physicsWorld then
        physicsWorld:addRigidBody(rb)
    end

    -- Attach to belt entity so map/label systems find it
    Registry:attachEntity(beltEntity, entity)

    spawned[idx] = entity
    a.spawned = true
    totalSpawned = totalSpawned + 1

    if totalSpawned <= 5 then
        Log.Info("AsteroidField: spawned entity %d at (%.0f, %.0f, %.0f) scale=%.1f",
            idx, beltPosX + a.px, beltPosY + a.py, beltPosZ + a.pz, a.scale)
    end

    return true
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

    -- The drive engaging clears the way at once; while engaged, the rocks
    -- round the destination are kept up a little more often (the ship is
    -- closing on it fast)
    local warping, destination = TravelDriveSystem.warpOf(refEntity)
    timeSinceUpdate = timeSinceUpdate + dt
    local interval = warping and UPDATE_INTERVAL * 0.25 or UPDATE_INTERVAL
    if timeSinceUpdate < interval and warping == wasWarping then return end
    timeSinceUpdate = 0
    -- Just out of warp: a rock the ship came to rest in goes
    local landed = wasWarping and not warping
    wasWarping = warping
    -- How many may spawn this check: a burst on arrival, when nothing near
    -- is solid yet
    local budget = (landed or totalSpawned == 0) and LANDING_SPAWN_BURST or MAX_SPAWN_PER_UPDATE

    local refX, refY, refZ
    local clear
    if refEntity then
        local rbCmp = refEntity:get(PhysicsComponents.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        local shipR = rb and rb:getBoundingRadius() + (Config.game.travelDrive.asteroidClearance or 0) or 0
        -- Warping to a place in a field: the place is moved out of any rock
        -- there, so the ship drops out of warp in the open, not inside one
        local ap = refEntity:get(ConstructComponents.AutoPilot)
        local apTarget = ap and ap:getTargetEntity()
        if warping and ap and not (apTarget and apTarget:isValid()) then
            local to = ap:getTargetPos()
            if to and to ~= clearedFor then
                local x, y, z, moved = clearOfRocks(beltEntities, to.x, to.y, to.z, shipR)
                if moved then
                    to = Position(x, y, z)
                    ap:setTargetPos(to)
                    destination = to
                end
                clearedFor = to
            end
        elseif not warping then
            clearedFor = nil
        end
        -- Out of warp inside a rock all the same (it was flying to a ship or
        -- a place it stopped short of): eased out of it
        if landed and rb then
            local p = rb:getPos()
            local x, y, z, moved = clearOfRocks(beltEntities, p.x, p.y, p.z, shipR)
            if moved then rb:setPos(Position(x, y, z)) end
        end
        if rb then
            local p = rb:getPos()
            refX, refY, refZ = p.x, p.y, p.z
            -- Never a rock put down on the ship
            clear = { x = p.x, y = p.y, z = p.z,
                r = rb:getBoundingRadius() + (Config.game.travelDrive.asteroidClearance or 0) }
        end
    end
    if not refX then
        local eye = CameraManager:getEye()
        if not eye then return end
        refX, refY, refZ = eye.x, eye.y, eye.z
    end
    -- At warp: only round the destination (none without one)
    local spawnRadius, despawnRadius = SPAWN_RADIUS, DESPAWN_RADIUS
    if warping then
        local keep = Config.game.travelDrive.asteroidKeepRadius or 0
        spawnRadius, despawnRadius = keep, keep
        if destination then
            refX, refY, refZ = destination.x, destination.y, destination.z
        else
            spawnRadius, despawnRadius = 0, 0
        end
    end

    local pool = {}
    for _, beltEntity in ipairs(beltEntities) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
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
        local spawnedCount = 0
        for idx, entity in pairs(spawned) do
            local a = asteroids[idx]
            if a then
                local dx = beltPosX + a.px - refX
                local dy = beltPosY + a.py - refY
                local dz = beltPosZ + a.pz - refZ
                local distSq = dx*dx + dy*dy + dz*dz

                local onShip = false
                if landed and clear then
                    local cx = beltPosX + a.px - clear.x
                    local cy = beltPosY + a.py - clear.y
                    local cz = beltPosZ + a.pz - clear.z
                    local reach = clear.r + (a.scale or 0)
                    onShip = cx * cx + cy * cy + cz * cz < reach * reach
                end
                if onShip or distSq > despawnRadius * despawnRadius then
                    despawnAsteroid(entity, physicsWorld)
                    spawned[idx] = nil
                    totalSpawned = totalSpawned - 1
                    a.spawned = false
                else
                    spawnedCount = spawnedCount + 1
                    -- What is left of the rock, in case miners have been
                    -- working it since it was spawned
                    local quantityCmp = entity:get(EconomyComponents.Quantity)
                    if quantityCmp then
                        quantityCmp:setQuantity(AsteroidOre.unitsLeft(beltEntity, a))
                    end
                end
                -- Position updates handled by updatePositions() every frame
            end
        end

        -- Its rocks nearest the ship that are not real yet, for the pick
        -- across all belts below
        if spawnRadius > 0 then
            local n = collectNearCandidates(beltEntity, asteroids, beltPosX, beltPosY, beltPosZ, refX, refY, refZ,
                spawned, spawnedCount, spawnRadius, clear, budget)
            for c = 1, n do
                pool[#pool + 1] = { belt = beltEntity, idx = candidateIdx[c], distSq = candidateDistSq[c] }
            end
        end

        ::next_belt::
    end

    -- Make real the rocks nearest the ship, whichever belt or ring they are
    -- in (a system has several, and the one the ship is in must not wait on
    -- another's), within the global cap: when it is full, the farthest real
    -- rock anywhere makes room for one meaningfully closer.
    table.sort(pool, function(x, y) return x.distSq < y.distSq end)
    local spawnedThisUpdate = 0
    for c = 1, #pool do
        if spawnedThisUpdate >= budget then break end
        local cand = pool[c]
        if totalSpawned >= MAX_SPAWNED_TOTAL then
            local farBelt, farIdx, farDistSq = findFarthestSpawned(refX, refY, refZ)
            if not farBelt or not farIdx or farDistSq <= cand.distSq * (1.0 / EVICT_GAP_SQ) then break end
            local farSpawned = spawnedAsteroids[farBelt]
            despawnAsteroid(farSpawned[farIdx], physicsWorld)
            farSpawned[farIdx] = nil
            totalSpawned = totalSpawned - 1
            local farCmp = farBelt:get(CelestialComponents.AsteroidBelt)
            local farA = farCmp and farCmp:getAsteroidData()[farIdx]
            if farA then farA.spawned = false end
        end
        if spawnAsteroid(cand.belt, cand.idx, physicsWorld) then
            spawnedThisUpdate = spawnedThisUpdate + 1
        end
    end
end

--- Update all spawned asteroid positions every frame: they follow their
--- parent's movement, and tumble and drift (AsteroidMotion) as the far
--- rocks the renderer draws do.
---@param dt number|nil seconds since the last update; the rocks' motion advances by it
function AsteroidFieldSystem:updatePositions(dt)
    AsteroidMotion.advance(dt or 0)
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if not beltCmp then goto next_pos end
        local asteroids = beltCmp:getAsteroidData()
        local bx, by, bz = getRenderOrigin(beltEntity)
        for idx, entity in pairs(spawned) do
            local a = asteroids[idx]
            if a then
                local mx, my, mz, rot = AsteroidMotion.at(a)
                local worldPos = Position(bx + a.px + mx, by + a.py + my, bz + a.pz + mz)
                local t = entity:get(PhysicsComponents.Transform)
                if t then
                    t:setPos(worldPos)
                    t:setRot(rot)
                end
                local rbCmp = entity:get(PhysicsComponents.RigidBody)
                if rbCmp and rbCmp:getRigidBody() then
                    rbCmp:getRigidBody():setPos(worldPos)
                    rbCmp:getRigidBody():setRot(rot)
                end
            end
        end
        ::next_pos::
    end
end

--- Get all currently spawned asteroid entities (for map, labels, etc.)
---@return table Array of { entity, label, pos }
function AsteroidFieldSystem:getSpawnedEntities()
    local result = {}
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = getRenderOrigin(beltEntity)
            for idx, entity in pairs(spawned) do
                local a = asteroids[idx]
                if a then
                    local mx, my, mz = AsteroidMotion.offset(a)
                    table.insert(result, {
                        entity = entity,
                        label = "Asteroid " .. idx,
                        pos = Position(bx + a.px + mx, by + a.py + my, bz + a.pz + mz),
                        scale = a.scale,
                        -- Which rock of which field it is: what it holds and
                        -- what is left of it are asked of these (AsteroidOre,
                        -- MiningField:trackAsteroid)
                        field = beltEntity,
                        asteroid = a,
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

--- Clean up all spawned entities (when the scene goes)
---@param physicsWorld Physics
function AsteroidFieldSystem:cleanup(physicsWorld)
    for _, spawned in pairs(spawnedAsteroids) do
        for _, entity in pairs(spawned) do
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
