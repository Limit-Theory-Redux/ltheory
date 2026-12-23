local Registry           = require("Core.ECS.Registry")
local QuickProfiler      = require("Shared.Tools.QuickProfiler")
local CameraManager      = require("Modules.Cameras.Managers.CameraManager")
local RenderComp         = require("Modules.Rendering.Components").Render
local PointLightSystem   = require("Modules.Rendering.Systems.PointLightSystem")
local LightManager       = require("Modules.Rendering.Managers.LightManager")
local RigidBodyComponent = require("Modules.Physics.Components.RigidBodyComponent")
local Cache              = require("Render.Cache")
local Pipelines          = require("Render.Pipelines")
local ffi                = require("ffi")

local TONEMAPPER_IDS = {
    [Enums.Tonemappers.Linear]        = 0,
    [Enums.Tonemappers.Reinhard]      = 1,
    [Enums.Tonemappers.ACES]          = 2,
    [Enums.Tonemappers.Filmic]        = 3,
    [Enums.Tonemappers.Uncharted2]    = 4,
    [Enums.Tonemappers.Lottes]        = 5,
    [Enums.Tonemappers.Uchimura]      = 6,
    [Enums.Tonemappers.GranTurismo]   = 7,
    [Enums.Tonemappers.NarkowiczACES] = 8,
    [Enums.Tonemappers.ReinhardExt]   = 9,
    [Enums.Tonemappers.ReinhardLum]   = 10,
    [Enums.Tonemappers.AgX]           = 11,
    [Enums.Tonemappers.Illustris]     = 12,
    [Enums.Tonemappers.LimitTheory]   = 13,
}

local SPLIT_TONE_FIELDS = {
    { "grade1", "grade1u", "grade1v", "grade1d" },
    { "grade2", "grade2u", "grade2v", "grade2d" },
    { "grade3", "grade3u", "grade3v", "grade3d" },
}

---@class (exact) SplitToneGrade
---@field enable boolean|nil
---@field strength number|nil
---@field points number[][]
---@field across number[][]
---@field up number[][]
---@field diagonal number[][]

---@param p ffi.cdata*|table<string, { x: number, y: number, z: number }>
---@param grade SplitToneGrade
local function packSplitTone(p, grade)
    for i, f in ipairs(SPLIT_TONE_FIELDS) do
        for k, src in ipairs({ grade.points[i], grade.across[i], grade.up[i], grade.diagonal[i] }) do
            local v = p[f[k]]
            v.x, v.y, v.z = src[1], src[2], src[3]
        end
    end
end

-- Pipeline states of the fullscreen passes (post-processing, lighting,
-- present). The vertex shader (`fullscreen_ndc`, `fullscreen_ray`) maps the
-- built-in unit quad to the viewport, so no state besides blending matters.
---@type PipelineState
local FullscreenState = { vertex = VertexLayout.Fullscreen }

-- Captures run on a fixed time step and must not depend on GPU timing (see
-- `updateAutoExposureTarget`); the latency is the frames in flight.
local CAPTURE_DETERMINISTIC = os.getenv('MERIDIAN_CAPTURE') ~= nil
local TIMED_PASSES_ENV = os.getenv('MERIDIAN_TIMED_PASSES')
local CAPTURE_READBACK_FRAMES = 3
-- Auto-exposure: the sample grid over the read mip, how fast each read's
-- target is eased into the last, and the max log-exposure slew rate per second
local GRID_COLS, GRID_ROWS = 64, 36
local TARGET_EASE = 1.0
local MAX_EXPOSURE_RATE = 0.15
---@type PipelineState
local FullscreenAdditive = { vertex = VertexLayout.Fullscreen, blend = BlendMode.Additive }

-- Descriptors of the scene passes are cached per texture set. The buffers are
-- swapped between passes (buffer0/buffer1/buffer2), so a few distinct sets
-- recur; anything beyond this is a stale set from before a resize.
local MAX_CACHED_DESCS = 4

-- Largest texture side the device accepts: `max_texture_dimension_2d` of the
-- `wgpu::Limits::default()` that `window/wgpu_render.rs` requests. The
-- supersampled scene buffers must fit in it.
local MAX_TEXTURE_DIMENSION = 8192
local RENDER_SCALE_MIN = 0.5
local RENDER_SCALE_MAX = 1.0

---@return integer physX, integer physY, integer logicalY
local function windowDimensions()
    local logical = Window:size()
    local physical = Window.physicalSize and Window:physicalSize() or logical
    return math.max(1, math.floor(physical.x)),
        math.max(1, math.floor(physical.y)),
        math.max(1, math.floor(logical.y))
end

-- Scratch for `buildPassLists`: out-param of RigidBody:getPos (double precision),
-- reused across entities and frames to avoid per-entity allocation.
local scratchPos = Position()

-- Scene pass labels (the GPU timings report passes by label): the names of
-- `Enums.RenderingPasses`, filled by `registerPasses`
---@type table<integer, string>
local PASS_NAMES = {}

--- Profiling: draw the material types with a `timedPass` in passes of their
--- own (`Config.render.debug.timedPasses`, env MERIDIAN_TIMED_PASSES).
---@return boolean
local function timedPassesOn()
    if TIMED_PASSES_ENV then return TIMED_PASSES_ENV ~= '0' end
    return Config.render.debug.timedPasses == true
end

---@class (exact) RenderCorePassSpec
---@field name string
---@field bufferOrder BufferName[]
---@field clear { color?: number[], depth?: number }
---@field descs { textures: Tex2D[], desc: RenderPassDesc }[]

---@class (exact) RenderCoreRenderFnEntry
---@field fn fun(entity: Entity, blendMode: BlendMode)
---@field entity Entity
---@field last boolean drawn after the pass's meshes (RenderComponent:drawLast)

---@class RenderCoreRenderFnList
---@field n integer
---@field [integer] RenderCoreRenderFnEntry

---@class (exact) RenderCoreLightRect
---@field light PointLightData
---@field rx number
---@field ry number
---@field rz number
---@field x integer|nil
---@field y integer|nil
---@field w integer|nil
---@field h integer|nil
---@field near number

---@class (exact) ColorLutEntry
---@field tex Tex3D
---@field size integer

--- A scene pass of its own for one material type's draws (profiling).
---@class (exact) RenderCoreTimedList
---@field list SceneList
---@field blend BlendMode   the bucket it draws in
---@field spec RenderCorePassSpec its scene pass spec (the bucket pass's attachments, kept contents)
---@field used boolean      it has draws this frame
---@field entity Entity|nil the entity of its last transform
---@field index integer     that transform

-- Local-space bounding sphere radius around the origin covering all meshes
-- in a RenderComponent's `meshes` list (weak-keyed so unloaded entities drop).
---@type table<MeshWithMaterial[], number>
local meshBounds = setmetatable({}, { __mode = 'k' })

---@param meshes MeshWithMaterial[]
---@return number
local function boundOf(meshes)
    local r = meshBounds[meshes]
    if r then return r end
    r = 0
    for i = 1, #meshes do
        local mesh = meshes[i].mesh
        local c = mesh:getCenter()
        local mr = c:length() + mesh:getRadius()
        if mr > r then r = mr end
    end
    meshBounds[meshes] = r
    return r
end

--- One transform of `list` for the entity with the rigid body `rb` of scale
--- `scale` (nil: no bounds, never culled): the body's camera-relative
--- to-world matrix, its cull sphere centre and its scale, and the fade.
---@param list SceneList
---@param rb RigidBody|nil
---@param scale number
---@param eye Position
---@param fade number
---@return integer index
local function fillTransform(list, rb, scale, eye, fade)
    local t = list:addTransform()
    if rb then
        rb:getPos(scratchPos)
        t.cx, t.cy, t.cz = scratchPos.x - eye.x, scratchPos.y - eye.y, scratchPos.z - eye.z
        t.scale = scale
        rb:getToWorldMatrixInto(eye, t.world)
    else
        t.cx, t.cy, t.cz = 0, 0, 0
        t.scale = -1
        local m = t.world.m
        m[0], m[5], m[10], m[15] = 1, 1, 1, 1
    end
    t.fade = fade
    return t.index
end

-- What the speed effects (`motionFx`) do to the post filters, per 1.0 of
-- extra: the filters' own looks are subtle constants (radial blur ~24 px at
-- the edges, aberration a 3 px colour smear), so extra strength alone barely
-- shows.
local MOTION_BLUR_REACH = 4           -- radial blur streak length, x the setting's
local MOTION_ABERRATION_SPLIT = 0.016 -- red/blue split, share of the distance from the centre
-- The UI backdrop blur, in quarter-size texels: taps each side and the
-- Gaussian's width (two rounds of it, horizontal then vertical)
local BACKDROP_BLUR_RADIUS = 10
local BACKDROP_BLUR_WIDTH = 6

---@class (exact) RenderCorePostSettings
---@field aberration { enable: boolean, strength: number }
---@field bloom { enable: boolean, radius: number, threshold: number, knee: number, spread: number, haze: number, glow: number, glowTint: number[] }
---@field sharpen { enable: boolean, strength: number }
---@field radialblur { enable: boolean, strength: number, scanlines: number, center: number[] }
---@field tonemap { enable: boolean, mode: string, exposure: number, autoExpose: { enable: boolean, speedUp: number, speedDown: number, minTarget: number, maxTarget: number }, limitTheory: { k: number, power: number, scale: number, black: number, toe: number, keepHue: number }, lut: { file: string, strength: number }, splitTone: SplitToneGrade }
---@field vignette { enable: boolean, strength: number, hardness: number, beforeCurve: boolean }
---@field fxaa { enable: boolean, strength: number, edgeThreshold: number, edgeThresholdMin: number }
---@field dither { enable: boolean, strength: number }
---@field colorgrade { enable: boolean, mode: string, preExposure: number, temperature: number, tint: number, saturation: number, contrast: number, brightness: number, vibrance: number, lift: number[], gamma: number[], gain: number[] }
---@field film { enable: boolean, grain: number }

---@class (exact) RenderCoreMotionFx
---@field aberration number
---@field vignette number
---@field radialBlur number
---@field blurCenterX number
---@field blurCenterY number
---@field blurClearX number
---@field blurClearY number
---@field blurClearRadius number
---@field travelDrive number
---@field driveSpeed number
---@field ringX number
---@field ringY number
---@field ringRadius number
---@field travelFlash number
---@field ringDistance number

---@class (exact) RenderCoreSystem
---@field profiler QuickProfiler
---@field settings { downSampleRate: number, showBuffers: boolean, cullFace: boolean, deferredLighting: boolean, frustumCulling: boolean }
---@field scene SceneList
---@field timedLists table<string, RenderCoreTimedList>
---@field cullStats { submitted: integer, visible: integer, culled: integer, dotted: integer, dots: integer }
---@field postSettings RenderCorePostSettings
---@field motionFx RenderCoreMotionFx
---@field autoExposure { current: number, target: number, ticket: ReadbackTicket|nil, ticketAge: integer|nil }
---@field ds integer
---@field buffers table<BufferName, Tex2D>
---@field backdropBuffers Tex2D[]
---@field presentDesc RenderPassDesc
---@field level integer
---@field frameHistoryLength integer
---@field currentFPS number
---@field currentFrameTime number
---@field smoothFPS number
---@field smoothFrameTime number
---@field smoothFactor number
---@field currentPass RenderingPassName|nil
---@field directionalLights { dir: Vec3f, color: Vec3f }[]|nil
---@field debugPhysics Physics|nil
---@field frameCounter integer|nil
---@field backbufferX integer
---@field backbufferY integer
---@field logicalY integer
---@field resX integer
---@field resY integer
---@field ssResX integer
---@field ssResY integer
---@field dsResX integer
---@field dsResY integer
---@field postShadersWarm boolean|nil
---@field passRenderFns RenderCoreRenderFnList
---@field passDescCache table<Tex2D, table<string, table<integer, RenderPassDesc>>>
---@field passes table<RenderingPassName, RenderCorePassSpec>
---@field shaderClock number seconds of frames drawn, wrapped every hour (`shaderTime` in the shaders)
---@field frameTimes number[]
---@field lumSamples number[]|nil
---@field luts table<string, ColorLutEntry>|nil
---@field autoExposureMid Tex2D|nil
---@field autoExposureBuffer Tex2D|nil
---@overload fun(self): RenderCoreSystem
---@overload fun(): RenderCoreSystem
local RenderCoreSystem = Class("RenderCoreSystem", function(self)
    require("Shared.Definitions.MaterialDefs")

    self:registerVars()
    self:registerPasses()
end)

function RenderCoreSystem:registerVars()
    self.profiler        = QuickProfiler("RenderCoreSystem", false, false)
    self.shaderClock     = 0

    -- The supersampling rate is a player setting: `GameState.render.superSampleRate`
    -- (saved in user.ini, see `fittingSuperSampleRate`).
    self.settings        = {
        downSampleRate  = Config.render.general.downSampleRate,
        showBuffers     = Config.render.debug.showBuffers,
        cullFace        = Config.render.renderState.cullFace,
        deferredLighting = Config.render.general.deferredLighting ~= false,
        frustumCulling  = Config.render.general.frustumCulling,
    }

    -- What the scene passes draw: filled once per frame by `buildPassLists`
    -- (entries are reused in place), then culled, sorted and emitted per pass
    -- by `SceneList:submit`. Render-fn entities are kept apart in
    -- `passRenderFns` (tracked via an explicit `.n` count, since a reused
    -- table can have stale entries past the current frame's count).
    self.scene         = SceneList.Create()
    self.passRenderFns = { n = 0 }
    -- Profiling (`Config.render.debug.timedPasses`): the draws of material
    -- types with a `timedPass`, in scene passes of their own, by pass label
    ---@type table<string, RenderCoreTimedList>
    self.timedLists = {}
    self.cullStats = { submitted = 0, visible = 0, culled = 0, dotted = 0, dots = 0 }

    self.postSettings    = {
        aberration = Config.render.postFx.aberration,
        bloom      = Config.render.postFx.bloom,
        sharpen    = Config.render.postFx.sharpen,
        radialblur = Config.render.postFx.radialblur,
        tonemap    = Config.render.postFx.tonemap,
        vignette   = Config.render.postFx.vignette,
        fxaa       = Config.render.postFx.fxaa,
        dither     = Config.render.postFx.dither,
        colorgrade = Config.render.postFx.colorgrade,
        film       = Config.render.postFx.film,
    }

    -- Extra strengths on top of the post settings, set every frame by
    -- whoever wants them (SpeedFeelSystem); all 0 means the settings alone.
    -- Kept apart from Config so nothing here ends up in the saved settings.
    -- Points are on screen: 0..1, y down (the filters' uv has y up).
    self.motionFx        = {
        aberration  = 0,   -- added to the aberration strength, plus a colour split
        vignette    = 0,   -- a round vignette on top (0..1, 1 = black edges)
        radialBlur  = 0,   -- added to the radial blur strength, also lengthens it
        blurCenterX = 0.5, -- where the radial blur streaks from (0..1: the ship
        blurCenterY = 0.5, -- on screen, or where it's heading in first person)
        blurClearX  = 0.5, -- a disc the radial blur leaves sharp (the travel
        blurClearY  = 0.5, -- drive's bubble); radius as a share of the screen
        blurClearRadius = 0, -- height, 0 = none
        travelDrive = 0,   -- travel drive overlay intensity (0..1, 0 = off)
        driveSpeed  = 1,   -- the travel drive multiplier, for the overlay
        ringX       = 0.5, -- the overlay's ring on screen (0..1, y down)
        ringY       = 0.5,
        ringRadius  = 0.15, -- its radius, share of the screen height
        travelFlash = 0,   -- a blink over the overlay (leaving travel mode)
        ringDistance = 1e30, -- game units from the camera to the ring: what's closer hides it
    }

    self.autoExposure    = {
        current = 1.0, -- current adapted exposure
        target  = 1.0, -- what we're adapting toward this frame
        ticket  = nil, -- the luminance readback in flight (S8: `readAsync` of a small mip of buffer0)
    }

    local physX, physY, logicalY = windowDimensions()
    self.backbufferX, self.backbufferY = physX, physY
    self.logicalY = logicalY
    local renderScale = self:effectiveRenderScale()
    self.resX = math.max(1, math.min(MAX_TEXTURE_DIMENSION, math.floor(physX * renderScale + 0.5)))
    self.resY = math.max(1, math.min(MAX_TEXTURE_DIMENSION, math.floor(physY * renderScale + 0.5)))
    self.ssResX, self.ssResY, self.dsResX, self.dsResY =
        self:bufferSizes(self.resX, self.resY, self:fittingSuperSampleRate(self.resX, self.resY))

    self.ds              = 4  -- downsample factor for bloom (matches old pipeline)

    self.buffers         = {}
    -- Single-color-attachment pass descriptors, cached per texture (weak, so
    -- a resized-away buffer takes its descriptors with it); see `colorPassDesc`.
    ---@type table<Tex2D, table<string, table<integer, RenderPassDesc>>>
    local passDescCache = setmetatable({}, { __mode = 'k' })
    self.passDescCache   = passDescCache
    self:initializeBuffers()
    self.passes = {}
    self.level = 0

    -- FPS tracking
    self.frameTimes = {}          -- table storing recent frame times
    self.frameHistoryLength = 100 -- track last 100 frames
    self.currentFPS = 0
    self.currentFrameTime = 0
    self.smoothFPS = 0
    self.smoothFrameTime = 0
    self.smoothFactor = 0.035 -- smaller = smoother, slower to react

    -- For injection
    self.currentPass = nil
end

--- Toggle frustum culling at runtime (e.g. for A/B comparison).
---@param enable boolean
function RenderCoreSystem:setFrustumCulling(enable)
    self.settings.frustumCulling = enable
end

---@return { culled: integer, submitted: integer, visible: integer }
function RenderCoreSystem:getCullStats()
    return self.cullStats
end

--- The scene buffers' sizes in whole texels for a window of `rx` x `ry`: the
--- supersampled ones, and the downsampled ones for bloom. A rate that does not
--- divide the window evenly (a 1.5x supersample, a 1366 / 4 downsample) would
--- otherwise hand the engine a fraction, which it truncates while the passes'
--- viewports kept the fraction.
---@param rx integer
---@param ry integer
---@param ssRate number
---@return integer ssx, integer ssy, integer dsx, integer dsy
function RenderCoreSystem:bufferSizes(rx, ry, ssRate)
    local ds = self.settings.downSampleRate
    return math.floor(rx * ssRate), math.floor(ry * ssRate),
        math.max(1, math.floor(rx / ds)), math.max(1, math.floor(ry / ds))
end

-- The full-screen filters the post chain can run. Effects that only switch on
-- in play (the travel drive overlay, the radial blur) would otherwise compile
-- their shader on the frame they first show: a 40-170 ms hitch.
local POST_FILTERS = {
    'aberration', 'bloomcomposite', 'bloompre', 'blur', 'colorgrade', 'dither',
    'downsample', 'downsample4', 'film', 'fxaa', 'identity', 'radialblur', 'sharpen_cas',
    'tonemap', 'traveldrive', 'vignette',
}

--- Compiles every post filter shader and its pipeline up front (once).
function RenderCoreSystem:warmPostShaders()
    if self.postShadersWarm then return end
    self.postShadersWarm = true
    Profiler.Begin('Render.WarmPostShaders')
    for i = 1, #POST_FILTERS do
        Pipelines.get(Cache.Shader('fullscreen_ndc', 'filter/' .. POST_FILTERS[i]), FullscreenState)
    end
    Profiler.End()
end

function RenderCoreSystem:initializeBuffers()
    self:warmPostShaders()
    ---@param x integer
    ---@param y integer
    ---@param fmt TexFormat
    ---@return Tex2D
    local function create(x, y, fmt)
        local t = Tex2D.Create(x, y, fmt, { mips = true })
        -- A depth buffer has nothing to clear here (the opaque pass clears it).
        if not TexFormat.IsDepth(fmt) then t:clear(0, 0, 0, 0) end
        t:genMipmap()
        return t
    end

    self.buffers = {
        [Enums.BufferName.buffer0]   = create(self.ssResX, self.ssResY, TexFormat.RGBA16F),
        [Enums.BufferName.buffer1]   = create(self.ssResX, self.ssResY, TexFormat.RGBA16F),
        [Enums.BufferName.buffer2]   = create(self.ssResX, self.ssResY, TexFormat.RGBA16F),
        [Enums.BufferName.zBuffer]   = create(self.ssResX, self.ssResY, TexFormat.Depth32F),
        [Enums.BufferName.zBufferL]  = create(self.ssResX, self.ssResY, TexFormat.R32F),
        [Enums.BufferName.dsBuffer0] = create(self.dsResX, self.dsResY, TexFormat.RGBA16F),
        [Enums.BufferName.dsBuffer1] = create(self.dsResX, self.dsResY, TexFormat.RGBA16F),
    }
    require("Shared.Rendering.PlanetMaterials").setSceneDepth(self.buffers[Enums.BufferName.zBufferL])
    -- The blurred scene behind frosted UI panels (`uiBackdrop`): a quarter of the window
    local bx, by = math.max(1, math.floor(self.resX / 4)), math.max(1, math.floor(self.resY / 4))
    self.backdropBuffers = {
        Tex2D.Create(bx, by, TexFormat.RGBA16F),
        Tex2D.Create(bx, by, TexFormat.RGBA16F),
    }
    -- Dedicated auto-exposure downsample targets (no mip chains): two-stage
    -- `filter/downsample4` from buffer0 -> 256x144 RGBA16F -> 64x36 RGBA8.
    if not self.autoExposureMid then
        self.autoExposureMid = Tex2D.Create(GRID_COLS * 4, GRID_ROWS * 4, TexFormat.RGBA16F)
    end
    if not self.autoExposureBuffer then
        self.autoExposureBuffer = Tex2D.Create(GRID_COLS, GRID_ROWS, TexFormat.RGBA8)
    end
end

function RenderCoreSystem:registerPasses()
    for name, id in pairs(Enums.RenderingPasses) do PASS_NAMES[id] = tostring(name) end
    -- Fixed-function state (blend, culling, depth) is not part of a pass: every
    -- scene draw brings its pipeline (see `Render.Pipelines` for the state of
    -- each pass), so a pass is only its attachments and load ops.
    ---@param clear { color: number[]|nil, depth: number|nil }|nil nil keeps the contents (LoadOp.Load)
    ---@param name RenderingPassName
    ---@param bufs BufferName[] the buffers it draws to, in order
    local function pass(name, bufs, clear)
        self.passes[name] = { name = PASS_NAMES[name], bufferOrder = bufs, clear = clear or {}, descs = {} }
    end

    pass(Enums.RenderingPasses.Opaque,
        { Enums.BufferName.buffer0, Enums.BufferName.buffer1, Enums.BufferName.zBufferL, Enums.BufferName.zBuffer },
        { color = { 0, 0, 0, 0 }, depth = 1 })

    pass(Enums.RenderingPasses.Additive,
        { Enums.BufferName.buffer0, Enums.BufferName.zBuffer })

    pass(Enums.RenderingPasses.Alpha,
        { Enums.BufferName.buffer0, Enums.BufferName.zBuffer })

    -- The window: one backbuffer pass that draws the final image.
    self.presentDesc = RenderPassDesc.Create('Present')
end

--- The `RenderPassDesc` of a scene pass for the current buffers: color
--- attachments in `bufferOrder` order, the depth-format buffer as depth.
---@param spec RenderCorePassSpec scene pass spec made by `registerPasses`
---@return RenderPassDesc
function RenderCoreSystem:scenePassDesc(spec)
    local buffers = self.buffers
    local order = spec.bufferOrder
    local descs = spec.descs
    for _, entry in ipairs(descs) do
        local same = true
        for i = 1, #order do
            if entry.textures[i] ~= buffers[order[i]] then
                same = false
                break
            end
        end
        if same then return entry.desc end
    end

    local desc = RenderPassDesc.Create(spec.name)
    ---@type Tex2D[]
    local textures = {}
    local colorIndex = 0
    local c = spec.clear.color
    local d = spec.clear.depth
    for i = 1, #order do
        local tex = buffers[order[i]]
        textures[i] = tex
        if TexFormat.IsDepth(tex:getFormat()) then
            desc:depth(tex:view(), d and LoadOp.Clear or LoadOp.Load, d or 1.0)
        else
            if c then
                desc:color(colorIndex, tex:view(), LoadOp.Clear, c[1], c[2], c[3], c[4])
            else
                desc:color(colorIndex, tex:view(), LoadOp.Load, 0, 0, 0, 0)
            end
            colorIndex = colorIndex + 1
        end
    end

    if #descs >= MAX_CACHED_DESCS then
        table.remove(descs, 1)
    end
    descs[#descs + 1] = { textures = textures, desc = desc }
    return desc
end

--- Begin a scene pass on the current buffers.
---@param name RenderingPassName
---@return RenderPass
function RenderCoreSystem:beginScenePass(name)
    Renderer:setShaderTime(self.shaderClock)
    return Renderer:beginPass(self:scenePassDesc(self.passes[name]))
end

---@param data EventData
function RenderCoreSystem:render(data)
    Profiler.Begin('RenderCore.render')
    -- Track frame time
    local dt = data:deltaTime() -- already in your code
    table.insert(self.frameTimes, dt)
    -- Frame time, not the wall clock: a capture's frames are all the same length,
    -- so what moves with the clock is the same in every run
    self.shaderClock = (self.shaderClock + dt) % 3600

    -- Keep only last N frames
    if #self.frameTimes > self.frameHistoryLength then
        table.remove(self.frameTimes, 1)
    end

    self:handleResize()

    -- Only the final present draws to the window, in its own backbuffer pass.
    ClipRect.PushDisabled()
    CameraManager:updateViewMatrix()
    CameraManager:updateProjectionMatrix(self.resX, self.resY)
    CameraManager:beginDraw()

    -- Refresh the generic ECS light snapshot once per frame. All render passes
    -- (including reusable diagnostics) consume this same snapshot.
    PointLightSystem:update(dt)

    -- Collect what the scene passes draw once (each pass submits its bucket).
    self:buildPassLists(dt)

    -- Opaque Pass
    Profiler.Begin('Render.Opaque')
    self.currentPass = Enums.RenderingPasses.Opaque
    do
        local pass = self:beginScenePass(self.currentPass)
        self:renderInOrder(pass, BlendMode.Disabled)
        pass:finish()
        self:renderTimed(BlendMode.Disabled)
    end
    Profiler.End() -- Render.Opaque

    -- Deferred Lighting Pass
    if self.settings.deferredLighting then
        Profiler.Begin('Render.Lighting.Deferred')
        self:deferredLighting()
        Profiler.End() -- Render.Lighting.Deferred
    end

    -- Additive Pass
    Profiler.Begin('Render.Additive')
    self.currentPass = Enums.RenderingPasses.Additive
    do
        local pass = self:beginScenePass(self.currentPass)
        self:renderInOrder(pass, BlendMode.Additive)
        pass:finish()
        self:renderTimed(BlendMode.Additive)
    end
    Profiler.End() -- Render.Additive

    -- Alpha Pass
    Profiler.Begin('Render.Alpha')
    self.currentPass = Enums.RenderingPasses.Alpha
    do
        local pass = self:beginScenePass(self.currentPass)
        self:renderInOrder(pass, BlendMode.Alpha)
        pass:finish()
        self:renderTimed(BlendMode.Alpha)
    end
    Profiler.End() -- Render.Alpha

    local scene, st = self.scene, self.cullStats
    st.submitted, st.visible, st.culled = scene:getSubmitted(), scene:getVisible(), scene:getCulled()
    st.dotted, st.dots = scene:getDottedCount(), scene:getDotCount()

    -- Post-processing chain
    -- HDR passes (linear scene-referred light)
    Profiler.Begin('Render.Post.Downsample')
    self:downsampleForPost()
    Profiler.End()

    Profiler.Begin('Render.Post.Aberration')
    self:aberration()
    Profiler.End()

    Profiler.Begin('Render.Post.Bloom')
    self:bloom(self.postSettings.bloom.radius)
    Profiler.End()

    Profiler.Begin('Render.Post.Tonemap')
    self:tonemap(dt)
    Profiler.End()

    -- LDR passes (display-referred [0, 1])
    Profiler.Begin('Render.Post.ColorGrade')
    self:colorgrade()
    Profiler.End()

    Profiler.Begin('Render.Post.FXAA')
    self:fxaa()
    Profiler.End()

    Profiler.Begin('Render.Post.Sharpen')
    self:sharpen()
    Profiler.End()

    Profiler.Begin('Render.Post.TravelDrive')
    self:travelDrive()
    Profiler.End()

    Profiler.Begin('Render.Post.Vignette')
    self:vignette()
    Profiler.End()

    Profiler.Begin('Render.Post.RadialBlur')
    self:radialBlur()
    Profiler.End()

    Profiler.Begin('Render.Post.Film')
    self:film()
    Profiler.End()

    Profiler.Begin('Render.Post.Dither')
    self:dither()
    Profiler.End()

    Profiler.Begin('Render.UI.Backdrop')
    self:uiBackdrop()
    Profiler.End()

    Profiler.Begin('Render.Present')
    self.presentDesc:backbuffer(self.backbufferX, self.backbufferY, LoadOp.Load, 0, 0, 0, 1)
    do
        local pass = Renderer:beginPass(self.presentDesc)
        if self.settings.showBuffers then
            self:presentAll(pass, self.backbufferX, self.backbufferY)
        else
            self:present(pass)
        end
        pass:finish()
    end
    Profiler.End()

    ClipRect.Pop()

    self.currentPass = nil

    -- Compute average frametime and FPS
    local sum = 0
    for _, t in ipairs(self.frameTimes) do
        sum = sum + t
    end
    self.currentFrameTime = sum / #self.frameTimes
    self.currentFPS       = math.floor(1 / self.currentFrameTime)

    -- Smooth with exponential moving average
    self.smoothFrameTime  = self.smoothFrameTime + (self.currentFrameTime - self.smoothFrameTime) * self.smoothFactor
    self.smoothFPS        = self.smoothFPS + (self.currentFPS - self.smoothFPS) * self.smoothFactor

    Profiler.End() -- RenderCore.render
end

function RenderCoreSystem:handleResize()
    local physX, physY, logicalY = windowDimensions()
    self.backbufferX, self.backbufferY = physX, physY
    self.logicalY = logicalY
    local renderScale = self:effectiveRenderScale()
    local rx = math.max(1, math.min(MAX_TEXTURE_DIMENSION, math.floor(physX * renderScale + 0.5)))
    local ry = math.max(1, math.min(MAX_TEXTURE_DIMENSION, math.floor(physY * renderScale + 0.5)))
    local ssRate = self:fittingSuperSampleRate(rx, ry)
    local ssx, ssy, dsx, dsy = self:bufferSizes(rx, ry, ssRate)

    if self.resX ~= rx or self.resY ~= ry or self.ssResX ~= ssx or self.ssResY ~= ssy then
        if ssRate ~= GameState.render.superSampleRate then
            Log.Warn("Supersampling %sx does not fit a %dx%d render target (texture limit %d), using %sx",
                GameState.render.superSampleRate, rx, ry, MAX_TEXTURE_DIMENSION, ssRate)
        end
        self.resX, self.resY = rx, ry
        self.ssResX, self.ssResY = ssx, ssy
        self.dsResX, self.dsResY = dsx, dsy
        local hadBuffers = self.buffers ~= nil
        self:initializeBuffers()
        -- The buffers just replaced hold hundreds of megabytes of GPU memory
        -- (several screen-sized float targets with mips, supersampled) and
        -- only go when the Lua collector finalizes them, which a heap that
        -- barely grew may not run for a long while: a window dragged through
        -- many sizes would fill the GPU. Collect now (resizes are rare).
        if hadBuffers then
            collectgarbage('collect')
            collectgarbage('collect') -- the second pass runs the finalizers
        end
    end

    -- Post-processing samples explicit mip views (`downsampleForPost` picks the level)
    self.level = 0
end

--- Clamped 3D render scale relative to physical display pixels. Invalid
--- persisted values (nil, NaN, Inf, non-number) fall back to 1.0.
---@return number
function RenderCoreSystem:effectiveRenderScale()
    local scale = GameState.render.renderScale
    if type(scale) ~= "number" or scale ~= scale or scale == math.huge or scale == -math.huge then
        return 1.0
    end
    return math.max(RENDER_SCALE_MIN, math.min(RENDER_SCALE_MAX, scale))
end

--- The supersampling rate the scene buffers use for a window of the given
--- size. The scene renders at this multiple of the window size per axis and
--- is resolved down before post-processing.
---
--- The player's rate is `GameState.render.superSampleRate` (1 = off, 2 or 4;
--- the Graphics settings page sets it, user.ini keeps it). A change takes
--- effect on the next frame: `handleResize` reallocates the buffers. The rate
--- is halved until the buffers fit the device's texture size limit (halving
--- keeps a power of two one, which `downsampleForPost` needs).
---@param rx integer window width
---@param ry integer window height
---@return number
function RenderCoreSystem:fittingSuperSampleRate(rx, ry)
    local rate = GameState.render.superSampleRate
    if not (type(rate) == "number" and rate >= 1) then
        rate = 1 -- a broken user.ini value (0, negative, text) must not make empty buffers
    end
    while rate > 1 and math.max(rx, ry) * rate > MAX_TEXTURE_DIMENSION do
        rate = math.max(1, rate / 2)
    end
    return rate
end

--- The timed list of a material's type (profiling), made on first use: a
--- scene pass labelled `<bucket pass>.<timedPass>` on the attachments of its
--- bucket's pass, keeping their contents.
---@param material MaterialInstance
---@return RenderCoreTimedList
function RenderCoreSystem:timedList(material)
    local bucketPass = (material.blend == BlendMode.Disabled and Enums.RenderingPasses.Opaque)
        or (material.blend == BlendMode.Additive and Enums.RenderingPasses.Additive)
        or Enums.RenderingPasses.Alpha
    local label = PASS_NAMES[bucketPass] .. "." .. material.timedPass
    local entry = self.timedLists[label]
    if not entry then
        local base = self.passes[bucketPass]
        entry = {
            list = SceneList.Create(),
            blend = material.blend,
            spec = { name = label, bufferOrder = base.bufferOrder, clear = {}, descs = {} },
            used = false,
            index = 0,
        }
        self.timedLists[label] = entry
    end
    return entry
end

--- Profiling: the timed lists of the bucket `blend`, each in its own pass,
--- after the bucket's pass.
---@param blend BlendMode
function RenderCoreSystem:renderTimed(blend)
    for _, entry in pairs(self.timedLists) do
        if entry.used and entry.blend == blend then
            local pass = Renderer:beginPass(self:scenePassDesc(entry.spec))
            entry.list:submit(pass, blend, self.settings.frustumCulling)
            pass:finish()
        end
    end
end

--- Draw one scene pass: the custom render fns, then the scene list's bucket
--- of the pass's blend mode.
---@param pass RenderPass the open pass
---@param blendMode BlendMode
function RenderCoreSystem:renderInOrder(pass, blendMode)
    local eye = CameraManager:getEye()

    if blendMode == BlendMode.Additive then
        PointLightSystem:renderDiagnostics(blendMode, eye)
    elseif blendMode == BlendMode.Alpha then
        self:renderPhysicsWireframes(eye)
        self:drawFarDots()
    end

    -- Custom render fns are called in every pass (their blend mode isn't
    -- queryable); they set their own pipeline. Mesh entities are in the scene
    -- list, so `submit` only touches the meshes that draw in this pass.
    local fns = self.passRenderFns
    Profiler.Begin('Render.Fns')
    for fi = 1, fns.n do
        local fnEntry = fns[fi]
        if not fnEntry.last then fnEntry.fn(fnEntry.entity, blendMode) end
    end
    Profiler.End()

    -- Frustum cull, sort by (pipeline, material, mesh) (alpha keeps insertion
    -- order), per-draw callbacks of the survivors, then the draws.
    Profiler.Begin('Render.Scene')
    self.scene:submit(pass, blendMode, self.settings.frustumCulling)
    Profiler.End()

    -- Render fns that draw over the pass's meshes (`drawLast`): engine plumes
    -- over planet rings and atmospheres, which test no depth. (With timed
    -- passes on, a profiling mode, the timed meshes still draw after these.)
    Profiler.Begin('Render.FnsLast')
    for fi = 1, fns.n do
        local fnEntry = fns[fi]
        if fnEntry.last then fnEntry.fn(fnEntry.entity, blendMode) end
    end
    Profiler.End()
end

--- Configure screen-space far-body dot substitution on `self.scene` for the
--- current viewport height, supersampling factor, and camera FOV.
function RenderCoreSystem:setFarDots()
    local cfg = Config.render.farDots
    if not cfg or not cfg.enabled or not self.resY or self.resY <= 0 then
        self.scene:setDots(0, 0, 0, 0)
        return
    end
    local ssY = self.ssResY or self.resY
    local ss = ssY / self.resY
    local tanHalf = math.tan(math.rad(CameraManager:getFov()) * 0.5)
    local pxPerRad = ssY / (2 * math.max(tanHalf, 1e-4))
    self.scene:setDots(
        (cfg.belowPx or 1.5) * ss,
        (cfg.abovePx or 2.25) * ss,
        (cfg.cullPx or 0.15) * ss,
        pxPerRad
    )
end

--- Draw queued far-body dots in the Alpha pass, tinted by the primary
--- directional light and scaled by `Config.render.farDots.brightness`.
function RenderCoreSystem:drawFarDots()
    if self.scene:getDotCount() == 0 then return end
    local cfg = Config.render.farDots
    local bright = (cfg and cfg.brightness) or 0.7
    local cr, cg, cb = bright, bright, bright
    local dir = self.directionalLights
    if dir and dir[1] and dir[1].color then
        local c = dir[1].color
        cr, cg, cb = c.x * bright, c.y * bright, c.z * bright
    end
    local ss = (self.resY and self.resY > 0) and ((self.ssResY or self.resY) / self.resY) or 1
    local minPx = ((cfg and cfg.minPx) or 1.0) * ss
    local footprint = (cfg and cfg.footprint) or 0.5
    self.scene:drawDots(Renderer, cr, cg, cb, minPx, footprint)
end

--- Collect what the scene passes draw, once per frame (the passes run 3x and
--- each submits its own bucket). One transform per mesh entity, written in
--- place by the rigid body, and one item per mesh. Culling, sorting and the
--- per-draw values happen in `SceneList:submit`.
---@param dt number|nil Frame delta time for dithered body fade-in
function RenderCoreSystem:buildPassLists(dt)
    local scene = self.scene
    local passRenderFns = self.passRenderFns

    local fadeCfg = Config.render.fade
    local fadeSeconds = (fadeCfg and fadeCfg.enabled) and (fadeCfg.seconds or 0) or 0
    scene:setFade(dt or 0, fadeSeconds)
    scene:reset()
    self:setFarDots()
    passRenderFns.n = 0
    local timed = timedPassesOn()
    for _, entry in pairs(self.timedLists) do
        entry.list:reset()
        entry.used = false
    end

    local eye = CameraManager:getEye()

    for entity in Registry:view(RenderComp) do
        local rend = entity:get(RenderComp)
        if not rend or not rend:isVisible() then goto next_entity end

        local renderFn = rend:getRenderFn()
        if renderFn then
            local n = passRenderFns.n + 1
            passRenderFns.n = n
            local fnEntry = passRenderFns[n]
            if not fnEntry then
                fnEntry = { fn = renderFn, entity = entity, last = rend:isDrawnLast() }
                passRenderFns[n] = fnEntry
            else
                fnEntry.fn = renderFn
                fnEntry.entity = entity
                fnEntry.last = rend:isDrawnLast()
            end
        elseif rend:getMeshes() then
            -- All meshes of an entity (hull/turrets/thrusters) share the same
            -- rigid-body transform: one transform, written straight into the
            -- list, serves them all (mWorldIT is derived once per transform
            -- when it draws).
            --
            -- Cull sphere centre: the rigid body's position, camera-relative
            -- to match the camera-relative render (CameraManager:beginDraw
            -- pushes eye = (0,0,0)). Plain double subtraction rather than
            -- Position:relativeTo(), which returns a boxed Vec3 by value.
            --
            -- `scale` is the factor mWorld carries (RigidBody::get_to_world_matrix
            -- multiplies by get_scale), so mesh-local extents are scaled by it
            -- to get world extents. No rigid body -> `scale = -1`, the "never
            -- cull" sentinel, and an identity transform.
            local meshes = rend:getMeshes()
            local bound = boundOf(meshes)
            local rbc = entity:get(RigidBodyComponent)
            local rb = rbc and rbc:getRigidBody() or nil
            local scale = rbc and rbc:getScale() or -1
            ---@type SceneTransform|nil
            local t = nil
            if rb then
                if rend.atOnce and rend:takeAppearAtOnce() then
                    scene:showNow(entity.id)
                end
                t = scene:addBody(rb, scale, eye, bound, entity.id)
                if not t then goto next_entity end
            elseif rend.atOnce then
                rend:takeAppearAtOnce()
            end

            local fadeVal = t and t.fade or 0.0
            local lodDistSq = 0.0
            if t then
                local d2 = t.cx * t.cx + t.cy * t.cy + t.cz * t.cz
                local worldRadius = bound * (scale > 0 and scale or 1.0)
                if worldRadius > 1e-3 then
                    lodDistSq = d2 / (worldRadius * worldRadius)
                else
                    lodDistSq = d2
                end
            end
            ---@type integer
            local index
            if t then
                index = t.index
            else
                index = fillTransform(scene, nil, -1, eye, 0.0)
            end
            for mi = 1, #meshes do
                local meshmat = meshes[mi]
                local mesh = meshmat.mesh
                if meshmat.lodMesh and t then
                    mesh = meshmat.lodMesh:get(lodDistSq) or mesh
                end
                local material = meshmat.material
                if timed and material.timedPass then
                    -- Its own list and transform (an entity's meshes share
                    -- one transform per list)
                    local entry = self:timedList(material)
                    if entry.entity ~= entity or not entry.used then
                        entry.index = fillTransform(entry.list, rb, scale, eye, fadeVal)
                        entry.entity = entity
                    end
                    entry.used = true
                    entry.list:addItem(entry.index, mesh, material, entity)
                else
                    scene:addItem(index, mesh, material, entity)
                end
            end
        end
        ::next_entity::
    end
end

-- Post-processing helpers
function RenderCoreSystem:swap()
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer1] =
        self.buffers[Enums.BufferName.buffer1], self.buffers[Enums.BufferName.buffer0]
end

--- Pass descriptor for rendering into mip `level` of `tex`, cached per
--- (texture, label, level, clear). `clear` selects LoadOp.Clear to transparent
--- black, otherwise the contents are kept (LoadOp.Load).
---@param label string
---@param tex Tex2D
---@param level integer
---@param clear boolean
---@return RenderPassDesc
function RenderCoreSystem:colorPassDesc(label, tex, level, clear)
    ---@type table<string, table<integer, RenderPassDesc>>|nil
    local byTex = self.passDescCache[tex]
    if not byTex then
        byTex = {}
        self.passDescCache[tex] = byTex
    end
    ---@type table<integer, RenderPassDesc>|nil
    local byLabel = byTex[label]
    if not byLabel then
        byLabel = {}
        byTex[label] = byLabel
    end
    local key = level * 2 + (clear and 1 or 0)
    ---@type RenderPassDesc|nil
    local desc = byLabel[key]
    if not desc then
        desc = RenderPassDesc.Create(label)
        desc:color(0, tex:mipView(level), clear and LoadOp.Clear or LoadOp.Load, 0, 0, 0, 0)
        byLabel[key] = desc
    end
    return desc
end

-- `Params` struct types of the filters, by shader name.
---@type table<string, ShaderBlockType<ShaderParams>>
local paramsTypes = {}

--- One post-processing filter pass: the current level of `buffer0` through
--- `filter/<fragName>` into the same level of `buffer1`, then the two swap.
--- `fill(p)` writes the filter's group-2 `Params` block (nil for a filter
--- without one). `extra` is a second sampled view (slot 1).
---@param fragName string
---@param fill fun(p: ShaderParams)|nil `p`: the shader's Params block (fields reflected from the shader)
---@param extra TexView|nil
function RenderCoreSystem:applyFilter(fragName, fill, extra)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/' .. fragName)
    local level = self.level or 0
    local target = self.buffers[Enums.BufferName.buffer1]
    local pass = Renderer:beginPass(self:colorPassDesc('Post.' .. fragName, target, level, false))

    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    local src = self.buffers[Enums.BufferName.buffer0]:mipView(level)
    if extra then
        pass:setInputs(src, Samplers.LinearClamp, extra, Samplers.LinearClamp)
    else
        pass:setInputs(src, Samplers.LinearClamp)
    end
    if fill then
        local T = paramsTypes[fragName]
        if not T then
            T = shader:blockType('Params')
            paramsTypes[fragName] = T
        end
        fill(pass:alloc(T))
    end
    pass:drawFullscreen()

    pass:finish()
    self:swap()
end

function RenderCoreSystem:downsampleForPost()
    if self.ssResX <= self.resX and self.ssResY <= self.resY then
        self.level = 0
        return
    end

    -- We need to resolve the supersampled buffer0 (ssResX x ssResY) down to screen res
    -- and optionally generate lower mips for post effects that might use them
    -- We'll do this in log2(superSampleRate) steps, building mips progressively

    local currentLevel = 0
    local currentSizeX = self.ssResX
    local currentSizeY = self.ssResY

    while currentSizeX > self.resX or currentSizeY > self.resY do
        currentLevel = currentLevel + 1
        currentSizeX = math.floor(currentSizeX / 2)
        currentSizeY = math.floor(currentSizeY / 2)

        -- Downsample level N-1 of buffer0 into level N of buffer1 (a bilinear
        -- resolve over the whole level)
        local target = self.buffers[Enums.BufferName.buffer1]
        local pass = Renderer:beginPass(self:colorPassDesc('Post.downsample', target, currentLevel, false))

        local shader = Cache.Shader('fullscreen_ndc', 'filter/downsample')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(currentLevel - 1), Samplers.LinearClamp)
        pass:drawFullscreen()
        pass:finish()

        -- Make the downsampled result the new "current" buffer0 for next post passes
        self:swap()
    end

    -- Final level is the one matching screen res
    self.level = currentLevel
end

--- Set directional lights for the scene (call before render)
---@param lights { dir: Vec3f, color: Vec3f }[] Array of { dir: Vec3f (normalized, toward scene), color: Vec3f }
function RenderCoreSystem:setDirectionalLights(lights)
    self.directionalLights = lights
end

--- Enable or disable the deferred lighting pass for the active scene
---@param enabled boolean
function RenderCoreSystem:setDeferredLightingEnabled(enabled)
    self.settings.deferredLighting = enabled == true
end

--- Physics world whose colliders the alpha pass draws while
--- GameState.debug.physics.drawWireframes is on.
---@param world Physics|nil
function RenderCoreSystem:setDebugPhysics(world)
    self.debugPhysics = world
end

--- Collider wireframes as debug lines in the open alpha pass.
---@param eye Position
function RenderCoreSystem:renderPhysicsWireframes(eye)
    if not (self.debugPhysics and GameState.debug.physics.drawWireframes) then return end
    self.debugPhysics:drawWireframes(eye)
end

-- The most point lights drawn in a frame (the nearest)
local MAX_POINT_LIGHTS = 64

-- `lightRects`' list and its entries, reused frame to frame
---@type RenderCoreLightRect[]
local rectPool = {}
---@type RenderCoreLightRect[]
local rectOut = {}

--- Puts the `k` nearest (by `near`) of `a[1..n]` first, in no order
--- (quickselect: a partial pass, not a full sort).
---@param a { near: number }[]
---@param n integer
---@param k integer
local function selectNearest(a, n, k)
    ---@type integer, integer
    local lo, hi = 1, n
    while hi > lo do
        local pivot = a[math.floor((lo + hi) / 2)].near
        ---@type integer, integer
        local i, j = lo, hi
        while i <= j do
            while a[i].near < pivot do i = i + 1 end
            while a[j].near > pivot do j = j - 1 end
            if i <= j then
                a[i], a[j] = a[j], a[i]
                i, j = i + 1, j - 1
            end
        end
        if k <= j then
            hi = j
        elseif k >= i then
            lo = i
        else
            return
        end
    end
end

--- The point lights to draw this frame and where: each on screen with the
--- rectangle its sphere covers in the lighting buffer (`x, y, w, h`; none
--- when it covers the eye or has no radius: the whole screen), the nearest
--- MAX_POINT_LIGHTS. A light whose sphere is wholly behind the eye or off
--- the screen is left out. The list and its entries are reused the next
--- frame.
---@param lights PointLightData[]
---@param eye Position
---@return RenderCoreLightRect[] `{ light, rx, ry, rz, x, y, w, h, near }`, rx.. camera-relative
function RenderCoreSystem:lightRects(lights, eye)
    local rot = CameraManager:getViewRot()
    local fwd, right, up = rot:getForward(), rot:getRight(), rot:getUp()
    local W, H = self.ssResX or self.resX, self.ssResY or self.resY
    local tanY = math.tan(math.rad(CameraManager:getFov()) / 2)
    local tanX = tanY * W / H
    local ex, ey, ez = eye.x, eye.y, eye.z
    local n = 0
    for _, light in ipairs(lights) do
        local lp = light.pos
        local rx, ry, rz = lp.x - ex, lp.y - ey, lp.z - ez
        local r = light.radius or 0
        local z = rx * fwd.x + ry * fwd.y + rz * fwd.z
        local dist = math.sqrt(rx * rx + ry * ry + rz * rz)
        local keep, px, py, pw, ph = false, nil, nil, nil, nil
        if r <= 0 or dist <= r * 1.05 then
            keep = true
        elseif z + r > 0 then
            local x = rx * right.x + ry * right.y + rz * right.z
            local y = rx * up.x + ry * up.y + rz * up.z
            -- The sphere's extent on screen, generous: its centre's
            -- projection, give or take its radius over its nearest depth
            local zn = math.max(z - r, 1e-6)
            local zc = math.max(z, zn)
            local sx0 = (x / zc - r / zn) / tanX
            local sx1 = (x / zc + r / zn) / tanX
            local sy0 = (y / zc - r / zn) / tanY
            local sy1 = (y / zc + r / zn) / tanY
            if z - r <= 0 then sx0, sx1, sy0, sy1 = -1, 1, -1, 1 end
            if sx1 >= -1 and sx0 <= 1 and sy1 >= -1 and sy0 <= 1 then
                local px0 = math.floor((math.max(sx0, -1) + 1) * 0.5 * W)
                local px1 = math.ceil((math.min(sx1, 1) + 1) * 0.5 * W)
                local py0 = math.floor((1 - math.min(sy1, 1)) * 0.5 * H)
                local py1 = math.ceil((1 - math.max(sy0, -1)) * 0.5 * H)
                if px1 > px0 and py1 > py0 then
                    keep, px, py, pw, ph = true, px0, py0, px1 - px0, py1 - py0
                end
            end
        end
        if keep then
            n = n + 1
            local entry = rectPool[n]
            if not entry then
                entry = { light = light, rx = rx, ry = ry, rz = rz, near = dist - r, x = px, y = py, w = pw, h = ph }
                rectPool[n] = entry
            else
                entry.light, entry.rx, entry.ry, entry.rz, entry.near = light, rx, ry, rz, dist - r
                entry.x, entry.y, entry.w, entry.h = px, py, pw, ph
            end
            rectOut[n] = entry
        end
    end
    if n > MAX_POINT_LIGHTS then
        selectNearest(rectOut, n, MAX_POINT_LIGHTS)
        n = MAX_POINT_LIGHTS
    end
    for i = #rectOut, n + 1, -1 do rectOut[i] = nil end
    return rectOut
end

-- Deferred lighting pass: global environment + directional + point lights
-- accumulate in one pass (additive pipelines after the global term), then
-- composite with albedo
function RenderCoreSystem:deferredLighting()
    local buffer0 = self.buffers[Enums.BufferName.buffer0]   -- albedo
    local buffer1 = self.buffers[Enums.BufferName.buffer1]   -- normals/material
    local buffer2 = self.buffers[Enums.BufferName.buffer2]   -- lighting accumulation
    local zBufferL = self.buffers[Enums.BufferName.zBufferL] -- linear depth

    local eye = CameraManager:getEye()
    local normalMat = buffer1:mipView(0)
    local depth = zBufferL:mipView(0)

    -- 1. Global lighting (environment from irMap/envMap)
    local pass = Renderer:beginPass(self:colorPassDesc('Lighting', buffer2, 0, true))
    local globalShader = Cache.Shader('fullscreen_ray', 'light/global')
    pass:setPipeline(Pipelines.get(globalShader, FullscreenState))
    -- texNormalMat, texDepth, texAlbedo (ship hulls: include/ship_brdf.glsl)
    pass:setInputs(normalMat, Samplers.LinearClamp, depth, Samplers.LinearClamp,
        buffer0:mipView(0), Samplers.LinearClamp)
    pass:drawFullscreen()

    -- 2. Directional lights (star - no distance falloff, like the sun)
    local directional = self.directionalLights
    if directional and #directional > 0 then
        local dirShader = Cache.Shader('fullscreen_ray', 'light/directional')
        pass:setPipeline(Pipelines.get(dirShader, FullscreenAdditive))
        local DirParams = dirShader:blockType('Params')
        for _, light in ipairs(directional) do
            local p = pass:alloc(DirParams)
            p.lightDir.x, p.lightDir.y, p.lightDir.z = light.dir.x, light.dir.y, light.dir.z
            p.lightColor.x, p.lightColor.y, p.lightColor.z = light.color.x, light.color.y, light.color.z
            pass:drawFullscreen()
        end
    end

    -- 3. Point lights (stations, engines, weapon effects, etc.): each only
    -- over the part of the screen its sphere covers (`lightRects`), at most
    -- MAX_POINT_LIGHTS, the nearest
    local pointLights = LightManager:getPointLights()
    if #pointLights > 0 then
        local pointShader = Cache.Shader('fullscreen_ray', 'light/point')
        pass:setPipeline(Pipelines.get(pointShader, FullscreenAdditive))
        local PointLight = pointShader:blockType('PointLight')
        for _, entry in ipairs(self:lightRects(pointLights, eye)) do
            local light = entry.light
            local p = pass:alloc(PointLight)
            p.positionRadius.x, p.positionRadius.y, p.positionRadius.z = entry.rx, entry.ry, entry.rz
            p.positionRadius.w = light.radius or 0.0
            p.colorIntensity.x, p.colorIntensity.y, p.colorIntensity.z = light.color.x, light.color.y, light.color.z
            p.colorIntensity.w = light.intensity or 1.0
            if light.dir then
                p.spotDirCone.x, p.spotDirCone.y, p.spotDirCone.z = light.dir.x, light.dir.y, light.dir.z
                p.spotDirCone.w = light.cone or 0.8
            end
            if entry.w then
                pass:setScissor(entry.x, entry.y, entry.w, entry.h)
            else
                pass:clearScissor()
            end
            pass:drawFullscreen()
        end
        pass:clearScissor()
    end
    pass:finish()

    -- 4. Composite: albedo * lighting -> buffer1 (reuse as temp)
    pass = Renderer:beginPass(self:colorPassDesc('Lighting.composite', buffer1, 0, false))
    local compShader = Cache.Shader('fullscreen_ray', 'light/composite')
    pass:setPipeline(Pipelines.get(compShader, FullscreenState))
    pass:setInputs(
        buffer0:mipView(0), Samplers.LinearClamp, -- texAlbedo
        depth, Samplers.LinearClamp,              -- texDepth
        buffer2:mipView(0), Samplers.LinearClamp) -- texLighting
    pass:drawFullscreen()
    pass:finish()

    -- Swap buffer1 (lit result) into buffer0 (main scene buffer)
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer1] =
        self.buffers[Enums.BufferName.buffer1], self.buffers[Enums.BufferName.buffer0]
end

---@param radius number
function RenderCoreSystem:bloom(radius)
    if not self.postSettings.bloom.enable then return end

    local blurScale = self.resY / math.max(1, self.logicalY)
    local scaledRadius = math.max(1, math.floor(radius * blurScale + 0.5))
    local width = radius * blurScale * 0.2
    local A = self.buffers[Enums.BufferName.dsBuffer0]
    local B = self.buffers[Enums.BufferName.dsBuffer1]

    -- Bright extract
    do
        local shader = Cache.Shader('fullscreen_ndc', 'filter/bloompre')
        local pass = Renderer:beginPass(self:colorPassDesc('Post.bloompre', A, 0, false))
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0), Samplers.LinearClamp)
        local T = paramsTypes['bloompre']
        if not T then
            T = shader:blockType('Params')
            paramsTypes['bloompre'] = T
        end
        local p = pass:alloc(T)
        p.size.x, p.size.y = self.resX, self.resY
        p.threshold = self.postSettings.bloom.threshold or 0.8
        p.knee = self.postSettings.bloom.knee or 0.4
        pass:drawFullscreen()
        pass:finish()
    end

    local settings = self.postSettings.bloom
    local tint = settings.glowTint or { 0.1, 0.3, 1.0, 0.15 }
    local glow = settings.glow or 0.0
    for _ = 1, 3 do
        self:blur(B, A, 1, 0, scaledRadius, width)
        self:blur(A, B, 0, 1, scaledRadius, width)

        self:applyFilter('bloomcomposite', function(p)
            p.spread = settings.spread or 0.15
            p.haze = settings.haze or 0.10
            p.glow = glow / 3
            p.glowTint.x, p.glowTint.y, p.glowTint.z, p.glowTint.w = tint[1], tint[2], tint[3], tint[4]
        end, A:mipView(0))
    end
end

--- The frosted glass behind UI panels (`Gui:setBackdropBlur`): the final
--- image a quarter of its size, blurred wide, handed to the GUI for this
--- frame's panels.
function RenderCoreSystem:uiBackdrop()
    local A, B = self.backdropBuffers[1], self.backdropBuffers[2]
    local shader = Cache.Shader('fullscreen_ndc', 'filter/downsample4')
    local pass = Renderer:beginPass(self:colorPassDesc('UI.Backdrop.downsample', A, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0), Samplers.LinearClamp)
    pass:drawFullscreen()
    pass:finish()
    local blurScale = self.resY / math.max(1, self.logicalY)
    local blurRadius = math.max(1, math.floor(BACKDROP_BLUR_RADIUS * blurScale + 0.5))
    local blurWidth = BACKDROP_BLUR_WIDTH * blurScale
    for _ = 1, 2 do
        self:blur(B, A, 1, 0, blurRadius, blurWidth)
        self:blur(A, B, 0, 1, blurRadius, blurWidth)
    end
    Gui:setBackdrop(A)
end

---@param dst Tex2D
---@param src Tex2D
---@param dx number
---@param dy number
---@param radius number
---@param variance number
function RenderCoreSystem:blur(dst, src, dx, dy, radius, variance)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/blur')
    local size = src:getSize()
    local pass = Renderer:beginPass(self:colorPassDesc('Post.blur', dst, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(src:mipView(0), Samplers.LinearClamp)
    local T = paramsTypes['blur']
    if not T then
        T = shader:blockType('Params')
        paramsTypes['blur'] = T
    end
    local p = pass:alloc(T)
    p.variance = variance
    p.dir.x, p.dir.y = dx, dy
    p.size.x, p.size.y = size.x, size.y
    p.radius = radius
    pass:drawFullscreen()
    pass:finish()
end

function RenderCoreSystem:fxaa()
    if not self.postSettings.fxaa.enable then return end

    local settings = self.postSettings.fxaa

    self:applyFilter('fxaa', function(p)
        p.fxaaQualitySubpix = settings.strength
        p.fxaaQualityEdgeThreshold = settings.edgeThreshold or 0.125
        p.fxaaQualityEdgeThresholdMin = settings.edgeThresholdMin or 0.0312
        p.size.x, p.size.y = self.resX, self.resY
    end)
end

function RenderCoreSystem:sharpen()
    if not self.postSettings.sharpen.enable then return end

    local settings = self.postSettings.sharpen

    -- Single-pass CAS
    self:applyFilter('sharpen_cas', function(p)
        p.casSharpness = settings.strength
        p.size.x, p.size.y = self.resX, self.resY -- pixel size for offsets
    end)
end

function RenderCoreSystem:radialBlur()
    local rb = self.postSettings.radialblur
    local fx = self.motionFx
    local base = rb.enable and rb.strength or 0
    local strength = math.min(1, base + fx.radialBlur)
    if strength <= 0 then return end

    -- The streaks come from the settings' centre, or, when only the motion
    -- blur runs, from motionFx's (the ship, or where it's heading)
    local cx, cy = rb.center[1], rb.center[2]
    if base <= 0 then cx, cy = fx.blurCenterX, 1 - fx.blurCenterY end

    -- Slot 1 is the linear depth the filter weighs its taps with
    self:applyFilter('radialblur', function(p)
        p.strength = strength
        p.center.x, p.center.y = cx, cy
        p.reach = 1 + MOTION_BLUR_REACH * fx.radialBlur
        p.clearCenter.x, p.clearCenter.y = fx.blurClearX, 1 - fx.blurClearY
        p.clearRadius = fx.blurClearRadius
        p.aspect = self.resX / self.resY
    end, self.buffers[Enums.BufferName.zBufferL]:mipView(0))
end

--- The travel drive overlay (filter/traveldrive.glsl): a pulsing ring in
--- front of the ship and star streaks, added after tone mapping (its colours are
--- display colours; before bloom it blew out to white). Runs only while
--- `motionFx.travelDrive` or its blink is above 0.
function RenderCoreSystem:travelDrive()
    local fx = self.motionFx
    if fx.travelDrive <= 0 and fx.travelFlash <= 0 then return end
    self:applyFilter('traveldrive', function(p)
        p.intensity = fx.travelDrive
        p.driveSpeed = fx.driveSpeed
        p.time = Engine:getTime() % 1000 -- keeps the float's precision
        p.aspect = self.resX / self.resY
        p.ringCenter.x, p.ringCenter.y = fx.ringX, 1 - fx.ringY
        p.ringRadius = fx.ringRadius
        p.flash = fx.travelFlash
        p.ringDistance = fx.ringDistance
    end, self.buffers[Enums.BufferName.zBufferL]:mipView(0))
end

--- Auto-exposure measurement (render API v2, S8). Resolves the readback that
--- is in flight, if it has finished, into `autoExposure.target`, then starts
--- the next one: two-stage `filter/downsample4` from buffer0 into a dedicated
--- 64x36 RGBA8 target (`autoExposureBuffer`), then one `readAsync` of mip 0.
--- The read takes a few frames, so `target` lags the picture by that much and
--- nothing here ever waits for the GPU. The statistics are the same as when
--- 128 pixels were read one by one (`Tex2D:sample`): log-average of luminance
--- samples over the 64x36 grid, the brightest 35% ignored, capped per sample,
--- through an RGBA8 read.
---
--- Deterministic captures (`MERIDIAN_CAPTURE`, fixed time step) take each
--- measurement exactly `CAPTURE_READBACK_FRAMES` frames after starting it,
--- waiting for it if needed: when a read completes otherwise depends on GPU
--- timing, and with the slow adaptation that timing stays visible.
---@param settings { autoExpose: { minTarget: number, maxTarget: number } } post-processing tonemap settings
---@param dt number
function RenderCoreSystem:updateAutoExposureTarget(settings, dt)
    local ae = self.autoExposure
    local ticket = ae.ticket

    local resolve = ticket and ticket:ready()
    if ticket and CAPTURE_DETERMINISTIC then
        ae.ticketAge = ae.ticketAge + 1
        resolve = ae.ticketAge >= CAPTURE_READBACK_FRAMES
        if resolve then ticket:wait(Renderer) end
    end
    if ticket and resolve then
        local w, h = ticket:getWidth(), ticket:getHeight()
        local bytes = ticket:takeData()
        ticket:free()
        ae.ticket = nil
        if bytes:getSize() >= w * h * 4 then
            ae.target = self:autoExposureTarget(settings, bytes, w, h, dt)
        end
    end

    if not ae.ticket then
        local src = self.buffers[Enums.BufferName.buffer0]
        local mid = self.autoExposureMid
        local dst = self.autoExposureBuffer
        if not mid or not dst then return end

        local shader = Cache.Shader('fullscreen_ndc', 'filter/downsample4')
        local pipeline = Pipelines.get(shader, FullscreenState)

        local pass1 = Renderer:beginPass(self:colorPassDesc('Post.AutoExposure.downsample1', mid, 0, false))
        pass1:setPipeline(pipeline)
        pass1:setInputs(src:mipView(self.level or 0), Samplers.LinearClamp)
        pass1:drawFullscreen()
        pass1:finish()

        local pass2 = Renderer:beginPass(self:colorPassDesc('Post.AutoExposure.downsample2', dst, 0, false))
        pass2:setPipeline(pipeline)
        pass2:setInputs(mid:mipView(0), Samplers.LinearClamp)
        pass2:drawFullscreen()
        pass2:finish()

        ae.ticket = Renderer:readAsync(dst:mipView(0), 0, 0, GRID_COLS, GRID_ROWS, TexFormat.RGBA8)
        ae.ticketAge = 0
    end
end

--- The exposure target for the RGBA8 pixels of a `w` x `h` mip (see
--- `updateAutoExposureTarget`).
---@param settings { autoExpose: { minTarget: number, maxTarget: number } }
---@param bytes Bytes
---@param w integer
---@param h integer
---@param dt number
---@return number
function RenderCoreSystem:autoExposureTarget(settings, bytes, w, h, dt)
    -- An even grid of samples, the same points every time: random points,
    -- new each read, landed on the planet more or less often from one read
    -- to the next, and the exposure shimmered (the menu's planet, say)
    local maxLumCap = 0.05
    local cols = math.min(w, GRID_COLS)
    local rows = math.min(h, GRID_ROWS)
    ---@type number[]
    local lumSamples = self.lumSamples or {}
    self.lumSamples = lumSamples
    local n = 0
    for j = 0, rows - 1 do
        local y = math.floor((j + 0.5) * h / rows)
        for i = 0, cols - 1 do
            local x = math.floor((i + 0.5) * w / cols)
            bytes:setCursor((y * w + x) * 4)
            local r = bytes:readU8() / 255
            local g = bytes:readU8() / 255
            local b = bytes:readU8() / 255
            local lum = math.min(r * 0.2126 + g * 0.7152 + b * 0.0722, maxLumCap)
            n = n + 1
            lumSamples[n] = math.max(lum, 0.000001)
        end
    end
    for k = #lumSamples, n + 1, -1 do lumSamples[k] = nil end

    table.sort(lumSamples)

    -- Keep lowest 65%
    local validFraction = 0.65
    local validCount = math.max(1, math.floor(n * validFraction))
    local logSum = 0.0
    for i = 1, validCount do
        logSum = logSum + math.log(lumSamples[i])
    end

    local logAvgLum      = logSum / validCount
    local avgLum         = math.exp(logAvgLum)

    -- Base target
    local targetExposure = 0.0005 / avgLum

    -- Slight dark bias
    targetExposure       = targetExposure * 0.8

    local minTarget      = settings.autoExpose.minTarget
    local maxTarget      = settings.autoExpose.maxTarget
    targetExposure       = Math.Clamp(targetExposure, minTarget, maxTarget)

    -- Each read eased into the last (in log terms, a doubling as far as a
    -- halving), so what is left of its noise never shows as a flicker
    local last = self.autoExposure.target
    if last and last > 0 then
        local k = math.min(1, (dt or 0) * TARGET_EASE)
        targetExposure = math.exp(math.log(last) + (math.log(targetExposure) - math.log(last)) * k)
    end
    return targetExposure
end

---@param dt number
function RenderCoreSystem:tonemap(dt)
    if not self.postSettings.tonemap.enable then return end

    local settings = self.postSettings.tonemap
    local exposure = settings.exposure

    -- Space-game optimized auto-exposure: extremely stable, ignores bright stars/sun, very slow adaptation
    if settings.autoExpose.enable then
        -- The target comes from an asynchronous read of a small mip of buffer0
        -- (a few frames old when it arrives; the adaptation below is slow enough
        -- that nobody can tell).
        self:updateAutoExposureTarget(settings, dt)
        local targetExposure     = self.autoExposure.target

        -- Extremely slow, slew-rate-capped adaptation in log-space
        local ae                 = self.autoExposure
        local speedUp            = settings.autoExpose.speedUp
        local speedDown          = settings.autoExpose.speedDown
        local speed              = (targetExposure > ae.current) and speedUp or speedDown
        local safeDt             = Math.Clamp(dt or 0, 0, 0.05)

        local curLog             = math.log(math.max(ae.current, 0.01))
        local tgtLog             = math.log(math.max(targetExposure, 0.01))
        local desiredDelta       = (tgtLog - curLog) * math.min(safeDt * speed, 1.0)
        local maxDelta           = MAX_EXPOSURE_RATE * safeDt
        ae.current               = math.exp(curLog + Math.Clamp(desiredDelta, -maxDelta, maxDelta))

        local minMultiplier      = 0.15 -- darkest allowed (relative to manual exposure setting)
        local maxMultiplier      = 5.0  -- brightest allowed
        ae.current               = Math.Clamp(ae.current, minMultiplier, maxMultiplier)

        exposure                 = exposure * ae.current

        -- Optional extra safety floor (can keep or remove)
        -- exposure = math.max(exposure, settings.exposure * 0.05)
    end

    local modeId = TONEMAPPER_IDS[settings.mode] or 0
    local curve = settings.limitTheory
    local grade = settings.splitTone
    local gradeStrength = grade and grade.enable and grade.strength or 0
    local vignette = self.postSettings.vignette
    local vignetteStrength = (vignette.enable and vignette.beforeCurve) and vignette.strength or 0
    local lutCfg = settings.lut
    local lut, lutSize = self:colorLut(lutCfg and lutCfg.file or "")
    local lutStrength = (lutSize > 2 and lutCfg) and lutCfg.strength or 0

    self:applyFilter('tonemap', function(p)
        p.mode = modeId
        p.exposure = exposure
        p.size.x, p.size.y = self.resX, self.resY
        p.ltCurve.x, p.ltCurve.y, p.ltCurve.z, p.ltCurve.w = curve.k, curve.power, curve.scale, curve.black
        p.ltShape.x, p.ltShape.y = curve.toe, curve.keepHue
        p.grade.x = gradeStrength
        p.vignette.x, p.vignette.y = vignetteStrength, vignette.hardness
        p.lutParams.x, p.lutParams.y = lutStrength, lutSize
        if gradeStrength > 0 then packSplitTone(p, grade) end
    end, lut:view())
end

--- Load and cache a size^3 colour LUT from res/lut/<file>.png (strip size x size^2).
--- Falls back to a 2^3 identity volume when `file` is empty or fails to load.
---@param file string
---@return Tex3D, integer
function RenderCoreSystem:colorLut(file)
    self.luts = self.luts or {}
    local key = (file and file ~= "") and file or ""
    local cached = self.luts[key]
    if cached then return cached.tex, cached.size end
    ---@type ColorLutEntry|nil
    local entry
    if key ~= "" then
        local ok, src = pcall(Tex2D.Load, "./res/lut/" .. key .. ".png")
        local size = ok and src and src:getSize() or nil
        if size and size.x >= 2 and size.y == size.x * size.x then
            local n = math.floor(size.x)
            local tex = Tex3D.Create(n, n, n, TexFormat.RGBA8)
            tex:setDataBytes(src:getDataBytes(PixelFormat.RGBA, DataFormat.U8), PixelFormat.RGBA, DataFormat.U8)
            entry = { tex = tex, size = n }
        else
            Log.Warn("Colour LUT res/lut/%s.png didn't load as a size x size^2 strip: none", key)
        end
    end
    if not entry then
        entry = self.luts[""]
        if not entry then
            local data = ffi.new("uint8_t[32]")
            for i = 0, 7 do
                data[4 * i] = (i % 2) * 255
                data[4 * i + 1] = (math.floor(i / 2) % 2) * 255
                data[4 * i + 2] = math.floor(i / 4) * 255
                data[4 * i + 3] = 255
            end
            local tex = Tex3D.Create(2, 2, 2, TexFormat.RGBA8)
            tex:setDataBytes(Bytes.FromData(data, 32), PixelFormat.RGBA, DataFormat.U8)
            entry = { tex = tex, size = 2 }
            self.luts[""] = entry
        end
    end
    self.luts[key] = entry
    return entry.tex, entry.size
end

function RenderCoreSystem:vignette()
    local settings = self.postSettings.vignette
    local strength = (settings.enable and not settings.beforeCurve) and settings.strength or 0
    -- The speed part is round (the setting's darkens per axis: squarish)
    local round = math.min(1, self.motionFx.vignette)
    if strength <= 0 and round <= 0 then return end
    self:applyFilter('vignette', function(p)
        p.strength = strength
        p.hardness = settings.hardness
        p.roundStrength = round
        p.aspect = self.resX / self.resY
    end)
end

function RenderCoreSystem:film()
    local film = self.postSettings.film
    local grain = (film and film.enable) and (film.grain or 0) or 0
    if grain <= 0 then return end
    self:applyFilter('film', function(p)
        p.size.x, p.size.y = self.resX, self.resY
        p.grain = grain
        p.grainSize = 1.5
        p.letterbox = 0
        p.seed = (Engine:getTime() * 7.31) % 61
    end)
end

function RenderCoreSystem:aberration()
    local settings = self.postSettings.aberration
    local fx = self.motionFx
    local strength = math.min(1, (settings.enable and settings.strength or 0) + fx.aberration)
    if strength <= 0 then return end
    self:applyFilter('aberration', function(p)
        p.strength = strength
        p.split = MOTION_ABERRATION_SPLIT * fx.aberration
    end)
end

function RenderCoreSystem:dither()
    if not self.postSettings.dither.enable then return end

    self:applyFilter('dither', function(p)
        p.strength = self.postSettings.dither.strength
    end)
end

function RenderCoreSystem:colorgrade()
    if not self.postSettings.colorgrade.enable then return end

    local settings = self.postSettings.colorgrade

    local modeId = 0
    if settings.mode == Enums.ColorGrades.Neutral then
        modeId = 0
    elseif settings.mode == Enums.ColorGrades.Cinematic then
        modeId = 1
    elseif settings.mode == Enums.ColorGrades.Space then
        modeId = 2
    elseif settings.mode == Enums.ColorGrades.Warm then
        modeId = 3
    elseif settings.mode == Enums.ColorGrades.Cool then
        modeId = 4
    elseif settings.mode == Enums.ColorGrades.Vibrant then
        modeId = 5
    elseif settings.mode == Enums.ColorGrades.Bleach then
        modeId = 6
    end

    self:applyFilter('colorgrade', function(p)
        p.mode = modeId
        p.preExposure = settings.preExposure
        p.temperature = settings.temperature
        p.tint = settings.tint
        p.saturation = settings.saturation
        p.contrast = settings.contrast
        p.brightness = settings.brightness
        p.vibrance = settings.vibrance
        p.lift.x, p.lift.y, p.lift.z = settings.lift[1], settings.lift[2], settings.lift[3]
        p.gamma.x, p.gamma.y, p.gamma.z = settings.gamma[1], settings.gamma[2], settings.gamma[3]
        p.gain.x, p.gain.y, p.gain.z = settings.gain[1], settings.gain[2], settings.gain[3]
    end)
end

--- Draw the final image over the whole window. The `fullscreen_ndc` quad has
--- uv.y = 0 at the bottom row, which is how the window is y-up in GL: no flip
--- is needed (the old y-down flipped rectangle did exactly this).
---@param pass RenderPass the open backbuffer pass
function RenderCoreSystem:present(pass)
    local sh = Cache.Shader('fullscreen_ndc', 'filter/identity')
    pass:setPipeline(Pipelines.get(sh, FullscreenState))
    -- Sample 1:1 with Point when the active buffer0 mip matches the physical backbuffer
    -- (exact copy, no bilinear blur or NaN bleed), and LinearClamp when upscaling a
    -- reduced render scale to avoid blocky or uneven fractional texel duplication.
    local level = self.level or 0
    local buf = self.buffers[Enums.BufferName.buffer0]
    local bufSize = buf:getSize()
    local divisor = 2 ^ level
    local srcX = math.max(1, math.floor(bufSize.x / divisor))
    local srcY = math.max(1, math.floor(bufSize.y / divisor))
    local sampler = (srcX == self.backbufferX and srcY == self.backbufferY)
        and Samplers.Point
        or Samplers.LinearClamp
    pass:setInputs(buf:mipView(level), sampler)
    pass:drawFullscreen()
end

--- Debug view: the four main buffers in one quadrant each (buffer0 top left,
--- buffer1 top right, buffer2 bottom left, linear depth bottom right).
---@param pass RenderPass the open backbuffer pass
---@param sx integer window width
---@param sy integer window height
function RenderCoreSystem:presentAll(pass, sx, sy)
    local sh = Cache.Shader('fullscreen_ndc', 'filter/identity')
    pass:setPipeline(Pipelines.get(sh, FullscreenState))
    local hx, hy = math.floor(sx / 2), math.floor(sy / 2)
    local level = self.level or 0
    ---@param bufKey BufferName
    ---@param bufLevel integer
    ---@param x integer
    ---@param y integer
    local function draw(bufKey, bufLevel, x, y)
        pass:setViewport(x, y, hx, hy)
        pass:setInputs(self.buffers[bufKey]:mipView(bufLevel), Samplers.LinearClamp)
        pass:drawFullscreen()
    end
    draw(Enums.BufferName.buffer0, level, 0, hy)
    draw(Enums.BufferName.buffer1, level, hx, hy)
    draw(Enums.BufferName.buffer2, level, 0, 0)
    draw(Enums.BufferName.zBufferL, 0, hx, 0)
end

function RenderCoreSystem:getFPS()
    return self.currentFPS
end

---@param inMs boolean
---@return number
function RenderCoreSystem:getFrameTime(inMs)
    if inMs then
        return self.currentFrameTime * 1000
    else
        return self.currentFrameTime
    end
end

---@param inMs boolean
---@return number
function RenderCoreSystem:getSmoothFrameTime(inMs)
    if inMs then
        return self.smoothFrameTime * 1000
    else
        return self.smoothFrameTime
    end
end

function RenderCoreSystem:getSmoothFPS()
    return self.smoothFPS
end

return RenderCoreSystem()
