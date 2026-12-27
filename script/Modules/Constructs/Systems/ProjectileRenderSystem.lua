local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local ProjectileSystem = require("Modules.Constructs.Systems.ProjectileSystem")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local InstanceList = require("Render.InstanceList")

---Projectiles in flight, the smoke trails missiles leave and the weapons' muzzle flashes. One render
---entity draws them all: every shot (`ProjectileSystem:allShots`) a glowing head with a streak behind it
---along its flight, in its visual's style (`Enums.Weapon.ProjectileStyle`); guided shots also leave a
---trail of dust from their motor, kept here so it lingers after the shot is gone. Flashes
---(`addMuzzleFlash`) are what each kind of weapon lets out as it fires, following the mount for their
---short life.
---Two instanced draws, however many there are: the shots and flashes in the additive pass
---(res/shader/vertex/billboard/shot.glsl, fragment/effect/shot.glsl), the smoke's pieces in the alpha
---pass (vertex/billboard/smoke_trail.glsl, fragment/effect/smoke_trail.glsl).
---Sizes come from the visual (`headSize`, `tailWidth`) and the shot's gun, the streak's length from its speed;
---anything smaller on screen than a few pixels is drawn at that size, so a shot stays visible far
---off, and nothing beyond `MAX_DISTANCE` is drawn.
---@class ProjectileRenderSystem
---@overload fun(self: ProjectileRenderSystem): ProjectileRenderSystem class internal
---@overload fun(): ProjectileRenderSystem class external
local ProjectileRenderSystem = Class("ProjectileRenderSystem", function(self)
    self.trails = {}   -- the smoke trails, oldest first (see `recordTrail`)
    self.trailOf = {}  -- Shot -> its trail
    self.flashes = {}  -- live muzzle flashes
    self.spareFlashes = {} -- the tables of burnt out ones, to fill again
    self:registerEvents()
end)

local Style = Enums.Weapon.ProjectileStyle
-- A muzzle flash's style in effect/shot.glsl: its weapon's shots', past this.
local STYLE_MUZZLE = 10
-- The shots a beam's muzzle looks like.
local BEAM_MUZZLE = {
    [Enums.Weapon.BeamStyle.Laser] = Style.Bolt,
    [Enums.Weapon.BeamStyle.Particle] = Style.Plasma,
    [Enums.Weapon.BeamStyle.Arc] = Style.Ion,
}
-- A flash's half width in its length: gas opens wide in empty space, a rail gun's and a laser's little.
local FLASH_OPENING = {
    [Style.Bolt] = 0.25, [Style.Plasma] = 0.6, [Style.Slug] = 0.35, [Style.Tracer] = 0.75,
    [Style.Ion] = 0.5, [Style.Wave] = 0.7, [Style.Missile] = 0.75, [Style.Torpedo] = 0.75,
}

-- A visual's `headSize` and `tailWidth` (authored for the legacy pulse sprites) to game units.
local SIZE_SCALE = 0.05
-- Seconds of flight each style's streak covers behind its head.
local STREAK_SECONDS = {
    [Style.Bolt] = 0.012, [Style.Plasma] = 0.018, [Style.Slug] = 0.035, [Style.Tracer] = 0.014,
    [Style.Ion] = 0.014, [Style.Wave] = 0.016, [Style.Missile] = 0, [Style.Torpedo] = 0,
}
-- The fire behind a missile's motor, in head sizes: its length, and its half width where it ends.
local FLAME_LENGTH, FLAME_WIDTH = 7, 1.7
-- Least sizes on screen, as a share of the distance (about 3 px and 1 px at 1080p).
local MIN_HEAD_ANGLE, MIN_TAIL_ANGLE = 0.0035, 0.0010
-- A shot's glow is as wide as its visual says from this far off (game units, 600 m) on. Nearer the eye it is
-- narrower by the square root of the distance, down to this share: passing by it is a slim streak still, not a
-- wall of light over the ship it leaves.
local FULL_SIZE_FROM, LEAST_SHARE = 0.06, 0.15
-- Beyond this (game units, 100 km) nothing is drawn.
local MAX_DISTANCE = 10
-- Smoke trails: a point every this many game units of flight, kept this many seconds, at most this
-- many points a trail; their half width grows from the missile's head size by `SMOKE_SPREAD`. A fast
-- missile's points lie further apart (`TRAIL_STEP_S` at least), so its trail lasts as long at any frame rate.
local TRAIL_SPACING, TRAIL_LIFE, TRAIL_POINTS = 0.004, 2.2, 64
local TRAIL_STEP_S = TRAIL_LIFE / (TRAIL_POINTS - 2)
local SMOKE_WIDTH, SMOKE_SPREAD = 0.45, 5
-- The trail comes in behind its missile over this many of its half widths there, and goes out over this share of its
-- length toward where it began. The first is handed to the shader with a point's age, in steps
-- (vertex/billboard/smoke_trail.glsl).
local SMOKE_COMES_IN, SMOKE_GOES_OUT = 3, 0.3
local NEW_STEPS, NEW_MOST = 64, 100
-- The smoke's noise cell, in game units (as vertex/billboard/smoke_trail.glsl has it).
local SMOKE_CELL = 0.0025

-- LTHEORY_PROJECTILE_DEBUG=1 logs, once a second, the projectiles drawn and the nearest one.
local DEBUG = os.getenv('LTHEORY_PROJECTILE_DEBUG') ~= nil

local EMPTY = {}
-- Where a mount is (`mountPos`), and the flashes that burnt out in this frame (`addFlashes`).
local mountAt, burnt = Position(), {}

local quadMesh, shotShader, smokeShader
local shotList, smokeList = InstanceList(), InstanceList()

local function ensureResources()
    if quadMesh then return end
    quadMesh = Primitive.Billboard(-1, -1, 1, 1)
    shotShader = Cache.Shader("billboard/shot", "effect/shot")
    smokeShader = Cache.Shader("billboard/smoke_trail", "effect/smoke_trail")
end

---The style of a shot's visual: its own, else its kind's.
---@param visual table
---@return integer
local function styleOf(visual)
    return visual.style or Style.Bolt
end

---Adds a shot or a flash to the additive draw: its head at (x, y, z) against the eye, its streak
---`length` long and `width` half wide down the unit direction (bx, by, bz).
---@param since number|nil how far through its life a flash is
local function addGlow(style, x, y, z, bx, by, bz, length, head, width, seed, brightness, r, g, b, since)
    local m, color = shotList:add()
    m[0], m[1], m[2], m[3] = x, y, z, style
    m[4], m[5], m[6], m[7] = bx, by, bz, length
    m[8], m[9], m[10], m[11] = head, width, seed, brightness
    m[12] = since or 0
    color[0], color[1], color[2] = r, g, b
end

---Adds the length of a trail's piece from point `i` to what has dropped off it: the noise along the trail
---counts from there, so its pattern stays put as its oldest points go.
local function dropPiece(trail, i)
    local a, b = trail.points[i], trail.points[i + 1]
    if not b then return end
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    trail.dropped = (trail.dropped or 0) + math.sqrt(dx * dx + dy * dy + dz * dz)
end

---Keep a guided shot's smoke trail: a point each `TRAIL_SPACING` of its flight.
---@param component Shot
---@param pos Position
---@param now number
---@param visual table
function ProjectileRenderSystem:recordTrail(component, pos, now, visual)
    local trail = self.trailOf[component]
    if not trail then
        trail = { points = {}, visual = visual, glow = component.glow, component = component,
            seed = (#self.flashes + now * 7.31) % 97,
            tip = { x = 0, y = 0, z = 0, t = 0 } }
        self.trailOf[component] = trail
        self.trails[#self.trails + 1] = trail
    end
    trail.seen = now
    local points = trail.points
    local last = points[#points]
    if last then
        local dx, dy, dz = pos.x - last.x, pos.y - last.y, pos.z - last.z
        if now - last.t < TRAIL_STEP_S or dx * dx + dy * dy + dz * dz < TRAIL_SPACING * TRAIL_SPACING then
            local tip = trail.tip
            tip.x, tip.y, tip.z, tip.t = pos.x, pos.y, pos.z, now
            trail.head = tip
            return
        end
    end
    points[#points + 1] = { x = pos.x, y = pos.y, z = pos.z, t = now }
    if #points > TRAIL_POINTS then
        dropPiece(trail, 1)
        table.remove(points, 1)
    end
    trail.head = nil
end

---A muzzle flash at a mount: what its weapon lets out down `direction` for `duration` seconds.
---@param mount Entity|nil The mount (the flash follows it while it lives); nil keeps it at `position`
---@param position Position Where the flash is when fired
---@param direction Vec3f The line of fire
---@param visual table The weapon's visual: `bodyColor`, `headSize`, an optional `muzzleFlash`
---       {color, size, length (in sizes), duration}
---@param size number|nil Its burst's size, the gun's (else the visual's `size`, else its shots')
function ProjectileRenderSystem:addMuzzleFlash(mount, position, direction, visual, size)
    if not visual then return end
    local flash = visual.muzzleFlash or EMPTY
    local color = flash.color or visual.bodyColor or visual.lightColor
    if not color then return end
    local origin = self:mountPos(mount)
    local style = styleOf(visual)
    if visual.kind == Enums.Weapon.Visual.Beam then style = BEAM_MUZZLE[visual.style or 0] or Style.Bolt end
    local flashes, spare = self.flashes, self.spareFlashes
    local f = spare[#spare]
    if f then spare[#spare] = nil else f = {} end
    f.mount = origin and mount
    f.ox = origin and position.x - origin.x or 0
    f.oy = origin and position.y - origin.y or 0
    f.oz = origin and position.z - origin.z or 0
    f.x, f.y, f.z = position.x, position.y, position.z
    f.dx, f.dy, f.dz = direction.x, direction.y, direction.z
    f.r, f.g, f.b = color.r or color.x, color.g or color.y, color.b or color.z
    f.size = size or flash.size or math.max(0.0012, (visual.headSize or 0.03) * SIZE_SCALE * 1.4)
    f.length = flash.length or 4
    f.style = style
    f.duration = flash.duration or 0.09
    f.born = Engine:getTime()
    f.seed = (#flashes * 13.7 + Engine:getTime() * 3.1) % 97
    flashes[#flashes + 1] = f
end

---Where a mount is, or nil once it is gone.
---@param mount Entity|nil
---@return Position|nil at Good until the next call
function ProjectileRenderSystem:mountPos(mount)
    if not mount or not mount:isValid() then return nil end
    local rbc = mount:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return nil end
    body:getPos(mountAt)
    return mountAt
end

---Draw the shots and flashes in the additive pass, and the smoke in the alpha pass.
function ProjectileRenderSystem:render(blendMode)
    local additive = blendMode == BlendMode.Additive
    if not additive and blendMode ~= BlendMode.Alpha then return end
    ensureResources()
    local eye = CameraManager:getEye()
    local now = Engine:getTime()
    local pass = Renderer:currentPass()
    if additive then
        shotList:reset()
        self:addShots(eye, now)
        self:addFlashes(eye, now)
        if shotList.count == 0 then return end
        pass:setPipeline(Pipelines.get(shotShader, Pipelines.Additive))
        shotList:draw(pass, quadMesh)
    else
        smokeList:reset()
        self:addTrails(eye, now)
        if smokeList.count == 0 then return end
        pass:setPipeline(Pipelines.get(smokeShader, Pipelines.PreMultAlpha))
        smokeList:draw(pass, quadMesh)
    end
end

---How long a shot's streak is: what it flew in the last moments, or a motor's flame.
local function streakLength(component, style, head, speed)
    if style == Style.Missile or style == Style.Torpedo then return head * FLAME_LENGTH end
    local length = speed * (STREAK_SECONDS[style] or 0.04)
    -- Never longer than the shot has flown.
    return (math.min(length, ProjectileSystem:flown(component) or length))
end

---The share of its width a shot shows, by how near the eye comes to its streak: the head at (x, y, z)
---against the eye, `length` long down the unit direction (bx, by, bz).
local function shareSeen(x, y, z, bx, by, bz, length)
    local t = math.min(math.max(-(x * bx + y * by + z * bz), 0), length)
    x, y, z = x + bx * t, y + by * t, z + bz * t
    local near = math.sqrt(x * x + y * y + z * z)
    return (math.min(math.max(math.sqrt(near / FULL_SIZE_FROM), LEAST_SHARE), 1))
end

---The shots in flight; a guided one's place is kept for its smoke.
function ProjectileRenderSystem:addShots(eye, now)
    local shots = ProjectileSystem:allShots()
    local ex, ey, ez = eye.x, eye.y, eye.z
    for i = 1, #shots do
        local record = shots[i]
        local component = record.component
        local pos = record.pos
        local visual = component.visual
        if component.guidance then self:recordTrail(component, pos, now, visual) end
        local dx, dy, dz = pos.x - ex, pos.y - ey, pos.z - ez
        local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
        if distance < MAX_DISTANCE then
            local style = styleOf(visual)
            local fade = component.fade or 1
            local color = visual.bodyColor
            local head = (visual.headSize or 0.03) * SIZE_SCALE
            local v = component.velocity
            local vx, vy, vz = v.x, v.y, v.z
            local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
            -- One that dissipates has no streak left.
            local length = 0
            if speed > 1e-9 then
                vx, vy, vz = -vx / speed, -vy / speed, -vz / speed
                if fade >= 1 then length = streakLength(component, style, head, speed) end
            else
                vx, vy, vz = 0, 0, 1
            end
            local share = shareSeen(dx, dy, dz, vx, vy, vz, length) * component.glow
            head = head * share
            local width = math.max((visual.tailWidth or visual.headSize or 0.02) * SIZE_SCALE * share,
                distance * MIN_TAIL_ANGLE)
            if style == Style.Missile or style == Style.Torpedo then width = math.max(width, head * FLAME_WIDTH) end
            addGlow(style, dx, dy, dz, vx, vy, vz, length, math.max(head, distance * MIN_HEAD_ANGLE), width,
                component.seed or 0, fade, color.r, color.g, color.b)
        end
    end
    if DEBUG then self:logShots(shots, eye) end
end

---Logs, once a second, how many projectiles there are and how far the nearest is.
function ProjectileRenderSystem:logShots(shots, eye)
    self.debugFrames = (self.debugFrames or 0) + 1
    if self.debugFrames % 60 ~= 0 then return end
    local near, guided = 1e9, 0
    for _, record in ipairs(shots) do
        if record.component.guidance then guided = guided + 1 end
        near = math.min(near, record.pos:relativeTo(eye):length())
    end
    Log.Info("ProjectileRenderSystem: %d projectiles (%d guided, %d smoke trails), %d drawn, nearest %.0f m",
        #shots, guided, #self.trails, shotList.count, near * 1e4)
end

---The muzzle flashes still burning.
function ProjectileRenderSystem:addFlashes(eye, now)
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
            local dx, dy, dz = f.x - eye.x, f.y - eye.y, f.z - eye.z
            local distance = math.sqrt(dx * dx + dy * dy + dz * dz)
            if distance < MAX_DISTANCE then
                local least = distance * MIN_HEAD_ANGLE
                local size = math.max(f.size, least)
                local length = size * f.length
                addGlow(STYLE_MUZZLE + f.style, dx, dy, dz, f.dx, f.dy, f.dz, length, size,
                    length * (FLASH_OPENING[f.style] or 0.5), f.seed, 1, f.r, f.g, f.b, age / f.duration)
            end
        else
            burnt[#burnt + 1] = f
        end
    end
    for i = keep + 1, #flashes do flashes[i] = nil end
    -- What `addMuzzleFlash` fills again.
    for i = 1, #burnt do
        self.spareFlashes[#self.spareFlashes + 1] = burnt[i]
        burnt[i] = nil
    end
end

---The smoke trails' pieces; trails whose every point has aged out are dropped.
function ProjectileRenderSystem:addTrails(eye, now)
    local trails = self.trails
    local keep = 0
    for i = 1, #trails do
        local trail = trails[i]
        self:ageTrail(trail, now)
        if #trail.points > 0 then
            keep = keep + 1
            trails[keep] = trail
            self:addTrail(trail, eye, now)
        else
            self.trailOf[trail.component] = nil
        end
    end
    for i = keep + 1, #trails do trails[i] = nil end
end

---Drops a trail's points that have aged out, and its tip once its shot is gone.
function ProjectileRenderSystem:ageTrail(trail, now)
    local points = trail.points
    local first = 1
    while points[first] and now - points[first].t > TRAIL_LIFE do
        dropPiece(trail, first)
        first = first + 1
    end
    if first > 1 then
        local count = #points
        for i = first, count do points[i - first + 1] = points[i] end
        for i = count - first + 2, count do points[i] = nil end
    end
    -- The shot gone: its trail stops growing (and is dropped once empty).
    if trail.seen ~= now and now - trail.seen > 0.25 then trail.head = nil end
end

---The unit direction from (x1, y1, z1) to (x0, y0, z0), or the one given where they meet.
local function direction(x0, y0, z0, x1, y1, z1, ox, oy, oz)
    local dx, dy, dz = x0 - x1, y0 - y1, z0 - z1
    local l = math.sqrt(dx * dx + dy * dy + dz * dz)
    if l < 1e-9 then return ox, oy, oz end
    return dx / l, dy / l, dz / l
end

---A trail's length, from its oldest point to its missile.
local function lengthOf(points, head)
    local length, a = 0, points[1]
    for i = 2, #points + (head and 1 or 0) do
        local b = points[i] or head
        local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
        length = length + math.sqrt(dx * dx + dy * dy + dz * dz)
        a = b
    end
    return length
end

---An age (0..1) as the shader takes it, with how far `behind` the missile it is.
local function packAge(age, behind, comesIn)
    return age + 2 * math.floor(math.min(math.max(behind, 0) / comesIn, NEW_MOST) * NEW_STEPS)
end

---A colour's channel in 8 bits: 0 .. 4.
local function channel(v) return (math.floor(math.min(math.max(v, 0), 4) * (255 / 4) + 0.5)) end

---A colour in one number: 8 bits a channel of 0 .. 4.
local function packColor(color)
    return channel(color.r) * 65536 + channel(color.g) * 256 + channel(color.b)
end

---A trail's pieces, oldest first, each end turned halfway between the pieces that meet there.
function ProjectileRenderSystem:addTrail(trail, eye, now)
    local points, head, visual = trail.points, trail.head, trail.visual
    local color = visual.smokeColor or visual.bodyColor
    local base = (visual.headSize or 0.03) * SIZE_SCALE * SMOKE_WIDTH * trail.glow
    local ex, ey, ez = eye.x, eye.y, eye.z
    local count = #points + (head and 1 or 0)
    -- Distance along the trail from its oldest point, for the noise (`SMOKE_CELL`): the oldest point's
    -- own distance is kept as it drops off, so the pattern stays put.
    local along, from = trail.dropped or 0, 0
    local whole, ember = lengthOf(points, head), packColor(color)
    local goesOut, comesIn = math.max(whole * SMOKE_GOES_OUT, 1e-9), base * SMOKE_COMES_IN
    local seed = trail.seed * 7.0
    local a = points[1]
    -- Behind the eye with all its smoke (its pieces grow a little wider than its length alone says).
    local reach = whole + 2 * base * (1 + SMOKE_SPREAD)
    local toA = math.sqrt((a.x - ex) ^ 2 + (a.y - ey) ^ 2 + (a.z - ez) ^ 2)
    reach = reach + (toA + whole) * MIN_TAIL_ANGLE * 2
    if CameraManager:isBehind(a.x - ex, a.y - ey, a.z - ez, reach) then return end
    -- The trail's direction at its older end, toward older smoke.
    local ax, ay, az = 0, 0, 1
    if count > 1 then
        local b = points[2] or head
        ax, ay, az = direction(a.x, a.y, a.z, b.x, b.y, b.z, 0, 0, 1)
    end
    for i = 1, count - 1 do
        local b = points[i + 1] or head
        local c = i + 2 <= count and (points[i + 2] or head) or b
        local bx, by, bz = direction(a.x, a.y, a.z, c.x, c.y, c.z, ax, ay, az)
        local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
        local length = math.sqrt(dx * dx + dy * dy + dz * dz)
        along = along + length
        local rx, ry, rz = b.x - ex, b.y - ey, b.z - ez
        local distance = math.sqrt(rx * rx + ry * ry + rz * rz)
        if distance < MAX_DISTANCE and length > 1e-9 then
            local ageNew = math.min(1, (now - b.t) / TRAIL_LIFE)
            local ageOld = math.min(1, (now - a.t) / TRAIL_LIFE)
            local behind = whole - from
            -- The smoke widens as it ages.
            local least = distance * MIN_TAIL_ANGLE
            local m, tint = smokeList:add()
            m[0], m[1], m[2], m[3] = rx, ry, rz, math.max(base * (1 + SMOKE_SPREAD * ageNew), least)
            m[4], m[5], m[6], m[7] = a.x - ex, a.y - ey, a.z - ez, math.max(base * (1 + SMOKE_SPREAD * ageOld), least)
            m[8], m[9], m[10], m[11] = bx, by, bz, packAge(ageNew, behind - length, comesIn)
            m[12], m[13], m[14], m[15] = ax, ay, az, packAge(ageOld, behind, comesIn)
            tint[0], tint[1], tint[2] = ember, (from + length) / goesOut, from / goesOut
            tint[3] = along / SMOKE_CELL + seed
        end
        from = from + length
        a, ax, ay, az = b, bx, by, bz
    end
end

function ProjectileRenderSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end

---Destroys the render entity that draws the projectiles, and forgets their trails and flashes: the game ended (the
---next draw makes it again).
function ProjectileRenderSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
    self.trails, self.trailOf, self.flashes = {}, {}, {}
end

---Keeps the render entity that draws the projectiles (a new scene's registry starts without it).
function ProjectileRenderSystem:onPreRender()
    if self.drawer and Registry:hasEntity(self.drawer) then return end
    self.trails, self.trailOf, self.flashes = {}, {}, {}
    self.drawer = Entity.Create("ProjectileRenderer", Rendering.Render(function(_, blendMode)
        self:render(blendMode)
    end, { BlendMode.Additive, BlendMode.Alpha }))
end

return ProjectileRenderSystem()
