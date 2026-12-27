local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local JumpEvents = require("Shared.Helpers.JumpEvents")

---The travel drive seen from far off, for every ship (Config.render.travelFx): while a drive spools
---up its engines glow; the jump out is a line of light the way it shot off, the arrival one shrinking
---in behind it. Both give way to the ship's own glowing gas (TravelSheathSystem) where the ship is near
---enough to show it.
---It listens to `JumpEvents`, so a virtual ship's jumps show too (as points of light, far away as
---they are). An effect of the ship the eye is right by fades out: the player's
---view has its own overlay there.
---
---Cheap at any number of ships: nothing is done per ship but for those spooling up or under way
---(kept in a set from the events, never found by a walk of all ships), the moments become
---short-lived records in a fixed pool (the oldest give way), and one render entity draws them in the
---additive pass, the nearest `maxDraws` of them, each as a quad; one too small to see or beyond
---`maxDistance` is skipped before anything else.
---@class JumpEffectSystem
---@overload fun(self: JumpEffectSystem): JumpEffectSystem class internal
---@overload fun(): JumpEffectSystem class external
local JumpEffectSystem = Class("JumpEffectSystem", function(self)
    -- The jump's moments draw in a jump's lane too (`GameState.lane`).
    self.runsInLane = true
    self:registerVars()
    self:registerEvents()
end)

-- The shader's shapes (effect/jumpfx_draw.glsl).
local Shape = { Streak = 2, Flare = 4 }

function JumpEffectSystem:registerVars()
    ---@type table<integer, Entity> Ship id -> ship, the ships whose drive is spooling up
    self.charging = {}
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
    e.strength = 1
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
        wake.radius, wake.shipX, wake.shipY, wake.shipZ = r, pos.x, pos.y, pos.z
    elseif kind == JumpEvents.Arrive then
        local c = cfg.arrive
        -- The streak behind it, along the way it came, its bright end at the ship, collapsing in.
        local half = 0.5 * c.streakLength * r
        local at = Position(pos.x - dx * half, pos.y - dy * half, pos.z - dz * half)
        local streak = self:spawn(Shape.Streak, at, dx, dy, dz, c.streakWidth * r, half, c.streakLife, cfg.arriveColor)
        streak.strength = c.streakStrength
        streak.radius, streak.shipX, streak.shipY, streak.shipZ = r, pos.x, pos.y, pos.z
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

---Destroys the render entity that draws the jump effects, and forgets the effects under way: the game ended (the next draw
---makes it again).
function JumpEffectSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
    self.charging, self.live = {}, 0
end

---@param e EventData
function JumpEffectSystem:onPreRender(e)
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        -- A new scene's registry starts without it, and without the ships spooling up.
        self.drawer = Entity.Create("JumpEffects",
            Rendering.Render(function(_, blendMode) self:render(blendMode) end, { BlendMode.Additive }))
        self.charging, self.live = {}, 0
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

-- A streak shows whole where its ship's radius is under the first share of its distance, and not at all over the
-- second: there the ship's gas is the moment.
local STREAK_FAR, STREAK_NEAR = 0.006, 0.016

---How much of a streak shows (0..1), by how large its ship looked where it jumped or arrived.
---@param e table the effect
---@param eye Position
---@return number
local function farFade(e, eye)
    local dx, dy, dz = e.shipX - eye.x, e.shipY - eye.y, e.shipZ - eye.z
    local share = e.radius / math.max(math.sqrt(dx * dx + dy * dy + dz * dz), 1e-9)
    local t = math.max(0, math.min(1, (STREAK_NEAR - share) / (STREAK_NEAR - STREAK_FAR)))
    return t * t * (3 - 2 * t)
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

-- (apart from `render`, which its closure would keep from being compiled)
local function sortNearest(visible, distances)
    table.sort(visible, function(a, b) return distances[a] < distances[b] end)
end

---Draws the ships spooling up and the moments' effects, nearest first, in the additive pass.
---@param blendMode BlendMode
function JumpEffectSystem:render(blendMode)
    if blendMode ~= BlendMode.Additive then return end
    if self.live == 0 and not next(self.charging) then return end
    if not CameraManager:getActiveCameraEntity() then return end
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
                    -- The engines flaring, behind the ship.
                    local bx, by, bz = x - fwd.x * r, y - fwd.y * r, z - fwd.z * r
                    local flare = math.max(c.flare * r, distance * minAngle)
                    draw(pass, Shape.Flare, bx, by, bz, fwd.x, fwd.y, fwd.z, flare, flare, k, c.strength * fade, cfg.color, id % 89, now)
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
        sortNearest(visible, distances)
        n = cfg.maxDraws
    end
    for i = 1, n do
        local e = visible[i]
        local distance = distances[e]
        local progress = e.age / e.life
        local x, y, z = e.x - eye.x, e.y - eye.y, e.z - eye.z
        -- The moments are streaks. Far away a streak is a line: as wide as a point of light, as long
        -- as it is.
        local shows = farFade(e, eye)
        if shows > 0 then
            local width = math.max(e.size, distance * cfg.minWidth)
            draw(pass, e.shape, x, y, z, e.dx, e.dy, e.dz, width, e.length, progress, e.strength * shows, e.color,
                e.seed, now)
        end
    end
    for i = 1, #visible do distances[visible[i]] = nil end
end

return JumpEffectSystem()
