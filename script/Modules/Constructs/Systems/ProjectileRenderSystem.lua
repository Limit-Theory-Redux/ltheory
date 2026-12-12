local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")

---Projectiles in flight, the smoke trails missiles leave and the weapons' muzzle flashes. One render
---entity draws them all: every live projectile (`ProjectileComponent`) a head (a camera-facing quad,
---res/shader/fragment/effect/projectile_head.glsl) and a streak behind it along its flight
---(effect/projectile_tail.glsl), both in its visual's style (`Enums.Weapon.ProjectileStyle`);
---guided shots also leave a smoke trail, kept here so it lingers after the shot is gone. Flashes
---(`addMuzzleFlash`) are a burst at the muzzle and a cone down the line of fire, following the
---mount for their short life.
---Sizes come from the visual (`headSize`, `tailWidth`), the streak's length from the shot's speed;
---anything smaller on screen than a few pixels is drawn at that size, so a shot stays visible far
---off, and nothing beyond `MAX_DISTANCE` is drawn.
---@class ProjectileRenderSystem
---@overload fun(self: ProjectileRenderSystem): ProjectileRenderSystem class internal
---@overload fun(): ProjectileRenderSystem class external
local ProjectileRenderSystem = Class("ProjectileRenderSystem", function(self)
    self.trails = {}   -- ProjectileComponent -> trail (see `recordTrail`)
    self.flashes = {}  -- live muzzle flashes
    self:registerEvents()
end)

local Style = Enums.Weapon.ProjectileStyle
local STYLE_SMOKE, STYLE_MUZZLE = 8, 9

-- A visual's `headSize` and `tailWidth` (authored for the legacy pulse sprites) to game units.
local SIZE_SCALE = 0.05
-- Seconds of flight each style's streak covers behind its head.
local STREAK_SECONDS = {
    [Style.Bolt] = 0.012, [Style.Plasma] = 0.018, [Style.Slug] = 0.035, [Style.Tracer] = 0.014,
    [Style.Ion] = 0.014, [Style.Wave] = 0.016, [Style.Missile] = 0, [Style.Torpedo] = 0,
}
-- A motor's flame behind a missile, in head sizes.
local FLAME_LENGTH = 7
-- Least sizes on screen, as a share of the distance (about 3 px and 1 px at 1080p).
local MIN_HEAD_ANGLE, MIN_TAIL_ANGLE = 0.0035, 0.0010
-- Beyond this (game units, 100 km) nothing is drawn.
local MAX_DISTANCE = 10
-- Smoke trails: a point every this many game units of flight, kept this many seconds, at most this
-- many points a trail; their half width grows from the missile's head size by `SMOKE_SPREAD`.
local TRAIL_SPACING, TRAIL_LIFE, TRAIL_POINTS = 0.004, 2.2, 48
local SMOKE_WIDTH, SMOKE_SPREAD = 0.45, 2.5
-- The smoke's noise cell, in game units (the billows keep their size along the whole trail).
local SMOKE_CELL = 0.0025

-- LTHEORY_PROJECTILE_DEBUG=1 logs, once a second, the projectiles drawn and the nearest one.
local DEBUG = os.getenv('LTHEORY_PROJECTILE_DEBUG') ~= nil

local quadMesh, axisMesh, headShader, tailShader, HeadBlock, TailBlock

local function ensureResources()
    if quadMesh then return end
    quadMesh = Primitive.Billboard(-1, -1, 1, 1)
    axisMesh = quadMesh
    headShader = Cache.Shader("billboard/quad_draw", "effect/projectile_head")
    tailShader = Cache.Shader("billboard/axis_draw", "effect/projectile_tail")
    HeadBlock = headShader:blockType("DrawBlock")
    TailBlock = tailShader:blockType("DrawBlock")
end

---The style of a shot's visual: its own, else its kind's.
---@param visual table
---@return integer
local function styleOf(visual)
    return visual.style or Style.Bolt
end

---Write an axis billboard's transform: centred half its length behind (dx, dy, dz) along the unit
---direction (bx, by, bz).
local function axisTransform(m, dx, dy, dz, bx, by, bz, half)
    local ax, ay, az = 0, 1, 0
    if math.abs(by) > 0.9 then ax, ay, az = 1, 0, 0 end
    local rx, ry, rz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
    rx, ry, rz = rx / rl, ry / rl, rz / rl
    local ux, uy, uz = by * rz - bz * ry, bz * rx - bx * rz, bx * ry - by * rx
    m[0], m[1], m[2], m[3] = rx, ry, rz, 0
    m[4], m[5], m[6], m[7] = ux, uy, uz, 0
    m[8], m[9], m[10], m[11] = bx, by, bz, 0
    m[12], m[13], m[14], m[15] = dx + bx * half, dy + by * half, dz + bz * half, 1
end

local function quadTransform(m, dx, dy, dz)
    m[0], m[1], m[2], m[3] = 1, 0, 0, 0
    m[4], m[5], m[6], m[7] = 0, 1, 0, 0
    m[8], m[9], m[10], m[11] = 0, 0, 1, 0
    m[12], m[13], m[14], m[15] = dx, dy, dz, 1
end

---Keep a guided shot's smoke trail: a point each `TRAIL_SPACING` of its flight.
---@param component ProjectileComponent
---@param pos Position
---@param now number
---@param visual table
function ProjectileRenderSystem:recordTrail(component, pos, now, visual)
    local trail = self.trails[component]
    if not trail then
        trail = { points = {}, visual = visual, seed = (#self.flashes + now * 7.31) % 97 }
        self.trails[component] = trail
    end
    trail.seen = now
    local points = trail.points
    local last = points[#points]
    if last then
        local dx, dy, dz = pos.x - last.x, pos.y - last.y, pos.z - last.z
        if dx * dx + dy * dy + dz * dz < TRAIL_SPACING * TRAIL_SPACING then
            trail.head = { x = pos.x, y = pos.y, z = pos.z, t = now }
            return
        end
    end
    points[#points + 1] = { x = pos.x, y = pos.y, z = pos.z, t = now }
    if #points > TRAIL_POINTS then table.remove(points, 1) end
    trail.head = nil
end

---A muzzle flash at a mount: a burst and a cone down `direction` for `duration` seconds.
---@param mount Entity|nil The mount (the flash follows it while it lives); nil keeps it at `position`
---@param position Position Where the flash is when fired
---@param direction Vec3f The line of fire
---@param visual table The weapon's visual: `bodyColor`, `headSize`, an optional `muzzleFlash`
---       {color, size, length (in sizes), duration}
---@param size number|nil Its burst's size, the gun's (else the visual's `size`, else its shots')
function ProjectileRenderSystem:addMuzzleFlash(mount, position, direction, visual, size)
    if not visual then return end
    local flash = visual.muzzleFlash or {}
    local color = flash.color or visual.bodyColor or visual.lightColor
    if not color then return end
    local origin = self:mountPos(mount)
    self.flashes[#self.flashes + 1] = {
        mount = origin and mount,
        ox = origin and position.x - origin.x or 0,
        oy = origin and position.y - origin.y or 0,
        oz = origin and position.z - origin.z or 0,
        x = position.x, y = position.y, z = position.z,
        dx = direction.x, dy = direction.y, dz = direction.z,
        r = color.r or color.x, g = color.g or color.y, b = color.b or color.z,
        size = size or flash.size or math.max(0.0012, (visual.headSize or 0.03) * SIZE_SCALE * 1.4),
        length = flash.length or 4,
        duration = flash.duration or 0.09,
        born = Engine:getTime(),
        seed = (#self.flashes * 13.7 + Engine:getTime() * 3.1) % 97,
    }
end

---Where a mount is, or nil once it is gone.
---@param mount Entity|nil
---@return Position|nil
function ProjectileRenderSystem:mountPos(mount)
    if not mount or not mount:isValid() then return nil end
    local rbc = mount:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    return body and body:getPos()
end

---Draw everything in the additive pass, and the smoke in the alpha pass.
function ProjectileRenderSystem:render(blendMode)
    local additive = blendMode == BlendMode.Additive
    if not additive and blendMode ~= BlendMode.Alpha then return end
    ensureResources()
    local eye = CameraManager:getEye()
    local now = Engine:getTime()
    local wrapped = now % 1000
    local pass = Renderer:currentPass()

    if additive then
        -- Heads first (one pipeline), then streaks and flames (the other).
        pass:setPipeline(Pipelines.get(headShader, Pipelines.Additive))
        local streaks = self.streakScratch or {}
        self.streakScratch = streaks
        local n = 0
        for entity, component in Registry:view(Constructs.Projectile) do
            local rbc = entity:get(Physics.RigidBody)
            local body = rbc and rbc:getRigidBody()
            if body then
                local pos = body:getPos()
                local visual = component.visual
                local dx, dy, dz = pos.x - eye.x, pos.y - eye.y, pos.z - eye.z
                local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
                local style = styleOf(visual)
                if component.guidance then self:recordTrail(component, pos, now, visual) end
                if distance < MAX_DISTANCE then
                    local fade = component.fade or 1
                    local color = visual.bodyColor
                    local head = (visual.headSize or 0.03) * SIZE_SCALE
                    local d = pass:alloc(HeadBlock)
                    quadTransform(d.mWorld, dx, dy, dz)
                    local user = d.drawUser
                    user[0], user[1], user[2], user[3] = color.r, color.g, color.b, fade
                    user[4] = math.max(head, distance * MIN_HEAD_ANGLE)
                    user[5], user[6], user[7] = style, wrapped, (component.seed or 0)
                    pass:drawMesh(quadMesh)
                    if fade >= 1 then
                        n = n + 1
                        local s = streaks[n] or {}
                        streaks[n] = s
                        s.dx, s.dy, s.dz, s.distance, s.component, s.style, s.head = dx, dy, dz, distance,
                            component, style, head
                    end
                end
            end
        end

        if DEBUG then
            self.debugFrames = (self.debugFrames or 0) + 1
            if self.debugFrames % 60 == 0 then
                local total, near, guided, trails = 0, 1e9, 0, 0
                for _ in pairs(self.trails) do trails = trails + 1 end
                for entity, shot in Registry:view(Constructs.Projectile) do
                    total = total + 1
                    if shot.guidance then guided = guided + 1 end
                    local b = entity:get(Physics.RigidBody):getRigidBody()
                    local p = b and b:getPos()
                    if p then
                        local d = math.sqrt((p.x - eye.x) ^ 2 + (p.y - eye.y) ^ 2 + (p.z - eye.z) ^ 2)
                        near = math.min(near, d)
                    end
                end
                Log.Info("ProjectileRenderSystem: %d projectiles (%d guided, %d smoke trails), %d drawn with streaks, nearest %.0f m",
                    total, guided, trails, n, near * 1e4)
            end
        end
        pass:setPipeline(Pipelines.get(tailShader, Pipelines.Additive))
        for i = 1, n do
            local s = streaks[i]
            local component = s.component
            local visual = component.visual
            local v = component.velocity
            local speed = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
            if speed > 1e-9 then
                local bx, by, bz = -v.x / speed, -v.y / speed, -v.z / speed
                local length
                if s.style == Style.Missile or s.style == Style.Torpedo then
                    length = s.head * FLAME_LENGTH
                else
                    length = speed * (STREAK_SECONDS[s.style] or 0.04)
                    -- Never longer than the shot has flown.
                    local flown = ProjectileSystem:flown(component) or length
                    length = math.min(length, flown)
                end
                if length > 0 then
                    local width = math.max((visual.tailWidth or visual.headSize or 0.02) * SIZE_SCALE,
                        s.distance * MIN_TAIL_ANGLE)
                    local d = pass:alloc(TailBlock)
                    axisTransform(d.mWorld, s.dx, s.dy, s.dz, bx, by, bz, length * 0.5)
                    local user = d.drawUser
                    local color = visual.bodyColor
                    user[0], user[1], user[2], user[3] = color.r, color.g, color.b, 1
                    user[4], user[5], user[6], user[7] = width, length * 0.5, wrapped, component.seed or 0
                    user[8], user[9], user[10] = s.style, 0, 0
                    pass:drawMesh(axisMesh)
                end
            end
            s.component = nil
        end
        self:renderFlashes(pass, eye, now, wrapped)
    else
        self:renderTrails(pass, eye, now, wrapped)
    end
end

---The muzzle flashes still burning, in the additive pass (the tail pipeline is set).
function ProjectileRenderSystem:renderFlashes(pass, eye, now, wrapped)
    local flashes = self.flashes
    local keep = 0
    for i = 1, #flashes do
        local f = flashes[i]
        local age = now - f.born
        if age < f.duration and age >= 0 then
            keep = keep + 1
            flashes[keep] = f
            local origin = self:mountPos(f.mount)
            if origin then f.x, f.y, f.z = origin.x + f.ox, origin.y + f.oy, origin.z + f.oz end
            local x, y, z = f.x, f.y, f.z
            local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
            local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
            if distance < MAX_DISTANCE then
                local k = 1 - age / f.duration
                local size = math.max(f.size, distance * MIN_HEAD_ANGLE)
                local length = size * f.length * (0.6 + 0.4 * k)
                local d = pass:alloc(TailBlock)
                -- The cone points down the line of fire: its billboard's axis is the direction.
                axisTransform(d.mWorld, dx, dy, dz, f.dx, f.dy, f.dz, length * 0.5)
                local user = d.drawUser
                user[0], user[1], user[2], user[3] = f.r, f.g, f.b, k * k
                user[4], user[5], user[6], user[7] = size * (0.6 + 0.4 * k), length * 0.5, wrapped, f.seed
                user[8], user[9], user[10] = STYLE_MUZZLE, 0, 0
                pass:drawMesh(axisMesh)
            end
        end
    end
    for i = keep + 1, #flashes do flashes[i] = nil end
    -- The bursts at the muzzles, with the head pipeline.
    if keep == 0 then return end
    pass:setPipeline(Pipelines.get(headShader, Pipelines.Additive))
    for i = 1, keep do
        local f = flashes[i]
        local age = now - f.born
        local k = 1 - age / f.duration
        local x, y, z = f.x, f.y, f.z
        local dx, dy, dz = x - eye.x, y - eye.y, z - eye.z
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        if distance < MAX_DISTANCE then
            local d = pass:alloc(HeadBlock)
            quadTransform(d.mWorld, dx, dy, dz)
            local user = d.drawUser
            user[0], user[1], user[2], user[3] = f.r, f.g, f.b, k
            user[4] = math.max(f.size * (1.4 - 0.6 * k), distance * MIN_HEAD_ANGLE)
            user[5], user[6], user[7] = Style.Missile, wrapped, f.seed
            pass:drawMesh(quadMesh)
        end
    end
end

---Smoke trails, premultiplied in the alpha pass; trails whose every point has aged out are dropped.
function ProjectileRenderSystem:renderTrails(pass, eye, now, wrapped)
    local pipelineSet = false
    for component, trail in pairs(self.trails) do
        local points = trail.points
        -- Drop the points that have aged out.
        local first = 1
        while points[first] and now - points[first].t > TRAIL_LIFE do
            local a, b = points[first], points[first + 1]
            if b then
                local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
                trail.dropped = (trail.dropped or 0) + math.sqrt(dx * dx + dy * dy + dz * dz)
            end
            first = first + 1
        end
        if first > 1 then
            for i = first, #points do points[i - first + 1] = points[i] end
            for i = #points - first + 2, #points do points[i] = nil end
        end
        -- The shot gone: its trail stops growing (and is dropped once empty).
        if trail.seen ~= now and now - trail.seen > 0.25 then trail.head = nil end
        if #points == 0 then
            self.trails[component] = nil
        else
            local visual = trail.visual
            local color = visual.smokeColor or visual.bodyColor
            local base = (visual.headSize or 0.03) * SIZE_SCALE * SMOKE_WIDTH
            local count = #points
            local head = trail.head
            -- Distance along the trail from its oldest point, for the noise (`SMOKE_CELL`): the
            -- oldest point's own distance is kept as it drops off, so the pattern stays put.
            local along = trail.dropped or 0
            for i = 1, count do
                local a = points[i]
                local b = points[i + 1] or head
                if b then
                    local mx, my, mz = (a.x + b.x) * 0.5 - eye.x, (a.y + b.y) * 0.5 - eye.y, (a.z + b.z) * 0.5 - eye.z
                    local distance = math.sqrt(mx * mx + my * my + mz * mz)
                    -- From the newer point (b) back to the older (a).
                    local sx, sy, sz = a.x - b.x, a.y - b.y, a.z - b.z
                    local length = math.sqrt(sx * sx + sy * sy + sz * sz)
                    if distance < MAX_DISTANCE then
                        if not pipelineSet then
                            pass:setPipeline(Pipelines.get(tailShader, Pipelines.PreMultAlpha))
                            pipelineSet = true
                        end
                        if length > 1e-9 then
                            local ageNear = math.min(1, (now - b.t) / TRAIL_LIFE)
                            local ageFar = math.min(1, (now - a.t) / TRAIL_LIFE)
                            -- The smoke widens as it ages: the billboard is as wide as its older end,
                            -- the shader narrows it toward the newer (`user[13]`, `user[14]`).
                            local least = distance * MIN_TAIL_ANGLE
                            local nearWidth = math.max(base * (1 + SMOKE_SPREAD * ageNear), least)
                            local width = math.max(base * (1 + SMOKE_SPREAD * ageFar), least)
                            local half = length * 0.5
                            local d = pass:alloc(TailBlock)
                            axisTransform(d.mWorld, b.x - eye.x, b.y - eye.y, b.z - eye.z,
                                sx / length, sy / length, sz / length, half)
                            local user = d.drawUser
                            user[0], user[1], user[2], user[3] = color.r, color.g, color.b, 1
                            user[4], user[5], user[6], user[7] = width, half, wrapped, trail.seed
                            -- From the newer end (b) back: its cell is the farther one along.
                            local cells = length / SMOKE_CELL
                            user[8], user[9], user[10], user[11] = STYLE_SMOKE, ageNear, ageFar,
                                (along + length) / SMOKE_CELL
                            user[12], user[13], user[14] = -cells, nearWidth / width, 1
                            pass:drawMesh(axisMesh)
                        end
                    end
                    along = along + length
                end
            end
        end
    end
end

function ProjectileRenderSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Destroys the render entity that draws the projectiles, and forgets their trails and flashes: the game ended (the next draw
---makes it again).
function ProjectileRenderSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
    self.trails, self.flashes = {}, {}
end

---Keeps the render entity that draws the projectiles (a new scene's registry starts without it).
function ProjectileRenderSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.trails, self.flashes = {}, {}
    self.drawer = Entity.Create("ProjectileRenderer", Rendering.Render(function(_, blendMode)
        self:render(blendMode)
    end))
end

return ProjectileRenderSystem()
