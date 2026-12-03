local ffi                 = require("ffi")
local Registry            = require("Core.ECS.Registry")
local Entity              = require("Core.ECS.Entity")
local QuickProfiler       = require("Shared.Tools.QuickProfiler")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local CoreComponents      = require("Modules.Core.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local Rendering           = require("Modules.Rendering.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidPockets     = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local AsteroidSpinSystem  = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local AsteroidDebrisSystem = require("Modules.CelestialObjects.Systems.AsteroidDebrisSystem")
local Pipelines           = require("Render.Pipelines")

---Rubble: in a rubble pocket (AsteroidPockets), the rocks round the player's ship
---are things it can push aside and that hit it (doc/script/asteroid-debris.md).
---
---The rocks lie on a lattice in the field's frame, each cell holding as many as
---the pocket is dense there, each rock's place, size, shape, turn and spin hashed
---from its cell (so they are the same rocks whenever the ship comes back). Those
---within `seen` of the ship are drawn (instanced from a data texture), and the
---nearest within `bodies` are given a physics body from a pool capped by the
---quality, nearest first: the ship pushes them aside and they tumble away. A rock
---whose body is taken back keeps where it drifted to.
---
---Hits are found by sweeping the ship's path through the lattice each step, so
---they count at any speed (a body would pass through a rock in one step at
---travel speeds): above `impact.minSpeed` a rock's kinetic energy is damage, to
---the shield first (its bubble lights) and then the hull, with a spark burst;
---from `impact.shatterSpeed` the rock breaks up. Slower, it is only a nudge.
---
---Only the player's ship has rubble round it; AI ships fly through the drawn
---debris. When the ship flies too fast for the lattice (`fastCells` cells a
---second), the rocks are hidden and no bodies are kept: only the hits count.
---@class AsteroidRubbleSystem
---@overload fun(self: AsteroidRubbleSystem): AsteroidRubbleSystem class internal
---@overload fun(): AsteroidRubbleSystem class external
local AsteroidRubbleSystem = Class("AsteroidRubbleSystem", function(self)
    self:registerVars()
end)

-- The drifted rocks remembered at most (the oldest are forgotten first)
local MAX_DRIFTED = 2048
local nearScratch = {}

---@private
function AsteroidRubbleSystem:registerVars()
    self.profiler = QuickProfiler("AsteroidRubbleSystem", false, false)
    self.entity = nil ---@type Entity|nil
    self.game = nil
    self.subscribed = false
end

---Start keeping rubble round `game`'s player ship (its `playerShip`, its physics `world`).
---@param game table
function AsteroidRubbleSystem:enable(game)
    self.game = game
    if not self.subscribed then
        -- Subscribed once: a regenerate disables and enables within one frame
        EventBus:subscribe(Event.PreSim, self, self.onPreSim)
        EventBus:subscribe(Event.PreRender, self, self.onPreRender)
        self.subscribed = true
    end
    if not self.entity then
        local rubble = CelestialComponents.AsteroidRubble()
        local render = Rendering.Render(function(_, blendMode)
            if blendMode == BlendMode.Disabled then self:draw(rubble) end
        end)
        self.entity = Entity.Create("AsteroidRubble", rubble, render)
    end
end

---Stop: take every body out of the physics world and drop everything.
function AsteroidRubbleSystem:disable()
    local rubble = self:component()
    if rubble then self:releaseAll(rubble, false) end
    if self.entity and self.entity:isValid() then Registry:destroyEntity(self.entity) end
    self.entity = nil
    self.game = nil
end

---@return AsteroidRubbleComponent|nil
function AsteroidRubbleSystem:component()
    return self.entity and self.entity:isValid() and self.entity:get(CelestialComponents.AsteroidRubble) or nil
end

-- A 32-bit hash of whole numbers (cell, rock, seed)
local bxor, band, rshift, tobit = bit.bxor, bit.band, bit.rshift, bit.tobit
local function mix(h, v)
    h = bxor(h, tobit(v))
    h = tobit(h * 0x85ebca6b)
    h = bxor(h, rshift(h, 13))
    h = tobit(h * 0xc2b2ae35)
    return bxor(h, rshift(h, 16))
end
local function hash(a, b, c, d, e)
    return mix(mix(mix(mix(mix(tobit(0x9e3779b9), a), b), c), d), e)
end
-- A cheap stream of uniforms from a hash (xorshift32), for a rock's own values
local lshift = bit.lshift
local function nextUnit(x)
    x = bxor(x, lshift(x, 13))
    x = bxor(x, rshift(x, 17))
    x = bxor(x, lshift(x, 5))
    return x, band(x, 0xffffff) / 16777216
end

-- A cell's number relative to its pocket's centre cell (pockets are a few
-- hundred cells across), and a rock's: cell * 4 + its number in the cell
local function cellKey(pocket, ix, iy, iz)
    local cell = Config.render.asteroidDebris.rubble.cell
    local px, py, pz = math.floor(pocket.x / cell), math.floor(pocket.y / cell), math.floor(pocket.z / cell)
    return ((ix - px + 512) * 1024 + (iy - py + 512)) * 1024 + (iz - pz + 512)
end

---A rock's record from its lattice values (the costly part: its turn and spin),
---made when it is first seen.
local function makeRock(key, hj, fx, fy, fz, r)
    local cfg = Config.render.asteroidDebris.rubble
    local rock = { key = key, fx = fx, fy = fy, fz = fz, radius = r, hitAt = -math.huge, variant = hj }
    rock.rot = AsteroidSpinSystem.baseRotation(band(hj, 0x7fffffff))
    local x, a, b, c, d, e = hj, 0, 0, 0, 0, 0
    x, a = nextUnit(x); x, b = nextUnit(x); x, c = nextUnit(x); x, d = nextUnit(x); x, e = nextUnit(x)
    local ax, ay, az = a * 2 - 1, b * 2 - 1, c * 2 - 1
    local l = math.max(1e-6, math.sqrt(ax * ax + ay * ay + az * az))
    rock.ax, rock.ay, rock.az = ax / l, ay / l, az / l
    -- Small rocks turn faster; whole turns per spin cycle (the shader's clock wraps)
    local spin = Config.render.asteroidDebris.spin
    local period = spin[1] + (spin[2] - spin[1]) * ((r - cfg.radius[1]) / (cfg.radius[2] - cfg.radius[1])) ^ 0.5
    local cycle = Config.gen.asteroids.spin.cycleSeconds
    rock.rate = 2 * math.pi * math.max(1, math.floor(cycle / (period * (0.6 + 0.8 * d)) + 0.5)) / cycle
    rock.jitter = e * 2 - 1
    return rock
end

---The rocks of lattice cell (ix, iy, iz) of `pocket` (field-relative centres)
---within `seen` of (sx, sy, sz), not broken up, as candidates in `c` (arrays:
---key, fx, fy, fz, r, hj, d2, rock: its record if it has one). Where a body
---left a rock, it is where it drifted to. No record is made here.
---@private
function AsteroidRubbleSystem:cellRocks(rubble, pocket, ix, iy, iz, sx, sy, sz, seen, c)
    local cfg = Config.render.asteroidDebris.rubble
    local cell = cfg.cell
    local cx, cy, cz = (ix + 0.5) * cell, (iy + 0.5) * cell, (iz + 0.5) * cell
    local dx, dy, dz = cx - pocket.x, cy - pocket.y, cz - pocket.z
    local dens = AsteroidPockets.densityAt(pocket, math.sqrt(dx * dx + dy * dy + dz * dz))
    if dens <= 0 then return end
    local h = hash(ix, iy, iz, pocket.seed, 1)
    local count = math.floor(dens * cfg.perCell + band(h, 0xffffff) / 16777216)
    if count <= 0 then return end
    local base = cellKey(pocket, ix, iy, iz) * 4
    local seenSq = seen * seen
    for j = 1, count do
        local key = base + j
        if not rubble.gone[key] then
            local rock = rubble.live[key] or rubble.drifted[key]
            local fx, fy, fz, hj, r
            if rock then
                fx, fy, fz = rock.fx, rock.fy, rock.fz
            else
                hj = hash(ix, iy, iz, pocket.seed, j + 1)
                local x, u1, u2, u3, u4 = hj, 0, 0, 0, 0
                x, u1 = nextUnit(x); x, u2 = nextUnit(x); x, u3 = nextUnit(x); x, u4 = nextUnit(x)
                fx, fy, fz = (ix + u1) * cell, (iy + u2) * cell, (iz + u3) * cell
                r = cfg.radius[1] + (cfg.radius[2] - cfg.radius[1]) * u4 ^ cfg.power
            end
            local ex, ey, ez = fx - sx, fy - sy, fz - sz
            local d2 = ex * ex + ey * ey + ez * ez
            if d2 < seenSq then
                local n = c.n + 1
                c.n = n
                c.key[n], c.fx[n], c.fy[n], c.fz[n], c.r[n], c.hj[n], c.d2[n], c.rock[n] =
                    key, fx, fy, fz, r, hj, d2, rock or false
            end
        end
    end
end

-- Candidate arrays, reused
local function newCandidates()
    return { n = 0, key = {}, fx = {}, fy = {}, fz = {}, r = {}, hj = {}, d2 = {}, rock = {}, order = {} }
end
local candidates = newCandidates()
local sweepCandidates = newCandidates()

-- Candidate i's record (made now if it has none)
local function recordOf(c, i)
    local rock = c.rock[i]
    if not rock then
        rock = makeRock(c.key[i], c.hj[i], c.fx[i], c.fy[i], c.fz[i], c.r[i])
        c.rock[i] = rock
    end
    return rock
end

---Rebuild the rocks seen round the ship (field-relative sx, sy, sz, in lattice
---cell cx, cy, cz): the pocket's lattice cells within `seen` (the quality's
---radius, which holds about its count of rocks in a pocket's core), nearest
---first, at most the quality's count; only those get records. Coming from the
---next cell over (`from`), only the face of cells that came into reach is
---walked, and the rocks that fell out of it are dropped. Rocks a body moves stay;
---rocks that leave keep their bodies' drift in `drifted`.
---@private
function AsteroidRubbleSystem:rebuild(rubble, sx, sy, sz, cx, cy, cz, from)
    local cfg = Config.render.asteroidDebris.rubble
    local cell, seen = cfg.cell, rubble.seen
    local pocket = rubble.pocket
    if not pocket then
        rubble.rocks, rubble.live = {}, {}
        return
    end
    local c = candidates
    c.n = 0
    local n = math.ceil(seen / cell)
    local reachSq = (seen + cell * 0.87) ^ 2
    -- A cell is walked when it is within reach now and (incremental) was not before
    local px, py, pz = from and from[1], from and from[2], from and from[3]
    for iz = cz - n, cz + n do
        local qz = ((iz + 0.5) * cell - sz) ^ 2
        for iy = cy - n, cy + n do
            local qyz = qz + ((iy + 0.5) * cell - sy) ^ 2
            if qyz < reachSq then
                for ix = cx - n, cx + n do
                    if qyz + ((ix + 0.5) * cell - sx) ^ 2 < reachSq
                        and (not from or math.abs(ix - px) > n or math.abs(iy - py) > n or math.abs(iz - pz) > n) then
                        self:cellRocks(rubble, pocket, ix, iy, iz, sx, sy, sz, seen, c)
                    end
                end
            end
        end
    end
    local list, listed, seenSq = {}, {}, seen * seen
    -- Incremental: the rocks still within reach, and the bodies' rocks
    if from then
        for _, rock in ipairs(rubble.rocks) do
            local ex, ey, ez = rock.fx - sx, rock.fy - sy, rock.fz - sz
            local d2 = ex * ex + ey * ey + ez * ez
            if rock.body or d2 < seenSq then
                rock.distSq = d2
                list[#list + 1] = rock
                listed[rock] = true
            end
        end
    end
    for i = 1, c.n do
        local rock = recordOf(c, i)
        if not listed[rock] then
            rock.distSq = c.d2[i]
            list[#list + 1] = rock
            listed[rock] = true
        end
    end
    for _, b in ipairs(rubble.pool) do
        if b.rock and not listed[b.rock] then list[#list + 1] = b.rock end
    end
    -- More than the quality's count (a pocket denser than its core): the nearest
    if #list > rubble.maxRocks then
        table.sort(list, function(p, q) return (p.body and -1 or p.distSq) < (q.body and -1 or q.distSq) end)
        for i = #list, rubble.maxRocks + 1, -1 do
            if not list[i].body then list[i] = nil end
        end
    end
    rubble.rocks = list
    local live = {}
    for _, rock in ipairs(list) do live[rock.key] = rock end
    rubble.live = live
    if not from then rubble.anchor[1], rubble.anchor[2], rubble.anchor[3] = sx, sy, sz end
    rubble.dirty = true
end

---Give a rock a body (from the pool), or take it back (keeping where it drifted).
---@private
function AsteroidRubbleSystem:attach(rubble, b, rock, ox, oy, oz, shipMass)
    local cfg = Config.render.asteroidDebris.rubble
    local world = self.game and self.game.world
    if not world then return end
    local body = b.body
    if not body then
        body = RigidBody.CreateSphere()
        b.body = body
    end
    body:setScale(rock.radius * 0.85)
    body:setPos(Position(ox + rock.fx, oy + rock.fy, oz + rock.fz))
    body:setRot(rock.rot)
    local share = (rock.radius / cfg.radius[2]) ^ 3
    body:setMass(math.max(1e-6, shipMass * cfg.massShare * share))
    body:setDrag(cfg.drag[1], cfg.drag[2])
    body:setRestitution(cfg.restitution)
    world:addRigidBody(body)
    -- Its spin as an angular velocity, so it goes on turning as it did
    body:setVelocity(Vec3f(0, 0, 0), Vec3f(rock.ax * rock.rate, rock.ay * rock.rate, rock.az * rock.rate))
    b.rock, rock.body = rock, b
end

---@private
function AsteroidRubbleSystem:detach(rubble, b, ox, oy, oz, keep)
    local rock = b.rock
    if not rock then return end
    local world = self.game and self.game.world
    local body = b.body
    if keep then
        local p = body:getPos()
        rock.fx, rock.fy, rock.fz = p.x - ox, p.y - oy, p.z - oz
        rock.rot = body:getRot()
        rock.rate = 0
        if not rubble.drifted[rock.key] then
            rubble.driftedCount = rubble.driftedCount + 1
            rubble.driftOrder = rubble.driftOrder or {}
            rubble.driftOrder[#rubble.driftOrder + 1] = rock.key
        end
        rubble.drifted[rock.key] = rock
        -- The oldest are forgotten: they go back to where they lay
        while rubble.driftedCount > MAX_DRIFTED do
            local old = table.remove(rubble.driftOrder, 1)
            if rubble.drifted[old] then
                rubble.drifted[old] = nil
                rubble.driftedCount = rubble.driftedCount - 1
            end
        end
    end
    if world then world:removeRigidBody(body) end
    rock.body, b.rock = nil, nil
    rubble.dirty = true
end

---@private
function AsteroidRubbleSystem:releaseAll(rubble, keep)
    local ox, oy, oz = 0, 0, 0
    if rubble.field and rubble.field:isValid() then ox, oy, oz = AsteroidFieldSystem.originOf(rubble.field) end
    for _, b in ipairs(rubble.pool) do self:detach(rubble, b, ox, oy, oz, keep) end
end

-- The closest the segment from a to a + d comes to point p (all field-relative), squared
local function segDistSq(ax, ay, az, dx, dy, dz, px, py, pz)
    local l2 = dx * dx + dy * dy + dz * dz
    local t = 0
    if l2 > 0 then t = math.max(0, math.min(1, ((px - ax) * dx + (py - ay) * dy + (pz - az) * dz) / l2)) end
    local qx, qy, qz = ax + dx * t - px, ay + dy * t - py, az + dz * t - pz
    return qx * qx + qy * qy + qz * qz
end

---A rock hit the ship at `speed` (m/s) at world point (wx, wy, wz): its energy is
---damage, to the shield first. Returns whether it broke up.
---@private
function AsteroidRubbleSystem:impact(rubble, ship, rock, speed, wx, wy, wz)
    local cfg = Config.render.asteroidDebris.rubble.impact
    if speed < cfg.minSpeed or rubble.time - rock.hitAt < cfg.cooldown then return false end
    rock.hitAt = rubble.time
    local rMeters = rock.radius * 1e4 -- game units (10 km) to metres
    local mass = cfg.density * 4 / 3 * math.pi * rMeters ^ 3
    local energyMJ = 0.5 * mass * speed * speed / 1e6
    local damage = math.min(cfg.maxDamage, energyMJ * cfg.damagePerMJ)
    local Constructs = require("Modules.Constructs.Components")
    local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
    local defense = ship:get(Constructs.Defense)
    local health = ship:get(CoreComponents.Health)
    local absorbed = 0
    if defense and damage > 0 then
        absorbed = math.min(defense:getCurrentShield(), damage)
        defense:setCurrentShield(defense:getCurrentShield() - absorbed)
    end
    local pos = Position(wx, wy, wz)
    if absorbed > 0 then
        ShieldSystem:absorbed(ship.id)
        ShieldSystem:hit(ship.id, pos)
    end
    local rest = damage - absorbed
    if health and rest > 0 and not health:isDestroyed() then
        health:setCurrentHealth(health:getCurrentHealth() - rest)
        require("Shared.Helpers.DamageEvents"):report(health:getEntityId(), nil, rest)
    end
    -- Sparks where it struck (the transient light expires on its own, PointLightSystem)
    local s = cfg.spark
    rubble.sparkSerial = (rubble.sparkSerial or 0) + 1
    require("Modules.Constructs.Entities.ImpactEffectEntity")(rubble.sparkSerial, {
        position = pos,
        color = Color(s.color[1], s.color[2], s.color[3], 1.0),
        intensity = s.intensity * math.min(2, 0.5 + damage / 40),
        radius = s.radius,
        duration = s.duration,
        kind = absorbed > 0 and "shield" or "kinetic",
    })
    rubble.hits = rubble.hits + 1
    rubble.damage = rubble.damage + damage
    return speed >= cfg.shatterSpeed
end

---Each simulation step: the pocket round the ship, the rocks seen, the bodies
---given and taken back, and the hits.
---@param e table the PreSim event
function AsteroidRubbleSystem:onPreSim(e)
    local rubble = self:component()
    if not (rubble and self.game) then return end
    local dt = e:deltaTime()
    if not dt or dt <= 0 then return end
    self.profiler:start()
    local t0 = TimeStamp.Now()
    self:simStep(rubble, dt)
    self.cpuMs = (self.cpuMs or 0) + t0:getElapsedMs()
    self.profiler:stop()
end

---@private
function AsteroidRubbleSystem:simStep(rubble, dt)
    rubble.time = rubble.time + dt
    local cfg = Config.render.asteroidDebris.rubble

    -- The quality's caps (Off: no rubble)
    local qName = AsteroidDebrisSystem:currentQuality()
    local q = qName and Config.render.asteroidDebris.qualities[qName]
    local cap = q and q.rubblePool or 0
    rubble.maxRocks = q and q.rubbleRocks or 0
    if q and q.rubbleSeen ~= rubble.seen then
        rubble.seen, rubble.cellX = q.rubbleSeen, nil
    end

    local ship = self.game.playerShip
    local rbc = ship and ship:isValid() and ship:get(PhysicsComponents.RigidBody)
    local shipBody = rbc and rbc:getRigidBody()
    if not shipBody or cap == 0 or not AsteroidDebrisSystem:shapes() then
        self:releaseAll(rubble, true)
        rubble.pocket, rubble.rocks, rubble.live, rubble.cellX = nil, {}, {}, nil
        return
    end
    local sp = shipBody:getPos()

    -- The pocket the ship is in (or near), and the field's frame
    local n = AsteroidPockets.near(sp.x, sp.y, sp.z, rubble.seen, 1, nearScratch)
    local near = n > 0 and nearScratch[1] or nil
    if not near then
        if rubble.pocket then
            self:releaseAll(rubble, true)
            rubble.pocket, rubble.rocks, rubble.live, rubble.cellX = nil, {}, {}, nil
        end
        return
    end
    if near.pocket ~= rubble.pocket then
        self:releaseAll(rubble, true)
        rubble.pocket, rubble.field, rubble.cellX = near.pocket, near.field, nil
        -- Each pocket remembers its own drifted and broken rocks (their keys are its own)
        rubble.memory = rubble.memory or setmetatable({}, { __mode = "k" })
        local m = rubble.memory[near.pocket]
        if not m then
            m = { drifted = {}, driftedCount = 0, driftOrder = {}, gone = {} }
            rubble.memory[near.pocket] = m
        end
        if rubble.memoryOf then
            local old = rubble.memoryOf
            old.drifted, old.driftedCount, old.driftOrder, old.gone =
                rubble.drifted, rubble.driftedCount, rubble.driftOrder, rubble.gone
        end
        rubble.drifted, rubble.driftedCount, rubble.driftOrder, rubble.gone = m.drifted, m.driftedCount, m.driftOrder, m.gone
        rubble.memoryOf = m
        rubble.live = {}
    end
    local ox, oy, oz = AsteroidFieldSystem.originOf(rubble.field)
    local sx, sy, sz = sp.x - ox, sp.y - oy, sp.z - oz
    local vel = shipBody:getVelocity(Vec3f())
    local speed = math.sqrt(vel.x * vel.x + vel.y * vel.y + vel.z * vel.z)
    local cell = cfg.cell
    local cellsPerSec = speed / cell
    local fast = cellsPerSec > cfg.fastCells
    -- The rocks shrink away as the ship speeds up to that, rather than vanish at it
    local t = math.max(0, math.min(1, (cellsPerSec - 0.5 * cfg.fastCells) / (0.5 * cfg.fastCells)))
    rubble.visible = 1 - t * t * (3 - 2 * t)
    local shipR = rbc:getRadius() * cfg.impact.shipShare

    local tSweep = TimeStamp.Now()
    -- Hits along the ship's path this step, rocks at rest (bodies come below):
    -- the rocks seen when there are (they hold every rock near the ship), else
    -- the lattice along the path (flying fast, none are kept)
    local dx, dy, dz = vel.x * dt, vel.y * dt, vel.z * dt
    local reach = shipR + cfg.radius[2]
    local speedMs = speed * 1e4
    if speedMs >= cfg.impact.minSpeed then
        local lenSq = dx * dx + dy * dy + dz * dz
        local len = math.sqrt(lenSq)
        -- One rock hit: damage, and it breaks up or is knocked out of the way
        local function hitRock(rock)
            local wx, wy, wz = ox + rock.fx, oy + rock.fy, oz + rock.fz
            if self:impact(rubble, ship, rock, speedMs, wx, wy, wz) then
                rubble.gone[rock.key] = true
                rubble.cellX = nil -- rebuild without it
            else
                -- Knocked aside, out of the ship's way (across its path), tumbling faster
                local t = lenSq > 0 and ((rock.fx - sx) * dx + (rock.fy - sy) * dy + (rock.fz - sz) * dz) / lenSq or 0
                local qx, qy, qz = rock.fx - (sx + dx * t), rock.fy - (sy + dy * t), rock.fz - (sz + dz * t)
                local ql = math.sqrt(qx * qx + qy * qy + qz * qz)
                if ql < 1e-9 then qx, qy, qz, ql = dy - dz, dz - dx, dx - dy, math.max(1e-9, math.sqrt((dy - dz) ^ 2 + (dz - dx) ^ 2 + (dx - dy) ^ 2)) end
                local clear = (shipR + rock.radius) * 1.3
                rock.fx, rock.fy, rock.fz = sx + dx * t + qx / ql * clear, sy + dy * t + qy / ql * clear, sz + dz * t + qz / ql * clear
                rock.rate = rock.rate * 3
                if not rubble.drifted[rock.key] then
                    rubble.drifted[rock.key] = rock
                    rubble.driftedCount = rubble.driftedCount + 1
                    rubble.driftOrder = rubble.driftOrder or {}
                    rubble.driftOrder[#rubble.driftOrder + 1] = rock.key
                end
                rubble.dirty = true
            end
        end
        if #rubble.rocks > 0 then
            -- The rocks seen hold every rock near the ship
            for _, rock in ipairs(rubble.rocks) do
                if not rock.body then
                    local r = shipR + rock.radius
                    if segDistSq(sx, sy, sz, dx, dy, dz, rock.fx, rock.fy, rock.fz) < r * r then hitRock(rock) end
                end
            end
        else
            -- None kept (flying fast): the lattice along the path
            local x0, x1 = math.floor((math.min(sx, sx + dx) - reach) / cell), math.floor((math.max(sx, sx + dx) + reach) / cell)
            local y0, y1 = math.floor((math.min(sy, sy + dy) - reach) / cell), math.floor((math.max(sy, sy + dy) + reach) / cell)
            local z0, z1 = math.floor((math.min(sz, sz + dz) - reach) / cell), math.floor((math.max(sz, sz + dz) + reach) / cell)
            if (x1 - x0 + 1) * (y1 - y0 + 1) * (z1 - z0 + 1) <= 512 then
                local c = sweepCandidates
                c.n = 0
                local mx, my, mz = sx + dx * 0.5, sy + dy * 0.5, sz + dz * 0.5
                local half = 0.5 * len + reach
                for iz = z0, z1 do
                    for iy = y0, y1 do
                        for ix = x0, x1 do
                            self:cellRocks(rubble, rubble.pocket, ix, iy, iz, mx, my, mz, half, c)
                        end
                    end
                end
                for i = 1, c.n do
                    local r = shipR + (c.rock[i] and c.rock[i].radius or c.r[i])
                    if segDistSq(sx, sy, sz, dx, dy, dz, c.fx[i], c.fy[i], c.fz[i]) < r * r then
                        local rock = recordOf(c, i)
                        if not rock.body then hitRock(rock) end
                    end
                end
            end
        end
    end
    self:part("sweep", tSweep)
    local tBodies = TimeStamp.Now()
    -- Bodies' hits: closing on the ship faster than the threshold, touching this step
    for _, b in ipairs(rubble.pool) do
        local rock = b.rock
        if rock then
            local p = b.body:getPos()
            local v = b.body:getVelocity(Vec3f())
            local rx, ry, rz = p.x - sp.x, p.y - sp.y, p.z - sp.z
            local d = math.sqrt(rx * rx + ry * ry + rz * rz)
            local rvx, rvy, rvz = v.x - vel.x, v.y - vel.y, v.z - vel.z
            local closing = d > 0 and -(rvx * rx + rvy * ry + rvz * rz) / d or 0
            if closing > 0 and d - shipR - rock.radius <= closing * dt then
                if self:impact(rubble, ship, rock, closing * 1e4, p.x, p.y, p.z) then
                    rubble.gone[rock.key] = true
                    self:detach(rubble, b, ox, oy, oz, false)
                    rubble.cellX = nil
                end
            end
        end
    end

    self:part("bodyHits", tBodies)
    local tRebuild = TimeStamp.Now()
    -- The rocks seen: rebuilt when the ship enters another lattice cell
    local cx, cy, cz = math.floor(sx / cell), math.floor(sy / cell), math.floor(sz / cell)
    if fast then
        self:releaseAll(rubble, true)
        rubble.rocks, rubble.live, rubble.cellX = {}, {}, nil
        return
    end
    if cx ~= rubble.cellX or cy ~= rubble.cellY or cz ~= rubble.cellZ then
        -- From the next cell over: only what came into reach; else all of it
        local from = nil
        if rubble.cellX and math.abs(cx - rubble.cellX) <= 1 and math.abs(cy - rubble.cellY) <= 1
            and math.abs(cz - rubble.cellZ) <= 1 and not rubble.fullRebuild then
            from = { rubble.cellX, rubble.cellY, rubble.cellZ }
        end
        rubble.fullRebuild = false
        rubble.cellX, rubble.cellY, rubble.cellZ = cx, cy, cz
        local t0 = TimeStamp.Now()
        self:rebuild(rubble, sx, sy, sz, cx, cy, cz, from)
        local ms = t0:getElapsedMs()
        self.rebuilds = self.rebuilds or { full = 0, step = 0, worst = 0 }
        local r = self.rebuilds
        if from then r.step = r.step + 1 else r.full = r.full + 1 end
        r.worst = math.max(r.worst, ms)
    end

    self:part("rebuild", tRebuild)
    local tPool = TimeStamp.Now()
    -- Bodies: taken back from rocks that fell behind, given to the nearest without one
    local bodiesR = cfg.bodies
    local shipMass = shipBody:getMass()
    for _, b in ipairs(rubble.pool) do
        local rock = b.rock
        if rock then
            local p = b.body:getPos()
            local ex, ey, ez = p.x - sp.x, p.y - sp.y, p.z - sp.z
            if ex * ex + ey * ey + ez * ez > (bodiesR * 1.25) ^ 2 then self:detach(rubble, b, ox, oy, oz, true) end
        end
    end
    while #rubble.pool < cap do rubble.pool[#rubble.pool + 1] = {} end
    for i = #rubble.pool, cap + 1, -1 do
        self:detach(rubble, rubble.pool[i], ox, oy, oz, true)
        rubble.pool[i] = nil
    end
    local free = 1
    for _, rock in ipairs(rubble.rocks) do
        if not rock.body then
            local ex, ey, ez = rock.fx - sx, rock.fy - sy, rock.fz - sz
            if ex * ex + ey * ey + ez * ez < bodiesR * bodiesR then
                while free <= #rubble.pool and rubble.pool[free].rock do free = free + 1 end
                if free > #rubble.pool then break end
                self:attach(rubble, rubble.pool[free], rock, ox, oy, oz, shipMass)
                rubble.dirty = true
            end
        end
    end
    self:part("pool", tPool)
end

---Adds the time since `t0` to part `name` of the measured CPU time (stats).
---@private
function AsteroidRubbleSystem:part(name, t0)
    self.parts = self.parts or {}
    self.parts[name] = (self.parts[name] or 0) + t0:getElapsedMs()
end

local shader, ParamsType, matGroup

local function ensureShader()
    if shader then return end
    shader = Cache.Shader("wvp_asteroid_rubble", "material/asteroid_debris")
    ParamsType = shader:blockType("RubbleParams")
    local rockTex = Cache.Texture('rock')
    rockTex:genMipmap()
    local g = BindGroupDesc.Create(shader, 1)
    g:texture('texDiffuse', rockTex:view(), Samplers.LinearMipRepeatAniso)
    matGroup = Renderer:createBindGroup(g)
end

-- Write rock `i` (0-based) of the data texture: its turn x radius, its centre
-- relative to the anchor, its spin
local function writeRock(f, i, rock, ax, ay, az, rot, px, py, pz)
    -- The turn's columns (as Matrix.FromPosRotScale has them) x the radius
    local x, y, z, w, s = rot.x, rot.y, rot.z, rot.w, rock.radius
    local b = i * 20
    f[b + 0], f[b + 1], f[b + 2], f[b + 3] =
        (1 - 2 * (y * y + z * z)) * s, 2 * (x * y + w * z) * s, 2 * (x * z - w * y) * s, rock.jitter
    f[b + 4], f[b + 5], f[b + 6], f[b + 7] =
        2 * (x * y - w * z) * s, (1 - 2 * (x * x + z * z)) * s, 2 * (y * z + w * x) * s, 0
    f[b + 8], f[b + 9], f[b + 10], f[b + 11] =
        2 * (x * z + w * y) * s, 2 * (y * z - w * x) * s, (1 - 2 * (x * x + y * y)) * s, 0
    f[b + 12], f[b + 13], f[b + 14], f[b + 15] = px - ax, py - ay, pz - az, rock.radius
    if rock.body then
        f[b + 16], f[b + 17], f[b + 18], f[b + 19] = 0, 1, 0, 0
    else
        f[b + 16], f[b + 17], f[b + 18], f[b + 19] = rock.ax, rock.ay, rock.az, rock.rate
    end
end

---Each frame: the rocks' data texture (rocks a body moves rewritten every frame,
---the others when the set changes) and the per-shape draw lists.
function AsteroidRubbleSystem:onPreRender()
    local t0 = TimeStamp.Now()
    self:frameUpdate()
    self:part("frame", t0)
    self.cpuMs = (self.cpuMs or 0) + t0:getElapsedMs()
end

---@private
function AsteroidRubbleSystem:frameUpdate()
    local rubble = self:component()
    if not rubble then return end
    local rocks = rubble.rocks
    local n = #rocks
    if n == 0 or rubble.visible <= 0 or not rubble.field then return end
    self.profiler:start()
    local shapes = AsteroidDebrisSystem:shapes()
    if not shapes then self.profiler:stop() return end
    local W = 4095
    ensureShader()
    if n > rubble.dataCap then
        rubble.dataCap = math.max(64, n * 2)
        local H = math.ceil(rubble.dataCap * 5 / W)
        rubble.bytes = ffi.new('uint8_t[?]', W * H * 16)
        rubble.data = ffi.cast('float*', rubble.bytes)
        rubble.dataH = H
        rubble.dataTex = Tex2D.Create(W, H, TexFormat.RGBA32F, { usage = bit.bor(TexUsage.Data, TexUsage.CopyDst) })
        local g = BindGroupDesc.Create(shader, 2)
        g:texture('instanceDataTex', rubble.dataTex:view(), Samplers.Point)
        rubble.instGroup = Renderer:createBindGroup(g)
        rubble.dirty = true
    end
    local f = rubble.data
    local ax, ay, az = rubble.anchor[1], rubble.anchor[2], rubble.anchor[3]
    local ox, oy, oz = AsteroidFieldSystem.originOf(rubble.field)
    local nv = #shapes
    local upload = rubble.dirty
    if rubble.dirty then
        for v = 1, nv do
            rubble.listN[v] = 0
            if not rubble.lists[v] or rubble.listCap ~= rubble.dataCap then
                rubble.lists[v] = ffi.new('uint32_t[?]', rubble.dataCap)
            end
        end
        for i = 1, n do
            local rock = rocks[i]
            local v = rock.variant % nv + 1
            local list = rubble.lists[v]
            list[rubble.listN[v]] = i - 1
            rubble.listN[v] = rubble.listN[v] + 1
            if not rock.body then writeRock(f, i - 1, rock, ax, ay, az, rock.rot, rock.fx, rock.fy, rock.fz) end
        end
        rubble.listCap = rubble.dataCap
        rubble.dirty = false
    end
    for i = 1, n do
        local rock = rocks[i]
        if rock.body then
            upload = true
            local body = rock.body.body
            local p = body:getPos()
            writeRock(f, i - 1, rock, ax, ay, az, body:getRot(), p.x - ox, p.y - oy, p.z - oz)
        end
    end
    if upload then
        rubble.dataTex:setDataBytes(Bytes.FromData(rubble.bytes, W * rubble.dataH * 16), PixelFormat.RGBA, DataFormat.Float)
    end
    self.profiler:stop()
end

---Draw the rocks (opaque pass), one instanced draw per shape.
---@private
---@param rubble AsteroidRubbleComponent
function AsteroidRubbleSystem:draw(rubble)
    if #rubble.rocks == 0 or rubble.visible <= 0 or not rubble.instGroup or not rubble.field then return end
    local shapes = AsteroidDebrisSystem:shapes()
    if not shapes then return end
    ensureShader()
    local AsteroidProcMesh = require("Core.ECS.Mesh.CelestialObjects.AsteroidProcMesh")
    local cfg = Config.render.asteroidDebris.rubble
    local q = Config.render.asteroidDebris.qualities[AsteroidDebrisSystem:currentQuality() or "Medium"]
    local eye = CameraManager:getEye()
    local ox, oy, oz = AsteroidFieldSystem.originOf(rubble.field)
    local ship = self.game and self.game.playerShip
    local sp = ship and ship:isValid() and ship:get(PhysicsComponents.Transform) and ship:get(PhysicsComponents.Transform):getPos()
    if not sp then return end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Opaque))
    pass:setBindGroup(1, matGroup)
    pass:setBindGroup(2, rubble.instGroup)
    local lod = q and q.pocketRocks and q.pocketRocks.lods[1] or 6
    for v, shape in ipairs(shapes) do
        local count = rubble.listN[v] or 0
        if count > 0 then
            local mesh = shape.rubbleMesh
            if not mesh or shape.rubbleLod ~= lod then
                local ranges = require("Modules.CelestialObjects.Systems.AsteroidMeshPool").getLodRanges()
                local r = ranges[math.min(lod, #ranges)]
                local mid = (r[1] + r[2]) * 0.5
                mesh = shape.lodMesh:get(mid * mid)
                shape.rubbleMesh, shape.rubbleLod = mesh, lod
            end
            mesh:resourceId(Renderer)
            local p = pass:alloc(ParamsType)
            p.originRelEye.x = ox + rubble.anchor[1] - eye.x
            p.originRelEye.y = oy + rubble.anchor[2] - eye.y
            p.originRelEye.z = oz + rubble.anchor[3] - eye.z
            p.spinClock.x = AsteroidSpinSystem.clock()
            p.fadeSphere.x, p.fadeSphere.y, p.fadeSphere.z, p.fadeSphere.w = sp.x - eye.x, sp.y - eye.y, sp.z - eye.z, rubble.seen
            p.fadeParams.x, p.fadeParams.y = 1 - cfg.fade, rubble.visible
            AsteroidProcMesh.writeSurface(p, shape.spec)
            pass:drawInstancedIndices(mesh, rubble.lists[v], count)
        end
    end
end

---What the testbed logs: rocks seen, bodies in use, hits and damage so far, and
---the CPU time (ms) the system took since the last call.
---@return integer rocks, integer bodies, integer hits, number damage, number cpuMs
function AsteroidRubbleSystem:stats()
    local rubble = self:component()
    local ms = self.cpuMs or 0
    self.cpuMs = 0
    if self.parts then
        local out = {}
        for k, v in pairs(self.parts) do out[#out + 1] = string.format("%s %.2f", k, v) end
        table.sort(out)
        local r = self.rebuilds
        if r then
            out[#out + 1] = string.format("rebuilds %d full + %d step, worst %.1f", r.full, r.step, r.worst)
            self.rebuilds = nil
        end
        local ship = self.game and self.game.playerShip
        local rbc = ship and ship:isValid() and ship:get(PhysicsComponents.RigidBody)
        if rbc and rbc:getRigidBody() then
            out[#out + 1] = string.format("ship speed %.1f m/s", rbc:getRigidBody():getSpeed() * 1e4)
        end
        self.partsText = table.concat(out, ", ")
        self.parts = {}
    end
    if not rubble then return 0, 0, 0, 0, ms end
    local used = 0
    for _, b in ipairs(rubble.pool) do if b.rock then used = used + 1 end end
    return #rubble.rocks, used, rubble.hits, rubble.damage, ms
end

return AsteroidRubbleSystem()
