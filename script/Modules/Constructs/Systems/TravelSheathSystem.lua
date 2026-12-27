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
local AirBurnSystem = require("Modules.Constructs.Systems.AirBurnSystem")
local HullFieldAtlas = require("Shared.Helpers.HullFieldAtlas")
local ShieldSystem = require("Modules.Constructs.Systems.ShieldSystem")
local SpeedFeelSystem = require("Modules.Rendering.Systems.SpeedFeelSystem")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local NebulaCloudComponent = require("Modules.CelestialObjects.Components.NebulaCloudComponent")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- How fast the gas's glow on the shield comes and goes as it comes up or fails (1/s).
local SHIELD_RATE = 5
-- How far the gas of a drive that hits have shaken as hard as they can goes dark in its flickers.
local FLICKER = 0.7
-- How far the ship has gone from a cocoon it left behind when that begins to show, and shows whole (radii).
local LEFT_FROM, LEFT_TO = 0.8, 4

---The glowing gas round a ship under its travel drive (Config.render.travelFx.sheath): it gathers while
---the drive charges, streams back round the hull under way, and breaks up round the ship at the drop out
---(light/travel_volume.glsl); the air that burns round a ship flying fast through it (AirBurnSystem), drawn
---with it; and the trails the drives leave (DriveTraceSystem, effect/drive_path.glsl).
---
---Per-ship cost: none for ships whose drive is off. The flown ships under way come from
---`JumpEvents` (the jump out adds one, the drop out starts its fade); the largest on screen within
---`maxDistance` of their radius have gas.
---@class TravelSheathSystem
---@overload fun(self: TravelSheathSystem): TravelSheathSystem class internal
---@overload fun(): TravelSheathSystem class external
local function largestFirst(a, b) return a.pixels > b.pixels end
local function nearestFirst(a, b) return a.d < b.d end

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
    ---@type table[] The cocoons ships burst out of at their jumps, left hanging where they were, oldest first
    self.left = {}
end

function TravelSheathSystem:registerEvents()
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
    JumpEvents:subscribe(function(kind, ship, _, _, virtual)
        if virtual then return end
        if kind == JumpEvents.Spool then
            -- The gas gathers round it while its drive charges.
            self.sheaths[ship.id] = { ship = ship, age = 0, charging = true }
        elseif kind == JumpEvents.Resume then
            -- It was under way before: the gas is there at once.
            self.sheaths[ship.id] = { ship = ship, age = math.huge }
        elseif kind == JumpEvents.Abort then
            self:forget(ship.id)
        elseif kind == JumpEvents.Depart then
            local s = self.sheaths[ship.id] or { ship = ship }
            if s.charging then self:leaveCocoon(ship) end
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

---Leaves the cocoon `ship` bursts out of hanging where it is: as many as ships have gas at most, the oldest
---giving way.
---@param ship Entity
function TravelSheathSystem:leaveCocoon(ship)
    local rbc = ship:get(Physics.RigidBody)
    local body = rbc and rbc:getRigidBody()
    if not body then return end
    local pos, rot, left = body:getPos(), body:getRot(), self.left
    if #left >= HullFieldAtlas.SLOTS then table.remove(left, 1) end
    left[#left + 1] = { ship = ship, age = 0, x = pos.x, y = pos.y, z = pos.z,
        forward = rot:getForward(), up = rot:getUp(), radius = rbc:getRadius(), scale = rbc:getScale() }
end

---Forgets the sheath of ship `id`.
---@param id integer
function TravelSheathSystem:forget(id)
    self.sheaths[id] = nil
end

function TravelSheathSystem:forgetSheaths()
    for id in pairs(self.sheaths) do self:forget(id) end
    self.left = {}
end

---Whether the sheath `s` still belongs to a drive that is on: its ship is there and not virtual, and,
---unless it is dissolving after the arrival (`out`), its drive is not idle. A ship may stop without
---telling (one that goes virtual, or whose drive runs out as it wakes), so this is checked, not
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
    AirBurnSystem:clear()
end

---@param e EventData
function TravelSheathSystem:onPreRender(e)
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        -- A new scene's registry starts without it, and without the ships under way.
        self.drawer = Entity.Create("TravelSheaths",
            Rendering.Render(function(_, blendMode) self:render(blendMode) end, { BlendMode.Alpha }))
        self:forgetSheaths()
        DriveTraceSystem:clear()
        AirBurnSystem:clear()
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
            -- The gas glows brighter where it meets the ship while its shield is up.
            local up = ShieldSystem:raised(s.ship) and 1 or 0
            s.shield = s.shield and s.shield + (up - s.shield) * (1 - math.exp(-dt * SHIELD_RATE)) or up
            if math.abs(up - s.shield) < 0.01 then s.shield = up end
        end
    end
    local left = self.left
    for i = #left, 1, -1 do
        left[i].age = left[i].age + dt
        -- Its shape is its ship's hull.
        if left[i].age >= Config.render.travelFx.sheath.leftS or not Registry:hasEntity(left[i].ship) then
            table.remove(left, i)
        end
    end
    -- No eye yet while a new game is still being built behind the loading screen.
    if not CameraManager:getActiveCameraEntity() then return end
    AirBurnSystem:update(dt)
    self:fillVolumes()
end

---How far a jump's collapse of the cocoon into the spear still has to go, `age` seconds after it (1 .. 0).
---@param age number
---@return number
local function collapsing(age)
    local ball = math.max(0, 1 - age / Config.render.travelFx.sheath.collapseS)
    return ball * ball
end

---The sheath's strength, how far its gas has run on ahead of the hull (its half lengths), how far it has
---disintegrated, and how far its gas is a ball round the ship rather than the spear streaming back from its nose
---(0..1), at this moment of its life: while the drive charges the ball gathers, growing with the charge; at the
---jump it collapses into the spear; at the drop out the ship is held back and its gas is not: it runs on past
---the ship and breaks up.
---@param s table
---@return number strength
---@return number drift
---@return number dissolve
---@return number ball
local function envelope(s)
    local cfg = Config.render.travelFx.sheath
    if s.charging then
        local drive = Registry:hasEntity(s.ship) and s.ship:get(Constructs.TravelDrive)
        local k = drive and drive:getChargeProgress() or 0
        return cfg.gatherFrom + (1 - cfg.gatherFrom) * k ^ 1.5, 0, 0, 1
    end
    if s.out then
        local u = math.min(1, s.out / cfg.outS)
        return 1, cfg.runsOn * u * (2 - u), u, 0
    end
    return 1, 0, 0, collapsing(s.age)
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

---How hard hits shake the gas of `ship` (0..1), and how much of its light its flicker leaves it now (0..1): it
---gutters unevenly, each ship's in its own time.
---@param ship Entity
---@return number shake
---@return number light
local function shaken(ship)
    local drive = Registry:hasEntity(ship) and ship:get(Constructs.TravelDrive)
    local shake = drive and drive:getShake() or 0
    if shake < 0.005 then return 0, 1 end
    -- A light hit still shows.
    shake = math.sqrt(shake)
    local t = Engine:getTime() + ship.id * 0.731
    local dark = 0.5 + 0.25 * math.sin(t * 23) + 0.25 * math.sin(t * 37.7 + 2 * math.sin(t * 9.1))
    return shake, 1 - FLICKER * shake * dark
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
    return (math.max(0, math.min(1, math.log(radius / volume.sizeSmall)
        / math.log(volume.sizeLarge / volume.sizeSmall))))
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
    local strength, _, dissolve, ball = envelope(s)
    local shake, light = shaken(s.ship)
    -- It fills the view here: it flickers half as deep.
    strength = strength * (0.5 + 0.5 * light)
    return {
        fx = f.x, fy = f.y, fz = f.z, ux = u.x, uy = u.y, uz = u.z,
        seed = (id % 97) * 0.731, radius = radius,
        strength = strength * Config.render.travelFx.sheath.volume.cockpit
            * SpeedFeelSystem:getDriveIntensity(),
        shield = s.shield or 0, dissolve = dissolve, ball = ball,
        size = gasSize(radius), density = Config.render.travelFx.sheath.volume.density, kind = gasKind(id),
        shake = shake,
    }
end

---Whether an eye is in a ship's cockpit: near its middle, or a little further off above its nose, where
---the first-person camera sits (`FirstPersonCameraController`).
---@param dx number the ship's middle from the eye
---@param dy number
---@param dz number
---@param body RigidBody
---@param r number its radius
---@return boolean
local function inCockpit(dx, dy, dz, body, r)
    local d2 = dx * dx + dy * dy + dz * dz
    if d2 < r * r then return true end
    if d2 > 3.2 * r * r then return false end
    local f = body:getRot():getForward()
    return dx * f.x + dy * f.y + dz * f.z < -0.5 * r
end

---How many pixels on screen the radius `r` of something at (x, y, z) spans, and how far off it is.
---@param eye Position
---@return number pixels
---@return number distance
local function onScreen(eye, x, y, z, r)
    -- Pixels a unit at a unit's distance spans (the view's height).
    local perUnit = 0.5 * RenderCoreSystem.resY / math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local d = math.sqrt((x - eye.x) ^ 2 + (y - eye.y) ^ 2 + (z - eye.z) ^ 2)
    return r / math.max(d, r) * perUnit, d
end

---Hands the sheaths' glowing gas to the renderer (`RenderCoreSystem.travelVolumes`; the ship the eye is in:
---`RenderCoreSystem.travelOwn`, its gas is drawn as seen from inside): the ships largest on screen first,
---up to the quality's `maxVolumes`, none smaller than its `minPixels`
---(too small to see), each with as many steps as its size on screen needs. The cocoons left behind count as
---ships of their own.
function TravelSheathSystem:fillVolumes()
    local volumes = RenderCoreSystem.travelVolumes
    for i = #volumes, 1, -1 do volumes[i] = nil end
    RenderCoreSystem.travelOwn, RenderCoreSystem.travelOwnAir = nil, nil
    local burning = AirBurnSystem.burning
    if not next(self.sheaths) and not self.left[1] and not next(burning) then return end
    local cfg = Config.render.travelFx.sheath
    local q = RenderCoreSystem:travelVolumeQuality()
    local eye = CameraManager:getEye()
    ---@type table[] What has gas, with where it is and what its gas is like at this moment
    local order = {}
    local inside
    for id, s in pairs(self.sheaths) do
        local rbc = s.ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local r = rbc and rbc:getRadius() or 0
        if body and r > 0 then
            local p = body:getPos()
            local px, d = onScreen(eye, p.x, p.y, p.z, r)
            if inCockpit(p.x - eye.x, p.y - eye.y, p.z - eye.z, body, r) then
                RenderCoreSystem.travelOwn = self:ownGas(id, s, body, r)
                RenderCoreSystem.travelOwnAir = burning[id]
                inside = id
            elseif d < cfg.maxDistance * r and px >= q.minPixels then
                local rot = body:getRot()
                local strength, drift, dissolve, ball = envelope(s)
                local shake, light = shaken(s.ship)
                order[#order + 1] = { ship = s.ship, pixels = px, x = p.x, y = p.y, z = p.z, radius = r,
                    scale = rbc:getScale(), forward = rot:getForward(), up = rot:getUp(), strength = strength * light, shake = shake,
                    drift = drift, dissolve = dissolve, ball = ball, shield = s.shield or 0, air = burning[id] }
            end
        end
    end
    -- Ships that burn with no gas of their own round them.
    for id, burn in pairs(burning) do
        local rbc = not self.sheaths[id] and burn.ship:get(Physics.RigidBody)
        local body = rbc and rbc:getRigidBody()
        local r = rbc and rbc:getRadius() or 0
        if body and r > 0 then
            local p = body:getPos()
            local px, d = onScreen(eye, p.x, p.y, p.z, r)
            if inCockpit(p.x - eye.x, p.y - eye.y, p.z - eye.z, body, r) then
                RenderCoreSystem.travelOwnAir = burn
            elseif d < cfg.maxDistance * r and px >= q.minPixels then
                local rot = body:getRot()
                order[#order + 1] = { ship = burn.ship, pixels = px, x = p.x, y = p.y, z = p.z, radius = r,
                    scale = rbc:getScale(), forward = rot:getForward(), up = rot:getUp(), strength = 0, drift = 0,
                    dissolve = 0, ball = 0, shield = 0, air = burn }
            end
        end
    end
    for _, l in ipairs(self.left) do
        local px, d = onScreen(eye, l.x, l.y, l.z, l.radius)
        -- A pilot flies out of the ship's own without seeing it: it would only flash past the cockpit.
        if l.ship.id ~= inside and d < cfg.maxDistance * l.radius and px >= q.minPixels then
            local u = l.age / cfg.leftS
            -- It shows as the ship comes clear of it, or its gas and the ship's own would shine through each other.
            local rbc = Registry:hasEntity(l.ship) and l.ship:get(Physics.RigidBody)
            local at = rbc and rbc:getRigidBody() and rbc:getRigidBody():getPos()
            local x, y, z = l.x, l.y, l.z
            local gone = at and math.sqrt((at.x - x) ^ 2 + (at.y - y) ^ 2 + (at.z - z) ^ 2) / l.radius or math.huge
            l.clear = math.max(l.clear or 0, Math.SmoothStep3(Math.Clamp01((gone - LEFT_FROM) / (LEFT_TO - LEFT_FROM))))
            order[#order + 1] = { ship = l.ship, pixels = px, x = l.x, y = l.y, z = l.z, radius = l.radius,
                scale = l.scale, forward = l.forward, up = l.up, strength = l.clear * (1 - collapsing(l.age)),
                drift = cfg.drawnOut * u * (2 - u), dissolve = u, ball = 1, shield = 0 }
        end
    end
    table.sort(order, largestFirst)
    HullFieldAtlas.beginFrame()
    local most = math.min(q.maxVolumes, HullFieldAtlas.SLOTS)
    for i = 1, #order do
        if #volumes >= most then break end
        local g = order[i]
        local id = g.ship.id
        local field = fieldOf(g.ship)
        local slot, slotX, slotY
        if field then slot, slotX, slotY = HullFieldAtlas.place(field) end
        if slot then
            local f, u = g.forward, g.up
            volumes[#volumes + 1] = {
                x = g.x, y = g.y, z = g.z, scale = g.scale,
                fx = f.x, fy = f.y, fz = f.z, ux = u.x, uy = u.y, uz = u.z,
                seed = (id % 97) * 0.731,
                middle = field.middle, length = field.length, radius = field.radius,
                centerX = field.centerX, centerY = field.centerY,
                lo = field.lo, hi = field.hi, nx = field.nx, ny = field.ny, nz = field.nz,
                slotX = slotX, slotY = slotY,
                -- A ship small on screen needs fewer steps: one for every 6 pixels of its radius.
                steps = math.max(6, math.min(q.maxSteps, math.floor(g.pixels / 6))),
                strength = g.strength, ball = g.ball, drift = g.drift, dissolve = g.dissolve,
                size = gasSize(g.radius),
                density = cfg.volume.density,
                kind = gasKind(id),
                shield = g.shield,
                shake = g.shake or 0,
                air = g.air,
            }
        end
    end
end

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
    if #found > cfg.maxDraws then table.sort(found, nearestFirst) end
    return found
end

---The air a trail's ship burns through (AirBurnSystem) as a streak behind it, cooling once the drive let go.
---@param t DriveTrace
---@param head number How long the trail is
---@return number kelvin How hot the air is at the trail's newest end (0: no streak)
---@return number reach How far the streak goes from there
local function streakOf(t, head)
    local cfg = Config.render.airBurn
    local burn = t.ship and AirBurnSystem.burning[t.shipId]
    if burn then
        -- It starts where the ship came into the air.
        t.streak = t.streak or { from = head }
        t.streak.kelvin = burn.kelvin
        t.streak.reach = math.min(head - t.streak.from, ScaleConfig:toGameUnits(burn.speed * cfg.streakS, "starSystem"))
        return burn.kelvin, t.streak.reach
    end
    if t.ship then t.streak = nil end
    if not t.streak then return 0, 0 end
    local out = (DriveTraceSystem.time - t.headAt) / cfg.streakOutS
    if out >= 1 then t.streak = nil return 0, 0 end
    return t.streak.kelvin * (1 - out), t.streak.reach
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
            -- The air it burns, at the trail's newest end, and how far back that glows
            local kelvin, reach = streakOf(t, p.along + l + toHead)
            u[23], u[24] = kelvin, reach / r
            pass:drawMesh(pathMesh)
        end
    end
end

---Draws the drive paths, last in the alpha pass, after its see-through meshes (a planet's rings, far
---behind them, would otherwise paint over them: neither writes depth).
---@param blendMode BlendMode
function TravelSheathSystem:render(blendMode)
    if blendMode == BlendMode.Alpha then self:renderPaths() end
end

return TravelSheathSystem()
