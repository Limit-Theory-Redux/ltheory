local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")
local CombatEvents = require("Shared.Helpers.CombatEvents")
local ShipPower = require("Modules.Fitting.ShipPower")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---Shields: a ship's shield (`DefenseComponent`) recharges at its rate once it has gone
---`RECHARGE_DELAY_S` without a hit; while it is down, a hit on the hull counts too. A hit the shield
---takes lights a bubble stretched round the hull: a faint rim, a hot spot where it struck and a wave
---running out from it through the shell's cells, fading a moment after. The hit that takes the last of
---it breaks the bubble: it lights up whole and fails, panel after panel, from there to its far side.
---While a ship's travel drive charges, its bubble shows faintly and draws in toward the hull, where it stays until
---the drive lets go.
---The weapons stop at the bubble (`ShieldSystem:surface`) and report shield hits (`ShieldSystem:hit`);
---one render entity draws the bubbles.
---@class ShieldSystem
---@overload fun(self: ShieldSystem): ShieldSystem class internal
---@overload fun(): ShieldSystem class external
local ShieldSystem = Class("ShieldSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- Seconds without a hit before a shield recharges.
local RECHARGE_DELAY_S = 4
-- Seconds a hit shows on the bubble, and the hits it remembers.
local HIT_S, MAX_HITS = 1.2, 4
-- Seconds a broken shield takes to fail.
local BREAK_S = 1.3
-- A hit's damage that lights its full patch (a ship's gun), and the least and most a hit shows of it.
local FORCE_DAMAGE, FORCE_MIN, FORCE_MAX = 20, 0.6, 1.8
-- The bubble round the hull's box, in half extents (wider across than along, a hull being long). A
-- station's hugs it closer: its hull is round about its spire, its rings and piers reach its box's
-- sides and its needles its ends, and its box's corners are empty.
local BUBBLE_ACROSS, BUBBLE_ALONG = 1.6, 1.2
local STATION_ACROSS, STATION_ALONG = 1.12, 1.08
-- The same of a ship under its travel drive: drawn in as far as its hull's corners allow.
local DRAWN_ACROSS, DRAWN_ALONG = 1.3, 1.12
-- How fast a bubble follows the drive's charge, and how fast its light comes and goes (1/s).
local DRAW_RATE, GLOW_RATE = 1.5, 3
-- How bright the whole of it shows while it draws in: a hit's light round it is 1.
local DRAW_GLOW = 0.9
local COLOR = { 0.35, 0.8, 1.6 }
-- The patch a hit lights round it: its radius in metres, at most a share of the bubble
-- (`shield_draw.glsl`'s PATCH_M and PATCH_SHARE).
local PATCH_M, PATCH_SHARE = 28, 0.45
-- A metre, and the bubble past which its sphere is drawn finer (a station's: round at its size).
local METRE = ScaleConfig:toGameUnits(1, "starSystem")
local LARGE_BUBBLE = ScaleConfig:toGameUnits(150, "starSystem")

local sphereMesh, largeSphereMesh, shieldShader, DrawBlock
local system -- the instance, for the render callback
-- A bubble without hits, for one that only shows as it draws in.
local NO_HITS = {}

-- The bubble `bubbleOf` gives and what it is worked out with, written anew at each call.
local bubble = { x = 0, y = 0, z = 0, r = Vec3f(), u = Vec3f(), f = Vec3f(), hx = 0, hy = 0, hz = 0 }
local boxOf, middleOf, turnedOf = Box3f(), Vec3f(), Vec3f()
local rotOf, posOf = Quat(), Position()

---A hull's shield bubble: its centre (world), its axes (right, up, forward) and half extents along
---right, up and back, round the hull's box. Good until the next call: it is the system's own.
---@param body RigidBody
---@param hull Entity The hull's entity (a station's bubble fits it closer)
local function bubbleOf(body, hull)
    local box = boxOf
    body:getBoundingBoxLocal(box)
    local station = hull:get(Constructs.SpaceStation) ~= nil
    local across, along = station and STATION_ACROSS or BUBBLE_ACROSS, station and STATION_ALONG or BUBBLE_ALONG
    local drawn = system and system.drawn[hull.id]
    if drawn then
        across = across + (DRAWN_ACROSS - across) * drawn.share
        along = along + (DRAWN_ALONG - along) * drawn.share
    end
    local hx = (box.upperx - box.lowerx) / 2 * across
    local hy = (box.uppery - box.lowery) / 2 * across
    local hz = (box.upperz - box.lowerz) / 2 * along
    local middle = middleOf
    middle.x, middle.y, middle.z = (box.lowerx + box.upperx) / 2, (box.lowery + box.uppery) / 2,
        (box.lowerz + box.upperz) / 2
    local rot, pos = body:getRot(rotOf), body:getPos(posOf)
    local c = rot:mulV(middle, turnedOf)
    local b = bubble
    b.x, b.y, b.z = pos.x + c.x, pos.y + c.y, pos.z + c.z
    rot:getRight(b.r)
    rot:getUp(b.u)
    rot:getForward(b.f)
    b.hx, b.hy, b.hz = hx, hy, hz
    return b
end

---A point in a bubble's frame, scaled so the bubble is the unit sphere (along right, up and back).
---@param b table `bubbleOf`'s
---@param p Position|Vec3f World
---@return number x, number y, number z
local function toUnit(b, p)
    local dx, dy, dz = p.x - b.x, p.y - b.y, p.z - b.z
    return (dx * b.r.x + dy * b.r.y + dz * b.r.z) / b.hx, (dx * b.u.x + dy * b.u.y + dz * b.u.z) / b.hy,
        -(dx * b.f.x + dy * b.f.y + dz * b.f.z) / b.hz
end

---How far through its glow a hit struck at `at` is, 0 to 1: an old one stays at 1, since the shader reads
---2 and more as the shield breaking.
---@param at number
---@param now number
---@return number
function ShieldSystem.ageOf(at, now) return (math.min(1, (now - at) / HIT_S)) end

---Draws a ship's bubble, if it glows or was hit of late.
---@param id integer The ship's
---@param hits table Its hits of late, the last the newest
---@param glow number
---@param now number
local function drawBubble(id, hits, glow, now)
    local ship = Registry:getEntityById(id)
    local rbc = ship and ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    local last = hits[#hits]
    local broken = hits.broken and now - hits.broken.at < BREAK_S and hits.broken
    if body and (glow > 0 or last and (broken or now - last.at < HIT_S)) then
        if not sphereMesh then
            sphereMesh = Primitive.IcoSphere(4, 1)
            largeSphereMesh = Primitive.IcoSphere(5, 1)
            shieldShader = Cache.Shader("wvp", "effect/shield_draw")
            DrawBlock = shieldShader:blockType("DrawBlock")
        end
        local pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shieldShader, Pipelines.Additive))
        local b = bubbleOf(body, ship)
        local hx, hy, hz = b.hx, b.hy, b.hz
        local eye = require("Modules.Cameras.Managers.CameraManager"):getEye()
        local cx, cy, cz = b.x - eye.x, b.y - eye.y, b.z - eye.z
        local r, u, f = b.r, b.u, b.f
        -- The mesh's axes: right, up and back (+z is the tail), scaled to the bubble.
        local d = pass:alloc(DrawBlock)
        local m = d.mWorld
        m[0], m[1], m[2], m[3] = r.x * hx, r.y * hx, r.z * hx, 0
        m[4], m[5], m[6], m[7] = u.x * hy, u.y * hy, u.z * hy, 0
        m[8], m[9], m[10], m[11] = -f.x * hz, -f.y * hz, -f.z * hz, 0
        m[12], m[13], m[14], m[15] = cx, cy, cz, 1
        -- A bubble round the eye or close to it lights less of itself, and a hit's patch is dimmed by
        -- how much of the screen it covers, as a burst is (`ImpactGlare`): the eye's distance from
        -- the centre in the bubble's own radii (1 on its shell), and the size and distance on the
        -- near side of the patch a ship's gun lights. A heavier hit spreads its greater energy over a
        -- patch as much larger, so it is as bright and gives more light in all.
        local ex = (cx * r.x + cy * r.y + cz * r.z) / hx
        local ey = (cx * u.x + cy * u.y + cz * u.z) / hy
        local ez = (cx * f.x + cy * f.y + cz * f.z) / hz
        local patch = math.min(PATCH_M * METRE, math.max(hx, hy, hz) * PATCH_SHARE)
        local near = math.max(math.sqrt(cx * cx + cy * cy + cz * cz) - math.min(hx, hy, hz), patch)
        local user = d.drawUser
        local dim = ImpactGlare.bubbleDim(math.sqrt(ex * ex + ey * ey + ez * ez))
        user[0], user[1], user[2], user[3] = COLOR[1], COLOR[2], COLOR[3], dim * ImpactGlare.patchDim(patch, near)
        -- The centre, and the seconds (wrapped) its lattice flickers by.
        user[4], user[5], user[6], user[7] = cx, cy, cz, now % 1000
        for k = 1, MAX_HITS do
            local hit = hits[#hits - k + 1]
            local base = 4 + k * 4
            if broken and k == MAX_HITS then
                -- As long as its breaking is bright: thin panels all over the bubble, no burst, so only
                -- the eye's nearness to the bubble dims it, not how large it is on screen.
                local v = broken.dir
                local s = dim / math.max(math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z), 1e-6)
                user[base], user[base + 1], user[base + 2] = v.x * s, v.y * s, v.z * s
                user[base + 3] = 2 + (now - broken.at) / BREAK_S
            elseif hit then
                user[base], user[base + 1], user[base + 2], user[base + 3] = hit.dir.x, hit.dir.y, hit.dir.z,
                    ShieldSystem.ageOf(hit.at, now)
            else
                user[base], user[base + 1], user[base + 2], user[base + 3] = 0, 0, 1, 1
            end
            -- No hit in the last place: there it says how bright the whole bubble shows.
            if k == MAX_HITS and user[base + 3] == 1 then user[base + 3] = 1 + DRAW_GLOW * glow end
        end
        -- Its size in metres: its lattice's cells and its hits are as large on any bubble.
        user[24], user[25], user[26], user[27] = hx, hy, hz, METRE
        pass:drawMesh(math.max(hx, hy, hz) > LARGE_BUBBLE and largeSphereMesh or sphereMesh)
    end
end

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system then return end
    local now = Engine:getTime()
    for id, hits in pairs(system.hits) do
        drawBubble(id, hits, system.drawn[id] and system.drawn[id].glow or 0, now)
    end
    for id, drawn in pairs(system.drawn) do
        if drawn.glow > 0 and not system.hits[id] then drawBubble(id, NO_HITS, drawn.glow, now) end
    end
end

function ShieldSystem:registerVars()
    ---@type table<integer, table[]> Entity id -> its recent hits {dir (mesh axes, in the bubble's half
    ---extents, as long as the hit is strong), at}, and as `broken` the one that broke it
    self.hits = {}
    ---@type table<integer, number> Entity id -> when its shield last took damage, or it with its shield down
    ---(`time`)
    self.lastHitAt = {}
    ---@type table<integer, number> Entity id -> when its shield last recharged (`time`), while it does
    self.recharging = {}
    ---@type table<integer, { ship: Entity, share: number, glow: number }> Ship id -> its bubble as its travel
    ---drive draws it in: how far (0 wide .. 1 on the hull), and how bright it shows (0..1)
    self.drawn = {}
    -- Simulated seconds, advanced at PreSim: the recharge delay runs with the game's time, so it
    -- stretches with time acceleration as the recharge does, and stops while the game is paused.
    self.time = 0
    system = self
end

function ShieldSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    JumpEvents:subscribe(function(kind, ship, _, _, virtual)
        local on = kind == JumpEvents.Spool or kind == JumpEvents.Depart or kind == JumpEvents.Resume
        if not virtual and on and not self.drawn[ship.id] then
            self.drawn[ship.id] = { ship = ship, share = 0, glow = 0 }
        end
    end)
end

---A ship's shield took damage, or the ship did with its shield down: its recharge waits
---`RECHARGE_DELAY_S` of simulated time. Called where the damage is applied, whatever the shot looks like.
---@param targetId integer|nil
function ShieldSystem:struck(targetId)
    if targetId then self.lastHitAt[targetId] = self.time end
end

---Whether `entity` has a shield and it is up.
---@param entity Entity
---@return boolean
function ShieldSystem:raised(entity)
    local defense = entity:get(Constructs.Defense)
    return defense ~= nil and defense:getCurrentShield() > 0
end

---How far from its bubble's centre a ship's shield bubble reaches along `direction` (world, any
---length), and that centre; nil without a body.
---@param entity Entity
---@param direction Vec3f
---@return number|nil reach, Position|nil centre
function ShieldSystem:bubbleReach(entity, direction)
    local rbc = entity and entity:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return nil end
    local b = bubbleOf(body, entity)
    local l = math.sqrt(direction.x * direction.x + direction.y * direction.y + direction.z * direction.z)
    if l <= 0 then return nil end
    local dx, dy, dz = direction.x / l, direction.y / l, direction.z / l
    local x = (dx * b.r.x + dy * b.r.y + dz * b.r.z) / b.hx
    local y = (dx * b.u.x + dy * b.u.y + dz * b.u.z) / b.hy
    local z = (dx * b.f.x + dy * b.f.y + dz * b.f.z) / b.hz
    return 1 / math.sqrt(x * x + y * y + z * z), Position(b.x, b.y, b.z)
end

---Where the way out from a ship's middle through `position` leaves its shield bubble: where something
---that reached the ship on that side met it. Nil without a body.
---@param entity Entity
---@param position Position|Vec3f World
---@return Position|nil
function ShieldSystem:shellAt(entity, position)
    local _, c = self:bubbleReach(entity, Vec3f(0, 1, 0))
    if not c then return nil end
    local way = Vec3f(position.x - c.x, position.y - c.y, position.z - c.z)
    local reach, length = self:bubbleReach(entity, way), way:length()
    if not reach or length <= 0 then return nil end
    local k = reach / length
    return (Position(c.x + way.x * k, c.y + way.y * k, c.z + way.z * k))
end

---A shot struck a ship's shield at `position`: its bubble shows the hit (the recharge is held off by
---`struck`, where the damage is applied).
---@param targetId integer|nil
---@param position Position|Vec3f|nil World
---@param damage number|nil The hit's (a ship's gun's when nil)
---@param size number|nil Its patch's size against that of its damage: its gun's (`GunSize.hit`; default 1)
function ShieldSystem:hit(targetId, position, damage, size)
    if not targetId then return end
    local now = Engine:getTime()
    local ship = Registry:getEntityById(targetId)
    local rbc = ship and ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body or not position then return end
    -- Where it struck from the bubble's centre, along the bubble's axes (the mesh's: right, up, back)
    -- in its half extents: the point of the unit sphere the bubble is stretched from, which the
    -- shader stretches back onto the shell. Measured from the hull's origin or in plain axes, a hit
    -- on a long bubble's flank showed toward its nose or tail.
    local b = bubbleOf(body, ship)
    local dx, dy, dz = position.x - b.x, position.y - b.y, position.z - b.z
    local r, u, f = b.r, b.u, b.f
    local dir = Vec3f((dx * r.x + dy * r.y + dz * r.z) / b.hx, (dx * u.x + dy * u.y + dz * u.z) / b.hy,
        -(dx * f.x + dy * f.y + dz * f.z) / b.hz)
    local force = math.sqrt(math.max(damage or FORCE_DAMAGE, 0) / FORCE_DAMAGE)
    force = math.max(FORCE_MIN, math.min(FORCE_MAX, force)) * (size or 1)
    local l = math.max(math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z), 1e-6)
    dir = Vec3f(dir.x / l * force, dir.y / l * force, dir.z / l * force)
    local hits = self.hits[targetId] or {}
    hits[#hits + 1] = { dir = dir, at = now }
    local defense = ship:get(Constructs.Defense)
    if defense and defense:getCurrentShield() <= 0 then
        hits.broken = { dir = dir, at = now }
        CombatEvents:shieldBroken(targetId, position)
    end
    while #hits > MAX_HITS do table.remove(hits, 1) end
    self.hits[targetId] = hits
end

---Whether a ship's shield stands between it and a shot fired from `origin`: its shield is up and the
---shot came from outside its bubble (`surface` is where it stops it).
---@param targetId integer|nil
---@param origin Position|Vec3f|nil Where the shot was fired from; outside when nil
---@return boolean
function ShieldSystem:guards(targetId, origin)
    local ship = targetId and Registry:getEntityById(targetId)
    local defense = ship and ship:get(Constructs.Defense)
    if not defense or defense:getCurrentShield() <= 0 then return false end
    local rbc = ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return false end
    if not origin then return true end
    local b = bubbleOf(body, ship)
    local dx, dy, dz = origin.x - b.x, origin.y - b.y, origin.z - b.z
    local x = (dx * b.r.x + dy * b.r.y + dz * b.r.z) / b.hx
    local y = (dx * b.u.x + dy * b.u.y + dz * b.u.z) / b.hy
    local z = (dx * b.f.x + dy * b.f.y + dz * b.f.z) / b.hz
    return x * x + y * y + z * z >= 1
end

---Where a shot along the line from `from` through `to` meets a ship's shield bubble (entering it),
---or nil when the ship has no shield up, the line misses the bubble, or the shot was fired from inside
---it (`origin`): a shield stops what comes in, not what leaves (its own ship's fire, or a ship's that
---came inside). Shots stop there: a beam ends on the bubble, a bolt bursts on it, and only there does
---the shield take their damage.
---@param targetId integer|nil
---@param from Position|Vec3f
---@param to Position|Vec3f
---@return Position|nil
---@param origin Position|Vec3f|nil Where the shot was fired from
function ShieldSystem:surface(targetId, from, to, origin)
    if not targetId or not from or not to then return nil end
    local ship = Registry:getEntityById(targetId)
    local defense = ship and ship:get(Constructs.Defense)
    if not defense or defense:getCurrentShield() <= 0 then return nil end
    local rbc = ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return nil end
    local b = bubbleOf(body, ship)
    if origin then
        local sx, sy, sz = toUnit(b, origin)
        if sx * sx + sy * sy + sz * sz < 1 then return nil end
    end
    local ox, oy, oz = toUnit(b, from)
    local tx, ty, tz = toUnit(b, to)
    local dx, dy, dz = tx - ox, ty - oy, tz - oz
    local a = dx * dx + dy * dy + dz * dz
    if a < 1e-18 then return nil end
    local bq = 2 * (ox * dx + oy * dy + oz * dz)
    local cq = ox * ox + oy * oy + oz * oz - 1
    local disc = bq * bq - 4 * a * cq
    if disc < 0 then return nil end
    -- The entry: the nearer root, behind `from` too when the shot started inside it this step.
    local t = (-bq - math.sqrt(disc)) / (2 * a)
    if t > 1 then return nil end
    local ux, uy, uz = (ox + dx * t) * b.hx, (oy + dy * t) * b.hy, (oz + dz * t) * b.hz
    return (Position(b.x + b.r.x * ux + b.u.x * uy - b.f.x * uz, b.y + b.r.y * ux + b.u.y * uy - b.f.y * uz,
        b.z + b.r.z * ux + b.u.z * uy - b.f.z * uz))
end

---Moves the bubbles of the ships whose travel drive charges or runs in toward their hulls, and lets the others
---out again.
---@param dt number
function ShieldSystem:drawIn(dt)
    for id, drawn in pairs(self.drawn) do
        local drive = Registry:hasEntity(drawn.ship) and drawn.ship:get(Constructs.TravelDrive)
        local state = drive and drive:getState()
        local charging = state == "charging"
        local share = state == "active" and 1 or charging and Math.SmoothStep3(Math.Clamp01(drive:getChargeProgress())) or 0
        local glow = charging and self:raised(drawn.ship) and 1 or 0
        local step, fade = dt * DRAW_RATE, dt * GLOW_RATE
        drawn.share = drawn.share + math.max(-step, math.min(step, share - drawn.share))
        drawn.glow = drawn.glow + math.max(-fade, math.min(fade, glow - drawn.glow))
        if not drive or not (charging or state == "active") and drawn.share <= 0 and drawn.glow <= 0 then
            self.drawn[id] = nil
        end
    end
end

---Recharges the shields that have rested long enough, and tells each one's ship that it does, and once when it
---no longer does (`ShipPower`).
---@param dt number
function ShieldSystem:recharge(dt)
    local defenses, count, sparse = Registry:arraysOf(Constructs.Defense)
    for i = 1, count do
        local defense = defenses[i]
        -- (Most shields are full: only what is left of the others is looked at.)
        if defense:getCurrentShield() < defense:getMaxShield() then
            local id = defense.entityId
            if self.time - (self.lastHitAt[id] or -math.huge) >= RECHARGE_DELAY_S then
                defense:update(dt)
                self.recharging[id] = self.time
                ShipPower.report(Registry:handleOf(id), "shield-generator", 1)
            end
        end
    end
    -- Those that recharge no longer; ships that are gone leave nothing behind.
    for id, at in pairs(self.recharging) do
        if at ~= self.time then
            self.recharging[id] = nil
            if sparse[id] then ShipPower.report(Registry:handleOf(id), "shield-generator", 0) end
        end
    end
end

---Recharges the shields, and forgets hits that have faded.
---@param data EventData
function ShieldSystem:onPreSim(data)
    local dt = data:deltaTime()
    if dt <= 0 then return end
    self.time = self.time + dt
    self:drawIn(dt)
    self:recharge(dt)
    -- A delay that has run out is forgotten, so ships that are gone leave nothing behind.
    for id, at in pairs(self.lastHitAt) do
        if self.time - at >= RECHARGE_DELAY_S then self.lastHitAt[id] = nil end
    end
    local now = Engine:getTime()
    for id, hits in pairs(self.hits) do
        local broken = hits.broken and now - hits.broken.at < BREAK_S
        if not broken and now - hits[#hits].at >= HIT_S then self.hits[id] = nil end
    end
end

---Destroys the render entity that draws the bubbles (the system the ships were in ended; the next frame's draw makes
---it again).
function ShieldSystem:clearDrawer()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

---Keeps the render entity that draws the bubbles.
function ShieldSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.drawer = Entity.Create("ShieldBubbles", Rendering.Render(render, { BlendMode.Additive }))
end

return ShieldSystem()
