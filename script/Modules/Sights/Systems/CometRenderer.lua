local Cache = require("Render.Cache")
local Pipelines = require("Render.Pipelines")
local CameraManager = require("Modules.Cameras.Managers.CameraManager")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")

-- Design: doc/script/big-sights.md

---Draws a comet's coma and tails over the lit picture (light/comet_tails), and from close by what streams off its core
---(light/comet_jets, marched at a share of the resolution by the Volumetric Quality setting). Nothing is drawn while
---it is out of the picture.
local CometRenderer = {}

-- How far the jets are marched (core radii), from how near they show and from how near in full.
local REACH, JETS_FROM, JETS_FULL = 90, 1500, 300
-- The most steps of a ray through them, for each the travel drive's gas takes at the same quality.
local STEPS = 8
-- The coma: how far out it is thick, as a share of the distance the eye is at, in core radii at least and in tail
-- lengths at most; and how strong it is close by, where the eye is in it, over from how far.
local COMA_SEEN, COMA_LEAST, COMA_MOST = 0.04, 8, 0.026
local COMA_NEAR, COMA_FROM, COMA_FULL = 0.03, 100, 3000
-- How strong the tails are from the core, and from how far off they show in full (core radii; tail lengths): the eye
-- in the head looks along all of them at once.
local TAIL_NEAR, TAIL_FROM, TAIL_FULL = 0.05, 1500, 0.45
-- How far the gas tail lags behind the way straight from the star.
local LAG = 0.06

local FULL = { vertex = VertexLayout.Fullscreen }
local OVER = { vertex = VertexLayout.Fullscreen, blend = BlendMode.PreMultAlpha }

---Has its pipelines made ahead: compiling them as a comet comes into view was a long frame.
function CometRenderer.prewarm()
    RenderCoreSystem:warm("post", { "fullscreen_ray", "light/comet_tails" }, OVER)
    RenderCoreSystem:warm("post", { "fullscreen_ray", "light/comet_jets" }, FULL)
end

---How far a value is between two of its marks (0..1), on a log scale.
local function between(x, from, to)
    return Math.SmoothStep3(Math.Clamp01(math.log(math.max(x, 1e-9) / from) / math.log(to / from)))
end

local tailBlock, jetBlock, target
local at, sight = {}, nil

---Whether any of the comet can be in the picture: the ball round its tails is ahead of the eye and not beside the view.
---@param comet CometSpec
---@return boolean
local function inView(comet)
    local reach, a = comet.length, comet.away
    local x, y, z = at.x + a[1] * reach * 0.7, at.y + a[2] * reach * 0.7, at.z + a[3] * reach * 0.7
    reach = reach * 1.5
    local d = math.sqrt(x * x + y * y + z * z)
    if d <= reach then return true end
    local f = CameraManager:getViewRot():getForward()
    local core = RenderCoreSystem
    -- Half the picture's diagonal
    local half = math.tan(math.rad(CameraManager:getFov()) * 0.5) * math.sqrt(1 + (core.ssResX / core.ssResY) ^ 2)
    local off = math.acos(math.max(-1, math.min(1, (x * f.x + y * f.y + z * f.z) / d)))
    return off < math.atan(half) + math.asin(reach / d)
end

---@param noise Tex3D
---@param spec SightSpec
---@param away number How far the core is
local function drawTails(noise, spec, away)
    local core, comet = RenderCoreSystem, spec.comet
    local buffers = core.buffers
    local pass = Renderer:beginPass(core:colorPassDesc("Comet.tails", buffers[Enums.BufferName.buffer0], 0, false))
    local shader = Cache.Shader("fullscreen_ray", "light/comet_tails")
    pass:setPipeline(Pipelines.get(shader, OVER))
    pass:setInputs(
        buffers[Enums.BufferName.zBufferL]:mipView(0), Samplers.Point,  -- texDepth
        noise:view(), Samplers.LinearMipRepeat)                         -- fogNoise
    tailBlock = tailBlock or shader:blockType("DrawBlock")
    local u, a, s, L, Rn = pass:alloc(tailBlock).drawUser, comet.away, comet.side, comet.length, spec.radius
    local tails = TAIL_NEAR + (1 - TAIL_NEAR) * between(away, TAIL_FROM * Rn, TAIL_FULL * L)
    local coma = COMA_NEAR + (comet.coma - COMA_NEAR) * between(away, COMA_FROM * Rn, COMA_FULL * Rn)
    u[0], u[1], u[2], u[3] = at.x, at.y, at.z, Rn
    u[4], u[5], u[6], u[7] = a[1], a[2], a[3], L
    u[8], u[9], u[10], u[11] = s[1], s[2], s[3], comet.dust * tails
    u[12], u[13] = coma, math.max(COMA_LEAST * Rn, math.min(COMA_SEEN * away, COMA_MOST * L))
    u[14], u[15] = comet.ion * tails, spec.seed % 997 * 0.137
    local x, y, z = a[1] + s[1] * LAG, a[2] + s[2] * LAG, a[3] + s[3] * LAG
    local n = 1 / math.sqrt(x * x + y * y + z * z)
    u[16], u[17], u[18] = x * n, y * n, z * n
    u[19] = 2 * math.tan(math.rad(CameraManager:getFov()) * 0.5) / core.ssResY
    pass:drawFullscreen()
    pass:finish()
end

---@param noise Tex3D
---@param spec SightSpec
---@param strength number How much of them shows (0..1)
local function drawJets(noise, spec, strength)
    local core, comet, quality = RenderCoreSystem, spec.comet, RenderCoreSystem:travelVolumeQuality()
    local w = math.max(1, math.ceil(core.ssResX / quality.resolution))
    local h = math.max(1, math.ceil(core.ssResY / quality.resolution))
    if not target or target.w ~= w or target.h ~= h then
        target = { w = w, h = h, tex = Tex2D.Create(w, h, TexFormat.RGBA16F) }
    end
    local buffers, depth = core.buffers, core.buffers[Enums.BufferName.zBufferL]:mipView(0)
    local pass = Renderer:beginPass(core:colorPassDesc("Comet.jets", target.tex, 0, false))
    local shader = Cache.Shader("fullscreen_ray", "light/comet_jets")
    pass:setPipeline(Pipelines.get(shader, FULL))
    pass:setInputs(
        depth, Samplers.Point,                   -- texDepth
        noise:view(), Samplers.LinearMipRepeat)  -- fogNoise
    jetBlock = jetBlock or shader:blockType("DrawBlock")
    local u, a, s = pass:alloc(jetBlock).drawUser, comet.away, comet.side
    u[0], u[1], u[2], u[3] = at.x, at.y, at.z, spec.radius
    u[4], u[5], u[6], u[7] = a[1], a[2], a[3], REACH
    u[8], u[9], u[10], u[11] = s[1], s[2], s[3], comet.jets * strength
    u[12], u[13], u[14], u[15] = strength, STEPS * quality.maxSteps, spec.seed % 63 * 0.1, spec.seed % 997 * 0.137
    pass:drawFullscreen()
    pass:finish()

    local scene, out = buffers[Enums.BufferName.buffer0], buffers[Enums.BufferName.buffer2]
    pass = Renderer:beginPass(core:colorPassDesc("Comet.apply", out, 0, false))
    pass:setPipeline(Pipelines.get(Cache.Shader("fullscreen_ray", "light/drive_gas_apply"), FULL))
    pass:setInputs(
        scene:mipView(0), Samplers.LinearClamp,       -- texScene
        depth, Samplers.LinearClamp,                  -- texDepth
        target.tex:mipView(0), Samplers.LinearClamp)  -- texGas
    pass:drawFullscreen()
    pass:finish()
    buffers[Enums.BufferName.buffer0], buffers[Enums.BufferName.buffer2] = out, scene
end

-- Outside any pass, over the lit picture.
local function drawOver()
    local spec, noise = sight, RenderCoreSystem:fogNoise()
    if not spec or not noise then return end
    local away = math.sqrt(at.x * at.x + at.y * at.y + at.z * at.z)
    drawTails(noise, spec, away)
    local near = 1 - between(away, JETS_FULL * spec.radius, JETS_FROM * spec.radius)
    if near > 0.002 and not CameraManager:isBehind(at.x, at.y, at.z, REACH * spec.radius) then
        drawJets(noise, spec, near)
    end
end

---In the opaque pass: asks for the comet to be drawn over the lit picture of this frame.
---@param spec SightSpec
function CometRenderer.draw(spec)
    if not CameraManager:getActiveCameraEntity() then return end
    local eye = CameraManager:getEye()
    at.x, at.y, at.z = spec.x - eye.x, spec.y - eye.y, spec.z - eye.z
    if not inView(spec.comet) then return end
    sight = spec
    RenderCoreSystem:addOverLit(drawOver)
end

---Lets go of its target.
function CometRenderer.clear() target, sight = nil, nil end

return CometRenderer
