local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ImpactGlare = require("Shared.Helpers.ImpactGlare")

---Shields: a ship's shield (`DefenseComponent`) recharges at its rate once it has gone
---`RECHARGE_DELAY_S` without a hit, and a hit the shield takes lights a bubble stretched round the
---hull: a faint rim, a hot spot where it struck and a wave running out from it through the shell's
---cells, fading a moment after. The hit that takes the last of it breaks the bubble: it lights up whole
---and fails, panel after panel, from there to its far side.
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
local COLOR = { 0.35, 0.8, 1.6 }
-- The patch a hit lights round it: its radius in metres, at most a share of the bubble
-- (`shield_draw.glsl`'s PATCH_M and PATCH_SHARE).
local PATCH_M, PATCH_SHARE = 28, 0.45
-- A metre, and the bubble past which its sphere is drawn finer (a station's: round at its size).
local METRE = ScaleConfig:toGameUnits(1, "starSystem")
local LARGE_BUBBLE = ScaleConfig:toGameUnits(150, "starSystem")

local sphereMesh, largeSphereMesh, shieldShader, DrawBlock
local system -- the instance, for the render callback

---A hull's shield bubble in the body's own axes (right, up, back): its middle and half extents, round
---the hull's box.
---@param body RigidBody
---@param hull Entity The hull's entity (a station's bubble fits it closer)
---@return Vec3f middle, number hx, number hy, number hz
local function localBubble(body, hull)
    local box = Box3f()
    body:getBoundingBoxLocal(box)
    local station = hull:get(Constructs.SpaceStation) ~= nil
    local across, along = station and STATION_ACROSS or BUBBLE_ACROSS, station and STATION_ALONG or BUBBLE_ALONG
    local hx = (box.upperx - box.lowerx) / 2 * across
    local hy = (box.uppery - box.lowery) / 2 * across
    local hz = (box.upperz - box.lowerz) / 2 * along
    return Vec3f((box.lowerx + box.upperx) / 2, (box.lowery + box.uppery) / 2, (box.lowerz + box.upperz) / 2), hx, hy, hz
end

---A hull's shield bubble: its centre (world), its axes (right, up, forward) and half extents along
---right, up and back.
---@param body RigidBody
---@param hull Entity
local function bubbleOf(body, hull)
    local local0, hx, hy, hz = localBubble(body, hull)
    local rot, pos = body:getRot(), body:getPos()
    local c = rot:mulV(local0)
    return { x = pos.x + c.x, y = pos.y + c.y, z = pos.z + c.z, r = rot:getRight(), u = rot:getUp(), f = rot:getForward(),
        hx = hx, hy = hy, hz = hz }
end

---How far through its glow a hit struck at `at` is, 0 to 1: an old one stays at 1, since the shader reads
---2 and more as the shield breaking.
---@param at number
---@param now number
---@return number
function ShieldSystem.ageOf(at, now) return math.min(1, (now - at) / HIT_S) end

-- A bubble nothing has struck.
local NO_HITS = {}

local function render(_, blendMode)
    if blendMode ~= BlendMode.Additive or not system then return end
    local now = Engine:getTime()
    local pass
    local shown = system.shown
    for id in pairs(shown) do shown[id] = nil end
    for id in pairs(system.hits) do shown[id] = true end
    for id in pairs(system.swept) do shown[id] = true end
    for id in pairs(shown) do
        local hits, swept = system.hits[id] or NO_HITS, system.swept[id]
        local ship = Registry:getEntityById(id)
        local rbc = ship and ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local last = hits[#hits]
        local broken = hits.broken and now - hits.broken.at < BREAK_S and hits.broken
        if body and (swept or last and (broken or now - last.at < HIT_S)) then
            if not sphereMesh then
                sphereMesh = Primitive.IcoSphere(4, 1)
                largeSphereMesh = Primitive.IcoSphere(5, 1)
                shieldShader = Cache.Shader("wvp", "effect/shield_draw")
                DrawBlock = shieldShader:blockType("DrawBlock")
            end
            pass = pass or Renderer:currentPass()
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
            user[0], user[1], user[2], user[3] = COLOR[1], COLOR[2], COLOR[3], dim * ImpactGlare.burstDim(patch, near)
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
                elseif swept and k == MAX_HITS then
                    -- The gas a drive runs into: how strongly it strikes, in the oldest hit's place.
                    user[base], user[base + 1], user[base + 2], user[base + 3] = swept * dim, 0, 0, 4
                elseif hit then
                    user[base], user[base + 1], user[base + 2], user[base + 3] = hit.dir.x, hit.dir.y, hit.dir.z,
                        ShieldSystem.ageOf(hit.at, now)
                else
                    user[base], user[base + 1], user[base + 2], user[base + 3] = 0, 0, 1, 1
                end
            end
            -- Its size in metres: its lattice's cells and its hits are as large on any bubble.
            user[24], user[25], user[26], user[27] = hx, hy, hz, METRE
            pass:drawMesh(math.max(hx, hy, hz) > LARGE_BUBBLE and largeSphereMesh or sphereMesh)
        end
    end
end

function ShieldSystem:registerVars()
    ---@type table<integer, table[]> Entity id -> its recent hits {dir (mesh axes, in the bubble's half
    ---extents, as long as the hit is strong), at}, and as `broken` the one that broke it
    self.hits = {}
    ---@type table<integer, number> Entity id -> how strongly the gas its travel drive runs into strikes its
    ---shield (0..1), for as long as it does (`setSwept`)
    self.swept = {}
    -- Scratch for the draw: the bubbles that show.
    self.shown = {}
    ---@type table<integer, number> Entity id -> when its shield last absorbed damage (`time`)
    self.lastHitAt = {}
    -- Simulated seconds, advanced at PreSim: the recharge delay runs with the game's time, so it
    -- stretches with time acceleration as the recharge does, and stops while the game is paused.
    self.time = 0
    system = self
end

function ShieldSystem:registerEvents()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---A ship's shield absorbed damage: its recharge waits `RECHARGE_DELAY_S` of simulated time. Called
---where the damage is applied, whatever the shot looks like.
---@param targetId integer|nil
function ShieldSystem:absorbed(targetId)
    if targetId then self.lastHitAt[targetId] = self.time end
end

---Whether `entity` has a shield and it is up.
---@param entity Entity
---@return boolean
function ShieldSystem:raised(entity)
    local defense = entity:get(Constructs.Defense)
    return defense ~= nil and defense:getCurrentShield() > 0
end

---The shield bubble round `entity`'s hull (up or not) in its body's own axes (right, up, back): its
---middle and half extents (game units); nil without a body.
---@param entity Entity
---@return Vec3f|nil middle, number|nil hx, number|nil hy, number|nil hz
function ShieldSystem:bubble(entity)
    local rbc = entity:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return nil end
    return localBubble(body, entity)
end

---How strongly the gas swept up by a travel drive strikes its ship's shield, which glows with it from
---the bow back: 0..1, until told otherwise; nil or 0 for none.
---@param id integer
---@param strength number|nil
function ShieldSystem:setSwept(id, strength)
    self.swept[id] = strength and strength > 0 and strength or nil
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

---A shot struck a ship's shield at `position`: its bubble shows the hit (the recharge is held off by
---`absorbed`, where the damage is applied).
---@param targetId integer|nil
---@param position Position|Vec3f|nil World
---@param damage number|nil The hit's (a ship's gun's when nil)
function ShieldSystem:hit(targetId, position, damage)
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
    local force = math.max(FORCE_MIN, math.min(FORCE_MAX, math.sqrt(math.max(damage or FORCE_DAMAGE, 0) / FORCE_DAMAGE)))
    local l = math.max(math.sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z), 1e-6)
    dir = Vec3f(dir.x / l * force, dir.y / l * force, dir.z / l * force)
    local hits = self.hits[targetId] or {}
    hits[#hits + 1] = { dir = dir, at = now }
    local defense = ship:get(Constructs.Defense)
    if defense and defense:getCurrentShield() <= 0 then hits.broken = { dir = dir, at = now } end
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
    -- Into the bubble's frame, scaled so the bubble is the unit sphere.
    local function toUnit(p)
        local dx, dy, dz = p.x - b.x, p.y - b.y, p.z - b.z
        return (dx * b.r.x + dy * b.r.y + dz * b.r.z) / b.hx, (dx * b.u.x + dy * b.u.y + dz * b.u.z) / b.hy,
            -(dx * b.f.x + dy * b.f.y + dz * b.f.z) / b.hz
    end
    if origin then
        local sx, sy, sz = toUnit(origin)
        if sx * sx + sy * sy + sz * sz < 1 then return nil end
    end
    local ox, oy, oz = toUnit(from)
    local tx, ty, tz = toUnit(to)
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
    return Position(b.x + b.r.x * ux + b.u.x * uy - b.f.x * uz, b.y + b.r.y * ux + b.u.y * uy - b.f.y * uz,
        b.z + b.r.z * ux + b.u.z * uy - b.f.z * uz)
end

---Recharges the shields that have rested long enough, and forgets hits that have faded.
---@param data EventData
function ShieldSystem:onPreSim(data)
    local dt = data:deltaTime()
    if dt <= 0 then return end
    self.time = self.time + dt
    for entity, defense in Registry:iterEntities(Constructs.Defense) do
        if defense:getMaxShield() > 0 and defense:getCurrentShield() < defense:getMaxShield()
            and self.time - (self.lastHitAt[entity.id] or -math.huge) >= RECHARGE_DELAY_S then
            defense:update(dt)
        end
    end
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

---Keeps the render entity that draws the bubbles.
function ShieldSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.drawer = Entity.Create("ShieldBubbles", Rendering.Render(render))
end

return ShieldSystem()
