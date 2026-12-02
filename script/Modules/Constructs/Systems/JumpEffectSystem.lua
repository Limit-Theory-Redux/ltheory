local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---The travel drive seen from outside, for every ship (Config.render.travelFx): while a drive spools
---up its engines flare (and, at `charge.glow`, a glow gathers round it); the jump out leaves the
---wake it shot away along hanging; under way a warp streak trails it, as long as its speed; the
---arrival is the streak collapsing in behind it. (The ship's own glowing gas is TravelSheathSystem's.)
---It listens to `JumpEvents`, so a virtual ship's jumps show too (as points of light, far away as
---they are). An effect of the ship the eye is right by fades out: the player's
---view has its own overlay there.
---
---Cheap at any number of ships: nothing is done per ship but for those spooling up or under way
---(kept in sets from the events, never found by a walk of all ships), the moments become
---short-lived records in a fixed pool (the oldest give way), and one render entity draws them in the
---additive pass, the nearest `maxDraws` of them, each as a quad; one too small to see or beyond
---`maxDistance` is skipped before anything else.
---@class JumpEffectSystem
---@overload fun(self: JumpEffectSystem): JumpEffectSystem class internal
---@overload fun(): JumpEffectSystem class external
local JumpEffectSystem = Class("JumpEffectSystem", function(self)
    self:registerVars()
    self:registerEvents()
end)

-- The shader's shapes (effect/jumpfx_draw.glsl).
local Shape = { Charge = 0, Streak = 2, Flare = 4 }
JumpEffectSystem.Shape = Shape

function JumpEffectSystem:registerVars()
    ---@type table<integer, Entity> Ship id -> ship, the ships whose drive is spooling up
    self.charging = {}
    ---@type table<integer, Entity> Ship id -> ship, the flown ships whose drive is on
    self.travelling = {}
    ---@type table[] The moments' effects: a fixed pool, `live` of them in use at the front
    self.effects = {}
    self.live = 0
    self.seed = 0
    -- Scratch for the draw: the effects in reach this frame and their distances.
    self.visible, self.distances = {}, {}
end

function JumpEffectSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    JumpEvents:subscribe(function(kind, ship, pos, dir, virtual)
        self:onJump(kind, ship, pos, dir, virtual)
    end)
end

---The radius the effects of `ship` are sized by.
---@param ship Entity
---@param virtual boolean
---@return number
local function radiusOf(ship, virtual)
    local rb = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    local radius = rb and rb:getRadius()
    if radius and radius > 0 then return radius end
    return Config.render.travelFx.virtualRadius
end

---A new effect from the pool (the oldest gives way when it is full).
---@return table
function JumpEffectSystem:spawn(shape, pos, dx, dy, dz, size, length, life, color)
    local cfg = Config.render.travelFx
    local effects = self.effects
    local e
    if self.live < cfg.maxEffects then
        self.live = self.live + 1
        e = effects[self.live]
        if not e then e = {} effects[self.live] = e end
    else
        -- Full: the oldest.
        local oldest, at = -1, 1
        for i = 1, self.live do
            if effects[i].age / effects[i].life > oldest then oldest, at = effects[i].age / effects[i].life, i end
        end
        e = effects[at]
    end
    self.seed = (self.seed + 1) % 977
    e.shape, e.x, e.y, e.z = shape, pos.x, pos.y, pos.z
    e.dx, e.dy, e.dz = dx, dy, dz
    e.size, e.length, e.life, e.age = size, length or 0, life, 0
    e.color, e.seed = color, self.seed * 0.618
    e.ship, e.strength = nil, 1
    return e
end

---@param kind JumpEventKind
---@param ship Entity
---@param pos Position
---@param dir Vec3f
---@param virtual boolean
function JumpEffectSystem:onJump(kind, ship, pos, dir, virtual)
    local cfg = Config.render.travelFx
    if kind == JumpEvents.Spool then
        self.charging[ship.id] = ship
        return
    end
    self.charging[ship.id] = nil
    if kind == JumpEvents.Abort then return end
    local r = radiusOf(ship, virtual)
    local dx, dy, dz = dir.x, dir.y, dir.z
    if kind == JumpEvents.Depart then
        local c = cfg.depart
        -- The wake: the line it shot away along, left hanging where it was, brightest far out.
        local half = 0.5 * c.wakeLength * r
        local at = Position(pos.x + dx * half, pos.y + dy * half, pos.z + dz * half)
        local wake = self:spawn(Shape.Streak, at, dx, dy, dz, c.wakeWidth * r, half, c.wakeLife, cfg.color)
        wake.strength = c.wakeStrength
        if not virtual then wake.ship = ship end
        if not virtual then self.travelling[ship.id] = ship end
    elseif kind == JumpEvents.Arrive then
        local c = cfg.arrive
        local trail = self.trails and self.trails[ship.id]
        self.travelling[ship.id] = nil
        if self.trails then self.trails[ship.id] = nil end
        -- The streak behind it, along the way it came, its bright end at the ship: as long as the
        -- trailing streak was, collapsing in.
        local half = trail or 0.5 * c.streakLength * r
        local at = Position(pos.x - dx * half, pos.y - dy * half, pos.z - dz * half)
        local streak = self:spawn(Shape.Streak, at, dx, dy, dz, c.streakWidth * r, half, c.streakLife, cfg.arriveColor)
        streak.strength = c.streakStrength
        if not virtual then streak.ship = ship end
    end
end

---Ages the effects and lets the spent ones go (the last live one takes a spent one's place).
---@param dt number
function JumpEffectSystem:age(dt)
    local effects, i = self.effects, 1
    while i <= self.live do
        local e = effects[i]
        e.age = e.age + dt
        if e.age >= e.life then
            effects[i], effects[self.live] = effects[self.live], e
            self.live = self.live - 1
        else
            i = i + 1
        end
    end
end

---@param e EventData
function JumpEffectSystem:onPreRender(e)
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        -- A new scene's registry starts without it, and without the ships spooling up.
        self.drawer = Entity.Create("JumpEffects", Rendering.Render(function(_, blendMode) self:render(blendMode) end))
        self.charging, self.travelling, self.trails, self.live = {}, {}, {}, 0
    end
    if not GameState.paused then self:age(e:deltaTime()) end
end

local fxMesh, fxShader, DrawBlock

-- An effect of a ship the eye is right by (the player's own, in third person) fades out from `far`
-- to `near` of its size from the eye: from there the player's view has its own overlay
-- (SpeedFeelSystem), and the quad would fill the screen.
local NEAR, FAR = 1.0, 2.5

---@return number 0..1
local function nearFade(distance, size)
    local t = (distance / math.max(size, 1e-9) - NEAR) / (FAR - NEAR)
    if t <= 0 then return 0 end
    if t >= 1 then return 1 end
    return t * t * (3 - 2 * t)
end

-- The eye is inside a ship's hull within this many of its radii from its centre.
local INSIDE_RADII = 1.5

---Whether the eye is inside `ship` (looking out of its cockpit).
---@param ship Entity|nil
---@param eye Position
---@return boolean
local function insideShip(ship, eye)
    local rbc = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    if not rbc then return false end
    local p = rbc:getRigidBody():getPos()
    local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
    local reach = INSIDE_RADII * rbc:getRadius()
    return dx * dx + dy * dy + dz * dz < reach * reach
end

---One quad: `shape` at camera-relative (x, y, z), its z axis along (ax, ay, az).
local function draw(pass, shape, x, y, z, ax, ay, az, sizeX, sizeY, progress, strength, color, seed, now)
    local d = pass:alloc(DrawBlock)
    local m = d.mWorld
    -- Only the translation and the z axis are read (vertex/billboard/jumpfx_draw.glsl).
    m[0], m[1], m[2], m[3] = 1, 0, 0, 0
    m[4], m[5], m[6], m[7] = 0, 1, 0, 0
    m[8], m[9], m[10], m[11] = ax, ay, az, 0
    m[12], m[13], m[14], m[15] = x, y, z, 1
    local user = d.drawUser
    user[0], user[1], user[2], user[3] = color[1], color[2], color[3], shape
    user[4], user[5], user[6], user[7] = sizeX, sizeY, progress, strength
    user[8], user[9] = now, seed
    pass:drawMesh(fxMesh)
end

---Draws the ships spooling up and the moments' effects, nearest first, in the additive pass.
---@param blendMode BlendMode
function JumpEffectSystem:render(blendMode)
    if blendMode ~= BlendMode.Additive then return end
    if self.live == 0 and not next(self.charging) and not next(self.travelling) then return end
    if not fxMesh then
        fxMesh = Primitive.Billboard(-1, -1, 1, 1)
        fxShader = Cache.Shader("billboard/jumpfx_draw", "effect/jumpfx_draw")
        DrawBlock = fxShader:blockType("DrawBlock")
    end
    local cfg = Config.render.travelFx
    local eye = CameraManager:getEye()
    local now = Engine:getTime() % 1000
    local minAngle, maxDistance = cfg.minAngularSize, cfg.maxDistance
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(fxShader, Pipelines.Additive))

    -- The ships spooling up: few at a time, read from their drives.
    for id, ship in pairs(self.charging) do
        local drive = Registry:hasEntity(ship) and ship:get(Constructs.TravelDrive)
        local rbc = drive and drive:getState() == "charging" and ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        if not body then
            self.charging[id] = nil
        else
            local p = body:getPos()
            local x, y, z = p.x - eye.x, p.y - eye.y, p.z - eye.z
            local distance = math.sqrt(x * x + y * y + z * z)
            local r = rbc:getRadius()
            if distance < maxDistance and r / math.max(distance, 1e-9) > 0.1 * minAngle then
                local k = math.max(0, math.min(1, drive:getChargeProgress()))
                local fwd = body:getRot():getForward()
                local c = cfg.charge
                local size = math.max(c.size * r, distance * minAngle)
                local fade = nearFade(distance, size)
                if fade > 0 then
                    if c.glow > 0 then
                        draw(pass, Shape.Charge, x, y, z, fwd.x, fwd.y, fwd.z, size, size, k, c.glow * c.strength * fade, cfg.color, id % 97, now)
                    end
                    -- The engines flaring, behind the ship.
                    local bx, by, bz = x - fwd.x * r, y - fwd.y * r, z - fwd.z * r
                    local flare = math.max(c.flare * r, distance * minAngle)
                    draw(pass, Shape.Flare, bx, by, bz, fwd.x, fwd.y, fwd.z, flare, flare, k, c.strength * fade, cfg.color, id % 89, now)
                end
            end
        end
    end

    -- The ships under way: a streak trailing each, as long as its speed.
    local tc = cfg.travel
    self.trails = self.trails or {}
    for id, ship in pairs(self.travelling) do
        local drive = Registry:hasEntity(ship) and ship:get(Constructs.TravelDrive)
        local rbc = drive and drive:getState() == "active" and ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        if not body then
            self.travelling[id], self.trails[id] = nil, nil
        else
            local p, v = body:getPos(), body:getVelocity()
            local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
            local r = rbc:getRadius()
            local half = 0.5 * math.min(speed * tc.streakTimeS, tc.maxLength * r)
            self.trails[id] = half
            if speed > 1e-6 and half > r then
                local ax, ay, az = v.x / speed, v.y / speed, v.z / speed
                local x, y, z = p.x - ax * half - eye.x, p.y - ay * half - eye.y, p.z - az * half - eye.z
                local distance = math.sqrt(x * x + y * y + z * z)
                -- The ship's own distance: a streak trailing the eye's own ship is the overlay's.
                local sx, sy, sz = p.x - eye.x, p.y - eye.y, p.z - eye.z
                local fade = nearFade(math.sqrt(sx * sx + sy * sy + sz * sz), 6 * r)
                if fade > 0 and distance < maxDistance + half and half / math.max(distance, 1e-9) > minAngle then
                    local strength = tc.strength * (0.5 + 0.5 * math.min(1, drive:getCurrentMult() / tc.fullMult)) * fade
                    local width = math.max(tc.width * r, distance * tc.minWidth)
                    draw(pass, Shape.Streak, x, y, z, ax, ay, az, width, half, 0, strength, cfg.color, id % 83, now)
                end
            end
        end
    end

    -- The moments' effects within reach, nearest first.
    local visible, distances, n = self.visible, self.distances, 0
    for i = 1, self.live do
        local e = self.effects[i]
        local x, y, z = e.x - eye.x, e.y - eye.y, e.z - eye.z
        local distance = math.sqrt(x * x + y * y + z * z)
        local reach = math.max(e.size, e.length)
        if distance < maxDistance and reach / math.max(distance, 1e-9) > 0.1 * minAngle then
            n = n + 1
            visible[n], distances[e] = e, distance
        end
    end
    for i = n + 1, #visible do visible[i] = nil end
    if n > cfg.maxDraws then
        table.sort(visible, function(a, b) return distances[a] < distances[b] end)
        n = cfg.maxDraws
    end
    for i = 1, n do
        local e = visible[i]
        local distance = distances[e]
        local progress = e.age / e.life
        local x, y, z = e.x - eye.x, e.y - eye.y, e.z - eye.z
        -- The moments are streaks. Far away a streak is a line: as wide as a point of light, as long
        -- as it is. A ship's own streak is not drawn from inside it (its cockpit): it would be a
        -- line through the view.
        if not insideShip(e.ship, eye) then
            local width = math.max(e.size, distance * cfg.travel.minWidth)
            draw(pass, e.shape, x, y, z, e.dx, e.dy, e.dz, width, e.length, progress, e.strength, e.color, e.seed, now)
        end
    end
    for i = 1, #visible do distances[visible[i]] = nil end
end

return JumpEffectSystem()
