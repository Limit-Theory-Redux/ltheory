local Registry = require("Core.ECS.Registry")
local Entity = require("Core.ECS.Entity")
local Backdrop = require("Render.Backdrop")
local Cache = require("Render.Cache")
local Pipelines = require("Render.Pipelines")
local Primitive = require("Shared.Generation.Meshes.Primitive")
local Rendering = require("Modules.Rendering.Components")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
local NaturalWormhole = require("Modules.Travel.Managers.NaturalWormhole")

-- Design: doc/script/travel-and-weather.md

---The wormholes nobody made (`NaturalWormhole`): `add` puts one into the system. Moves them on and draws them over
---the lit picture:
---
---  - how light runs round one, traced for one line of rays from where the eye is (light/wormhole_rays);
---  - its gas, at a share of the resolution (light/wormhole_veil);
---  - the other sky in it and our own bent round it (light/wormhole_ball);
---  - the stars of both, each as a point where its bent light shows (vertex/wormhole_star): for the nearest one;
---  - from far off a point of light in the other sky's colour.
---
---Behind the eye nothing of it is drawn. The Volumetric Quality setting says how fine its gas is, and whether the
---picture itself is bent or the sky alone.
---@class NaturalWormholeSystem
---@overload fun(self: NaturalWormholeSystem): NaturalWormholeSystem class internal
---@overload fun(): NaturalWormholeSystem class external
local NaturalWormholeSystem = Class("NaturalWormholeSystem", function(self)
    ---@type NaturalWormhole[]
    self.all = {}
    self.made = 0
    EventBus:subscribe(Event.PostSim, self, self.onPostSim)
    EventBus:subscribe(Event.PreRender, self, self.onPreRender)
end)

-- How far out light is bent (the ball's radii), and how far its gas reaches (the wormhole's).
local REACH, GAS_REACH = 5, 4.2
-- Its radius over its distance: all of it gives way to a point of light from the first to the second.
local POINT_FROM, POINT_ALL = 1 / 500, 1 / 1100
-- The least angle the point of light is seen under (radians), its size there (radii) and how bright it is.
local POINT = { angle = 0.0035, size = 4, strength = 0.35 }
-- The least radius of the ball on the screen the stars are bent round it at (pixels): each sky's are drawn twice.
local STARS_FROM = 3
-- The rays' table (include/wormhole_rays, RAY_COUNT).
local RAY_COUNT = 512
-- The bending width in the M of its shape.
local WIDTH_IN_M = 1.42953
-- How finely its gas is drawn, by the volumes' quality: steps of a ray for each it takes there, and the least of them;
-- and the least of the volumes' it bends the picture itself from.
local STEPS, LEAST_STEPS, BENDS_FROM = 1.2, 18, 20
-- How bright the other system's sky and its stars are in it, against our own.
local SKY_GAIN, STAR_GAIN = 1.25, 1.4
-- The way in: the throat grows by so many radii as the eye comes from the first to the second of so many radii off,
-- and the tunnel's mist fills it from the third to the fourth.
local GROWS_BY, GROWS_FROM, GROWS_TO, MIST_FROM, MIST_ALL = 5, 2.4, 1.15, 1.35, 1.02
local MIST = 0.8

local FULL = { vertex = VertexLayout.Fullscreen }

-- Reused every frame.
local look = {} ---@type NaturalWormholeLook
local shapes = {}

---Has its pipelines made ahead: compiling them as the first one comes near would be a long frame.
function NaturalWormholeSystem.prewarm()
    RenderCoreSystem:warm("post", { "fullscreen_ray", "light/wormhole_veil" }, FULL)
    RenderCoreSystem:warm("post", { "fullscreen_ray", "light/wormhole_ball" }, FULL)
    RenderCoreSystem:warm("additive", { "wormhole_star", "sky_star" }, Pipelines.Additive)
    RenderCoreSystem:warm("additive", { "billboard/jumpfx_draw", "effect/jumpfx_draw" }, Pipelines.Additive)
end

---Puts a wormhole into the system.
---@param spec { mouth: Position, radius: number, sky: EmptyComponent, isStable: boolean, seed: number?,
---left: number?, opens: boolean? } `sky`: the other system's (`Skybox.CreateDistant`)
---@return NaturalWormhole
function NaturalWormholeSystem:add(spec)
    self.made = self.made + 1
    local seed = spec.seed or (self.made * 7.31) % 61
    local a, z = seed * 2.399, 0.55 + 0.35 * math.sin(seed * 1.7)
    local flat = math.sqrt(1 - z * z)
    local wormhole = NaturalWormhole({ id = "natural" .. self.made, mouth = spec.mouth, radius = spec.radius,
        sky = spec.sky, isStable = spec.isStable, left = spec.left, opens = spec.opens, seed = seed,
        kind = (seed * 0.61803398875) % 1, axis = Vec3f(flat * math.cos(a), z, flat * math.sin(a)) })
    self.all[#self.all + 1] = wormhole
    return wormhole
end

---Frees what a wormhole is drawn with; its sky is its maker's.
---@param wormhole NaturalWormhole
local function free(wormhole)
    if wormhole.rays then wormhole.rays:free() end
    wormhole.rays = nil
end

---Takes one away.
---@param wormhole NaturalWormhole
function NaturalWormholeSystem:remove(wormhole)
    free(wormhole)
    for i, other in ipairs(self.all) do
        if other == wormhole then return table.remove(self.all, i) end
    end
end

---Forgets all of them (the system or the game ended).
function NaturalWormholeSystem:clear()
    for _, wormhole in ipairs(self.all) do free(wormhole) end
    self.all = {}
    Backdrop.bent = nil
    if self.drawer and Registry:hasEntity(self.drawer) then Registry:destroyEntity(self.drawer) end
    self.drawer = nil
end

---@param e EventData
function NaturalWormholeSystem:onPostSim(e)
    local dt = e:deltaTime()
    if dt <= 0 or not self.all[1] then return end
    for i = #self.all, 1, -1 do
        self.all[i]:advance(dt)
        if self.all[i].phase == "over" then self:remove(self.all[i]) end
    end
end

---How far a value is between two of its marks (0..1).
local function between(x, from, to) return Math.SmoothStep3(Math.Clamp01((x - from) / (to - from))) end

---How far out from the throat's end the ball of the radius `r` lies (radii; `rise` in light/wormhole_rays).
---@param r number
---@param m number
---@return number
local function outFrom(r, m)
    local lo, hi = 0, r + 4
    for _ = 1, 40 do
        local s = 0.5 * (lo + hi)
        local x = 2 * s / (math.pi * m)
        if 1 + m * (x * math.atan(x) - 0.5 * math.log(1 + x * x)) > r then hi = s else lo = s end
    end
    return 0.5 * (lo + hi)
end

---How a wormhole is drawn from where the eye is now.
---@param wormhole NaturalWormhole
---@param eye Position
---@return table shape
local function shapeOf(wormhole, eye)
    local m, radius = wormhole.mouth, wormhole.radius
    local s = wormhole.shape or {}
    wormhole.shape = s
    wormhole:look(look)
    s.x, s.y, s.z = m.x - eye.x, m.y - eye.y, m.z - eye.z
    s.away = math.max(math.sqrt(s.x * s.x + s.y * s.y + s.z * s.z), 1e-9)
    s.point = between(radius / s.away, POINT_FROM, POINT_ALL)
    -- From where the ball's own radius is 1; the eye is never in it.
    s.radii = math.max(s.away / (radius * math.max(look.size, 1e-3)), 1.01)
    s.reach = math.min(REACH, s.radii * 0.999)
    s.length = look.length + GROWS_BY * between(s.radii, GROWS_FROM, GROWS_TO)
    s.mist = MIST * between(s.radii, MIST_FROM, MIST_ALL)
    local view = CameraManager.activeCameraTransform
    local f = view and view:getRot():getForward()
    s.isAhead = not f or s.x * f.x + s.y * f.y + s.z * f.z > -GAS_REACH * radius
    return s
end

---The angle a pixel in the middle of the view spans (radians).
---@return number
local function pixelAngle()
    return 2 * math.tan(math.rad(CameraManager:getFov()) * 0.5) / RenderCoreSystem.ssResY
end

---Fills the values its shaders read (include/wormhole_rays).
---@param user ffi.cdata*
---@param wormhole NaturalWormhole
---@param quality table
---@param stars integer|nil Which stars it is for
local function fill(user, wormhole, quality, stars)
    local shape, z, x = wormhole.shape, wormhole.axis, wormhole.across
    wormhole:look(look)
    user[0], user[1], user[2], user[3] = shape.x, shape.y, shape.z, wormhole.radius
    user[4], user[5], user[6], user[7] = z.x, z.y, z.z, wormhole.time % 1000
    user[8], user[9], user[10], user[11] = x.x, x.y, x.z, wormhole.seed
    user[12], user[13], user[14], user[15] = look.trouble, look.gas, wormhole.kind, look.wobble
    user[16], user[17] = shape.radii, shape.reach
    user[18] = math.min(math.max(math.floor(STEPS * quality.maxSteps), LEAST_STEPS), 64)
    user[19] = pixelAngle()
    user[20], user[21], user[22] = 1 - shape.point, SKY_GAIN, shape.mist
    user[23] = quality.maxSteps >= BENDS_FROM and 1 or 0
    user[24], user[25], user[26], user[27] = look.surge, look.size, stars or 0, STAR_GAIN
end

local gas, raysBlock, veilBlock, ballBlock, starBlock

---Traces how light runs round it from where the eye is.
---@param wormhole NaturalWormhole
local function traceRays(wormhole)
    if not wormhole.rays then
        wormhole.rays = Tex2D.Create(RAY_COUNT, 2, TexFormat.RGBA32F,
            { usage = bit.bor(TexUsage.Data, TexUsage.Attachment) })
        wormhole.raysDesc = RenderPassDesc.Create("Wormhole.rays")
        wormhole.raysDesc:color(0, wormhole.rays:view(), LoadOp.Clear, 0, 0, 0, 0)
    end
    wormhole:look(look)
    local shape, m = wormhole.shape, look.width / WIDTH_IN_M
    local pass = Renderer:beginPass(wormhole.raysDesc)
    local shader = Cache.Shader("fullscreen_ndc", "light/wormhole_rays")
    pass:setPipeline(Pipelines.get(shader, FULL))
    raysBlock = raysBlock or shader:blockType("RayParams")
    local p = pass:alloc(raysBlock)
    p.rays.x, p.rays.y, p.rays.z, p.rays.w = shape.radii, outFrom(shape.radii, m), m, shape.length
    p.reach.x, p.reach.y, p.reach.z, p.reach.w = shape.reach, 0, 0, 0
    pass:drawFullscreen()
    pass:finish()
end

---Draws a wormhole over the lit picture. Outside any pass.
---@param wormhole NaturalWormhole
local function drawOver(wormhole)
    local core, quality = RenderCoreSystem, RenderCoreSystem:travelVolumeQuality()
    local noise, detail, sky = core:fogNoise(), core.litDetail, wormhole.sky
    if not noise or not detail then return end
    traceRays(wormhole)
    local w = math.max(1, math.ceil(core.ssResX / quality.resolution))
    local h = math.max(1, math.ceil(core.ssResY / quality.resolution))
    if not gas or gas.w ~= w or gas.h ~= h then
        gas = { w = w, h = h, tex = Tex2D.Create(w, h, TexFormat.RGBA16F) }
    end
    local buffers, depth = core.buffers, core.buffers[Enums.BufferName.zBufferL]:mipView(0)

    local pass = Renderer:beginPass(core:colorPassDesc("Wormhole.veil", gas.tex, 0, true))
    local shader = Cache.Shader("fullscreen_ray", "light/wormhole_veil")
    pass:setPipeline(Pipelines.get(shader, FULL))
    pass:setInputs(
        depth, Samplers.Point,                      -- texDepth
        noise:view(), Samplers.LinearMipRepeat,     -- fogNoise
        sky.envMap:view(), Samplers.LinearMipClamp, -- texFar
        wormhole.rays:view(), Samplers.Point)       -- texRays
    veilBlock = veilBlock or shader:blockType("DrawBlock")
    fill(pass:alloc(veilBlock).drawUser, wormhole, quality)
    pass:drawFullscreen()
    pass:finish()

    local scene, out = buffers[Enums.BufferName.buffer0], buffers[Enums.BufferName.buffer2]
    pass = Renderer:beginPass(core:colorPassDesc("Wormhole.ball", out, 0, false))
    shader = Cache.Shader("fullscreen_ray", "light/wormhole_ball")
    pass:setPipeline(Pipelines.get(shader, FULL))
    pass:setInputs(
        depth, Samplers.Point,                      -- texDepth
        scene:mipView(0), Samplers.LinearClamp,     -- texScene
        gas.tex:mipView(0), Samplers.LinearClamp,   -- texGas
        detail:mipView(0), Samplers.LinearClamp,    -- texDetail
        noise:view(), Samplers.LinearMipRepeat,     -- fogNoise
        sky.envMap:view(), Samplers.LinearMipClamp, -- texFar
        wormhole.rays:view(), Samplers.Point)       -- texRays
    ballBlock = ballBlock or shader:blockType("DrawBlock")
    fill(pass:alloc(ballBlock).drawUser, wormhole, quality)
    pass:drawFullscreen()
    pass:finish()
    buffers[Enums.BufferName.buffer0], buffers[Enums.BufferName.buffer2] = out, scene
end

---Draws the stars of both skies where the bent light shows them.
---@param wormhole NaturalWormhole
local function drawStars(wormhole)
    local own, quality = Backdrop.sky, RenderCoreSystem:travelVolumeQuality()
    if not wormhole.rays then return end
    local shader = Cache.Shader("wormhole_star", "sky_star")
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    starBlock = starBlock or shader:blockType("DrawBlock")
    wormhole:look(look)
    for which = 0, 3 do
        local maps = which < 2 and own or which >= 2 and wormhole.sky
        if maps and maps.through and (which < 2 or look.size > 0) then
            pass:setInputs(
                maps.through:view(), Samplers.LinearClamp, -- through
                wormhole.rays:view(), Samplers.Point)      -- texRays
            local b = pass:alloc(starBlock)
            fill(b.drawUser, wormhole, quality, which)
            b.drawScale.x = Config.gen.skyStarBrightness * (which < 2 and Backdrop.starGain or 1)
            pass:drawMesh(maps.stars)
        end
    end
end

local pointMesh, pointShader, pointBlock

---Draws the point of light one far off is.
---@param wormhole NaturalWormhole
local function drawPoint(wormhole)
    local shape = wormhole.shape
    wormhole:look(look)
    if not pointMesh then
        pointMesh = Primitive.Billboard(-1, -1, 1, 1)
        pointShader = Cache.Shader("billboard/jumpfx_draw", "effect/jumpfx_draw")
        pointBlock = pointShader:blockType("DrawBlock")
    end
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(pointShader, Pipelines.Additive))
    local b = pass:alloc(pointBlock)
    local m, u = b.mWorld, b.drawUser
    for i = 0, 15 do m[i] = i % 5 == 0 and 1 or 0 end
    m[12], m[13], m[14] = shape.x, shape.y, shape.z
    local c = wormhole.sky.shape and wormhole.sky.shape.palette.body or { 0.5, 0.6, 1 }
    local most = math.max(c[1], c[2], c[3], 1e-6)
    u[0], u[1], u[2], u[3] = c[1] / most, c[2] / most, c[3] / most, 4
    u[4] = math.max(POINT.size * wormhole.radius, POINT.angle * shape.away)
    u[5], u[6], u[7] = 0, 1, POINT.strength * shape.point * math.min(1, look.size + look.surge) * (1 + look.surge)
    u[8], u[9] = wormhole.time * 0.1 % 1000, wormhole.seed
    pass:drawMesh(pointMesh)
end

---@param blendMode BlendMode
function NaturalWormholeSystem:render(blendMode)
    if not self.all[1] or not CameraManager:getActiveCameraEntity() then return end
    if blendMode == BlendMode.Additive then
        local nearest = shapes[#shapes]
        if nearest and Backdrop.bent then drawStars(nearest) end
        for _, wormhole in ipairs(self.all) do
            if wormhole.shape and wormhole.shape.point > 0 and wormhole.shape.isAhead then drawPoint(wormhole) end
        end
        return
    end
    if blendMode ~= BlendMode.Disabled then return end
    for i = 1, #shapes do
        local wormhole = shapes[i]
        RenderCoreSystem:addOverLit(function() drawOver(wormhole) end)
    end
end

---Keeps the render entity that draws them, and what is drawn of them this frame.
function NaturalWormholeSystem:onPreRender()
    Backdrop.bent = nil
    for i = #shapes, 1, -1 do shapes[i] = nil end
    if not self.all[1] then return end
    if not (self.drawer and Registry:hasEntity(self.drawer)) then
        self.drawer = Entity.Create("NaturalWormholes",
            Rendering.Render(function(_, blendMode) self:render(blendMode) end))
    end
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    for _, wormhole in ipairs(self.all) do
        local shape = shapeOf(wormhole, eye)
        if shape.isAhead and shape.point < 1 then shapes[#shapes + 1] = wormhole end
    end
    -- The farthest first: a nearer one bends what is behind it, another wormhole too.
    if #shapes > 1 then table.sort(shapes, function(a, b) return a.shape.away > b.shape.away end) end
    local nearest = shapes[#shapes]
    if not nearest or not RenderCoreSystem:fogNoise() then return end
    local s = nearest.shape
    if 1 / (s.radii * pixelAngle()) < STARS_FROM then return end
    local sine = math.min(s.reach / s.radii, 1)
    Backdrop.bent = { x = s.x / s.away, y = s.y / s.away, z = s.z / s.away, w = math.sqrt(1 - sine * sine) }
end

return NaturalWormholeSystem()
