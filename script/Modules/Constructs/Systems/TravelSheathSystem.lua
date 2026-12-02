local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local Constructs = require("Modules.Constructs.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local Pipelines = require("Render.Pipelines")
local JumpEvents = require("Shared.Helpers.JumpEvents")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local HullField = require("Shared.Helpers.HullField")
local DriveTraceSystem = require("Modules.Constructs.Systems.DriveTraceSystem")
local HullFieldAtlas = require("Shared.Helpers.HullFieldAtlas")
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
        if not Registry:hasEntity(s.ship) or (s.out and s.out >= outS) then self.sheaths[id] = nil end
    end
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
    if style <= 0 or (not next(self.sheaths) and not DriveTraceSystem.traces[1]) then return end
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
            }
        end
    end
    -- Then the drive traces in the slots left over, the largest on screen first: the gas left
    -- hanging where a ship jumped or dropped out, a cocoon with no hull, fresh for `traceFreshS`,
    -- then spreading and thinning out over the trace's life.
    -- The traces have their own share: `maxTraces` clouds and `maxPaths` paths (16 in all at most).
    local clouds, paths = q.maxTraces, q.maxPaths
    if #volumes >= 16 then return end
    local traces, tpx = {}, {}
    for _, t in ipairs(DriveTraceSystem.traces) do
        if (t.mesh or t.bx) and t.radius > 0 then
            local dx, dy, dz = t.x - eye.x, t.y - eye.y, t.z - eye.z
            if t.bx then
                -- A path: from its nearest point.
                local ex, ey, ez = t.bx - t.x, t.by - t.y, t.bz - t.z
                local l2 = ex * ex + ey * ey + ez * ez
                local k = l2 > 0 and math.max(0, math.min(1, -(dx * ex + dy * ey + dz * ez) / l2)) or 0
                dx, dy, dz = dx + ex * k, dy + ey * k, dz + ez * k
            end
            local d = math.max(math.sqrt(dx * dx + dy * dy + dz * dz), t.radius)
            local px = t.radius / d * perUnit
            if d < cfg.maxDistance * t.radius and px >= q.minPixels then
                traces[#traces + 1], tpx[t] = t, px
            end
        end
    end
    table.sort(traces, function(a, b) return tpx[a] > tpx[b] end)
    local lifeS = Config.game.travelDrive.traces.lifeS
    for _, c in ipairs(traces) do
        if #volumes >= 16 then break end
        if c.bx then
            if paths > 0 then
                paths = paths - 1
                self:pathVolume(volumes, c, tpx[c], q, lifeS)
            end
        end
        local field = clouds > 0 and c.mesh and HullField.of(c.mesh)
        if field then
            clouds = clouds - 1
            local u = DriveTraceSystem:fade(c)
            local fresh = math.min(1, c.age / cfg.traceFreshS)
            local px = tpx[c]
            volumes[#volumes + 1] = {
                x = c.x, y = c.y, z = c.z, scale = c.scale,
                fx = c.fx, fy = c.fy, fz = c.fz, ux = c.ux, uy = c.uy, uz = c.uz,
                seed = (c.shipId % 97) * 0.731,
                middle = field.middle, length = field.length, radius = field.radius,
                centerX = field.centerX, centerY = field.centerY,
                lo = field.lo, hi = field.hi, nx = 1, ny = 1, nz = 0, slotX = 0, slotY = 0,
                steps = math.max(6, math.min(q.maxSteps, math.floor(px / 6))),
                strength = 1 - u * u, ball = 1, stretch = 0,
                dissolve = 0.2 + 0.4 * math.sqrt(fresh) + 0.4 * u,
            }
        end
    end
end

---Adds the drive path `c` (DriveTraceSystem) to `volumes`: the faint thread of gas along the line
---a ship flew, each end as old as it is.
---@param volumes table[]
---@param c DriveTrace
---@param px number Its width on screen
---@param q table The gas's quality
---@param lifeS number
function TravelSheathSystem:pathVolume(volumes, c, px, q, lifeS)
    local ex, ey, ez = c.bx - c.x, c.by - c.y, c.bz - c.z
    local l = math.sqrt(ex * ex + ey * ey + ez * ez)
    if l < 2 * c.radius then return end
    local fx, fy, fz = ex / l, ey / l, ez / l
    -- Any up square to it.
    local ux, uy, uz = 0, 1, 0
    if math.abs(fy) > 0.9 then ux, uy, uz = 1, 0, 0 end
    local k = ux * fx + uy * fy + uz * fz
    ux, uy, uz = ux - fx * k, uy - fy * k, uz - fz * k
    local ul = math.sqrt(ux * ux + uy * uy + uz * uz)
    -- Placed at its point nearest the eye (`k` along it), its middle that far down its axis.
    local eye = CameraManager:getEye()
    local k = math.max(0, math.min(1, ((eye.x - c.x) * ex + (eye.y - c.y) * ey + (eye.z - c.z) * ez) / (l * l)))
    volumes[#volumes + 1] = {
        x = c.x + ex * k, y = c.y + ey * k, z = c.z + ez * k, scale = 1,
        fx = fx, fy = fy, fz = fz, ux = ux / ul, uy = uy / ul, uz = uz / ul,
        seed = (c.shipId % 97) * 0.731,
        middle = -(0.5 - k) * l, length = 0.5 * l, radius = c.radius, centerX = 0, centerY = 0,
        lo = { 0, 0, 0 }, hi = { 1, 1, 1 }, nx = 1, ny = 1, nz = -1, slotX = 0, slotY = 0,
        steps = math.max(6, math.min(q.maxSteps, math.floor(px / 6))),
        strength = 1, ball = 0,
        -- Its ends' ages (0 fresh .. 1 gone): the first's, the newest's.
        stretch = math.min(1, c.ageA / lifeS), dissolve = math.min(1, c.age / lifeS),
    }
end

local shader, DrawBlock

---Draws the nearest sheaths, each over its hull's meshes.
---@param blendMode BlendMode
function TravelSheathSystem:render(blendMode)
    if blendMode ~= BlendMode.Additive or not next(self.sheaths) then return end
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
