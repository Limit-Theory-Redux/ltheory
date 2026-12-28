local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Cache = require("Render.Cache")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local Physics = require("Modules.Physics.Components")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local GateGuideSystem = require("Modules.Travel.Systems.GateGuideSystem")
local GatePassageSystem = require("Modules.Travel.Systems.GatePassageSystem")
local LaneScene = require("Modules.Travel.Managers.LaneScene")
local NaturalWormhole = require("Modules.Travel.Managers.NaturalWormhole")
local OwnWormhole = require("Modules.Travel.Managers.OwnWormhole")

-- Design: doc/script/travel-and-weather.md

---The wormholes without a gate (`OwnWormhole`): `open` starts one ahead of a ship, `send` flies ships through it,
---`close` lets go of it; `addNatural` adds one nobody made. Moves them on and
---draws them, each as large as it is on the screen needs:
---
---  - from near, the tunnel through it (`LaneScene:openIn`), from behind a sheet of mist
---    (`GateGuideSystem.drawBack`), and over the lit picture its gas, with the space bent round it
---    (light/wormhole_gas, light/wormhole_opening);
---  - from further off, a disc of the tunnel's mist in the same pass in place of the tunnel;
---  - from far off, a point of light that swells and sinks slowly.
---
---Behind the eye nothing of it is drawn. The Volumetric Quality setting says how fine its gas is, and whether the
---picture itself is bent or the sky alone.
---@class OwnWormholeSystem
---@overload fun(self: OwnWormholeSystem): OwnWormholeSystem class internal
---@overload fun(): OwnWormholeSystem class external
local OwnWormholeSystem = Class("OwnWormholeSystem", function(self)
    ---@type OwnWormhole[]
    self.all = {}
    self.made = 0
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- Its radius: so many times half the width of the ship that holds it, and at least what lets its corners through.
local WIDTHS, CORNERS = 1.4, 1 / 0.85
-- How far ahead of its bow it opens (the ship's lengths).
local AHEAD = 1
-- Its radius over its distance: the tunnel gives way to the disc from the first to the second, all of it to the point
-- of light from the third to the fourth.
local DISC_FROM, DISC_ALL, POINT_FROM, POINT_ALL = 1 / 40, 1 / 52, 1 / 160, 1 / 320
-- The least angle the point of light is seen under (radians), its size there (its radii), how bright it is, its
-- colour, and the seconds of its swell.
local POINT = { angle = 0.0045, size = 5, strength = 0.8, color = { 0.42, 0.52, 1.0 }, swellS = 7 }
-- How finely its gas is drawn, by the volumes' quality (`RenderCoreSystem:travelVolumeQuality`): the most steps of a
-- ray for each it takes there and the least of them (fewer show as stripes in its thin edges), and the least of the
-- volumes' it bends the picture itself from.
local STEPS, LEAST_STEPS, BENDS_FROM = 1.5, 30, 20
-- How far its gas reaches (its radii).
local REACH = 3.4

local FULL = { vertex = VertexLayout.Fullscreen }

-- Reused every frame.
local look = {} ---@type OwnWormholeLook
local shapes = {}

---Has its pipelines made ahead: compiling them as the first one opens was a long frame.
function OwnWormholeSystem.prewarm()
    RenderCoreSystem:warm("post", { "fullscreen_ray", "light/wormhole_gas" }, FULL)
    RenderCoreSystem:warm("post", { "fullscreen_ray", "light/wormhole_opening" }, FULL)
    RenderCoreSystem:warm("additive", { "billboard/jumpfx_draw", "effect/jumpfx_draw" }, Pipelines.Additive)
end

---The frame of an opening: `f` out of it.
---@param mouth Position
---@param radius number
---@param f Vec3f
---@param up Vec3f
---@return GatePassageFrame
function OwnWormholeSystem.frameFor(mouth, radius, f, up)
    local rot = Quat.FromLookUp(f, up)
    local r = rot:getRight()
    return { mouth = mouth, radius = radius, f = f, r = r,
        u = Vec3f(f.y * r.z - f.z * r.y, f.z * r.x - f.x * r.z, f.x * r.y - f.y * r.x) }
end

---Starts a wormhole ahead of `ship`'s bow, which it goes on pointing at until it tears open.
---@param ship Entity
---@param spec { gatherS: number|nil, seed: number|nil, to: integer|nil }|nil How long the gas gathers; which one it
---looks like; the galaxy system it leads to
---@return OwnWormhole|nil wormhole nil for a ship that isn't drawn
function OwnWormholeSystem:open(ship, spec)
    local half, corner, side = GatePassageSystem:sizeOf(ship)
    if not half then return nil end
    self.made = self.made + 1
    local seed = spec and spec.seed or (self.made * 7.31 + ship.id * 3.17) % 61
    local radius = math.max(WIDTHS * side, CORNERS * corner)
    local wormhole = OwnWormhole({ id = "own" .. self.made, ship = ship, seed = seed,
        kind = (ship.id * 0.61803398875) % 1, gatherS = spec and spec.gatherS, to = spec and spec.to,
        frame = self.frameFor(Position(0, 0, 0), radius, Vec3f(0, 0, 1), Vec3f(0, 1, 0)) })
    wormhole.half, wormhole.side = half, side
    self:follow(wormhole)
    self.all[#self.all + 1] = wormhole
    return wormhole
end

---Opens the far end of one, where ships come out: nobody holds it here.
---@param frame GatePassageFrame
---@param spec { gatherS: number|nil, isOpen: boolean|nil } How long the gas gathers, or that it stands open already
---@return OwnWormhole
function OwnWormholeSystem:openAt(frame, spec)
    self.made = self.made + 1
    local seed = self.made * 7.31 % 61
    local wormhole = OwnWormhole({ id = "own" .. self.made, seed = seed, kind = seed * 0.61803398875 % 1, frame = frame,
        gatherS = spec.gatherS, isOpen = spec.isOpen })
    self.all[#self.all + 1] = wormhole
    return wormhole
end

---Adds one nobody made (`NaturalWormhole`). A stable one stands open for good. An unstable one tears open here and
---falls shut by itself.
---@param frame GatePassageFrame
---@param spec { isStable: boolean, seed: number|nil, left: number|nil, isOpen: boolean|nil } Which one it looks like;
---the seconds an unstable one stays open; that it stands open already
---@return OwnWormhole
function OwnWormholeSystem:addNatural(frame, spec)
    self.made = self.made + 1
    local seed = (spec.seed or self.made * 7.31) % 61
    local wormhole = OwnWormhole({ id = "natural" .. self.made, seed = seed, kind = seed * 0.61803398875 % 1,
        frame = frame, gatherS = NaturalWormhole.GATHER_S, isOpen = spec.isStable or spec.isOpen,
        nature = NaturalWormhole(spec.isStable, spec.left) })
    self.all[#self.all + 1] = wormhole
    return wormhole
end

---Lets go of a wormhole. It falls shut once no ship is half through.
---@param wormhole OwnWormhole
---@param afterS number|nil How long it still stands open
function OwnWormholeSystem:close(wormhole, afterS)
    wormhole.isLeft = true
    wormhole.lingersS = afterS or 0
end

---Gives away the tunnel that shows through a wormhole: the player's ship flies on in it (`LaneScene:begin`).
---@param wormhole OwnWormhole
---@return LaneScene|nil lane nil when none shows
function OwnWormholeSystem:handOver(wormhole)
    wormhole.lane, wormhole.flownInto = nil, wormhole.lane
    return wormhole.flownInto
end

---Flies a ship through a wormhole (`GatePassageSystem:leave`).
---@param ship Entity
---@param wormhole OwnWormhole
---@param through fun() Called each step once it is wholly through, until it is gone
---@return boolean flies
---@return boolean waits
function OwnWormholeSystem:send(ship, wormhole, through)
    return GatePassageSystem:leave(ship, wormhole, function() return wormhole:standsOpen() end, through)
end

---Takes a wormhole's tunnel away.
---@param wormhole OwnWormhole
local function closeLane(wormhole)
    if wormhole.lane then wormhole.lane:close() end
    wormhole.lane = nil
end

---Forgets all of them (the system or the game ended).
function OwnWormholeSystem:clear()
    for _, wormhole in ipairs(self.all) do closeLane(wormhole) end
    self.all = {}
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

---@param ship Entity|nil
---@return RigidBody|nil
local function bodyOf(ship)
    local component = ship and Registry:hasEntity(ship) and ship:get(Physics.RigidBody)
    return component and component:getRigidBody() or nil
end

---Where a wormhole is for the ship that holds it: ahead of its bow while its gas gathers, and how far the bow is
---from it. Lets go of it when the ship is no more.
---@param wormhole OwnWormhole
function OwnWormholeSystem:follow(wormhole)
    if not wormhole.ship then return end
    local body = bodyOf(wormhole.ship)
    if not body then
        wormhole.ship = nil
        return self:close(wormhole, wormhole:standsOpen() and Config.game.wormholeDrive.lingerS or 0)
    end
    local p, frame = body:getPos(), wormhole.frame
    if wormhole.phase == "gather" then
        local rot = body:getRot()
        local ahead, d = rot:getForward(), wormhole.half * (1 + 2 * AHEAD)
        wormhole.frame = self.frameFor(Position(p.x + ahead.x * d, p.y + ahead.y * d, p.z + ahead.z * d), frame.radius,
            Vec3f(-ahead.x, -ahead.y, -ahead.z), rot:getUp())
        frame = wormhole.frame
    end
    local m, f = frame.mouth, frame.f
    local before = (p.x - m.x) * f.x + (p.y - m.y) * f.y + (p.z - m.z) * f.z
    wormhole.bow = math.max(0, before - wormhole.half) / frame.radius
    wormhole.hull = wormhole.side / frame.radius
end

---@param e EventData
function OwnWormholeSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 or not self.all[1] then return end
    for i = #self.all, 1, -1 do
        local wormhole = self.all[i]
        self:follow(wormhole)
        if wormhole.isLeft and not GatePassageSystem:isInUse(wormhole) then
            wormhole.lingersS = wormhole.lingersS - dt
            if wormhole.lingersS <= 0 then wormhole:letGo() end
        end
        wormhole:advance(dt)
        if wormhole:isOver() then
            closeLane(wormhole)
            table.remove(self.all, i)
        end
    end
end

---How far a value is between two of its marks (0..1).
local function between(x, from, to) return Math.SmoothStep3(Math.Clamp01((x - from) / (to - from))) end

---How a wormhole is drawn from where the eye is now.
---@param wormhole OwnWormhole
---@param eye Position
---@return { x: number, y: number, z: number, disc: number, point: number, away: number, isAhead: boolean }
local function shapeOf(wormhole, eye)
    local m, radius = wormhole.frame.mouth, wormhole.frame.radius
    local s = wormhole.shape or {}
    wormhole.shape = s
    s.x, s.y, s.z = m.x - eye.x, m.y - eye.y, m.z - eye.z
    s.away = math.sqrt(s.x * s.x + s.y * s.y + s.z * s.z)
    local ratio = radius / math.max(s.away, 1e-9)
    s.disc, s.point = between(ratio, DISC_FROM, DISC_ALL), between(ratio, POINT_FROM, POINT_ALL)
    local view = CameraManager.activeCameraTransform
    local f = view and view:getRot():getForward()
    local reach = (REACH + (wormhole.ship and wormhole.bow or 0)) * radius
    s.isAhead = not f or s.x * f.x + s.y * f.y + s.z * f.z > -reach
    return s
end

---Keeps the tunnel that shows through a wormhole: only while it is open and large enough on the screen.
---@param wormhole OwnWormhole
---@param eye Position
local function tendLane(wormhole, eye)
    if wormhole.flownInto then return end
    local open, shape = wormhole:look(look).open, wormhole.shape
    if open <= 0.002 or shape.disc >= 1 then return closeLane(wormhole) end
    local frame, isTurned = wormhole:frameFrom(eye)
    local gate = { mouth = frame.mouth, ring = frame.radius, inward = frame.f }
    if wormhole.lane and wormhole.lane.isTurned ~= isTurned then wormhole.lane:face(gate) end
    if not wormhole.lane then
        wormhole.lane = LaneScene()
        wormhole.lane.rough, wormhole.lane.pale = 1, look.pale
        -- No light at its end: what lies there isn't known yet.
        wormhole.lane:openIn(gate, { 0, 0, 0 }, wormhole.seed * 14.7)
    end
    wormhole.lane.isTurned = isTurned
    wormhole.lane:hold(wormhole:radius(), open)
end

---How much farther off than its opening a wormhole's tunnel is drawn: 1, and more while a ship is seen inside it.
---@param wormhole OwnWormhole
---@return number
local function depthOf(wormhole)
    local lane = wormhole.lane or wormhole.flownInto
    local view = lane and lane.view
    if not view or view.mouth <= 0 then return 1 end
    return math.max(1, view.shell / (view.mouth * lane.radius))
end

---Fills the values the shaders of the gas read (include/wormhole_gas).
---@param block ffi.cdata* The draw block
---@param wormhole OwnWormhole
---@param quality table
local function fill(block, wormhole, quality)
    local user = block.drawUser
    local frame, shape, free = wormhole.frame, wormhole.shape, block.mWorldIT
    wormhole:look(look)
    free[0], free[1], free[2], free[3] = depthOf(wormhole), look.calm, look.fray, look.pale
    free[4] = wormhole.nature and 1 or 0
    -- How the star lights the sky seen through it (include/space_fog spaceSkyLit)
    free[8], free[9], free[10], free[11], free[12], free[13], free[14], free[15] = RenderCoreSystem:skyLook()
    user[0], user[1], user[2], user[3] = shape.x, shape.y, shape.z, wormhole:radius()
    user[4], user[5], user[6], user[7] = frame.f.x, frame.f.y, frame.f.z, wormhole.time % 1000
    user[8], user[9], user[10], user[11] = frame.r.x, frame.r.y, frame.r.z, wormhole.seed
    user[12], user[13], user[14], user[15] = look.gather, look.open, look.loose, look.old
    user[16], user[17], user[18], user[19] = wormhole.bow, wormhole.hull, wormhole.kind, look.streams
    local pixel = 2 * math.tan(math.rad(CameraManager:getFov()) * 0.5) / RenderCoreSystem.ssResY
    user[20], user[21], user[22] = look.bend,
        math.max(math.floor(STEPS * quality.maxSteps), LEAST_STEPS), pixel
    user[23] = quality.maxSteps >= BENDS_FROM and 1 or 0
    user[24], user[25], user[26], user[27] = look.glow, look.ring, shape.disc, 1 - shape.point
end

local target, gasBlock, openingBlock

---Draws the gas of a wormhole, and the picture behind it bent, over the lit picture. Outside any pass.
---@param wormhole OwnWormhole
local function drawOver(wormhole)
    local core, quality = RenderCoreSystem, RenderCoreSystem:travelVolumeQuality()
    local noise, detail = core:fogNoise(), core.litDetail
    if not noise or not detail then return end
    local w = math.max(1, math.ceil(core.ssResX / quality.resolution))
    local h = math.max(1, math.ceil(core.ssResY / quality.resolution))
    if not target or target.w ~= w or target.h ~= h then
        target = { w = w, h = h, tex = Tex2D.Create(w, h, TexFormat.RGBA16F) }
    end
    local buffers, depth = core.buffers, core.buffers[Enums.BufferName.zBufferL]:mipView(0)

    local pass = Renderer:beginPass(core:colorPassDesc("Wormhole.gas", target.tex, 0, true))
    local shader = Cache.Shader("fullscreen_ray", "light/wormhole_gas")
    pass:setPipeline(Pipelines.get(shader, FULL))
    pass:setInputs(
        depth, Samplers.Point,                   -- texDepth
        noise:view(), Samplers.LinearMipRepeat)  -- fogNoise
    gasBlock = gasBlock or shader:blockType("DrawBlock")
    fill(pass:alloc(gasBlock), wormhole, quality)
    pass:drawFullscreen()
    pass:finish()

    local scene, out = buffers[Enums.BufferName.buffer0], buffers[Enums.BufferName.buffer2]
    pass = Renderer:beginPass(core:colorPassDesc("Wormhole.opening", out, 0, false))
    shader = Cache.Shader("fullscreen_ray", "light/wormhole_opening")
    pass:setPipeline(Pipelines.get(shader, FULL))
    pass:setInputs(
        depth, Samplers.Point,                       -- texDepth
        scene:mipView(0), Samplers.LinearClamp,      -- texScene
        target.tex:mipView(0), Samplers.LinearClamp, -- texGas
        detail:mipView(0), Samplers.LinearClamp,     -- texDetail
        noise:view(), Samplers.LinearMipRepeat)      -- fogNoise
    openingBlock = openingBlock or shader:blockType("DrawBlock")
    fill(pass:alloc(openingBlock), wormhole, quality)
    pass:drawFullscreen()
    pass:finish()
    buffers[Enums.BufferName.buffer0], buffers[Enums.BufferName.buffer2] = out, scene
end

local pointMesh, pointShader, pointBlock

---Draws the points of light of the wormholes far off.
---@param all OwnWormhole[]
local function drawPoints(all)
    local pass
    for _, wormhole in ipairs(all) do
        local shape = wormhole.shape
        local light = shape and shape.point > 0 and shape.isAhead and wormhole:look(look).light or 0
        if light > 0.002 then
            if not pointMesh then
                pointMesh = Primitive.Billboard(-1, -1, 1, 1)
                pointShader = Cache.Shader("billboard/jumpfx_draw", "effect/jumpfx_draw")
                pointBlock = pointShader:blockType("DrawBlock")
            end
            if not pass then
                pass = Renderer:currentPass()
                pass:setPipeline(Pipelines.get(pointShader, Pipelines.Additive))
            end
            local b = pass:alloc(pointBlock)
            local m, u, c = b.mWorld, b.drawUser, POINT.color
            for i = 0, 15 do m[i] = i % 5 == 0 and 1 or 0 end
            m[12], m[13], m[14] = shape.x, shape.y, shape.z
            local swell = 0.75 + 0.25 * math.sin(wormhole.time * 2 * math.pi / POINT.swellS + wormhole.seed)
            u[0], u[1], u[2], u[3] = c[1], c[2], c[3], 4
            u[4] = math.max(POINT.size * wormhole.frame.radius, POINT.angle * shape.away)
            u[5], u[6], u[7] = 0, 1, POINT.strength * light * swell * shape.point
            u[8], u[9] = wormhole.time * 0.1 % 1000, wormhole.seed
            pass:drawMesh(pointMesh)
        end
    end
end

---@param blendMode BlendMode
function OwnWormholeSystem:render(blendMode)
    if not self.all[1] or not CameraManager:getActiveCameraEntity() then return end
    if blendMode == BlendMode.Additive then return drawPoints(self.all) end
    if blendMode ~= BlendMode.Disabled then return end
    local eye = CameraManager:getEye()
    -- The farthest first: a nearer one bends what is behind it, another wormhole too.
    local n = 0
    for _, wormhole in ipairs(self.all) do
        local shape = shapeOf(wormhole, eye)
        if shape.isAhead and shape.point < 1 then
            n = n + 1
            shapes[n] = wormhole
            local open = wormhole:look(look).open
            if open > 0.002 and shape.disc < 1 and not wormhole.nature then
                local frame = wormhole.frame
                GateGuideSystem.drawBack(shape, wormhole:radius(), frame.f, frame.r, open, wormhole.seed)
            end
        end
    end
    for i = #shapes, n + 1, -1 do shapes[i] = nil end
    if n > 1 then table.sort(shapes, function(a, b) return a.shape.away > b.shape.away end) end
    for i = 1, n do
        local wormhole = shapes[i]
        RenderCoreSystem:addOverLit(function() drawOver(wormhole) end)
    end
end

---Keeps the render entity that draws them, and the tunnels that show through them.
function OwnWormholeSystem:onPreRender()
    if not self.all[1] then return end
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        self.drawer = Entity.Create("OwnWormholes",
            Rendering.Render(function(_, blendMode) self:render(blendMode) end,
                { BlendMode.Disabled, BlendMode.Additive }))
    end
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    for _, wormhole in ipairs(self.all) do
        shapeOf(wormhole, eye)
        tendLane(wormhole, eye)
    end
end

return OwnWormholeSystem()
