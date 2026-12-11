local Registry = require("Core.ECS.Registry")
local QuickProfiler = require("Shared.Tools.QuickProfiler")
local Physics = require("Modules.Physics.Components")
local Salvage = require("Modules.Salvage.Components")
local DebrisComponent = require("Modules.Constructs.Components.DebrisComponent")
local DebrisFieldSystem = require("Modules.Salvage.Systems.DebrisFieldSystem")
local DebrisSystem = require("Modules.Constructs.Systems.DebrisSystem")
local DebrisImpact = require("Shared.Helpers.DebrisImpact")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---A wreck's pieces against the player's ship (`Config.game.wreckDebris`): the hull's pieces
---(`DebrisFieldSystem`) and a blast's shrapnel (`DebrisSystem`) hit it, and the nearest hull pieces are
---bodies it pushes aside.
---
---Hits are found by sweeping the ship's path past each piece near it every step, against where the
---piece's own path has it, so they count at any speed (a body would pass through a piece in one step
---at travel speeds). Above `impact.minSpeed` a piece's energy is damage, small and capped, to the
---shield first; a shard is gone in the hit. A hull piece hit is knocked away along the hit, into
---physics when there is room.
---
---The `bodies` pieces nearest the ship within `reach` are in physics (`DebrisFieldSystem:loosen`): the
---ship pushes them, and their hits are when they close on it. Past `reach` x `letGo` a piece is let go
---and drifts on from where it was pushed to (`settle`). A field away from the ship costs a distance
---check a step; only the player's ship has pieces round it.
---@class DebrisContactSystem
---@overload fun(self: DebrisContactSystem): DebrisContactSystem class internal
---@overload fun(): DebrisContactSystem class external
local DebrisContactSystem = Class("DebrisContactSystem", function(self)
    self:registerVars()
end)

---@private
function DebrisContactSystem:registerVars()
    self.profiler = QuickProfiler("DebrisContactSystem", false, false, true)
    self.cpuMs = 0 -- measured CPU time (ms) since the last `stats`, while measuring
    self.game = nil
    self.subscribed = false
    self.time = 0
    -- The pieces this system put into physics: their fields' data and indexes (`count` of them).
    self.mineData, self.mineIndex, self.count = {}, {}, 0
    -- Counted for `stats`: hits on the ship, their damage, the shards among them, the most bodies at once.
    self.hits, self.damage, self.shardHits, self.mostBodies = 0, 0, 0, 0
end

---Start: the pieces against `game`'s player ship (its `playerShip`, its physics `world`).
---@param game table
function DebrisContactSystem:enable(game)
    self.game = game
    if not self.subscribed then
        EventBus:subscribe(Event.PreSim, self, self.onPreSim)
        self.subscribed = true
    end
end

---Stop: every piece in physics is let go, drifting on.
function DebrisContactSystem:disable()
    self:letGoAll()
    self.game = nil
end

---Measure the CPU time the system takes (QuickProfiler), for `stats`.
---@param on boolean
function DebrisContactSystem:measure(on)
    self.profiler = QuickProfiler("DebrisContactSystem", on, false, true)
    self.cpuMs = 0
end

---@return integer hits, number damage, integer shardHits, integer bodies, integer mostBodies, number cpuMs
function DebrisContactSystem:stats()
    local cpu = self.cpuMs
    self.cpuMs = 0
    return self.hits, self.damage, self.shardHits, self.count, self.mostBodies, cpu
end

---@private
function DebrisContactSystem:letGoAll()
    for k = 1, self.count do
        DebrisFieldSystem:settle(self.mineData[k], self.mineIndex[k], true)
        self.mineData[k], self.mineIndex[k] = nil, nil
    end
    self.count = 0
end

-- This step's ship, filled by `step` for its parts (reused, no allocation per step).
local s = { vel = Vec3f(0, 0, 0) }
local pieceVel = Vec3f(0, 0, 0)
-- The nearest pieces without a body this step, for `keepBodies`: their data, indexes and gaps, nearest
-- first (`nc` of them, at most `bodies`).
local candData, candIndex, candGap = {}, {}, {}
local nc = 0
-- The shards' impact settings: the hull pieces', with their own cap (made once, `step`).
local shrapnelImpact = nil

---The closest the segment from a to a + d comes to the origin, squared, and where along it (0..1).
local function segToOrigin(ax, ay, az, dx, dy, dz)
    local l2 = dx * dx + dy * dy + dz * dz
    local t = 0
    if l2 > 0 then t = math.max(0, math.min(1, -(ax * dx + ay * dy + az * dz) / l2)) end
    local qx, qy, qz = ax + dx * t, ay + dy * t, az + dz * t
    return qx * qx + qy * qy + qz * qz, t
end

---Where along the segment from a to a + d (0..1) it first comes within `r` of the origin, for a segment
---known to come that close: 0 if a already is. At its closest the segment runs square to the origin,
---so the direction there says nothing of how fast the two closed; where it first touched does.
local function firstTouch(ax, ay, az, dx, dy, dz, r)
    local c = ax * ax + ay * ay + az * az - r * r
    local a = dx * dx + dy * dy + dz * dz
    if c <= 0 or a <= 0 then return 0 end
    local b = ax * dx + ay * dy + az * dz
    local disc = math.max(0, b * b - a * c)
    return math.max(0, math.min(1, (-b - math.sqrt(disc)) / a))
end

---A piece of `gap` beyond the ship's hull, for a body: kept among the `cap` nearest.
local function consider(data, i, gap, cap)
    if nc >= cap and gap >= candGap[nc] then return end
    local k = math.min(nc + 1, cap)
    while k > 1 and candGap[k - 1] > gap do
        candData[k], candIndex[k], candGap[k] = candData[k - 1], candIndex[k - 1], candGap[k - 1]
        k = k - 1
    end
    candData[k], candIndex[k], candGap[k] = data, i, gap
    nc = math.min(nc + 1, cap)
end

---@param e table the PreSim event
function DebrisContactSystem:onPreSim(e)
    local dt = e:deltaTime()
    if not self.game or not dt or dt <= 0 then return end
    self.profiler:start()
    self.time = self.time + dt
    self:step(dt)
    local ms = self.profiler:stop()
    if ms then self.cpuMs = self.cpuMs + ms end
end

---@private
function DebrisContactSystem:step(dt)
    local cfg = Config.game.wreckDebris
    local ship = self.game.playerShip
    local rbc = ship and ship:isValid() and ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    local world = self.game.world
    if not body or not world then
        self:letGoAll()
        return
    end
    if not shrapnelImpact then
        shrapnelImpact = setmetatable({ maxDamage = cfg.shrapnel.maxDamage }, { __index = cfg.impact })
    end
    local p = body:getPos()
    body:getVelocity(s.vel)
    s.ship, s.body, s.dt, s.px, s.py, s.pz = ship, body, dt, p.x, p.y, p.z
    s.radius = rbc:getRadius()
    s.hitR = s.radius * cfg.impact.shipShare
    s.metre = ScaleConfig:toGameUnits(1, "starSystem")
    local v = s.vel
    local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    self.seenSpeed = speed / s.metre -- the ship's speed (m/s) the last step saw, for tests

    nc = 0
    for _, field in ipairs(DebrisFieldSystem.fields) do
        local data = Registry:hasEntity(field) and field:get(Salvage.DebrisField)
        if data and #data.chunks > 0 then
            local mx, my, mz = DebrisFieldSystem.middleOf(data)
            local dx, dy, dz = mx - p.x, my - p.y, mz - p.z
            local fv = data.velocity
            local moves = (speed + math.sqrt(fv.x * fv.x + fv.y * fv.y + fv.z * fv.z)) * dt
            local near = DebrisFieldSystem:extentOf(data) + s.radius + cfg.reach + moves
            if dx * dx + dy * dy + dz * dz < near * near then self:fieldContacts(data, cfg) end
        end
    end
    self:keepBodies(world, cfg)
    if #DebrisSystem.pieces > 0 then self:shardContacts() end
end

---A piece's radius (game units): its body's, worked out once.
local function radiusOf(motion, chunk)
    local r = motion.radius
    if not r then
        r = chunk:get(Physics.RigidBody):getRigidBody():getBoundingRadius()
        motion.radius = r
    end
    return r
end

---Hits by a field's built pieces on their paths this step (those in physics: `keepBodies`), and its
---pieces near enough for a body.
---@private
function DebrisContactSystem:fieldContacts(data, cfg)
    local dt, vel = s.dt, s.vel
    for i = 1, #data.chunks do
        local chunk, motion = data.chunks[i], data.motions[i]
        local r = radiusOf(motion, chunk)
        if not motion.loose then
            local px, py, pz, pvx, pvy, pvz = DebrisFieldSystem:pieceMotion(data, i)
            -- The ship from the piece, and how it moves past it
            local rx, ry, rz = s.px - px, s.py - py, s.pz - pz
            local rvx, rvy, rvz = vel.x - pvx, vel.y - pvy, vel.z - pvz
            local hitR = s.hitR + r
            local dSq = segToOrigin(rx, ry, rz, rvx * dt, rvy * dt, rvz * dt)
            if dSq < hitR * hitR then
                -- Where it struck: on the piece, toward the ship as they first touched.
                local t = firstTouch(rx, ry, rz, rvx * dt, rvy * dt, rvz * dt, hitR)
                local qx, qy, qz = rx + rvx * dt * t, ry + rvy * dt * t, rz + rvz * dt * t
                local ql = math.sqrt(qx * qx + qy * qy + qz * qz)
                if ql < 1e-12 then
                    qx, qy, qz = -rvx, -rvy, -rvz
                    ql = math.max(1e-12, math.sqrt(rvx * rvx + rvy * rvy + rvz * rvz))
                end
                local nx, ny, nz = -qx / ql, -qy / ql, -qz / ql -- ship to piece
                local closing = math.max(0, rvx * nx + rvy * ny + rvz * nz)
                if self:hit(motion, cfg.impact, closing, px - nx * r, py - ny * r, pz - nz * r) and i > 1 then
                    self:knock(data, i, r, nx, ny, nz, closing, cfg)
                end
            elseif i > 1 then
                local gap = math.sqrt(rx * rx + ry * ry + rz * rz) - r - s.radius
                if gap < cfg.reach then consider(data, i, gap, cfg.bodies) end
            end
        end
    end
end

---A piece struck the ship closing at `closing` (game units a second) at world point (x, y, z):
---its energy is damage, if fast enough and not hit just now. Returns whether it counted.
---@private
function DebrisContactSystem:hit(motion, impact, closing, x, y, z)
    local speed = closing / s.metre
    if speed < impact.minSpeed or self.time - (motion.hitAt or -math.huge) < impact.cooldown then return false end
    motion.hitAt = self.time
    local damage = DebrisImpact.damage(impact, motion.radius / s.metre, speed)
    DebrisImpact.strike(s.ship, damage, Position(x, y, z), impact.spark)
    self.hits, self.damage = self.hits + 1, self.damage + damage
    return true
end

---A body's mass for a piece of radius `r`: `massShare` of the ship's at the ship's size, by volume.
local function massOf(r, cfg)
    local m = s.body:getMass()
    return math.max(m * 0.01, math.min(m * 20, m * cfg.massShare * (r / s.radius) ^ 3))
end

---A hull piece hit along `n` (ship to piece): into physics, when there is room, knocked away as an
---elastic blow of the ship's mass would.
---@private
function DebrisContactSystem:knock(data, i, r, nx, ny, nz, closing, cfg)
    if self.count >= cfg.bodies or data.motions[i].loose then return end
    local mass = massOf(r, cfg)
    if not self:take(data, i, mass, cfg) then return end
    local rb = data.chunks[i]:get(Physics.RigidBody):getRigidBody()
    local shipMass = s.body:getMass()
    local kick = (1 + cfg.restitution) * shipMass / (shipMass + mass) * closing
    rb:getVelocity(pieceVel)
    local w = Vec3f()
    rb:getVelocityA(w)
    rb:setVelocity(Vec3f(pieceVel.x + nx * kick, pieceVel.y + ny * kick, pieceVel.z + nz * kick), w)
end

---Puts a piece into physics as one of this system's. Returns whether it is.
---@private
function DebrisContactSystem:take(data, i, mass, cfg)
    if data.motions[i].loose then return false end
    DebrisFieldSystem:loosen(data, i, self.game.world, mass, cfg)
    if not data.motions[i].loose then return false end
    self.count = self.count + 1
    self.mineData[self.count], self.mineIndex[self.count] = data, i
    self.mostBodies = math.max(self.mostBodies, self.count)
    return true
end

---The pieces in physics: their hits (closing on the ship, touching this step: physics pushes them),
---let go past `reach` x `letGo` (or once taken down), and the nearest without a body given one while
---there is room.
---@private
function DebrisContactSystem:keepBodies(world, cfg)
    local letGo, dt, vel = cfg.reach * cfg.letGo, s.dt, s.vel
    local k = 1
    while k <= self.count do
        local data, i = self.mineData[k], self.mineIndex[k]
        local motion = data.motions[i]
        local keep = motion and motion.loose ~= nil
        if keep then
            local rb = data.chunks[i]:get(Physics.RigidBody):getRigidBody()
            local q, r = rb:getPos(), motion.radius
            rb:getVelocity(pieceVel)
            local rx, ry, rz = s.px - q.x, s.py - q.y, s.pz - q.z
            local d = math.sqrt(rx * rx + ry * ry + rz * rz)
            local rvx, rvy, rvz = vel.x - pieceVel.x, vel.y - pieceVel.y, vel.z - pieceVel.z
            local closing = d > 0 and -(rvx * rx + rvy * ry + rvz * rz) / d or 0
            if closing > 0 and d - s.hitR - r <= closing * dt then
                self:hit(motion, cfg.impact, closing, q.x + rx / d * r, q.y + ry / d * r, q.z + rz / d * r)
            end
            if d - r - s.radius > letGo then
                DebrisFieldSystem:settle(data, i, true)
                keep = false
            end
        end
        if keep then
            k = k + 1
        else
            -- Taken out (let go here, or its piece taken down): the last of the list takes its place.
            self.mineData[k], self.mineIndex[k] = self.mineData[self.count], self.mineIndex[self.count]
            self.mineData[self.count], self.mineIndex[self.count] = nil, nil
            self.count = self.count - 1
        end
    end
    for c = 1, nc do
        if self.count >= cfg.bodies then break end
        local data, i = candData[c], candIndex[c]
        self:take(data, i, massOf(data.motions[i].radius, cfg), cfg)
        candData[c] = nil
    end
end

---Hits by shrapnel: a shard that strikes the ship is gone, in sparks.
---@private
function DebrisContactSystem:shardContacts()
    local dt, vel = s.dt, s.vel
    for _, piece in ipairs(DebrisSystem.pieces) do
        local debris = Registry:hasEntity(piece) and piece:get(DebrisComponent)
        local rbc = debris and debris.age < debris.life and piece:get(Physics.RigidBody)
        if rbc then
            local q, v = rbc:getRigidBody():getPos(), debris.velocity
            local rx, ry, rz = s.px - q.x, s.py - q.y, s.pz - q.z
            local rvx, rvy, rvz = vel.x - v.x, vel.y - v.y, vel.z - v.z
            local hitR = s.hitR + debris.size
            local moves = math.sqrt(rvx * rvx + rvy * rvy + rvz * rvz) * dt
            if rx * rx + ry * ry + rz * rz < (hitR + moves) ^ 2 then
                local dSq = segToOrigin(rx, ry, rz, rvx * dt, rvy * dt, rvz * dt)
                local closing = moves / dt
                if dSq < hitR * hitR and closing / s.metre >= shrapnelImpact.minSpeed then
                    local d = math.max(1e-12, math.sqrt(rx * rx + ry * ry + rz * rz))
                    local damage = DebrisImpact.damage(shrapnelImpact, debris.size / s.metre, closing / s.metre)
                    local at = debris.size / d
                    DebrisImpact.strike(s.ship, damage, Position(q.x + rx * at, q.y + ry * at, q.z + rz * at),
                        shrapnelImpact.spark)
                    debris.age = debris.life -- gone at its next move
                    self.hits, self.damage, self.shardHits = self.hits + 1, self.damage + damage, self.shardHits + 1
                end
            end
        end
    end
end

return DebrisContactSystem()
