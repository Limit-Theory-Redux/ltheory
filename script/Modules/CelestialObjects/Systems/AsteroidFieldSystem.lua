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
local AsteroidVisuals   = require("Shared.Helpers.AsteroidVisuals")
local AsteroidMotion    = require("Modules.CelestialObjects.Systems.AsteroidMotion")
local TravelDriveSystem = require("Modules.Constructs.Systems.TravelDriveSystem")
local ConstructComponents = require("Modules.Constructs.Components")
local Units             = require("Shared.Units")
local Sfx               = require("Shared.Audio.Sfx")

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
---@class (exact) AsteroidFieldSystem
---@field setSpawnCaps fun(total: number, perUpdate: number)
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
local MAX_FRAGMENTS = 48         -- Global cap on flying fracture rock chunks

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

---@class (exact) SpawnedAsteroidEntry
---@field entity Entity
---@field label string
---@field pos Position
---@field scale number
---@field field Entity
---@field asteroid BeltAsteroidRecord

---@class (exact) RockIndexEntry
---@field asteroids BeltAsteroidRecord[] the belt's rock list it was built from
---@field index RockIndex
---@field reach number the largest rock's size plus its drift: how much wider than its own reach to ask

-- Each belt's rocks in a grid (RockIndex, Rust): built once per rock list,
-- at the rocks' resting places relative to the belt's origin
local rockIndexes = setmetatable({}, { __mode = "k" }) --[[@as table<Entity, RockIndexEntry>]]

--- The grid of a belt's rocks.
---@param beltEntity Entity
---@param asteroids BeltAsteroidRecord[]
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

---@class (exact) SpawnedRockEntry
---@field idx integer
---@field entity Entity
---@field asteroid BeltAsteroidRecord
---@field pos Position
---@field rot Quat
---@field transform TransformComponent
---@field rb RigidBody
---@field visState AsteroidVisualState
---@field maxUnits integer
---@field lastUnits integer
---@field activeMining boolean
---@field entryIndex integer

---@class (exact) SpawnedBeltRecord
---@field beltEntity Entity
---@field beltIndex integer
---@field entries SpawnedRockEntry[]
---@field byIdx table<integer, SpawnedRockEntry>
---@field byEntity table<Entity, SpawnedRockEntry>

---@class (exact) AsteroidFragmentState
---@field entity Entity
---@field transform TransformComponent
---@field rb RigidBody
---@field vis AsteroidVisualState
---@field pos Position
---@field vx number
---@field vy number
---@field vz number
---@field rot Quat
---@field spinAxis Vec3f
---@field spinSpeed number
---@field baseScale number
---@field age number
---@field life number

---@type table<Entity, table<integer, Entity>>
local spawnedAsteroids = {}  -- [beltEntity] = { [asteroidIndex] = entity }
---@type SpawnedBeltRecord[]
local spawnedBelts = {}      -- dense 1-based list of active belts with spawned rocks
---@type table<Entity, SpawnedBeltRecord>
local spawnedBeltsByEntity = {}
---@type table<Entity, table<integer, boolean>>
local depletedAsteroids = {} -- [beltEntity] = { [asteroidIndex] = true }
---@type AsteroidFragmentState[]
local activeFragments = {}   -- array of flying 3D fracture chunk states
---@type LibPhx|nil
local fragLibphx = nil
---@type Quat|nil
local fragSpinQuat = nil
local fragRng = RNG.Create(90421)
local timeSinceUpdate = 0
local wasWarping = false     -- the drive engaged at the last update
---@type Position|nil
local clearedFor = nil       -- the warp destination already moved clear of the rocks
local totalSpawned = 0       -- Global count across all belts/rings

--- Register a newly spawned rock entry in both `spawnedAsteroids` and the dense `spawnedBelts` array.
---@param beltEntity Entity
---@param entry SpawnedRockEntry
local function addSpawnedEntry(beltEntity, entry)
    local spawned = spawnedAsteroids[beltEntity]
    if not spawned then
        spawned = {}
        spawnedAsteroids[beltEntity] = spawned
    end
    spawned[entry.idx] = entry.entity

    local beltRec = spawnedBeltsByEntity[beltEntity]
    if not beltRec then
        local beltIndex = #spawnedBelts + 1
        beltRec = {
            beltEntity = beltEntity,
            beltIndex = beltIndex,
            entries = {},
            byIdx = {},
            byEntity = {},
        }
        spawnedBelts[beltIndex] = beltRec
        spawnedBeltsByEntity[beltEntity] = beltRec
    end

    local entries = beltRec.entries
    local posIdx = #entries + 1
    entry.entryIndex = posIdx
    entries[posIdx] = entry
    beltRec.byIdx[entry.idx] = entry
    beltRec.byEntity[entry.entity] = entry
end

--- Remove a spawned rock entry by belt and asteroid index using O(1) swap-remove.
---@param beltEntity Entity
---@param idx integer
local function removeSpawnedEntry(beltEntity, idx)
    local spawned = spawnedAsteroids[beltEntity]
    if spawned then
        spawned[idx] = nil
    end

    local beltRec = spawnedBeltsByEntity[beltEntity]
    if not beltRec then return end
    local entry = beltRec.byIdx[idx]
    if not entry then return end

    beltRec.byIdx[idx] = nil
    beltRec.byEntity[entry.entity] = nil

    local entries = beltRec.entries
    local lastIdx = #entries
    local removeIdx = entry.entryIndex
    if removeIdx ~= lastIdx then
        local swapped = entries[lastIdx]
        entries[removeIdx] = swapped
        swapped.entryIndex = removeIdx
    end
    entries[lastIdx] = nil

    if #entries == 0 then
        local lastBeltIdx = #spawnedBelts
        local removeBeltIdx = beltRec.beltIndex
        if removeBeltIdx ~= lastBeltIdx then
            local swappedBelt = spawnedBelts[lastBeltIdx]
            spawnedBelts[removeBeltIdx] = swappedBelt
            swappedBelt.beltIndex = removeBeltIdx
        end
        spawnedBelts[lastBeltIdx] = nil
        spawnedBeltsByEntity[beltEntity] = nil
    end
end

-- Reused across calls (and across belts within one `update()`).
---@type integer[]
local candidateIdx = {}
---@type number[]
local candidateDistSq = {}

--- Spawn tumbling 3D rock chunks flying off a fracturing or shattering asteroid.
---@param origin Position world position of the rock center
---@param radius number current visual scale of the rock
---@param visState AsteroidVisualState|nil mineral tint & roughness of the parent rock
---@param stage integer fracture stage (1..3 = quarter break, 4 = final shatter)
---@param minerPos Position|nil optional mining ship position to bias chunk ejection toward laser face
local function spawnFragments(origin, radius, visState, stage, minerPos)
    local count = stage >= 4 and 11 or (4 + stage)
    local poolSize = math.max(1, AsteroidMeshPool:getSize())
    local isShatter = stage >= 4

    -- Direction from rock toward mining ship (so quarter breaks chip off the cut face)
    local bx, by, bz = 0, 0, 0
    local hasBias = false
    if minerPos and not isShatter then
        local dx = minerPos.x - origin.x
        local dy = minerPos.y - origin.y
        local dz = minerPos.z - origin.z
        local d = math.sqrt(dx * dx + dy * dy + dz * dz)
        if d > 1e-5 then
            bx, by, bz = dx / d, dy / d, dz / d
            hasBias = true
        end
    end

    local r = visState and visState.r or 1.0
    local g = visState and visState.g or 1.0
    local b = visState and visState.b or 1.0
    local rough = visState and visState.roughness or 0.9

    for _ = 1, count do
        -- Enforce global fragment cap by recycling the oldest chunk
        if #activeFragments >= MAX_FRAGMENTS then
            local oldest = table.remove(activeFragments, 1)
            if oldest and oldest.entity and oldest.entity:isValid() then
                AsteroidVisuals.clearEntityState(oldest.entity)
                Registry:destroyEntity(oldest.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end
        end

        -- Random unit direction (optionally biased toward mining beam side)
        local dx = fragRng:getUniform() * 2 - 1
        local dy = fragRng:getUniform() * 2 - 1
        local dz = fragRng:getUniform() * 2 - 1
        if hasBias then
            dx = dx + bx * 0.85
            dy = dy + by * 0.85
            dz = dz + bz * 0.85
        end
        local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
        if dl < 1e-4 then dx, dy, dz, dl = 1, 0, 0, 1 end
        dx, dy, dz = dx / dl, dy / dl, dz / dl

        local offsetR = radius * (isShatter and (0.15 + fragRng:getUniform() * 0.50) or (0.45 + fragRng:getUniform() * 0.35))
        local startPos = Position(
            origin.x + dx * offsetR,
            origin.y + dy * offsetR,
            origin.z + dz * offsetR
        )

        local chunkSeed = fragRng:get31()
        local meshIdx = AsteroidVisuals.meshIndexOf(chunkSeed, poolSize)
        local mesh = AsteroidMeshPool:getLod(meshIdx, 2)
        if mesh then
            local sx, sy, sz = AsteroidVisuals.shapeOf(chunkSeed, stage)
            local fragScale = math.max(0.025, radius * (isShatter
                and (0.16 + fragRng:getUniform() * 0.22)
                or  (0.11 + fragRng:getUniform() * 0.14)))
            local rot = Quat.FromAxisAngle(Vec3f(dx, dy, dz), fragRng:getUniform() * math.pi * 2)

            local fragEnt = Entity.Create("AsteroidFragment",
                CoreComponents.Seed(chunkSeed),
                PhysicsComponents.Transform(),
                PhysicsComponents.RigidBody()
            )
            local fragRb = RigidBody.CreateSphere()
            fragRb:setKinematic(true)
            fragRb:setCollidable(false)
            fragRb:setPos(startPos)
            fragRb:setRot(rot)
            fragRb:setScale(fragScale)
            assert(fragEnt:get(PhysicsComponents.RigidBody)):setRigidBody(fragRb)
            local tr = assert(fragEnt:get(PhysicsComponents.Transform))
            tr:setPos(startPos)
            tr:setRot(rot)
            tr:setScale(fragScale)

            local fragVis = {
                r = r * (0.90 + fragRng:getUniform() * 0.20),
                g = g * (0.90 + fragRng:getUniform() * 0.20),
                b = b * (0.90 + fragRng:getUniform() * 0.20),
                roughness = rough,
                sx = sx, sy = sy, sz = sz,
                crackGlow = isShatter and 1.1 or 0.85,
            }
            AsteroidVisuals.setEntityState(fragEnt, fragVis)
            fragEnt:add(RenderComp({ { mesh = mesh, material = Materials.Asteroid:instance() } }))

            -- Spin axis
            local sax = fragRng:getUniform() * 2 - 1
            local say = fragRng:getUniform() * 2 - 1
            local saz = fragRng:getUniform() * 2 - 1
            local sal = math.sqrt(sax * sax + say * say + saz * saz)
            if sal < 1e-4 then sax, say, saz, sal = 0, 1, 0, 1 end
            local speed = math.max(0.08, radius * (isShatter
                and (0.55 + fragRng:getUniform() * 0.95)
                or  (0.35 + fragRng:getUniform() * 0.55)))

            activeFragments[#activeFragments + 1] = {
                entity = fragEnt,
                transform = tr,
                rb = fragRb,
                vis = fragVis,
                pos = startPos,
                vx = dx * speed,
                vy = dy * speed,
                vz = dz * speed,
                rot = rot,
                spinAxis = Vec3f(sax / sal, say / sal, saz / sal),
                spinSpeed = (0.8 + fragRng:getUniform() * 2.4) * (fragRng:getUniform() < 0.5 and -1 or 1),
                baseScale = fragScale,
                age = 0,
                life = (isShatter and 3.0 or 2.2) + fragRng:getUniform() * 1.6,
            }
        end
    end
end

--- Advance all flying rock fracture chunks (drift, tumble, fissure cooldown, shrink-out).
---@param dt number
local function updateFragments(dt)
    if #activeFragments == 0 or dt <= 0 then return end
    if not fragLibphx or not fragSpinQuat then
        fragLibphx = require("libphx").lib
        fragSpinQuat = Quat.Identity()
    end
    for i = #activeFragments, 1, -1 do
        local f = activeFragments[i]
        f.age = f.age + dt
        if f.age >= f.life or not f.entity or not f.entity:isValid() then
            if f.entity and f.entity:isValid() then
                AsteroidVisuals.clearEntityState(f.entity)
                Registry:destroyEntity(f.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
            end
            table.remove(activeFragments, i)
        else
            local pos = f.pos
            pos.x = pos.x + f.vx * dt
            pos.y = pos.y + f.vy * dt
            pos.z = pos.z + f.vz * dt
            fragLibphx.Quat_FromAxisAngle(f.spinAxis, f.spinSpeed * dt, fragSpinQuat)
            fragLibphx.Quat_IMul(f.rot, fragSpinQuat)
            -- Gentle drag so chunks feel weighty in space dust
            local drag = math.exp(-0.22 * dt)
            f.vx, f.vy, f.vz = f.vx * drag, f.vy * drag, f.vz * drag
            f.vis.crackGlow = math.max(0.0, (f.vis.crackGlow or 0.0) - 1.8 * dt)

            local fadeWindow = math.min(1.2, f.life * 0.4)
            local rem = f.life - f.age
            local scaleFactor = rem < fadeWindow and math.max(0.001, rem / fadeWindow) or 1.0
            local liveScale = f.baseScale * scaleFactor
            if f.rb then
                f.rb:setPos(pos)
                f.rb:setRot(f.rot)
                f.rb:setScale(liveScale)
            end
            local tr = f.transform or f.entity:get(PhysicsComponents.Transform)
            if tr then
                tr:setPos(pos)
                tr:setRot(f.rot)
                tr:setScale(liveScale)
            end
        end
    end
end

--- Synchronize a spawned asteroid's visual shrink & fracture stage with its live ore yield.
---@param beltEntity Entity
---@param idx integer|nil
---@param a BeltAsteroidRecord asteroid record
---@param entity Entity
---@param dt number
---@param worldPos Position|nil
---@param minerPos Position|nil
---@param entry SpawnedRockEntry|nil
---@return boolean stillActive true while scale easing or crack glow decay is still running
local function syncMiningState(beltEntity, idx, a, entity, dt, worldPos, minerPos, entry)
    local units = AsteroidOre.unitsLeft(beltEntity, a)
    if entry then
        entry.lastUnits = units
    end
    local maxUnits = entry and entry.maxUnits or math.max(1, AsteroidOre.units(a))
    local newStage, targetMult = AsteroidVisuals.stageForFraction(units / maxUnits, units)
    local prevStage = a.mineStage or 0
    local visState = entry and entry.visState or AsteroidVisuals.getEntityState(entity)

    if newStage ~= prevStage then
        a.mineStage = newStage
        a.mineTargetScale = targetMult
        a.depleted = newStage >= 4
        if idx then
            if a.depleted then
                depletedAsteroids[beltEntity] = depletedAsteroids[beltEntity] or {}
                depletedAsteroids[beltEntity][idx] = true
            elseif depletedAsteroids[beltEntity] then
                depletedAsteroids[beltEntity][idx] = nil
            end
        end

        local rend = entity:get(RenderComp)
        local rb = entry and entry.rb
        if not rb then
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            rb = rbCmp and rbCmp:getRigidBody() or nil
        end

        if newStage > prevStage then
            -- Quarter-threshold fracture or final shatter!
            local origin = worldPos
            if not origin then
                local tr = entry and entry.transform or entity:get(PhysicsComponents.Transform)
                origin = tr and tr:getPos() or nil
            end
            if origin then
                local curScale = a.scale * math.max(0.35, a.mineScale or 1.0)
                spawnFragments(origin, curScale, visState, newStage, minerPos)
                if newStage >= 4 then
                    Sfx.playExplosion(origin, "small")
                else
                    Sfx.play("hull_hit", 0.55, 0.14)
                end
            end
            if visState then
                visState.crackGlow = 1.0
                if newStage < 4 then
                    local sx, sy, sz = AsteroidVisuals.shapeOf(a.rotSeed, newStage)
                    visState.sx, visState.sy, visState.sz = sx, sy, sz
                end
            end
            if newStage >= 4 then
                if rend then rend:setVisible(false) end
                if rb then rb:setCollidable(false) end
            elseif newStage >= 2 and rend then
                -- Swap to a fresh jagged rock silhouette as large chunks break away
                local poolSize = math.max(1, AsteroidMeshPool:getSize())
                local newMeshIdx = AsteroidVisuals.meshIndexOf(a.rotSeed, poolSize, newStage)
                local newMesh = AsteroidMeshPool:getLod(newMeshIdx, 0)
                if newMesh then
                    rend:setMeshes({ { mesh = newMesh, material = Materials.Asteroid:instance() } })
                end
            end
        else
            -- Slow ore regrowth recovery
            if prevStage >= 4 and newStage < 4 then
                if rend then rend:setVisible(true) end
                if rb then rb:setCollidable(true) end
            end
            if visState then
                local sx, sy, sz = AsteroidVisuals.shapeOf(a.rotSeed, newStage)
                visState.sx, visState.sy, visState.sz = sx, sy, sz
            end
        end
    end

    -- Smoothly ease visual & collider scale toward target stage scale
    local target = a.mineTargetScale ~= nil and a.mineTargetScale or targetMult
    local cur = a.mineScale ~= nil and a.mineScale or target
    local scaleActive = false
    if math.abs(cur - target) > 0.001 then
        local step = dt > 0 and (1.0 - math.exp(-7.5 * dt)) or 1.0
        cur = cur + (target - cur) * step
        if math.abs(cur - target) < 0.002 then
            cur = target
        else
            scaleActive = true
        end
        a.mineScale = cur
        local effScale = math.max(0.01, a.scale * cur)
        local tr = entry and entry.transform or entity:get(PhysicsComponents.Transform)
        if tr then tr:setScale(effScale) end
        local rb = entry and entry.rb
        if not rb then
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            rb = rbCmp and rbCmp:getRigidBody() or nil
        end
        if rb then rb:setScale(effScale) end
    end

    local glowActive = false
    if visState and (visState.crackGlow or 0) > 0 then
        visState.crackGlow = math.max(0.0, visState.crackGlow - 1.7 * dt)
        glowActive = visState.crackGlow > 0
    end

    return scaleActive or glowActive
end

--- Immediate hook called when the player's mining laser extracts ore so
--- quarter-interval cracking & shattering happen on the exact harvest frame.
---@param beltEntity Entity|nil
---@param asteroid BeltAsteroidRecord|nil
---@param entity Entity|nil
---@param minerPos Position|nil
function AsteroidFieldSystem:onAsteroidMined(beltEntity, asteroid, entity, minerPos)
    if not beltEntity or not asteroid or not entity or not entity:isValid() then return end
    local beltRec = spawnedBeltsByEntity[beltEntity]
    local entry = beltRec and beltRec.byEntity[entity] or nil
    local foundIdx = entry and entry.idx or nil
    if not foundIdx then
        local spawned = spawnedAsteroids[beltEntity]
        if spawned then
            for idx, ent in pairs(spawned) do
                if ent == entity then
                    foundIdx = idx
                    break
                end
            end
        end
    end
    local tr = entry and entry.transform or entity:get(PhysicsComponents.Transform)
    local pos = entry and entry.pos or (tr and tr:getPos() or nil)
    local units = AsteroidOre.unitsLeft(beltEntity, asteroid)
    if entry then
        entry.lastUnits = units
    end
    local qtyCmp = entity:get(EconomyComponents.Quantity)
    if qtyCmp then
        qtyCmp:setQuantity(units)
    end
    local active = syncMiningState(beltEntity, foundIdx, asteroid, entity, 0.016, pos, minerPos, entry)
    if entry then
        entry.activeMining = active
    end
end

--- Find the `k` nearest in-range, not-yet-spawned candidates of a belt,
--- nearest first, so the spawn cap is spent on the rocks actually near the
--- player. The belt's grid (RockIndex) hands over the nearest few; the
--- real ones and any in the `clear` sphere are passed over.
---@param beltEntity Entity
---@param asteroids BeltAsteroidRecord[]
---@param beltPosX number
---@param beltPosY number
---@param beltPosZ number
---@param refX number
---@param refY number
---@param refZ number
---@param spawned table<integer, Entity>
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
        local a = asteroids[idx]
        if spawned[idx] == nil and a and not a.depleted then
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
    ---@type Entity|nil, integer|nil, number
    local farBelt, farIdx, farDistSq = nil, nil, -1
    for b = 1, #spawnedBelts do
        local beltRec = spawnedBelts[b]
        local beltEntity = beltRec.beltEntity
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = getRenderOrigin(beltEntity)
            local entries = beltRec.entries
            for i = 1, #entries do
                local idx = entries[i].idx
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
    AsteroidVisuals.clearEntityState(entity)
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
    local beltPosX, beltPosY, beltPosZ = getRenderOrigin(beltEntity)
    local worldX = beltPosX + a.px
    local worldY = beltPosY + a.py
    local worldZ = beltPosZ + a.pz

    -- What the rock holds, so it can be asked (a prospecting scanner
    -- reads these components): the same answer MiningField gives for
    -- this asteroid of this field.
    local ore, units = AsteroidOre.forAsteroid(beltEntity, a)
    local maxUnits = math.max(1, AsteroidOre.units(a))
    local stage, scaleMult = AsteroidVisuals.stageForFraction(units / maxUnits, units)
    a.mineStage = stage
    a.mineScale = scaleMult
    a.mineTargetScale = scaleMult
    a.depleted = stage >= 4

    local entity = Entity.Create("AsteroidEntity",
        CoreComponents.Seed(a.rotSeed),
        CoreComponents.Type("Asteroid"),
        PhysicsComponents.Transform(),
        EconomyComponents.Item(ore.id),
        EconomyComponents.Quantity(units)
    )

    -- Ore-matched mineral tint + non-uniform 3-axis shape proportions
    local r, g, b, rough = AsteroidVisuals.oreColor(ore and ore.displayName, a.rotSeed)
    local sx, sy, sz = AsteroidVisuals.shapeOf(a.rotSeed, stage)
    ---@type AsteroidVisualState
    local visState = {
        r = r, g = g, b = b, roughness = rough,
        sx = sx, sy = sy, sz = sz,
        crackGlow = 0.0,
    }
    AsteroidVisuals.setEntityState(entity, visState)

    -- Where its drift has it now, turned as the far rock was drawn
    local effScale = math.max(0.01, a.scale * scaleMult)
    local mx, my, mz, rot = AsteroidMotion.at(a)
    worldX, worldY, worldZ = worldX + mx, worldY + my, worldZ + mz
    local pos = Position(worldX, worldY, worldZ)
    local transform = assert(entity:get(PhysicsComponents.Transform))
    transform:setPos(pos)
    transform:setRot(rot)
    transform:setScale(effScale)

    -- Match exact mesh variant from AsteroidMeshPool (with fracture-stage chip offset)
    local poolSize = math.max(1, AsteroidMeshPool:getSize())
    local meshIdx = AsteroidVisuals.meshIndexOf(a.rotSeed, poolSize, stage)
    local mesh = AsteroidMeshPool:getLod(meshIdx, 0)
    if not mesh then
        local lodMesh = beltCmp:getLodMesh() or AsteroidMeshPool:getFromSeed(a.rotSeed)
        mesh = lodMesh and lodMesh:get(0) or nil
    end
    if mesh then
        -- Its mineral tint from the same seed the far rock's shader used
        local material = Materials.Asteroid:instance()
        ;(material:params() --[[@as { tintSeed: number }]]).tintSeed = AsteroidMotion.of(a).phase / (2 * math.pi)
        material:commit()
        local render = entity:add(RenderComp({ { mesh = mesh, material = material } }))
        -- It takes the place of the rock the field drew: no fade in
        if render then
            render:appearAtOnce()
            if a.depleted then render:setVisible(false) end
        end
    end

    -- Sphere collider scaled to current intact/mined size
    local rb = RigidBody.CreateSphere()
    rb:setKinematic(true)
    rb:setPos(pos)
    rb:setRot(rot)
    rb:setScale(effScale)
    -- Something to bump against, not a trampoline: no friction to
    -- twist a hull scraping past, little bounce
    rb:setFriction(0)
    rb:setRestitution(0.1)
    if a.depleted then rb:setCollidable(false) end
    local rbCmp = assert(entity:add(PhysicsComponents.RigidBody()))
    rbCmp:setRigidBody(rb)
    if physicsWorld then
        physicsWorld:addRigidBody(rb)
    end

    -- Attach to belt entity so map/label systems find it
    Registry:attachEntity(beltEntity, entity)

    addSpawnedEntry(beltEntity, {
        idx = idx,
        entity = entity,
        asteroid = a,
        pos = pos,
        rot = rot,
        transform = transform,
        rb = rb,
        visState = visState,
        maxUnits = maxUnits,
        lastUnits = units,
        activeMining = false,
        entryIndex = 0,
    })
    a.spawned = true
    totalSpawned = totalSpawned + 1

    if totalSpawned <= 5 then
        Log.Info("AsteroidField: spawned entity %d at (%.0f, %.0f, %.0f) scale=%.1f",
            idx, beltPosX + a.px, beltPosY + a.py, beltPosZ + a.pz, effScale)
    end

    return true
end

--- Update: check distances, spawn/despawn asteroid entities
---@param dt number
---@param beltEntities Entity[] Array of belt entities with AsteroidBeltComponent
---@param physicsWorld Physics
---@param refEntity Entity|nil Entity to measure distance from (player ship).
function AsteroidFieldSystem:update(dt, beltEntities, physicsWorld, refEntity)
    if not beltEntities or #beltEntities == 0 then return end

    local warping, destination = TravelDriveSystem.warpOf(refEntity)
    timeSinceUpdate = timeSinceUpdate + dt
    local interval = warping and UPDATE_INTERVAL * 0.25 or UPDATE_INTERVAL
    if timeSinceUpdate < interval and warping == wasWarping then return end
    timeSinceUpdate = 0
    local landed = wasWarping and not warping
    wasWarping = warping
    -- How many may spawn this check: a burst on arrival, when nothing near
    -- is solid yet
    local budget = (landed or totalSpawned == 0) and LANDING_SPAWN_BURST or MAX_SPAWN_PER_UPDATE

    ---@type number|nil, number|nil, number|nil
    local refX, refY, refZ
    ---@type { x: number, y: number, z: number, r: number }|nil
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
            clear = { x = p.x, y = p.y, z = p.z,
                r = rb:getBoundingRadius() + (Config.game.travelDrive.asteroidClearance or 0) }
        end
    end
    if not refX or not refY or not refZ then
        local eye = CameraManager:getEye()
        if not eye then return end
        refX, refY, refZ = eye.x, eye.y, eye.z
    end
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

    ---@type { belt: Entity, idx: integer, distSq: number }[]
    local pool = {}
    for _, beltEntity in ipairs(beltEntities) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if not beltCmp then goto next_belt end

        local asteroids = beltCmp:getAsteroidData()
        if not spawnedAsteroids[beltEntity] then
            spawnedAsteroids[beltEntity] = {}
        end

        local beltPosX, beltPosY, beltPosZ = getRenderOrigin(beltEntity)
        local spawned = spawnedAsteroids[beltEntity]

        -- Despawn distant, update positions for rings
        local spawnedCount = 0
        local beltRec = spawnedBeltsByEntity[beltEntity]
        if beltRec then
            local entries = beltRec.entries
            for i = #entries, 1, -1 do
                local entry = entries[i]
                local idx = entry.idx
                local entity = entry.entity
                local a = asteroids[idx]
                if a then
                    local dx = beltPosX + a.px - refX
                    local dy = beltPosY + a.py - refY
                    local dz = beltPosZ + a.pz - refZ
                    local distSq = dx*dx + dy*dy + dz*dz

                    local onShip = false
                    if landed and clear and not a.depleted then
                        local cx = beltPosX + a.px - clear.x
                        local cy = beltPosY + a.py - clear.y
                        local cz = beltPosZ + a.pz - clear.z
                        local reach = clear.r + (a.scale or 0) * (a.mineScale or 1.0)
                        onShip = cx * cx + cy * cy + cz * cz < reach * reach
                    end
                    if onShip or distSq > despawnRadius * despawnRadius then
                        despawnAsteroid(entity, physicsWorld)
                        removeSpawnedEntry(beltEntity, idx)
                        totalSpawned = totalSpawned - 1
                        a.spawned = false
                    else
                        spawnedCount = spawnedCount + 1
                        -- What is left of the rock, in case miners have been
                        -- working it since it was spawned
                        local units = AsteroidOre.unitsLeft(beltEntity, a)
                        local quantityCmp = entity:get(EconomyComponents.Quantity)
                        if quantityCmp then
                            quantityCmp:setQuantity(units)
                        end
                        if units ~= entry.lastUnits then
                            entry.lastUnits = units
                            entry.activeMining = true
                        end
                    end
                end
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
            removeSpawnedEntry(farBelt, farIdx)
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

--- Update all spawned asteroid positions, mining fracture shrink/debris, and
--- flying rock fragments every frame.
---@param dt number|nil seconds since the last update
function AsteroidFieldSystem:updatePositions(dt)
    local stepDt = dt or 0
    AsteroidMotion.advance(stepDt)
    updateFragments(stepDt)
    for b = 1, #spawnedBelts do
        local beltRec = spawnedBelts[b]
        local beltEntity = beltRec.beltEntity
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if beltCmp then
            local bx, by, bz = getRenderOrigin(beltEntity)
            local entries = beltRec.entries
            for i = 1, #entries do
                local entry = entries[i]
                local entity = entry.entity
                if entity:isValid() then
                    local a = entry.asteroid
                    local mx, my, mz = AsteroidMotion.atInto(a, entry.rot)
                    local pos = entry.pos
                    pos.x = bx + a.px + mx
                    pos.y = by + a.py + my
                    pos.z = bz + a.pz + mz
                    local t = entry.transform
                    if t then
                        t:setPos(pos)
                        t:setRot(entry.rot)
                    end
                    local rb = entry.rb
                    if rb then
                        rb:setPos(pos)
                        rb:setRot(entry.rot)
                    end
                    if entry.activeMining then
                        entry.activeMining = syncMiningState(beltEntity, entry.idx, a, entity, stepDt, pos, nil, entry)
                    end
                end
            end
        end
    end
end

--- Get all currently spawned asteroid entities (for map, labels, etc.)
---@return SpawnedAsteroidEntry[] Array of { entity, label, pos, scale, field, asteroid }
function AsteroidFieldSystem:getSpawnedEntities()
    ---@type SpawnedAsteroidEntry[]
    local result = {}
    for beltEntity, spawned in pairs(spawnedAsteroids) do
        local beltCmp = beltEntity:get(CelestialComponents.AsteroidBelt)
        if beltCmp then
            local asteroids = beltCmp:getAsteroidData()
            local bx, by, bz = getRenderOrigin(beltEntity)
            for idx, entity in pairs(spawned) do
                local a = asteroids[idx]
                if a and not a.depleted then
                    local mx, my, mz = AsteroidMotion.offset(a)
                    table.insert(result, {
                        entity = entity,
                        label = "Asteroid " .. idx,
                        pos = Position(bx + a.px + mx, by + a.py + my, bz + a.pz + mz),
                        scale = a.scale * (a.mineScale or 1.0),
                        field = beltEntity,
                        asteroid = a,
                    })
                end
            end
        end
    end
    return result
end

--- Spawned + depleted asteroid indices for a belt (hidden from AsteroidBeltRenderer
--- so live entities aren't double-drawn and shattered rocks stay gone).
---@param beltEntity Entity
---@return integer[] indices Array of asteroid indices (1-based into asteroid data)
function AsteroidFieldSystem:getSpawnedIndices(beltEntity)
    ---@type integer[]
    local result = {}
    ---@type table<integer, boolean>
    local seen = {}
    local spawned = spawnedAsteroids[beltEntity]
    if spawned then
        for idx in pairs(spawned) do
            seen[idx] = true
            result[#result + 1] = idx
        end
    end
    local depleted = depletedAsteroids[beltEntity]
    if depleted then
        for idx in pairs(depleted) do
            if not seen[idx] then
                result[#result + 1] = idx
            end
        end
    end
    return result
end

--- Clean up all spawned entities and flying rock fragments (when the scene goes).
---@param physicsWorld Physics
function AsteroidFieldSystem:cleanup(physicsWorld)
    for _, spawned in pairs(spawnedAsteroids) do
        for _, entity in pairs(spawned) do
            AsteroidVisuals.clearEntityState(entity)
            local rbCmp = entity:get(PhysicsComponents.RigidBody)
            if rbCmp and rbCmp:getRigidBody() and physicsWorld then
                physicsWorld:removeRigidBody(rbCmp:getRigidBody())
            end
            Registry:destroyEntity(entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    for _, f in ipairs(activeFragments) do
        if f.entity and f.entity:isValid() then
            AsteroidVisuals.clearEntityState(f.entity)
            Registry:destroyEntity(f.entity, Enums.Registry.EntityDestroyMode.DestroyChildren)
        end
    end
    activeFragments = {}
    spawnedAsteroids = {}
    spawnedBelts = {}
    spawnedBeltsByEntity = {}
    depletedAsteroids = {}
    totalSpawned = 0
end

return AsteroidFieldSystem
