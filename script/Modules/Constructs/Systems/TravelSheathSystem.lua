local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local Presence = require("Modules.Presence.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local JumpEvents = require("Shared.Helpers.JumpEvents")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local HullField = require("Shared.Helpers.HullField")
local DriveTraceSystem = require("Modules.Constructs.Systems.DriveTraceSystem")
local HullFieldAtlas = require("Shared.Helpers.HullFieldAtlas")
local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
local SpeedFeelSystem = require("Modules.Rendering.Systems.SpeedFeelSystem")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local NebulaCloudComponent = require("Modules.CelestialObjects.Components.NebulaCloudComponent")
local ffi = require("ffi")

-- How fast the gas closes on the hull as its shield fails, or is pushed off it as it comes up (1/s).
local SHIELD_RATE = 5
-- The bubble of a ship without one.
local NO_SHIELD, ONE = Vec3f(0, 0, 0), Vec3f(1, 1, 1)

---The sheath of a ship under its travel drive (Config.render.travelFx.sheath): its own hull drawn
---again a little outside itself with light streaming past it, nose to tail, as in a wind tunnel
---(vertex/travel_sheath.glsl, fragment/effect/travel_sheath.glsl). The snap in bursts it on and
---drags it out behind the ship; at the drop out it disintegrates into grains that drift off the
---hull, on ahead of it, and go out one by one.
---
---Per-ship cost: none for ships whose drive is off. The flown ships under way come from
---`JumpEvents` (the jump out adds one, the drop out starts its fade); the nearest `maxSheaths` within
---`maxDistance` of their radius are drawn, one draw per hull mesh, in the additive pass.
---@class TravelSheathSystem
---@overload fun(self: TravelSheathSystem): TravelSheathSystem class internal
---@overload fun(): TravelSheathSystem class external
local TravelSheathSystem = Class("TravelSheathSystem", function(self)
    -- The sheath draws in a jump's lane too (`GameState.lane`).
    self.runsInLane = true
    self:registerVars()
    self:registerEvents()
end)

function TravelSheathSystem:registerVars()
    ---@type table<integer, { ship: Entity, age: number, out: number|nil }> Ship id -> its sheath:
    ---seconds since the jump out, and since the drop out once it has dropped out
    self.sheaths = {}
    -- Scratch for the draw: the sheaths in reach and their distances.
    self.order, self.distances = {}, {}
    self.world = Matrix.Identity()
end

function TravelSheathSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    JumpEvents:subscribe(function(kind, ship, _, _, virtual)
        if virtual then return end
        if kind == JumpEvents.Spool then
            -- The gas gathers round it while its drive charges.
            self.sheaths[ship.id] = { ship = ship, age = 0, charging = true }
        elseif kind == JumpEvents.Abort then
            self:forget(ship.id)
        elseif kind == JumpEvents.Depart then
            local s = self.sheaths[ship.id] or { ship = ship }
            s.charging, s.age, s.out = nil, 0, nil
            self.sheaths[ship.id] = s
        elseif kind == JumpEvents.Arrive then
            -- A ship whose jump out wasn't seen (it was under way before) still bursts out of it.
            local s = self.sheaths[ship.id] or { ship = ship, age = math.huge }
            s.out = 0
            self.sheaths[ship.id] = s
        end
    end)
end

---Forgets the sheath of ship `id`; its shield glows with the gas no longer.
---@param id integer
function TravelSheathSystem:forget(id)
    self.sheaths[id] = nil
    ShieldSystem:setSwept(id, nil)
end

function TravelSheathSystem:forgetSheaths()
    for id in pairs(self.sheaths) do self:forget(id) end
end

---Whether the sheath `s` still belongs to a drive that is on: its ship is there and not virtual, and,
---unless it is dissolving after the arrival (`out`), its drive is not idle. A ship may stop without
---telling (a ship that goes virtual keeps its drive, and wakes with it idle), so this is checked, not
---only heard from `JumpEvents`.
---@param s { ship: Entity, out: number|nil }
---@return boolean
function TravelSheathSystem:stillJumping(s)
    if not Registry:hasEntity(s.ship) or s.ship:get(Presence.Dormant) then return false end
    if s.out then return true end
    local drive = s.ship:get(Constructs.TravelDrive)
    return drive ~= nil and drive:getState() ~= "idle"
end

---Destroys the render entity that draws the travel sheaths, and forgets the ships under way and their trails: the game ended (the next draw
---makes it again).
function TravelSheathSystem:clear()
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
    self:forgetSheaths()
    DriveTraceSystem:clear()
end

---@param e EventData
function TravelSheathSystem:onPreRender(e)
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        -- A new scene's registry starts without it, and without the ships under way.
        self.drawer = Entity.Create("TravelSheaths", Rendering.Render(function(_, blendMode) self:render(blendMode) end))
        self:forgetSheaths()
        DriveTraceSystem:clear()
    end
    if GameState.paused then return end
    local dt = e:deltaTime()
    local outS = Config.render.travelFx.sheath.outS
    for id, s in pairs(self.sheaths) do
        s.age = s.age + dt
        if s.out then s.out = s.out + dt end
        if (s.out and s.out >= outS) or not self:stillJumping(s) then
            self:forget(id)
        else
            -- The gas meets the shield while it is up, the bare hull once it is gone.
            local up = ShieldSystem:raised(s.ship) and 1 or 0
            s.shield = s.shield and s.shield + (up - s.shield) * (1 - math.exp(-dt * SHIELD_RATE)) or up
            if math.abs(up - s.shield) < 0.01 then s.shield = up end
            s.shieldAt, s.hx, s.hy, s.hz = ShieldSystem:bubble(s.ship)
        end
    end
    -- No eye yet while a new game is still being built behind the loading screen.
    if not CameraManager:getActiveCameraEntity() then return end
    self:fillVolumes()
end

---The sheath's strength, stretch (radii, signed), how far it has disintegrated, how far its grains
---have drifted off the hull (radii), and how far its gas is a ball round the ship rather than the
---spear streaming back from its nose (0..1), at this moment of its life: while the drive charges
---the ball gathers, growing with the charge; at the jump it collapses into the spear; at the drop
---out the spear's gas slows down with the ship and breaks up round it.
---@param s table
---@return number strength
---@return number stretch
---@return number dissolve
---@return number drift
---@return number ball
local function envelope(s)
    local cfg = Config.render.travelFx.sheath
    if s.charging then
        local drive = Registry:hasEntity(s.ship) and s.ship:get(Constructs.TravelDrive)
        local k = drive and drive:getChargeProgress() or 0
        return cfg.gatherFrom + (1 - cfg.gatherFrom) * k ^ 1.5, 0, 0, 0, 1
    end
    if s.out then
        local u = math.min(1, s.out / cfg.outS)
        local eased = 1 - (1 - u) * (1 - u)
        return 1, -cfg.stretchOut * eased, u, cfg.drift * eased, 0
    end
    -- The snap in: the drive's climb (1 / rampUpSpeed), the sheath trailing out behind the ship.
    local snapIn = 1 / Config.game.travelDrive.rampUpSpeed
    local u = math.min(1, s.age / snapIn)
    local stretch = cfg.stretchIn * math.sin(math.pi * u) * (1 - 0.5 * u)
    local ball = math.max(0, 1 - s.age / cfg.collapseS)
    return 1, stretch, 0, 0, ball * ball
end

---The distance field of `ship`'s hull (its first mesh; Shared/Helpers/HullField), baked now if the
---ship generator didn't already; nil for a ship with no meshes.
---@param ship Entity
---@return table|nil
local function fieldOf(ship)
    local render = Registry:hasEntity(ship) and ship:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    if not meshes or not meshes[1] then return nil end
    return HullField.of(meshes[1].mesh)
end

---What the gas of ship `id` is made of (include/drive_gas.glsl's `kind`, 0..1).
---@param id integer
---@return number
local function gasKind(id) return (id * 0.61803398875) % 1 end

---A ship's size as its gas is shaped by it (0 small .. 1 big, on a log scale of its radius): wedge to bubble.
---@param radius number
---@return number
local function gasSize(radius)
    local volume = Config.render.travelFx.sheath.volume
    return math.max(0, math.min(1, math.log(radius / volume.sizeSmall)
        / math.log(volume.sizeLarge / volume.sizeSmall)))
end

---The gas of the ship the eye is in, as light/travel_volume's `ownGas` draws it.
---@param id integer
---@param s table its sheath (`self.sheaths`)
---@param body RigidBody
---@param radius number
---@return table
function TravelSheathSystem:ownGas(id, s, body, radius)
    local rot = body:getRot()
    local f, u = rot:getForward(), rot:getUp()
    local strength, _, dissolve, _, ball = envelope(s)
    ShieldSystem:setSwept(id, (s.shield or 0) * strength * (1 - ball) * (1 - dissolve))
    return {
        fx = f.x, fy = f.y, fz = f.z, ux = u.x, uy = u.y, uz = u.z,
        seed = (id % 97) * 0.731, radius = radius,
        strength = strength * Config.render.travelFx.sheath.volume.cockpit
            * SpeedFeelSystem:getDriveIntensity(),
        shield = s.shieldAt and s.shield or 0, dissolve = dissolve, ball = ball,
        size = gasSize(radius), density = Config.render.travelFx.sheath.volume.density, kind = gasKind(id),
    }
end

-- An eye within this many of a ship's radii of its middle is in it (a view from its cockpit).
local EYE_IN_SHIP = 1.3

---Hands the sheaths' glowing gas to the renderer (`RenderCoreSystem.travelVolumes`; the ship the eye is in:
---`RenderCoreSystem.travelOwn`, its gas is drawn as seen from inside): the ships largest on screen first,
---up to the quality's `maxVolumes`, none smaller than its `minPixels`
---(too small to see), each with as many steps as its size on screen needs.
function TravelSheathSystem:fillVolumes()
    local volumes = RenderCoreSystem.travelVolumes
    for i = #volumes, 1, -1 do volumes[i] = nil end
    RenderCoreSystem.travelOwn = nil
    for id in pairs(self.sheaths) do ShieldSystem:setSwept(id, nil) end
    if not next(self.sheaths) then return end
    local cfg = Config.render.travelFx.sheath
    local q = RenderCoreSystem:travelVolumeQuality()
    local eye = CameraManager:getEye()
    -- Pixels on screen a unit at a unit's distance spans (the view's height).
    local perUnit = 0.5 * RenderCoreSystem.resY / math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local order, pixels = {}, {}
    for id, s in pairs(self.sheaths) do
        local rbc = s.ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local r = rbc and rbc:getRadius() or 0
        if body and r > 0 then
            local p = body:getPos()
            local dx, dy, dz = p.x - eye.x, p.y - eye.y, p.z - eye.z
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            local px = r / math.max(d, r) * perUnit
            if d < EYE_IN_SHIP * r then
                RenderCoreSystem.travelOwn = self:ownGas(id, s, body, r)
            elseif d < cfg.maxDistance * r and px >= q.minPixels then
                order[#order + 1], pixels[id] = id, px
            end
        end
    end
    table.sort(order, function(a, b) return pixels[a] > pixels[b] end)
    HullFieldAtlas.beginFrame()
    local most = math.min(q.maxVolumes, HullFieldAtlas.SLOTS)
    for i = 1, #order do
        if #volumes >= most then break end
        local id = order[i]
        local s = self.sheaths[id]
        local field = fieldOf(s.ship)
        local slot, slotX, slotY
        if field then slot, slotX, slotY = HullFieldAtlas.place(field) end
        if slot then
            local rbc = s.ship:get(Physics.RigidBody)
            local body = rbc:getRigidBody()
            local pos, rot = body:getPos(), body:getRot()
            local f, u = rot:getForward(), rot:getUp()
            local strength, stretch, dissolve, _, ball = envelope(s)
            ShieldSystem:setSwept(id, (s.shield or 0) * strength * (1 - ball) * (1 - dissolve))
            volumes[#volumes + 1] = {
                x = pos.x, y = pos.y, z = pos.z, scale = rbc:getScale(),
                fx = f.x, fy = f.y, fz = f.z, ux = u.x, uy = u.y, uz = u.z,
                seed = (id % 97) * 0.731,
                middle = field.middle, length = field.length, radius = field.radius,
                centerX = field.centerX, centerY = field.centerY,
                lo = field.lo, hi = field.hi, nx = field.nx, ny = field.ny, nz = field.nz,
                slotX = slotX, slotY = slotY,
                -- A ship small on screen needs fewer steps: one for every 6 pixels of its radius.
                steps = math.max(6, math.min(q.maxSteps, math.floor(pixels[id] / 6))),
                strength = strength, ball = ball,
                -- The snap in's smear (ship radii), in the hull's half lengths.
                stretch = math.max(0, stretch) * rbc:getRadius() / math.max(field.length * rbc:getScale(), 1e-9),
                dissolve = dissolve,
                size = gasSize(rbc:getRadius()),
                density = cfg.volume.density,
                kind = gasKind(id),
                shield = s.shieldAt and s.shield or 0,
                shieldAt = s.shieldAt and Vec3f(s.shieldAt.x / rbc:getScale(), s.shieldAt.y / rbc:getScale(),
                    s.shieldAt.z / rbc:getScale()) or NO_SHIELD,
                shieldHalf = s.shieldAt and Vec3f(s.hx / rbc:getScale(), s.hy / rbc:getScale(), s.hz / rbc:getScale())
                    or ONE,
            }
        end
    end
end

local shader, DrawBlock
local pathMesh, pathShader, PathBlock

-- The dust clouds' density at camera-relative (x, y, z) (RenderCoreSystem.dustClouds, 0..1), each by its
-- body without its threads.
---@return number
local function dustAt(x, y, z)
    local clouds = RenderCoreSystem.dustClouds
    if not clouds or not clouds[1] then return 0 end
    local sum = 0
    for i = 1, #clouds do
        local c = clouds[i]
        sum = sum + c.shape.depth * NebulaCloudComponent.coverAt(c.shape, c.xAxis, c.yAxis, c.zAxis,
            x - c.x, y - c.y, z - c.z)
    end
    return 1 - math.exp(-sum)
end

-- After how many of the ship's radii a trail's pattern starts over (effect/drive_path.glsl `PERIOD`),
-- how many times wider it is at the end of its life (`SPREAD`), and how far out its gas reaches, of
-- its width (`THREAD_OUT`, `HAZE` and the glow round them).
local PATTERN, SPREAD, REACH = 5040, 3.5, 3.2
-- A stretch longer than this many of its ship's radii each way is under a pixel wide there.
local LONGEST = 20000
-- The steepest a stretch's end leans to meet the next one's.
local MOST_LEAN = 2

---How far the plane two stretches meet in leans, along the first's axes: (nx, ny) across of the way
---(ax, ay, az) .. (bx, by, bz) both unit, `u` and `v` the axes across.
---@return number x, number y
local function lean(ax, ay, az, bx, by, bz, ux, uy, uz, vx, vy, vz)
    local nx, ny, nz = ax + bx, ay + by, az + bz
    -- The axis's share: 1 + the cosine between them, 0 for a turn right back.
    local along = math.max(nx * ax + ny * ay + nz * az, 1e-3)
    local x, y = -(nx * ux + ny * uy + nz * uz) / along, -(nx * vx + ny * vy + nz * vz) / along
    return math.max(-MOST_LEAN, math.min(MOST_LEAN, x)), math.max(-MOST_LEAN, math.min(MOST_LEAN, y))
end

---Finds the stretches of the drive trails near enough to the eye to draw, nearest first.
---@param eye Position
---@return table[]
function TravelSheathSystem:pathStretches(eye)
    local cfg = Config.render.travelFx.sheath.paths
    local lifeS, now = Config.game.travelDrive.traces.lifeS, DriveTraceSystem.time
    local found = {}
    for _, t in ipairs(DriveTraceSystem.traces) do
        local r, points = t.radius, t.points
        if r > 0 then
            local hx, hy, hz = DriveTraceSystem.head(t)
            for i = 1, #points do
                local p, q = points[i], points[i + 1]
                local ex, ey, ez = q and q.x or hx, q and q.y or hy, q and q.z or hz
                local dx, dy, dz, k = DriveTraceSystem.nearest(eye, p.x, p.y, p.z, ex, ey, ez)
                local d = math.sqrt(dx * dx + dy * dy + dz * dz)
                local endAt = q and q.at or (t.ship and now or t.headAt)
                if d < cfg.maxDistance * r and now - endAt < lifeS then
                    found[#found + 1] = { trace = t, i = i, ex = ex, ey = ey, ez = ez, hx = hx, hy = hy, hz = hz,
                        dx = dx, dy = dy, dz = dz, k = k, d = d, ages = { (now - p.at) / lifeS, (now - endAt) / lifeS } }
                end
            end
        end
    end
    if #found > cfg.maxDraws then table.sort(found, function(a, b) return a.d < b.d end) end
    return found
end

---Draws the drive trails near the eye (DriveTraceSystem), added to the picture at the end of the
---alpha pass: one quad for each straight stretch, placed at its point nearest the eye, whose shader
---works out the light of its gas along each pixel's ray (effect/drive_path.glsl).
function TravelSheathSystem:renderPaths()
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    -- How far the eye went since the last frame.
    local was = self.eyeWas or eye
    local mx, my, mz = eye.x - was.x, eye.y - was.y, eye.z - was.z
    self.eyeWas = Position(eye.x, eye.y, eye.z)
    if not DriveTraceSystem.traces[1] then return end
    local cfg = Config.render.travelFx.sheath.paths
    local stretches = self:pathStretches(eye)
    if not stretches[1] then return end
    if not pathMesh then
        pathMesh = Primitive.Billboard(-1, -1, 1, 1)
        pathShader = Cache.Shader("billboard/drive_path", "effect/drive_path")
        PathBlock = pathShader:blockType("DrawBlock")
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(pathShader, Pipelines.Additive))
    local seconds = Engine:getTime() % 1000
    for n = 1, math.min(#stretches, cfg.maxDraws) do
        local s = stretches[n]
        local t, i = s.trace, s.i
        local r, points = t.radius, t.points
        local p, q = points[i], points[i + 1]
        local ax, ay, az, ux, uy, uz, l = DriveTraceSystem.stretch(p, s.ex, s.ey, s.ez)
        if l > 0 then
            local vx, vy, vz = ay * uz - az * uy, az * ux - ax * uz, ax * uy - ay * ux
            local toBack, toEnd = s.k * l, (1 - s.k) * l
            local back, on = math.min(toBack, LONGEST * r), math.min(toEnd, LONGEST * r)
            local ageBack = s.ages[1] + (s.ages[2] - s.ages[1]) * (toBack - back) / l
            local ageOn = s.ages[1] + (s.ages[2] - s.ages[1]) * (toBack + on) / l
            local d0 = pass:alloc(PathBlock)
            local m = d0.mWorld
            m[0], m[1], m[2], m[3] = ux, uy, uz, 0
            m[4], m[5], m[6], m[7] = vx, vy, vz, 0
            m[8], m[9], m[10], m[11] = ax, ay, az, 0
            m[12], m[13], m[14], m[15] = s.dx, s.dy, s.dz, 1
            local u = d0.drawUser
            local oldest = math.max(0, math.min(1, math.max(ageBack, ageOn)))
            local far = math.max(0, math.min(1, (s.d / (cfg.maxDistance * r) - 0.7) / 0.3))
            u[0], u[1], u[2] = back, on, r * REACH * (1 + (SPREAD - 1) * oldest)
            u[3] = cfg.strength * (1 - far)
            -- The trail's own ends: past the points still kept, or the stretch drawn.
            local hx, hy, hz = s.hx, s.hy, s.hz
            local toHead = q and math.sqrt((hx - s.ex) ^ 2 + (hy - s.ey) ^ 2 + (hz - s.ez) ^ 2) or 0
            u[4], u[5] = ageBack, ageOn
            u[6], u[7] = (p.along + toBack - back) / r, (toEnd - on + toHead) / r
            -- Whole periods and the rest, so the shader's floats hold a place far along a long trail.
            local along = (p.along + toBack) / r
            local whole = math.floor(along / PATTERN)
            u[8], u[9], u[10], u[11] = whole, along - whole * PATTERN, r, t.shipId % 997
            u[12], u[13], u[14], u[15] = 0, 0, 0, 0
            if i > 1 and back == toBack then
                u[12], u[13] = lean(ax, ay, az, p.dx, p.dy, p.dz, ux, uy, uz, vx, vy, vz)
            end
            if q and on == toEnd then
                local after = points[i + 2]
                local bx, by, bz = DriveTraceSystem.stretch(q, after and after.x or hx, after and after.y or hy,
                    after and after.z or hz)
                u[14], u[15] = lean(ax, ay, az, bx, by, bz, ux, uy, uz, vx, vy, vz)
            end
            u[16], u[17], u[18] = math.abs(mx * ax + my * ay + mz * az) / r, seconds, gasKind(t.shipId)
            u[19] = t.ship and cfg.opens or 0
            for j = 0, 2 do
                local at = -back + (back + on) * j * 0.5
                u[20 + j] = dustAt(s.dx + ax * at, s.dy + ay * at, s.dz + az * at)
            end
            u[23] = 0
            pass:drawMesh(pathMesh)
        end
    end
end

---Draws the nearest sheaths, each over its hull's meshes.
---@param blendMode BlendMode
function TravelSheathSystem:render(blendMode)
    -- The drive paths come last in the alpha pass, after its see-through meshes (a planet's rings,
    -- far behind them, would otherwise paint over them: neither writes depth).
    if blendMode == BlendMode.Alpha then
        self:renderPaths()
        return
    end
    if blendMode ~= BlendMode.Additive then return end
    if not next(self.sheaths) then return end
    if not shader then
        shader = Cache.Shader("travel_sheath", "effect/travel_sheath")
        DrawBlock = shader:blockType("DrawBlock")
    end
    local cfg = Config.render.travelFx.sheath
    local eye = CameraManager:getEye()
    local order, distances, n = self.order, self.distances, 0
    for id, s in pairs(self.sheaths) do
        local rbc = s.ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local r = rbc and rbc:getRadius() or 0
        if body and r > 0 then
            local p = body:getPos()
            local x, y, z = p.x - eye.x, p.y - eye.y, p.z - eye.z
            local distance = math.sqrt(x * x + y * y + z * z)
            -- Not from inside the hull's own sheath (a view from its cockpit).
            if distance < cfg.maxDistance * r and distance > EYE_IN_SHIP * r then
                n = n + 1
                order[n], distances[id] = id, distance
            end
        end
    end
    for i = n + 1, #order do order[i] = nil end
    if n == 0 then return end
    if n > cfg.maxSheaths then
        table.sort(order, function(a, b) return distances[a] < distances[b] end)
        n = cfg.maxSheaths
    end

    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    local now = Engine:getTime() % 1000
    -- Beneath the glowing gas, the hull's own streams are fainter.
    local lanes = cfg.volume.lanes
    local world = self.world
    for i = 1, n do
        local id = order[i]
        local s = self.sheaths[id]
        local ship = s.ship
        local rbc = ship:get(Physics.RigidBody)
        local render = ship:get(Rendering.Render)
        local meshes = render and render:getMeshes()
        if meshes then
            local body = rbc:getRigidBody()
            local r = rbc:getRadius()
            local p, rot = body:getPos(), body:getRot()
            local f, ri = rot:getForward(), rot:getRight()
            local strength, stretch, dissolve, drift, ball = envelope(s)
            body:getToWorldMatrixInto(eye, world)
            for _, mm in ipairs(meshes) do
                local d = pass:alloc(DrawBlock)
                ffi.copy(d.mWorld, world, ffi.sizeof(d.mWorld))
                ffi.copy(d.mWorldIT, world, ffi.sizeof(d.mWorldIT)) -- a rotation and a uniform scale: the normals' directions match
                local u = d.drawUser
                u[0], u[1], u[2], u[3] = p.x - eye.x, p.y - eye.y, p.z - eye.z, r
                u[4], u[5], u[6], u[7] = f.x, f.y, f.z, (cfg.inflate + drift) * r
                u[8], u[9], u[10], u[11] = ri.x, ri.y, ri.z, stretch * r
                -- The hull's streams show once the gas is the spear, not while it is a ball, and only
                -- where no shield keeps the gas off the hull.
                u[12], u[13], u[14], u[15] = strength * lanes * (1 - ball) * (1 - (s.shield or 0)), now, id % 97, 0
                u[16] = dissolve
                pass:drawMesh(mm.mesh)
            end
        end
    end
    for id in pairs(distances) do distances[id] = nil end
end

return TravelSheathSystem()
