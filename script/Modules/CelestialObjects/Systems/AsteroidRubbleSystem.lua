local ffi                 = require("ffi")
local Registry            = require("Core.ECS.Registry")
local Entity              = require("Core.ECS.Entity")
local QuickProfiler       = require("Shared.Tools.QuickProfiler")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local Rendering           = require("Modules.Rendering.Components")
local AsteroidFieldSystem = require("Modules.CelestialObjects.Systems.AsteroidFieldSystem")
local AsteroidPockets     = require("Modules.CelestialObjects.Systems.AsteroidPockets")
local AsteroidSpinSystem  = require("Modules.CelestialObjects.Systems.AsteroidSpinSystem")
local AsteroidDebrisSystem = require("Modules.CelestialObjects.Systems.AsteroidDebrisSystem")
local Pipelines           = require("Render.Pipelines")
local DebrisImpact        = require("Shared.Helpers.DebrisImpact")
local DenseFieldLayout    = require("Modules.CelestialObjects.Managers.DenseFieldLayout")
local RaycastHelper       = require("Shared.Helpers.RaycastHelper")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")
local GroundNoise         = require("Modules.CelestialObjects.GroundNoise")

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
---The rocks of a dense field (`DenseFieldLayout`) hurt as rubble does when the ship runs into them.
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
    self.profiler = QuickProfiler("AsteroidRubbleSystem", false, false, true)
    self.cpuMs = 0 -- measured CPU time (ms) since the last `stats`, while measuring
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
        end, { BlendMode.Disabled })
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

---Measure the CPU time the system takes (QuickProfiler), for `stats`.
---@param on boolean
function AsteroidRubbleSystem:measure(on)
    self.profiler = QuickProfiler("AsteroidRubbleSystem", on, false, true)
    self.cpuMs = 0
end

---@private
function AsteroidRubbleSystem:stopProfiler()
    local ms = self.profiler:stop()
    if ms then self.cpuMs = self.cpuMs + ms end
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
local function makeRock(key, hj, fx, fy, fz, r, ix, iy, iz)
    local cfg = Config.render.asteroidDebris.rubble
    local rock = { key = key, fx = fx, fy = fy, fz = fz, radius = r, hitAt = -math.huge, variant = hj,
        ix = ix, iy = iy, iz = iz }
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
                -- None in the ways and places a dense field keeps free.
                if pocket.spec and not DenseFieldLayout.isFree(pocket.spec, fx, fy, fz, r) then goto continue end
            end
            local ex, ey, ez = fx - sx, fy - sy, fz - sz
            local d2 = ex * ex + ey * ey + ez * ez
            if d2 < seenSq then
                local n = c.n + 1
                c.n = n
                c.key[n], c.fx[n], c.fy[n], c.fz[n], c.r[n], c.hj[n], c.d2[n], c.rock[n] =
                    key, fx, fy, fz, r, hj, d2, rock or false
                c.ix[n], c.iy[n], c.iz[n] = ix, iy, iz
            end
        end
        ::continue::
    end
end

-- Candidate arrays, reused
local function newCandidates()
    return { n = 0, key = {}, fx = {}, fy = {}, fz = {}, r = {}, hj = {}, d2 = {}, rock = {}, order = {},
        ix = {}, iy = {}, iz = {} }
end
local candidates = newCandidates()
local sweepCandidates = newCandidates()

-- Candidate i's record (made now if it has none)
local function recordOf(c, i)
    local rock = c.rock[i]
    if not rock then
        rock = makeRock(c.key[i], c.hj[i], c.fx[i], c.fy[i], c.fz[i], c.r[i], c.ix[i], c.iy[i], c.iz[i])
        c.rock[i] = rock
    end
    return rock
end

---Rebuild the rocks round the ship (field-relative sx, sy, sz, in lattice cell
---cx, cy, cz): every rock of the pocket's lattice cells within the quality's
---`rubbleCells` of the ship's cell (a cube; they shrink away towards the sphere
---inside it as they are drawn). Coming from the next cell over (`from`), only
---the face of cells that came into the cube is walked, and the rocks of the
---cells that left it are dropped; only new rocks get records. Rocks a body
---moves stay; rocks that leave keep their bodies' drift in `drifted`.
---@private
function AsteroidRubbleSystem:rebuild(rubble, sx, sy, sz, cx, cy, cz, from)
    local pocket = rubble.pocket
    if not pocket then
        rubble.rocks, rubble.live = {}, {}
        return
    end
    local c = candidates
    c.n = 0
    local n = rubble.cells
    local px, py, pz = from and from[1], from and from[2], from and from[3]
    for iz = cz - n, cz + n do
        for iy = cy - n, cy + n do
            for ix = cx - n, cx + n do
                if not from or math.abs(ix - px) > n or math.abs(iy - py) > n or math.abs(iz - pz) > n then
                    self:cellRocks(rubble, pocket, ix, iy, iz, sx, sy, sz, math.huge, c)
                end
            end
        end
    end
    local list, listed = {}, {}
    if from then
        for _, rock in ipairs(rubble.rocks) do
            if rock.body or (math.abs(rock.ix - cx) <= n and math.abs(rock.iy - cy) <= n and math.abs(rock.iz - cz) <= n) then
                list[#list + 1] = rock
                listed[rock] = true
            end
        end
    end
    for i = 1, c.n do
        local rock = recordOf(c, i)
        if not listed[rock] then
            list[#list + 1] = rock
            listed[rock] = true
        end
    end
    for _, b in ipairs(rubble.pool) do
        if b.rock and not listed[b.rock] then list[#list + 1] = b.rock end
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

-- Remember that `rock` drifted from its place in the lattice (it is drawn where
-- it lies now); past MAX_DRIFTED the oldest are forgotten and go back to where
-- they lay
local function rememberDrift(rubble, rock)
    if not rubble.drifted[rock.key] then
        rubble.driftedCount = rubble.driftedCount + 1
        rubble.driftOrder[#rubble.driftOrder + 1] = rock.key
    end
    rubble.drifted[rock.key] = rock
    while rubble.driftedCount > MAX_DRIFTED do
        local old = table.remove(rubble.driftOrder, 1)
        if rubble.drifted[old] then
            rubble.drifted[old] = nil
            rubble.driftedCount = rubble.driftedCount - 1
        end
    end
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
        rememberDrift(rubble, rock)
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
    local rMeters = ScaleConfig:toRealMeters(rock.radius, "starSystem")
    local damage = DebrisImpact.damage(cfg, rMeters, speed)
    DebrisImpact.strike(ship, damage, Position(wx, wy, wz), cfg.spark)
    rubble.hits = rubble.hits + 1
    rubble.damage = rubble.damage + damage
    return speed >= cfg.shatterSpeed
end

-- The big rocks nearest the ship, picked again every so often
local BIG_ROCKS, BIG_REFRESH_S = 6, 0.25

---The big rocks of a dense field round the ship are bodies it can't fly through (`AsteroidFieldSystem`): one it
---runs into at speed hurts it as a rock of the rubble does.
---@private
---@param ship Entity
---@param body RigidBody
---@param dt number
function AsteroidRubbleSystem:hitBigRocks(rubble, ship, body, dt)
    local minSpeed = Config.render.asteroidDebris.rubble.impact.minSpeed
    local v = body:getVelocity(Vec3f())
    local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    if ScaleConfig:toRealMeters(speed, "starSystem") < minSpeed then return end
    local p = body:getPos()
    if rubble.time >= rubble.bigAt then
        rubble.bigAt = rubble.time + BIG_REFRESH_S
        rubble.bigCount = AsteroidFieldSystem:nearestRocks(p.x, p.y, p.z, BIG_ROCKS, rubble.big)
    end
    -- What it meets this step, straight ahead of it.
    local reach = body:getBoundingRadius() + speed * dt
    for i = 1, rubble.bigCount do
        local near = rubble.big[i]
        local rock = near.rock
        if near.belt:isValid() and near.belt:get(CelestialComponents.DenseField) then
            local ox, oy, oz = AsteroidFieldSystem.originOf(near.belt)
            local dx, dy, dz = ox + rock.px - p.x, oy + rock.py - p.y, oz + rock.pz - p.z
            -- Its surface lies within half as much again of its radius.
            local most = 1.5 * rock.scale
            local ahead = dx * v.x + dy * v.y + dz * v.z > 0
            if ahead and dx * dx + dy * dy + dz * dz < (most + reach) ^ 2 then
                local k = reach / speed
                local hit = RaycastHelper:castSegment(self.game.world, p,
                    Position(p.x + v.x * k, p.y + v.y * k, p.z + v.z * k), RaycastHelper.passing(body))
                local at = hit and hit.position
                if at and (at.x - p.x - dx) ^ 2 + (at.y - p.y - dy) ^ 2 + (at.z - p.z - dz) ^ 2 < most * most then
                    rubble.bigHits[rock] = rubble.bigHits[rock] or { radius = rock.scale, hitAt = -math.huge }
                    self:impact(rubble, ship, rubble.bigHits[rock], ScaleConfig:toRealMeters(speed, "starSystem"),
                        at.x, at.y, at.z)
                    return
                end
            end
        end
    end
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
    self:simStep(rubble, dt)
    self:stopProfiler()
end

-- This step's ship and frame, filled by simStep for its parts (reused)
---@class AsteroidRubbleStep
local step = {}

---@private
function AsteroidRubbleSystem:simStep(rubble, dt)
    rubble.time = rubble.time + dt
    local cfg = Config.render.asteroidDebris.rubble
    local cap = self:applyQuality(rubble)

    local ship = self.game.playerShip
    local rbc = ship and ship:isValid() and ship:get(PhysicsComponents.RigidBody)
    local shipBody = rbc and rbc:getRigidBody()
    if shipBody then self:hitBigRocks(rubble, ship, shipBody, dt) end
    if not shipBody or cap == 0 or not AsteroidDebrisSystem:shapes() then
        self:clear(rubble)
        return
    end
    local sp = shipBody:getPos()

    -- The pocket the ship is in (or near), and the field's frame
    local n = AsteroidPockets.near(sp.x, sp.y, sp.z, rubble.seen, 1, nearScratch)
    local near = n > 0 and nearScratch[1] or nil
    if not near then
        if rubble.pocket then self:clear(rubble) end
        return
    end
    if near.pocket ~= rubble.pocket then self:enterPocket(rubble, near) end

    local s = step
    s.ship, s.body, s.dt = ship, shipBody, dt
    s.ox, s.oy, s.oz = AsteroidFieldSystem.originOf(rubble.field)
    s.px, s.py, s.pz = sp.x, sp.y, sp.z
    s.sx, s.sy, s.sz = sp.x - s.ox, sp.y - s.oy, sp.z - s.oz
    s.vel = shipBody:getVelocity(Vec3f())
    s.speed = math.sqrt(s.vel.x * s.vel.x + s.vel.y * s.vel.y + s.vel.z * s.vel.z)
    s.shipR = rbc:getRadius() * cfg.impact.shipShare
    local cellsPerSec = s.speed / cfg.cell
    -- The rocks shrink away as the ship speeds up to `fastCells`, rather than vanish at it
    local t = math.max(0, math.min(1, (cellsPerSec - 0.5 * cfg.fastCells) / (0.5 * cfg.fastCells)))
    rubble.visible = 1 - t * t * (3 - 2 * t)

    if s.speed * 1e4 >= cfg.impact.minSpeed then self:sweepHits(rubble, s) end
    self:bodyHits(rubble, s)
    if cellsPerSec > cfg.fastCells then
        -- Too fast for the lattice: no rocks kept, only the hits count
        self:releaseAll(rubble, true)
        rubble.rocks, rubble.live, rubble.cellX = {}, {}, nil
        AsteroidDebrisSystem:setRubbleSphere(0)
        return
    end
    self:followCells(rubble, s)
    self:assignBodies(rubble, s, cap)
    AsteroidDebrisSystem:setRubbleSphere(#rubble.rocks > 0 and rubble.seen or 0)
end

---The quality's caps (Off: no rubble): the cube of cells kept round the ship,
---and the bodies' pool size, returned.
---@private
---@return integer
function AsteroidRubbleSystem:applyQuality(rubble)
    local qName = AsteroidDebrisSystem:currentQuality()
    local q = qName and Config.render.asteroidDebris.qualities[qName]
    if q and q.rubbleCells ~= rubble.cells then
        rubble.cells, rubble.cellX = q.rubbleCells, nil
        rubble.seen = q.rubbleCells * Config.render.asteroidDebris.rubble.cell
    end
    return q and q.rubblePool or 0
end

---No pocket round the ship: bodies taken back (keeping their drift), no rocks.
---@private
function AsteroidRubbleSystem:clear(rubble)
    self:releaseAll(rubble, true)
    rubble.pocket, rubble.rocks, rubble.live, rubble.cellX = nil, {}, {}, nil
    AsteroidDebrisSystem:setRubbleSphere(0)
end

---The ship came near another pocket: its own memory of drifted and broken rocks
---(their keys are the pocket's own) takes over from the last one's.
---@private
function AsteroidRubbleSystem:enterPocket(rubble, near)
    self:releaseAll(rubble, true)
    rubble.pocket, rubble.field, rubble.cellX = near.pocket, near.field, nil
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

---One rock at rest hit along the ship's path this step: damage, and it breaks
---up or is knocked out of the way (across the path), tumbling faster.
---@private
---@param s AsteroidRubbleStep
function AsteroidRubbleSystem:hitRock(rubble, s, rock, dx, dy, dz)
    local wx, wy, wz = s.ox + rock.fx, s.oy + rock.fy, s.oz + rock.fz
    if self:impact(rubble, s.ship, rock, s.speed * 1e4, wx, wy, wz) then
        rubble.gone[rock.key] = true
        rubble.cellX = nil -- rebuild without it
        return
    end
    local sx, sy, sz = s.sx, s.sy, s.sz
    local lenSq = dx * dx + dy * dy + dz * dz
    local t = lenSq > 0 and ((rock.fx - sx) * dx + (rock.fy - sy) * dy + (rock.fz - sz) * dz) / lenSq or 0
    local qx, qy, qz = rock.fx - (sx + dx * t), rock.fy - (sy + dy * t), rock.fz - (sz + dz * t)
    local ql = math.sqrt(qx * qx + qy * qy + qz * qz)
    if ql < 1e-9 then qx, qy, qz, ql = dy - dz, dz - dx, dx - dy, math.max(1e-9, math.sqrt((dy - dz) ^ 2 + (dz - dx) ^ 2 + (dx - dy) ^ 2)) end
    local clear = (s.shipR + rock.radius) * 1.3
    rock.fx, rock.fy, rock.fz = sx + dx * t + qx / ql * clear, sy + dy * t + qy / ql * clear, sz + dz * t + qz / ql * clear
    rock.rate = rock.rate * 3
    rememberDrift(rubble, rock)
    rubble.dirty = true
end

---Hits along the ship's path this step of the rocks at rest (bodies: bodyHits):
---the rocks seen when there are (they hold every rock near the ship), else the
---lattice along the path (flying fast, none are kept).
---@private
---@param s AsteroidRubbleStep
function AsteroidRubbleSystem:sweepHits(rubble, s)
    local cfg = Config.render.asteroidDebris.rubble
    local sx, sy, sz, shipR = s.sx, s.sy, s.sz, s.shipR
    local dx, dy, dz = s.vel.x * s.dt, s.vel.y * s.dt, s.vel.z * s.dt
    if #rubble.rocks > 0 then
        for _, rock in ipairs(rubble.rocks) do
            if not rock.body then
                local r = shipR + rock.radius
                if segDistSq(sx, sy, sz, dx, dy, dz, rock.fx, rock.fy, rock.fz) < r * r then
                    self:hitRock(rubble, s, rock, dx, dy, dz)
                end
            end
        end
        return
    end
    local cell = cfg.cell
    local reach = shipR + cfg.radius[2]
    local x0, x1 = math.floor((math.min(sx, sx + dx) - reach) / cell), math.floor((math.max(sx, sx + dx) + reach) / cell)
    local y0, y1 = math.floor((math.min(sy, sy + dy) - reach) / cell), math.floor((math.max(sy, sy + dy) + reach) / cell)
    local z0, z1 = math.floor((math.min(sz, sz + dz) - reach) / cell), math.floor((math.max(sz, sz + dz) + reach) / cell)
    if (x1 - x0 + 1) * (y1 - y0 + 1) * (z1 - z0 + 1) > 512 then return end
    local c = sweepCandidates
    c.n = 0
    local mx, my, mz = sx + dx * 0.5, sy + dy * 0.5, sz + dz * 0.5
    local half = 0.5 * math.sqrt(dx * dx + dy * dy + dz * dz) + reach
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
            if not rock.body then self:hitRock(rubble, s, rock, dx, dy, dz) end
        end
    end
end

---Bodies' hits: closing on the ship faster than the threshold, touching this step.
---@private
---@param s AsteroidRubbleStep
function AsteroidRubbleSystem:bodyHits(rubble, s)
    local vel = s.vel
    for _, b in ipairs(rubble.pool) do
        local rock = b.rock
        if rock then
            local p = b.body:getPos()
            local v = b.body:getVelocity(Vec3f())
            local rx, ry, rz = p.x - s.px, p.y - s.py, p.z - s.pz
            local d = math.sqrt(rx * rx + ry * ry + rz * rz)
            local rvx, rvy, rvz = v.x - vel.x, v.y - vel.y, v.z - vel.z
            local closing = d > 0 and -(rvx * rx + rvy * ry + rvz * rz) / d or 0
            if closing > 0 and d - s.shipR - rock.radius <= closing * s.dt then
                if self:impact(rubble, s.ship, rock, closing * 1e4, p.x, p.y, p.z) then
                    rubble.gone[rock.key] = true
                    self:detach(rubble, b, s.ox, s.oy, s.oz, false)
                    rubble.cellX = nil
                end
            end
        end
    end
end

---The rocks seen: rebuilt when the ship enters another lattice cell (from the
---next cell over, only what came into reach; else all of it).
---@private
---@param s AsteroidRubbleStep
function AsteroidRubbleSystem:followCells(rubble, s)
    local cell = Config.render.asteroidDebris.rubble.cell
    local cx, cy, cz = math.floor(s.sx / cell), math.floor(s.sy / cell), math.floor(s.sz / cell)
    if cx == rubble.cellX and cy == rubble.cellY and cz == rubble.cellZ then return end
    local from = nil
    if rubble.cellX and math.abs(cx - rubble.cellX) <= 1 and math.abs(cy - rubble.cellY) <= 1
        and math.abs(cz - rubble.cellZ) <= 1 and not rubble.fullRebuild then
        from = { rubble.cellX, rubble.cellY, rubble.cellZ }
    end
    rubble.fullRebuild = false
    rubble.cellX, rubble.cellY, rubble.cellZ = cx, cy, cz
    self:rebuild(rubble, s.sx, s.sy, s.sz, cx, cy, cz, from)
end

---Bodies: taken back from rocks that fell behind, the pool sized to `cap`, and
---given to the nearest rocks without one.
---@private
---@param s AsteroidRubbleStep
---@param cap integer
function AsteroidRubbleSystem:assignBodies(rubble, s, cap)
    local bodiesR = Config.render.asteroidDebris.rubble.bodies
    local ox, oy, oz = s.ox, s.oy, s.oz
    for _, b in ipairs(rubble.pool) do
        local rock = b.rock
        if rock then
            local p = b.body:getPos()
            local ex, ey, ez = p.x - s.px, p.y - s.py, p.z - s.pz
            if ex * ex + ey * ey + ez * ez > (bodiesR * 1.25) ^ 2 then self:detach(rubble, b, ox, oy, oz, true) end
        end
    end
    while #rubble.pool < cap do rubble.pool[#rubble.pool + 1] = {} end
    for i = #rubble.pool, cap + 1, -1 do
        self:detach(rubble, rubble.pool[i], ox, oy, oz, true)
        rubble.pool[i] = nil
    end
    local shipMass = s.body:getMass()
    local free = 1
    for _, rock in ipairs(rubble.rocks) do
        if not rock.body then
            local ex, ey, ez = rock.fx - s.sx, rock.fy - s.sy, rock.fz - s.sz
            if ex * ex + ey * ey + ez * ez < bodiesR * bodiesR then
                while free <= #rubble.pool and rubble.pool[free].rock do free = free + 1 end
                if free > #rubble.pool then break end
                self:attach(rubble, rubble.pool[free], rock, ox, oy, oz, shipMass)
                rubble.dirty = true
            end
        end
    end
end

local shader, ParamsType, matGroup

local function ensureShader()
    if shader then return end
    shader = Cache.Shader("wvp_asteroid_rubble", "material/asteroid_debris")
    ParamsType = shader:blockType("RubbleParams")
    local g = BindGroupDesc.Create(shader, 1)
    g:texture('texNoise', GroundNoise.volume():view(), Samplers.LinearMipRepeat)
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
    self.profiler:start()
    self:frameUpdate()
    self:stopProfiler()
end

---@private
function AsteroidRubbleSystem:frameUpdate()
    local rubble = self:component()
    if not rubble then return end
    local rocks = rubble.rocks
    local n = #rocks
    if n == 0 or rubble.visible <= 0 or not rubble.field then return end
    local shapes = AsteroidDebrisSystem:shapes()
    if not shapes then return end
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
---the CPU time (ms) measured since the last call (`measure`).
---@return integer rocks, integer bodies, integer hits, number damage, number cpuMs
function AsteroidRubbleSystem:stats()
    local rubble = self:component()
    local ms = self.cpuMs
    self.cpuMs = 0
    if not rubble then return 0, 0, 0, 0, ms end
    local used = 0
    for _, b in ipairs(rubble.pool) do if b.rock then used = used + 1 end end
    return #rubble.rocks, used, rubble.hits, rubble.damage, ms
end

return AsteroidRubbleSystem()
