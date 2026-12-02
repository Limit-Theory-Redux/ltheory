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
-- Defined below; the event handlers ask it for a hull's field.
local fieldOf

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
            -- The gas gathers round it while its drive charges; its hull's field bakes meanwhile.
            self.sheaths[ship.id] = { ship = ship, age = 0, charging = true }
            fieldOf(ship)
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
    end
    if GameState.paused then return end
    local dt = e:deltaTime()
    local outS = Config.render.travelFx.sheath.outS
    for id, s in pairs(self.sheaths) do
        s.age = s.age + dt
        if s.out then s.out = s.out + dt end
        if not Registry:hasEntity(s.ship) or (s.out and s.out >= outS) then self.sheaths[id] = nil end
    end
    self:bake()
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

-- The hulls' distance fields (Shared/Helpers/HullField), by their first mesh: { version, field }, or
-- { version, job, spent } while one is being baked. Weak, so a hull that is gone takes its field
-- with it.
local fields = setmetatable({}, { __mode = "k" })
-- Seconds a frame may spend baking fields.
local BAKE_BUDGET_S = 0.004

---The distance field of `ship`'s hull, or nil while it is being baked (a little each frame,
---`TravelSheathSystem:bake`) and for a ship with no meshes. Asking starts the bake, and again when
---the hull's meshes change.
---@param ship Entity
---@return table|nil
fieldOf = function(ship)
    local render = Registry:hasEntity(ship) and ship:get(Rendering.Render)
    local meshes = render and render:getMeshes()
    if not meshes or not meshes[1] then return nil end
    local version = 0
    for _, mm in ipairs(meshes) do version = version + mm.mesh:getVersion() end
    local key = meshes[1].mesh
    local entry = fields[key]
    if entry and entry.version == version then return entry.field and entry or nil end
    local list = {}
    for i, mm in ipairs(meshes) do list[i] = mm.mesh end
    fields[key] = { version = version, job = HullField.job(list), spent = 0 }
    return nil
end

---Works on the fields being baked, for at most `BAKE_BUDGET_S` this frame.
function TravelSheathSystem:bake()
    local left = BAKE_BUDGET_S
    for key, entry in pairs(fields) do
        if entry.job then
            if left <= 0 then return end
            local started = os.clock()
            local field = entry.job.step(left)
            entry.frames = (entry.frames or 0) + 1
            local spent = os.clock() - started
            left, entry.spent = left - spent, entry.spent + spent
            if field ~= nil then
                entry.job = nil
                if field then
                    entry.field = field
                    Log.Debug("[TravelSheath] baked a hull field %dx%dx%d in %.1f ms of work, %d frames",
                        field.nx, field.ny, field.nz, entry.spent * 1000, entry.frames or 0)
                else
                    fields[key] = nil
                end
            end
        end
    end
end

---Hands the sheaths' glowing gas to the renderer (`RenderCoreSystem.travelVolumes`): the ships
---largest on screen first, up to the quality's `maxVolumes`, none smaller than its `minPixels`
---(their streak stands for them there), each with as many steps as its size on screen needs.
function TravelSheathSystem:fillVolumes()
    local volumes = RenderCoreSystem.travelVolumes
    for i = #volumes, 1, -1 do volumes[i] = nil end
    local style = volumeStyle()
    RenderCoreSystem.travelVolumeStyle = style
    RenderCoreSystem.travelVolumeFields.low = HullField.LOW
    RenderCoreSystem.travelVolumeFields.span = HullField.SPAN
    if style <= 0 or not next(self.sheaths) then return end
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
        local baked = fieldOf(s.ship)
        local slot, slotX, slotY
        if baked then slot, slotX, slotY = HullFieldAtlas.place(baked.field) end
        if slot then
            local rbc = s.ship:get(Physics.RigidBody)
            local body = rbc:getRigidBody()
            local pos, rot = body:getPos(), body:getRot()
            local f, u = rot:getForward(), rot:getUp()
            local strength, stretch, dissolve, _, ball = envelope(s)
            local field = baked.field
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
