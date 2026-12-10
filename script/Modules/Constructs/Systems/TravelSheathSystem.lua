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
local Primitive = require("Shared.Generation.Meshes.Primitive")
local ffi = require("ffi")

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
            self.sheaths[ship.id] = nil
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
    self.sheaths = {}
    DriveTraceSystem:clear()
end

---@param e EventData
function TravelSheathSystem:onPreRender(e)
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        -- A new scene's registry starts without it, and without the ships under way.
        self.drawer = Entity.Create("TravelSheaths", Rendering.Render(function(_, blendMode) self:render(blendMode) end))
        self.sheaths = {}
        DriveTraceSystem:clear()
    end
    if GameState.paused then return end
    local dt = e:deltaTime()
    local outS = Config.render.travelFx.sheath.outS
    for id, s in pairs(self.sheaths) do
        s.age = s.age + dt
        if s.out then s.out = s.out + dt end
        if (s.out and s.out >= outS) or not self:stillJumping(s) then self.sheaths[id] = nil end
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

---The volume style of this run (Config.render.travelFx.sheath.volume.style, or LTHEORY_SHEATH_STYLE).
---@return integer
local function volumeStyle()
    return tonumber(os.getenv('LTHEORY_SHEATH_STYLE')) or Config.render.travelFx.sheath.volume.style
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

---Hands the sheaths' glowing gas to the renderer (`RenderCoreSystem.travelVolumes`): the ships
---largest on screen first, up to the quality's `maxVolumes`, none smaller than its `minPixels`
---(too small to see), each with as many steps as its size on screen needs; then the drive traces.
function TravelSheathSystem:fillVolumes()
    local volumes = RenderCoreSystem.travelVolumes
    for i = #volumes, 1, -1 do volumes[i] = nil end
    local style = volumeStyle()
    RenderCoreSystem.travelVolumeStyle = style
    RenderCoreSystem.travelVolumeFields.low = HullField.LOW
    RenderCoreSystem.travelVolumeFields.span = HullField.SPAN
    if style <= 0 then
        if self.trailVolume then for t in pairs(self.trailVolume) do self.trailVolume[t] = nil end end
        return
    end
    if not next(self.sheaths) then
        -- No ship under way: only the trails near the eye.
        self:trailVolumes(volumes, RenderCoreSystem:travelVolumeQuality(), CameraManager:getEye())
        return
    end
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
            local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), r)
            local px = r / d * perUnit
            if d < cfg.maxDistance * r and px >= q.minPixels then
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
                -- Its size (0 small .. 1 big, on a log scale of its radius): wedge to bubble.
                size = math.max(0, math.min(1, math.log(rbc:getRadius() / cfg.volume.sizeSmall)
                    / math.log(cfg.volume.sizeLarge / cfg.volume.sizeSmall))),
                density = cfg.volume.density,
            }
        end
    end
    self:trailVolumes(volumes, q, eye)
end

---Adds the drive trails nearest the eye to `volumes` as gas (`paths.near` of their ship's radii at
---most, `q.maxTrails` of them, nearest first), each its stretch round its point nearest the eye
---(`paths.nearWindow` radii each way); `self.trailVolume` keeps how much of each trail they draw
---(fading to none toward `paths.near`), its ribbon the rest.
---@param volumes table[]
---@param q table The gas's quality
---@param eye Position
function TravelSheathSystem:trailVolumes(volumes, q, eye)
    local weight = self.trailVolume or {}
    self.trailVolume = weight
    for t in pairs(weight) do weight[t] = nil end
    local most = q.maxTrails or 0
    if most <= 0 or volumeStyle() <= 0 then return end
    local cfg = Config.render.travelFx.sheath.paths
    local lifeS = Config.game.travelDrive.traces.lifeS
    local near, dists = {}, {}
    for _, t in ipairs(DriveTraceSystem.traces) do
        if t.radius > 0 then
            local _, dx, dy, dz = DriveTraceSystem.nearest(t, eye)
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if d < cfg.near * t.radius then near[#near + 1], dists[t] = t, d end
        end
    end
    table.sort(near, function(a, b) return dists[a] < dists[b] end)
    for i = 1, math.min(#near, most) do
        if #volumes >= 12 then break end
        local t = near[i]
        local r = t.radius
        local bx, by, bz = DriveTraceSystem.head(t)
        local ex, ey, ez = bx - t.x, by - t.y, bz - t.z
        local l = math.sqrt(ex * ex + ey * ey + ez * ez)
        if l > 2 * r then
            local fx, fy, fz = ex / l, ey / l, ez / l
            local ux, uy, uz = 0, 1, 0
            if math.abs(fy) > 0.9 then ux, uy, uz = 1, 0, 0 end
            local c = ux * fx + uy * fy + uz * fz
            ux, uy, uz = ux - fx * c, uy - fy * c, uz - fz * c
            local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
            local k, dx, dy, dz = DriveTraceSystem.nearest(t, eye)
            local window = cfg.nearWindow * r
            local back, on = math.min(k * l, window), math.min((1 - k) * l, window)
            local ageA, ageB = math.min(1, t.ageA / lifeS), math.min(1, t.age / lifeS)
            local share = 1 - math.max(0, math.min(1, (dists[t] / (cfg.near * r) - 0.7) / 0.3))
            weight[t] = share
            volumes[#volumes + 1] = {
                -- Placed at its point nearest the eye (world; the renderer makes it eye-relative).
                x = eye.x + dx, y = eye.y + dy, z = eye.z + dz, scale = 1,
                fx = fx, fy = fy, fz = fz, ux = ux / ul, uy = uy / ul, uz = uz / ul,
                seed = (t.shipId % 97) * 0.731,
                -- A trail (nz -1): its ship's radius; its stretch along it from there (lo, hi), how
                -- far that point is from where the drive engaged, and the path's length.
                middle = 0, length = 0, radius = r, nz = -1,
                lo = { -back, on, k * l }, hi = { l, 0, 0 }, centerX = 0, centerY = 0,
                slotX = 0, slotY = 0, nx = 1, ny = 1,
                steps = cfg.nearSteps,
                strength = share, stretch = ageA, dissolve = ageB, ball = 0,
                size = cfg.width, density = cfg.nearDensity,
                -- Bounds just round its gas: its widest swell, and the soft edge past it.
                tubeRadius = r * cfg.width * (1 + 2.5 * math.max(ageA, ageB)) * 1.35 * 1.5,
            }
        end
    end
end

local shader, DrawBlock
local pathMesh, pathShader, PathBlock

-- The nebula's density and colour at camera-relative (x, y, z): the local clouds' blobs near the
-- eye (RenderCoreSystem.nebulaBlobs), soft ellipsoids, the carving ones taking theirs away.
---@return number r, number g, number b, number density
local function nebulaAt(x, y, z)
    local blobs = RenderCoreSystem.nebulaBlobs
    if not blobs or not blobs[1] then return 0, 0, 0, 0 end
    local sum, r, g, b, keep = 0, 0, 0, 0, 1
    for i = 1, #blobs do
        local o = blobs[i]
        local qx, qy, qz = (x - o.x) / o.radii.x, (y - o.y) / o.radii.y, (z - o.z) / o.radii.z
        local r2 = qx * qx + qy * qy + qz * qz
        if r2 < 1 then
            local w = (1 - r2) * (1 - r2)
            if o.density > 0 then
                local d = w * o.density
                sum, r, g, b = sum + d, r + o.color.x * d, g + o.color.y * d, b + o.color.z * d
            else
                keep = keep * (1 - math.min(1, -o.density) * w)
            end
        end
    end
    if sum <= 0 then return 0, 0, 0, 0 end
    local amount = (1 - math.exp(-sum)) * keep
    return r / sum * amount, g / sum * amount, b / sum * amount, amount
end

---Draws the drive paths near the eye (DriveTraceSystem) as soft ribbons, added to the picture at the
---end of the alpha pass: one
---quad each, its stretch round its point nearest the eye (`paths.window` of the ship's radii each
---way), at least `paths.minWidth` of its distance across so it never shimmers into a sub-pixel line.
function TravelSheathSystem:renderPaths()
    if not CameraManager:getActiveCameraEntity() then return end
    local traces = DriveTraceSystem.traces
    if not traces[1] then return end
    local cfg = Config.render.travelFx.sheath.paths
    local lifeS = Config.game.travelDrive.traces.lifeS
    local eye = CameraManager:getEye()
    local pass
    local cell = cfg.cell
    local now = Engine:getTime() % 1000
    -- The eye in space cells: its cell (wrapped well within a float's whole numbers) and its place in it.
    local cx, cy, cz = math.floor(eye.x / cell), math.floor(eye.y / cell), math.floor(eye.z / cell)
    local fx, fy, fz = eye.x / cell - cx, eye.y / cell - cy, eye.z / cell - cz
    local wrap = 4194304
    cx, cy, cz = cx % wrap, cy % wrap, cz % wrap
    for _, t in ipairs(traces) do
        local r = t.radius
        if r > 0 then
            local bx, by, bz = DriveTraceSystem.head(t)
            local ex, ey, ez = bx - t.x, by - t.y, bz - t.z
            local l = math.sqrt(ex * ex + ey * ey + ez * ez)
            local k, dx, dy, dz = DriveTraceSystem.nearest(t, eye)
            local d = math.sqrt(dx * dx + dy * dy + dz * dz)
            if l > 2 * r and d < cfg.maxDistance * r then
                if not pass then
                    if not pathMesh then
                        pathMesh = Primitive.Billboard(-1, -1, 1, 1)
                        pathShader = Cache.Shader("billboard/drive_path", "effect/drive_path")
                        PathBlock = pathShader:blockType("DrawBlock")
                    end
                    pass = Renderer:currentPass()
                    pass:setPipeline(Pipelines.get(pathShader, Pipelines.Additive))
                end
                local ax, ay, az = ex / l, ey / l, ez / l
                local window = cfg.window * r
                local back, on = math.min(k * l, window), math.min((1 - k) * l, window)
                local ageA, ageB = math.min(1, t.ageA / lifeS), math.min(1, t.age / lifeS)
                local ageBack = ageA + (ageB - ageA) * (k - back / l)
                local ageOn = ageA + (ageB - ageA) * (k + on / l)
                -- Expanding at a steady speed: the widest it is, where it is oldest.
                local wide = r * (cfg.width + cfg.spread * math.max(ageBack, ageOn))
                -- The ribbon has room for the gas's swells (effect/drive_path.glsl `WIDTH_ROOM`).
                wide = wide * 1.5
                local half = math.max(wide, d * cfg.minWidth)
                -- A trail near the eye is gas in the volume pass (`trailVolumes`); its ribbon the rest.
                local asGas = self.trailVolume and self.trailVolume[t] or 0
                local strength = cfg.strength * wide / half * (1 - asGas)
                -- Its ends: fading in over a few of its widths where the path itself ends, else the
                -- drawn stretch fades out.
                local span = back + on
                local taperBack = back < window and math.min(0.5, 6 * wide / span) or 0.25
                local taperOn = on < window and math.min(0.5, 6 * wide / span) or 0.25
                local d0 = pass:alloc(PathBlock)
                local m = d0.mWorld
                m[0], m[1], m[2], m[3] = 1, 0, 0, 0
                m[4], m[5], m[6], m[7] = 0, 1, 0, 0
                m[8], m[9], m[10], m[11] = ax, ay, az, 0
                m[12], m[13], m[14], m[15] = dx, dy, dz, 1
                local u = d0.drawUser
                u[0], u[1], u[2], u[3] = back, on, half, strength
                u[4], u[5], u[6], u[7] = ageBack, ageOn, taperBack, taperOn
                u[8], u[9], u[10], u[11] = cx, cy, cz, cell
                u[12], u[13], u[14], u[15] = fx, fy, fz, now
                for j = 0, 2 do
                    local along = -back + span * j * 0.5
                    local nr, ng, nb, na = nebulaAt(dx + ax * along, dy + ay * along, dz + az * along)
                    local o = 16 + j * 4
                    u[o], u[o + 1], u[o + 2], u[o + 3] = nr, ng, nb, na
                end
                pass:drawMesh(pathMesh)
            end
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
            if distance < cfg.maxDistance * r and distance > 1.3 * r then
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
    local lanes = volumeStyle() > 0 and cfg.volume.lanes or 1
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
                -- The hull's streams show once the gas is the spear, not while it is a ball.
                u[12], u[13], u[14], u[15] = strength * lanes * (1 - ball), now, id % 97, 0
                u[16] = dissolve
                pass:drawMesh(mm.mesh)
            end
        end
    end
    for id in pairs(distances) do distances[id] = nil end
end

return TravelSheathSystem()
