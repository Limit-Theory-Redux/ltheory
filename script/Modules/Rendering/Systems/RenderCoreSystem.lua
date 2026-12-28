local Registry           = require("Core.ECS.Registry")
local SubscriberProfile = require("Shared.Tools.SubscriberProfile")
local QuickProfiler      = require("Shared.Tools.QuickProfiler")
local FrameRateMeter     = require("Shared.Tools.FrameRateMeter")
local CameraManager      = require("Modules.Cameras.Managers.CameraManager")
local SimClock           = require("Shared.Helpers.SimClock")
local RenderComp         = require("Modules.Rendering.Components").Render
local PointLightSystem   = require("Modules.Rendering.Systems.PointLightSystem")
local LightManager       = require("Modules.Rendering.Managers.LightManager")
local ExposureManager    = require("Modules.Rendering.Managers.ExposureManager")
local ColorTables        = require("Modules.Rendering.Managers.ColorTables")
local CameraComponent    = require("Modules.Cameras.Components.CameraDataComponent")
local RigidBodyComponent = require("Modules.Physics.Components.RigidBodyComponent")
local Cache              = require("Render.Cache")
local InstanceList       = require("Render.InstanceList")
local Pipelines          = require("Render.Pipelines")
local Primitive          = require("Shared.Generation.Meshes.Primitive")
local PipelineManifest   = require("Render.PipelineManifest")
local Materials          = require("Shared.Registries.Materials")
local FrameScheduler     = require("Shared.Tools.FrameScheduler")
local DustCloudVolumes   = require("Modules.Rendering.Systems.DustCloudVolumes")
local StormVolumes       = require("Modules.Rendering.Systems.StormVolumes")
local UserSettings       = require("Shared.UserSettings")
local HullCut            = require("Shared.Rendering.HullCut")
local PlanetMaterials    = require("Shared.Rendering.PlanetMaterials")
local ffi                = require("ffi")

-- Pipeline states of the fullscreen passes (post-processing, lighting,
-- present). The vertex shader (`fullscreen_ndc`, `fullscreen_ray`) maps the
-- built-in unit quad to the viewport, so no state besides blending matters.
---@type PipelineState
local FullscreenState = { vertex = VertexLayout.Fullscreen }

---@type PipelineState
local FullscreenAdditive = { vertex = VertexLayout.Fullscreen, blend = BlendMode.Additive }
---@type PipelineState
local LightsAdditive = { blend = BlendMode.Additive, depthWrite = false }
-- The space fog's froxel atlases: a slice per tile, this many tiles across and down
-- (res/shader/include/fog_grid.glsl: fogGridTilesX, fogGridTilesY)
local FOG_TILES_X, FOG_TILES_Y = 8, 8
-- The fog's noise volume: texels per side; it repeats every 8 of its cells (fragment/gen/fog_noise)
local FOG_NOISE_SIZE, FOG_NOISE_CELLS = 128, 8
-- Slices of it baked per frame (a few frames behind the menu or a loading screen)
local FOG_NOISE_SLICES_PER_FRAME = 8

-- Descriptors of the scene passes are cached per texture set. The buffers are
-- swapped between passes (buffer0/buffer1/buffer2), so a few distinct sets
-- recur; anything beyond this is a stale set from before a resize.
local MAX_CACHED_DESCS = 4

-- A debug view of the composite (LTHEORY_LIGHT_VIEW): 'light' the light gathered alone, 'albedo'
-- the albedo alone
local LIGHT_VIEW = os.getenv('LTHEORY_LIGHT_VIEW')

-- Largest texture side the device accepts: `max_texture_dimension_2d` of the
-- `wgpu::Limits::default()` that `window/wgpu_render.rs` requests. The
-- supersampled scene buffers must fit in it.
local MAX_TEXTURE_DIMENSION = 8192

-- What `SceneList:addBodies` reads: declared with it (ffi_ext/SceneList.lua).
local PartArray   = ffi.typeof("ScenePart[?]")
local MeshArray   = ffi.typeof("Mesh*[?]")
local DoubleArray = ffi.typeof("double[?]")
local BodyArray   = ffi.typeof("SceneBody[?]")
local LookStruct  = ffi.typeof("SceneLook")
local FrameStruct = ffi.typeof("SceneFrame")

-- `Params` struct types of the filters, by shader name.
local paramsTypes = {}

--- The group-2 `Params` block of `shader` for `pass` (its struct type cached by `name`).
---@param pass RenderPass
---@param shader Shader
---@param name string
---@return ffi.cdata*
local function allocParams(pass, shader, name)
    local T = paramsTypes[name]
    if not T then
        T = shader:blockType('Params')
        paramsTypes[name] = T
    end
    return pass:alloc(T)
end

-- What the speed effects (`motionFx`) do to the post filters, per 1.0 of
-- extra: the filters' own looks are subtle constants (radial blur ~24 px at
-- the edges, aberration a 3 px colour smear), so extra strength alone barely
-- shows.
local MOTION_BLUR_REACH = 4           -- radial blur streak length, x the setting's
local MOTION_ABERRATION_SPLIT = 0.016 -- red/blue split, share of the distance from the centre

-- The filter/tonemap shader's `mode` of each tonemapper (any other: Linear's)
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

-- Writes the split-tone grade's control points (PostFxConfig `tonemap.splitTone`) into the tonemap's Params:
-- for point i, `p.gradeI` its value at the screen's bottom-left and `p.gradeIu`, `p.gradeIv`, `p.gradeId`
-- how it changes across, up and along the diagonal.
local SPLIT_TONE_FIELDS = {
    { "grade1", "grade1u", "grade1v", "grade1d" },
    { "grade2", "grade2u", "grade2v", "grade2d" },
    { "grade3", "grade3u", "grade3v", "grade3d" },
}
-- `mood` (the star system's own grade, `RenderCoreSystem:setSystemGrade`) moves the points.
local function packSplitTone(p, grade, mood)
    for i, f in ipairs(SPLIT_TONE_FIELDS) do
        for k, src in ipairs({ grade.points[i], grade.across[i], grade.up[i], grade.diagonal[i] }) do
            local v = p[f[k]]
            v.x, v.y, v.z = src[1], src[2], src[3]
        end
        local v, m = p[f[1]], mood[i]
        v.x, v.y, v.z = v.x + m[1], v.y + m[2], v.z + m[3]
    end
end

-- The filter/colorgrade shader's `mode` of each grade (Custom and any other: Neutral's)
local COLOR_GRADE_IDS = {
    [Enums.ColorGrades.Neutral]   = 0,
    [Enums.ColorGrades.Cinematic] = 1,
    [Enums.ColorGrades.Space]     = 2,
    [Enums.ColorGrades.Warm]      = 3,
    [Enums.ColorGrades.Cool]      = 4,
    [Enums.ColorGrades.Vibrant]   = 5,
    [Enums.ColorGrades.Bleach]    = 6,
}

---@class RenderCoreSystem
---@overload fun(self): RenderCoreSystem
---@overload fun(): RenderCoreSystem
local RenderCoreSystem = Class("RenderCoreSystem", function(self)
    require("Shared.Definitions.MaterialDefs")

    self:registerVars()
    self:registerPasses()
end)

function RenderCoreSystem:registerVars()
    self.profiler        = QuickProfiler("RenderCoreSystem", false, false)

    -- The supersampling rate is a player setting: `GameState.render.superSampleRate`
    -- (saved in user.ini, see `fittingSuperSampleRate`).
    self.settings        = {
        downSampleRate  = Config.render.general.downSampleRate,
        showBuffers     = Config.render.debug.showBuffers,
        cullFace        = Config.render.renderState.cullFace,
        deferredLighting = Config.render.general.deferredLighting ~= false,
        -- Space lighting (Config/Render/SpaceLightConfig.lua); LTHEORY_NO_* turn each off for a run
        volumetricFog   = Config.render.spaceLight.fog.enable and os.getenv('LTHEORY_NO_FOG') == nil,
        ambientOcclusion = Config.render.spaceLight.ambientOcclusion.enable and os.getenv('LTHEORY_NO_AO') == nil,
        godRays         = Config.render.spaceLight.godRays.enable and os.getenv('LTHEORY_NO_GODRAYS') == nil,
        nebulaClouds    = Config.render.spaceLight.nebulaClouds.enable and os.getenv('LTHEORY_NO_CLOUDS') == nil,
        -- The clouds' and storms' light on the surfaces round them (light/global `cloudLight`)
        cloudLight      = os.getenv('LTHEORY_NO_CLOUD_LIGHT') == nil,
        starShadows     = Config.render.spaceLight.shadows.enable and os.getenv('LTHEORY_NO_SHADOWS') == nil,
        frustumCulling  = Config.render.general.frustumCulling,
    }

    -- What the scene passes draw: filled once per frame by `buildPassLists`
    -- (entries are reused in place), then culled, sorted and emitted per pass
    -- by `SceneList:submit`. Render-fn entities are kept apart in
    -- `passRenderFns` (tracked via an explicit `.n` count, since a reused
    -- table can have stale entries past the current frame's count).
    self.scene         = SceneList.Create()
    self.passRenderFns = { n = 0 }
    -- The bodies of the frame for `SceneList:addBodies`: `sceneBodies[i - 1]` is the entity `sceneIds[i]` with the
    -- look `sceneLooks[i]`, up to `sceneCount`; and what they share.
    self.sceneBodies, self.sceneRoom = BodyArray(1024), 1024
    self.sceneIds, self.sceneLooks, self.sceneCount = {}, {}, 0
    self.sceneFrame = FrameStruct()
    -- The meshes that cast the star's shadow this frame (`buildPassLists`),
    -- entries reused like `passRenderFns`: { world = float[16] (camera-relative
    -- to-world matrix), meshes, cx, cy, cz, radius }.
    self.shadowCasters = { n = 0 }
    -- Render-function entities that cast the star's shadow too (belts, rings):
    -- `shadowFns[i] = { fn, entity }`, the RenderComponent's shadowFn
    self.shadowFns     = { n = 0 }
    -- The frame `starShadows` rendered in, for the directional light (nil: none this frame)
    self.shadowFrame   = nil
    self.cullStats = { submitted = 0, visible = 0, culled = 0 }

    -- The player's look (or LTHEORY_LOOK's) onto the post settings below: the game applies the saved one
    -- again once user.ini is read (`UserSettings.applyAll`); test apps keep this one
    UserSettings.applyLook()
    self.postSettings    = {
        aberration = Config.render.postFx.aberration,
        bloom      = Config.render.postFx.bloom,
        streak     = Config.render.postFx.streak,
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
        travelCharge = 0,  -- the drive spooling up: the picture shimmers round the ring (0..1)
        firstPerson = false, -- the view is from the cockpit (the drive's overlay has its own look there)
        ringDistance = 1e30, -- game units from the camera to the ring: what's closer hides it
        interference = 0,  -- sensor interference over the picture and the HUD (0..1, WeatherSystem)
        interferenceFlash = 0, -- a lightning flash washing over it (0..1)
    }

    -- A photo's or a cinematic shot's look, on top of the post settings
    -- (PhotoModeSystem, CinematicDirector): while `active`, these replace or
    -- add to the settings. Like `motionFx`, kept apart from Config so nothing
    -- here ends up in the saved settings.
    self.photoFx         = {}
    self:resetPhotoFx()

    -- A screenshot at a multiple of the window's resolution, saved after the
    -- next frame (`requestHiResShot`): { path, scale, done = fun(path)|nil }.
    self.hiResShot       = nil
    self.writingShot     = nil -- the one a thread writes: { path, done, w, h }
    -- Whether the current frame is that shot's, and the scale it renders at
    self.shotFrame       = false
    self.shotScale       = 1

    -- What is drawn over the lit scene in passes of its own, before its transparent things: asked for by
    -- render functions in the opaque pass (`addOverLit`), for that frame alone.
    self.overLit         = {}
    -- What is drawn onto the finished picture before a photo's colour table and grain (the stars' flares): set by
    -- the game before `render` (`setOverPicture`), for that frame alone.
    self.overPicture     = nil
    -- The colour looks' previews (`tablePreviews`) and the small pictures they are made of; gone with the photo look
    self.previews        = nil
    -- The travel drive's glow round the ships under way (light/travel_volume), set every frame by
    -- whoever has them (TravelSheathSystem); at most 8 are drawn. Each: { x, y, z (world, the
    -- origin of the hull's mesh), scale (the mesh's), fx, fy, fz (forward), ux, uy, uz (up), seed,
    -- middle (the hull's middle along mesh z), centerX, centerY (across), length (its half length),
    -- radius (mesh units),
    -- lo, hi (its field's corners, mesh space), nx, ny, nz (the field's cells), slotX, slotY (where
    -- its slot starts in Shared/Helpers/HullFieldAtlas), steps (the most its gas takes), strength,
    -- drift (half lengths), dissolve (0..1), ball (0..1: a cocoon round the ship rather than the
    -- spear), size (0..1), density, kind (what it is made of, 0..1), shield (how much of its shield is up,
    -- 0..1), air (the air it burns through, `AirBurn`, or nil) }.
    self.travelVolumes   = {}
    self.travelOwn       = nil
    self.travelOwnAir    = nil

    local win            = Window:size()
    self.resX, self.resY = self:renderSize(win.x, win.y)
    local ssRate         = self:fittingSuperSampleRate(self.resX, self.resY)
    self.ssResX          = self.resX * ssRate
    self.ssResY          = self.resY * ssRate
    self.dsResX          = self.resX / self.settings.downSampleRate
    self.dsResY          = self.resY / self.settings.downSampleRate

    self.ds              = 4  -- downsample factor for bloom (matches old pipeline)
    -- The star system's moves of the split-tone grade's control points (`setSystemGrade`)
    self.systemGrade     = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 } }

    self.buffers         = {}
    -- Single-color-attachment pass descriptors, cached per texture (weak, so
    -- a resized-away buffer takes its descriptors with it); see `colorPassDesc`.
    self.passDescCache   = setmetatable({}, { __mode = 'k' })
    self:initializeBuffers()
    self.passes = {}
    self.level = 0

    -- FPS tracking
    self.frameRate = FrameRateMeter()

    -- For injection
    self.currentPass = nil
end

--- Toggle frustum culling at runtime (e.g. for A/B comparison).
---@param enable boolean
function RenderCoreSystem:setFrustumCulling(enable)
    self.settings.frustumCulling = enable
end

-- The post filters (`applyFilter`): warmed with the first frames, so the first that runs late (the
-- travel drive's, the interference's) does not wait on its shaders.
local FILTERS = { "aberration", "bloomcomposite", "colorgrade", "dither", "film", "fxaa", "halation", "interference",
    "lut", "panini", "radialblur", "sharpen_cas", "streak_down", "streak_pre", "streak_up", "tonemap", "traveldrive",
    "vignette" }

-- How many pipelines a frame sends to be made ahead (`warm`): their shaders load on this thread and
-- the render thread prepares them, a little each.
local WARM_PER_FRAME = 4
-- The scene's passes by `currentPass`, as `warm` and `PipelineManifest` name them.
local PASS_WHERE = {
    [Enums.RenderingPasses.Opaque] = "opaque",
    [Enums.RenderingPasses.Additive] = "additive",
    [Enums.RenderingPasses.Alpha] = "alpha",
}
-- The scene pass a material of each blend mode draws in.
local BLEND_WHERE = {
    [BlendMode.Disabled] = "opaque",
    [BlendMode.Additive] = "additive",
    [BlendMode.Alpha] = "alpha",
}

---Has a pipeline made ahead of its first draw (`RenderPass:warmPipeline`): off the render thread, from
---inside the pass it is drawn in, a few a frame (`WARM_PER_FRAME`), so the frame it is first drawn in
---does not wait on its shaders' compile. For what is drawn rarely or late (an effect, a jump's lane, a
---material whose meshes come later).
---@param where string The pass it is drawn in: "opaque", "additive", "alpha" or "post" (a filter's)
---@param shader Shader|string[] The shader, or its names { vs, fs } (`Cache.Shader` loads it when warmed)
---@param state PipelineState As `Pipelines.get` takes it
---@param meshes boolean|nil Mesh layout: made for the mesh draw its shader is made for
function RenderCoreSystem:warm(where, shader, state, meshes)
    local list = self:warmQueue()[where]
    list[#list + 1] = { shader = shader, state = state, meshes = meshes }
end

---What is still to be made ahead (`warm`), by the pass it is drawn in; made with the post filters in it.
---@return table<string, table[]>
function RenderCoreSystem:warmQueue()
    if not self.toWarm then
        local post = {}
        for i, name in ipairs(FILTERS) do
            post[i] = { shader = { 'fullscreen_ndc', 'filter/' .. name }, state = FullscreenState }
        end
        self.toWarm = { opaque = {}, additive = {}, alpha = {}, post = post }
    end
    return self.toWarm
end

---What the renderer makes ahead from the start (the menu's frames draw through it): every material's
---pipelines, and those the game ships and the scene's passes drew with in earlier runs
---(`PipelineManifest`); and from here on it learns the ones it draws with, for the next. Those frames
---had to wait for are sent at once, all of them: the first scene is built with some of them (a
---planet's, whose compile can take seconds each), and so they are made side by side. Once a run.
function RenderCoreSystem:warmLearned()
    if self.learnedWarmed then return end
    self.learnedWarmed = true
    Materials.each(function(materialType)
        local where = BLEND_WHERE[materialType.state.blend]
        if where then self:warm(where, materialType.shader, materialType.state, true) end
    end)
    local learned, late = PipelineManifest.load()
    for _, entry in ipairs(learned) do
        local vertex = entry.state.vertex
        self:warm(entry.where, { entry.vs, entry.fs }, entry.state, vertex == nil or vertex == VertexLayout.Mesh)
    end
    Log.Debug("RenderCoreSystem: warming %d pipelines learned in earlier runs", #learned + #late)
    Pipelines.onCreate = function(shader, state)
        local where = PASS_WHERE[self.currentPass]
        if where then PipelineManifest.record(where, shader, state) end
    end
    for _, entry in ipairs(late) do
        local ok, shader = pcall(Cache.Shader, entry.vs, entry.fs)
        if ok and shader then
            local vertex = entry.state.vertex
            Renderer:warmPipelineFor(Pipelines.get(shader, entry.state), entry.where,
                vertex == nil or vertex == VertexLayout.Mesh)
        end
    end
end

---Starts the warming (`warm`) of what is drawn in the pass `where`, from inside `pass`, as many as
---this frame has left (`WARM_PER_FRAME`).
---@param where string
---@param pass RenderPass
function RenderCoreSystem:warmIn(where, pass)
    local list = self:warmQueue()[where]
    while #list > 0 and self.warmLeft > 0 do
        local w = list[#list]
        list[#list] = nil
        self.warmLeft = self.warmLeft - 1
        local shader = w.shader
        if type(shader) == "table" then
            local ok, loaded = pcall(Cache.Shader, shader[1], shader[2])
            shader = ok and loaded or nil
        end
        if shader then
            local pipeline = Pipelines.get(shader, w.state)
            if w.meshes then pass:warmPipelineMeshes(pipeline) else pass:warmPipeline(pipeline) end
        end
    end
end

---Learns the pipelines the frames had to wait for (`PipelineManifest.recordLate`).
function RenderCoreSystem:learnLate()
    while self.learnedWarmed do
        local pipeline = ffi.string(Renderer:takeLatePipeline())
        if pipeline == "" then return end
        PipelineManifest.recordLate(pipeline)
    end
end

---Starts the warming of the post filters and what else is drawn in their passes (`warm`'s "post"), in a
---pass of their own as `applyFilter` opens it.
function RenderCoreSystem:warmPost()
    if #self:warmQueue().post == 0 or self.warmLeft <= 0 then return end
    local pass = Renderer:beginPass(self:colorPassDesc('Post.Warm', self.buffers[Enums.BufferName.buffer1],
        self.level or 0, false))
    self:warmIn("post", pass)
    pass:finish()
end

---Draws only the entities in `ids` (a set of entity ids), or everything again with nil: a scene of its
---own over a world that is being built (a jump's lane, `Modules/Travel/Managers/LaneScene`).
---@param ids table<integer, boolean>|nil
function RenderCoreSystem:setOnly(ids)
    self.only = ids
end

---Leaves the entities in `ids` (a set of entity ids) out of the scene, or none with nil: what the player must not
---see through another camera than their ship's (the map's, `MapView:useWorldCamera`).
---@param ids table<integer, boolean>|nil
function RenderCoreSystem:setUnseen(ids)
    self.unseen = ids
end

--- Lets go of what the last frame's lists hold, which the next frame's reuse (the scene goes): a shorter
--- list would keep the drawing functions past its end, and with them a belt's or a planet's arrays.
function RenderCoreSystem:forgetScene()
    self.passRenderFns = { n = 0 }
    self.shadowCasters = { n = 0 }
    self.shadowFns     = { n = 0 }
    self.sceneIds, self.sceneLooks, self.sceneCount = {}, {}, 0
end

---@return { culled: integer, submitted: integer, visible: integer }
function RenderCoreSystem:getCullStats()
    return self.cullStats
end

function RenderCoreSystem:initializeBuffers()
    -- The pass descriptions made for the old buffers hold views of them: drop them with the buffers,
    -- or every reallocation keeps its set alive.
    for _, spec in pairs(self.passes or {}) do spec.descs = {} end
    for _, buffer in pairs(self.buffers or {}) do self.passDescCache[buffer] = nil end
    for _, blur in ipairs(self.bloomRounds or {}) do self.passDescCache[blur] = nil end
    -- Made again at the new size (`streakLevels`, `bloomBlurs`)
    self.streaks, self.bloomRounds = nil, nil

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
end

function RenderCoreSystem:registerPasses()
    -- Fixed-function state (blend, culling, depth) is not part of a pass: every scene draw brings its
    -- pipeline (see `Render.Pipelines` for each pass's state), so a pass is only its attachments, load ops and label.
    ---@param clear { color: number[]|nil, depth: number|nil }|nil nil keeps the contents (LoadOp.Load)
    local function pass(name, bufs, clear)
        self.passes[name] = { name = "Scene." .. Enums.RenderingPassNames[name], bufferOrder = bufs,
            clear = clear or {}, descs = {} }
    end

    pass(Enums.RenderingPasses.Opaque,
        { Enums.BufferName.buffer0, Enums.BufferName.buffer1, Enums.BufferName.zBufferL, Enums.BufferName.zBuffer },
        { color = { 0, 0, 0, 0 }, depth = Pipelines.SceneDepthClear })

    pass(Enums.RenderingPasses.Additive,
        { Enums.BufferName.buffer0, Enums.BufferName.zBuffer })

    pass(Enums.RenderingPasses.Alpha,
        { Enums.BufferName.buffer0, Enums.BufferName.zBuffer })

    pass(Enums.RenderingPasses.UI,
        { Enums.BufferName.buffer1, Enums.BufferName.zBuffer },
        { color = { 0, 0, 0, 0 } })

    -- The window: one backbuffer pass that draws the final image.
    self.presentDesc = RenderPassDesc.Create('Present')
end

--- The `RenderPassDesc` of a scene pass for the current buffers: color
--- attachments in `bufferOrder` order, the depth-format buffer as depth.
---@param spec table scene pass spec made by `registerPasses`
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
    local textures = {}
    local colorIndex = 0
    local c = spec.clear.color
    local d = spec.clear.depth
    for i = 1, #order do
        local tex = buffers[order[i]]
        textures[i] = tex
        if TexFormat.IsDepth(tex:getFormat()) then
            desc:depth(tex:view(), d and LoadOp.Clear or LoadOp.Load, d or 0)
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

---Has `fn` called once this frame between the lighting and the transparent things, outside any pass: what it
---draws covers the ground and the ships, and lies behind every effect (a planet's clouds, a wormhole's gas). Asked for
---in the opaque pass, drawn in the order they asked.
---@param fn fun()
function RenderCoreSystem:addOverLit(fn)
    self.overLit[#self.overLit + 1] = fn
end

--- Has `fn` draw onto the finished picture of the next frame, in a pass on it, before a photo's colour table and
--- grain: a hi-res shot has it too.
---@param fn fun()
function RenderCoreSystem:setOverPicture(fn)
    self.overPicture = fn
end

---Has `fn(self)` called once this frame before the opaque pass, outside any pass, with the frame's view set (a terrain's
---first pass). One a frame.
---@param fn fun(core: RenderCoreSystem)
function RenderCoreSystem:setBeforeScene(fn)
    self.beforeScene = fn
end

--- Begin a scene pass on the current buffers.
---@param name RenderingPassName
---@return RenderPass
function RenderCoreSystem:beginScenePass(name)
    return Renderer:beginPass(self:scenePassDesc(self.passes[name]))
end

---@param data EventData
function RenderCoreSystem:render(data)
    Profiler.Begin('RenderCore.render')
    local dt = data:deltaTime()

    local t = Engine:getTime()
    self:handleResize()

    -- Only the final present draws to the window, in its own backbuffer pass.
    ClipRect.PushDisabled()
    CameraManager:updateViewMatrix()
    CameraManager:updateProjectionMatrix(self.resX, self.resY)
    CameraManager:beginDraw()
    -- The haze's strength the shaders read (Settings > Graphics > Space Haze): a scene may take a share of the
    -- player's (`spaceHazeShare`), or one of its own (`spaceHazeOverride`)
    Renderer:setSpaceHaze(self:hazeStrength())
    Renderer:setSkyBrightness(self:skyGain())
    -- The time the shaders animate by (a station's blinking lights): simulated, so it stands still while
    -- paused; wrapped every hour for float precision (every pattern's period divides it).
    Renderer:setShaderTime(SimClock:now() % 3600)

    -- Refresh the generic ECS light snapshot once per frame. All render passes
    -- (including reusable diagnostics) consume this same snapshot.
    SubscriberProfile:mark("render: set up", t) t = Engine:getTime()
    PointLightSystem:update(dt)
    SubscriberProfile:mark("render: lights", t) t = Engine:getTime()

    -- Collect what the scene passes draw once (each pass submits its bucket).
    local viewDt = self:viewTime(dt)
    self:buildPassLists(viewDt)
    SubscriberProfile:mark("render: pass lists", t) t = Engine:getTime()
    -- What this frame sends to be made ahead (`warm`).
    self.warmLeft = WARM_PER_FRAME

    -- No fog until the deferred lighting fills the froxel grid (include/fog)
    Renderer:setFogGrid(self:noFogGrid())
    -- The noise volume (the fog's, the explosions' and the fires') is baked over the first frames (the
    -- menu, a loading screen)
    self:fogNoise()

    local beforeScene = self.beforeScene
    if beforeScene then
        self.beforeScene = nil
        beforeScene(self)
        SubscriberProfile:mark("render: before the scene", t) t = Engine:getTime()
    end

    -- Opaque Pass
    Profiler.Begin('Render.Opaque')
    self.currentPass = Enums.RenderingPasses.Opaque
    do
        local pass = self:beginScenePass(self.currentPass)
        self:renderInOrder(pass, BlendMode.Disabled)
        self:warmIn("opaque", pass)
        pass:finish()
    end
    Profiler.End() -- Render.Opaque
    SubscriberProfile:mark("render: opaque", t) t = Engine:getTime()

    -- Deferred Lighting Pass
    if self.settings.deferredLighting then
        Profiler.Begin('Render.Lighting.Deferred')
        self:deferredLighting()
        Profiler.End() -- Render.Lighting.Deferred
    end
    SubscriberProfile:mark("render: lighting", t) t = Engine:getTime()

    local overLit = self.overLit
    if overLit[1] then
        Profiler.Begin('Render.OverLit')
        for i = 1, #overLit do
            overLit[i]()
            overLit[i] = nil
        end
        Profiler.End()
        SubscriberProfile:mark("render: over the lit scene", t) t = Engine:getTime()
    end

    -- Additive Pass
    Profiler.Begin('Render.Additive')
    self.currentPass = Enums.RenderingPasses.Additive
    do
        local pass = self:beginScenePass(self.currentPass)
        self:renderInOrder(pass, BlendMode.Additive)
        self:warmIn("additive", pass)
        pass:finish()
    end
    Profiler.End() -- Render.Additive

    -- Alpha Pass
    Profiler.Begin('Render.Alpha')
    PlanetMaterials.sceneDepth(self.buffers[Enums.BufferName.zBufferL])
    self.currentPass = Enums.RenderingPasses.Alpha
    do
        local pass = self:beginScenePass(self.currentPass)
        self:renderInOrder(pass, BlendMode.Alpha)
        self:warmIn("alpha", pass)
        pass:finish()
    end
    Profiler.End() -- Render.Alpha
    SubscriberProfile:mark("render: additive and alpha", t) t = Engine:getTime()

    -- The travel drive's glow round the ships under way, over everything drawn so far
    if self.settings.deferredLighting and (#self.travelVolumes > 0 or self.travelOwn or self.travelOwnAir) then
        Profiler.Begin('Render.TravelVolumes')
        self:travelVolumesPass()
        Profiler.End() -- Render.TravelVolumes
    end

    -- Light shafts from the star, over everything drawn so far (before bloom)
    if self.settings.deferredLighting and self.settings.godRays then
        Profiler.Begin('Render.GodRays')
        self:godRays()
        Profiler.End() -- Render.GodRays
    end

    -- Depth of field on the scene alone (before the UI is composited over it)
    if self.photoFx.active and self.photoFx.dof then
        Profiler.Begin('Render.DepthOfField')
        self:depthOfField()
        Profiler.End()
    end

    local scene, st = self.scene, self.cullStats
    st.submitted, st.visible, st.culled = scene:getSubmitted(), scene:getVisible(), scene:getCulled()
    SubscriberProfile:count("render: items drawn", tonumber(st.visible))

    SubscriberProfile:mark("render: volumes and rays", t) t = Engine:getTime()
    -- UI Pass
    Profiler.Begin('Render.UI')
    self.currentPass = Enums.RenderingPasses.UI
    self:beginScenePass(self.currentPass):finish()
    Profiler.End() -- Render.UI

    -- Auto exposure: the scene metered, the exposure adapted (ExposureManager), before the UI
    Profiler.Begin('Render.Exposure')
    local exposure, localExposure = ExposureManager:update(self.buffers[Enums.BufferName.buffer0]:mipView(0),
        self.buffers[Enums.BufferName.zBufferL]:mipView(0), self.ssResX, self.ssResY, viewDt)
    Profiler.End() -- Render.Exposure
    SubscriberProfile:mark("render: exposure", t) t = Engine:getTime()

    -- Manual UI Composite: buffer0 (scene, exposed here) + buffer1 (UI) → buffer2
    Profiler.Begin('Render.UI.Composite')
    do
        local buffer2 = self.buffers[Enums.BufferName.buffer2]
        local pass = Renderer:beginPass(self:colorPassDesc('UI.Composite', buffer2, 0, true))

        local shader = Cache.Shader('fullscreen_ndc', 'ui/composite')
        pass:setPipeline(Pipelines.get(shader, FullscreenState))
        pass:setInputs(
            self.buffers[Enums.BufferName.buffer0]:mipView(0), Samplers.LinearClamp, -- srcBottom
            self.buffers[Enums.BufferName.buffer1]:mipView(0), Samplers.LinearClamp, -- srcTop
            exposure, Samplers.Point,
            localExposure, Samplers.Point,
            self.buffers[Enums.BufferName.zBufferL]:mipView(0), Samplers.Point)
        ExposureManager:fillComposite(allocParams(pass, shader, 'ui/composite'))
        pass:drawFullscreen()

        pass:finish()

        -- Swap: make composited result the new main buffer
        self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer2] =
            self.buffers[Enums.BufferName.buffer2], self.buffers[Enums.BufferName.buffer0]
    end
    Profiler.End() -- Render.UI.Composite

    -- The Panini projection: the scene as the screen shows it, before the screen-space effects
    Profiler.Begin('Render.Post.Panini')
    self:panini()
    Profiler.End()

    -- Post-processing chain
    Profiler.Begin('Render.Post.Downsample')
    self:downsampleForPost()
    Profiler.End()

    Profiler.Begin('Render.Post.Aberration')
    self:aberration(dt)
    Profiler.End()

    Profiler.Begin('Render.Post.Bloom')
    -- A hi-res shot keeps the bloom's reach on the image
    self:bloom(self.postSettings.bloom.radius * self.shotScale)
    Profiler.End()

    Profiler.Begin('Render.Post.Halation')
    self:halation()
    Profiler.End()

    Profiler.Begin('Render.Post.Streak')
    self:streak()
    Profiler.End()

    Profiler.Begin('Render.Post.FXAA')
    self:fxaa(dt)
    Profiler.End()

    Profiler.Begin('Render.Post.Sharpen')
    self:sharpen(dt)
    Profiler.End()

    self:keepPreviewScene()

    Profiler.Begin('Render.Post.ColorGrade')
    self:colorgrade(dt)
    Profiler.End()

    Profiler.Begin('Render.Post.Tonemap')
    self:tonemap(viewDt)
    self:drawTablePreviews()
    Profiler.End()

    Profiler.Begin('Render.Post.TravelDrive')
    self:travelDrive()
    Profiler.End()

    Profiler.Begin('Render.Post.Interference')
    self:interference()
    Profiler.End()

    Profiler.Begin('Render.Post.Dither')
    self:dither(dt)
    Profiler.End()

    Profiler.Begin('Render.Post.Vignette')
    self:vignette(dt)
    Profiler.End()

    Profiler.Begin('Render.Post.RadialBlur')
    self:radialBlur(dt)
    Profiler.End()

    self:drawOverPicture()

    Profiler.Begin('Render.Post.ColorTable')
    self:colorTable()
    Profiler.End()

    Profiler.Begin('Render.Post.Film')
    self:film()
    Profiler.End()

    SubscriberProfile:mark("render: post effects", t) t = Engine:getTime()

    self:warmPost()
    self:learnLate()
    PipelineManifest.saveIfDue(Engine:getTime())
    SubscriberProfile:mark("render: pipelines ahead", t) t = Engine:getTime()

    Profiler.Begin('Render.Present')
    self:presentFrame()
    Profiler.End()

    SubscriberProfile:mark("render: present", t)

    if self.shotFrame then self:saveHiResShot() end
    if self.writingShot then self:finishHiResShot() end

    ClipRect.Pop()

    self.currentPass = nil

    -- Wall-clock frame time: `dt` is zero while paused and scaled by time acceleration.
    self.frameRate:frame(Engine:getTime())

    Profiler.End() -- RenderCore.render
end

--- The space haze's strength (0-2): the player's setting, or the share or the value the scene takes instead.
---@return number
function RenderCoreSystem:hazeStrength()
    local haze = self.spaceHazeOverride
        or (tonumber(GameState.render.spaceHaze) or Config.render.spaceLight.haze) * (self.spaceHazeShare or 1)
    return (Math.Clamp(haze, 0, 2))
end

--- What the sky's light is times: the player's setting (Settings > Graphics > Nebula brightness) times the
--- game's own (New Game), which the sky's maps are made without, so either shows at once.
---@return number
function RenderCoreSystem:skyGain()
    local nebula = tonumber(GameState.render.nebulaBrightness) or Config.render.general.nebulaBrightness
    return nebula * GameState.gen.nebulaBrightnessScale / Config.gen.nebulaBrightnessScale
end

--- How the sky's gas is lit (include/space_fog `spaceSkyLit`: its `look` and `star`), from Config.render.spaceLight.sky
--- and the player's Nebula contrast.
---@return number relief
---@return number darkest
---@return number brightest
---@return number colour
---@return number all
---@return number star
---@return number starFall
---@return number starColour
function RenderCoreSystem:skyLook()
    local sky = Config.render.spaceLight.sky
    local contrast = Math.Clamp(tonumber(GameState.render.nebulaContrast) or sky.contrast, 0, 2)
    return sky.relief * contrast, sky.darkest, sky.brightest, sky.colour * contrast,
        sky.all, sky.star, sky.starFall, sky.starColour
end

--- Shows the picture drawn last again, in place of `render`: for a scene that is as good as covered.
---@return boolean shown false without one of the size the scene is drawn at now, or with a hi-res shot due
function RenderCoreSystem:renderStill()
    local win = Window:size()
    local rx, ry = self:renderSize(win.x, win.y)
    if self.hiResShot or self.lastShotFrame ~= false or self.resX ~= rx or self.resY ~= ry then return false end
    ClipRect.PushDisabled()
    self:presentFrame()
    ClipRect.Pop()
    return true
end

--- The finished picture to the window, in its own backbuffer pass.
---@private
function RenderCoreSystem:presentFrame()
    local win = Window:size()
    self.presentDesc:backbuffer(win.x, win.y, LoadOp.Load, 0, 0, 0, 1)
    local pass = Renderer:beginPass(self.presentDesc)
    if self.settings.showBuffers then
        self:presentAll(pass, win.x, win.y)
    else
        self:present(pass)
    end
    pass:finish()
end

function RenderCoreSystem:handleResize()
    local win = Window:size()
    local rx, ry = self:renderSize(win.x, win.y)
    local ssRate = self:fittingSuperSampleRate(rx, ry)
    -- A hi-res shot: this frame renders at its scale of the window, without supersampling,
    -- so the finished image is mip 0 of buffer0 (see `saveHiResShot`).
    self.shotFrame = self.hiResShot ~= nil
    self.shotScale = 1
    if self.shotFrame then
        self.shotScale = self:fittingShotScale(win.x, win.y, self.hiResShot.scale)
        rx, ry, ssRate = win.x * self.shotScale, win.y * self.shotScale, 1
    end
    local ssx = rx * ssRate
    local dsx = rx / self.settings.downSampleRate

    if self.resX ~= rx or self.resY ~= ry or self.ssResX ~= ssx then
        if ssRate < GameState.render.superSampleRate and not self.shotFrame then
            Log.Warn("Supersampling %sx does not fit a %dx%d window (texture limit %d), using %sx",
                GameState.render.superSampleRate, rx, ry, MAX_TEXTURE_DIMENSION, ssRate)
        end
        self.resX, self.resY = rx, ry
        self.ssResX, self.ssResY = ssx, ry * ssRate
        self.dsResX, self.dsResY = dsx, ry / self.settings.downSampleRate
        self:initializeBuffers()
        -- A shot's set is up to three times the window on each axis: free it (and the window's set
        -- it replaced) now rather than whenever the collector gets to it, or two shots in a row could
        -- keep several sets in GPU memory at once.
        if self.shotFrame or self.lastShotFrame then collectgarbage("collect") end
    end
    self.lastShotFrame = self.shotFrame

    -- Post-processing samples explicit mip views (`downsampleForPost` picks the level)
    self.level = 0
end

--- The size the scene is drawn and post-processed at in a window of the given size: the window's, or a
--- share of it when the player's rate (`GameState.render.superSampleRate`) is below 1. `present` scales the
--- finished picture up; the UI is drawn over it at the window's size.
---@param winX integer window width
---@param winY integer window height
---@return integer resX
---@return integer resY
function RenderCoreSystem:renderSize(winX, winY)
    local rate = GameState.render.superSampleRate
    if not (type(rate) == "number" and rate < 1) then return winX, winY end
    rate = math.max(rate, Config.render.general.leastRenderRate)
    return math.max(1, math.floor(winX * rate + 0.5)), math.max(1, math.floor(winY * rate + 0.5))
end

--- The supersampling rate the scene buffers use for a window of the given
--- size. The scene renders at this multiple of the window size per axis and
--- is resolved down before post-processing.
---
--- The player's rate is `GameState.render.superSampleRate` (1 = off, 2 or 4; below 1 see `renderSize`;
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

---Fills the draw values of the meshes that survived the culling and whose material asks for it (`Material.perDraw`),
---in the order they were added.
---@param self RenderCoreSystem
---@param due ffi.cdata* `SceneDue`, from 0
---@param count integer
---@param users ffi.cdata* Seven `Vec4f` an item
local function fillDue(self, due, count, users)
    local ids, looks = self.sceneIds, self.sceneLooks
    for k = 0, count - 1 do
        local d = due[k]
        local at = d.body + 1
        looks[at].perDraw[d.part + 1](Registry:handleOf(ids[at]), users + d.item * 7)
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
        -- Far bodies as dots, under the translucent meshes (an atmosphere covers a dot behind it).
        self:drawFarDots()
    end

    -- Custom render fns are called in the passes they say they draw in (every
    -- one if they don't say); they set their own pipeline. Mesh entities are in the scene
    -- list, so `submit` only touches the meshes that draw in this pass. In the
    -- alpha pass the fns come after the meshes: their volumes (explosions) cover
    -- what they are in front of, which translucent meshes drawn after them (an
    -- atmosphere, a ring) would paint over, as none of them writes depth.
    local fnsLast = blendMode == BlendMode.Alpha
    if not fnsLast then self:renderFns(blendMode) end

    -- Frustum cull, sort by (pipeline, material, mesh) (alpha keeps insertion
    -- order), per-draw callbacks of the survivors, then the draws.
    Profiler.Begin('Render.Scene')
    self.scene:submit(pass, blendMode, self.settings.frustumCulling, fillDue, self)
    Profiler.End()

    if fnsLast then self:renderFns(blendMode) end
end

---Calls the custom render fns of the frame for one pass.
---@param blendMode BlendMode
function RenderCoreSystem:renderFns(blendMode)
    local fns = self.passRenderFns
    local t = SubscriberProfile:clock()
    Profiler.Begin('Render.Fns')
    for fi = 1, fns.n do
        local fnEntry = fns[fi]
        local passes = fnEntry.passes
        if not passes or passes[blendMode] then fnEntry.fn(fnEntry.entity, blendMode) end
    end
    Profiler.End()
    -- (A part of the passes' own sections.)
    SubscriberProfile:mark("render: entity functions", t)
end

local scratchCenter = Vec3f()

---How far each mesh of a list reaches from its body's origin (mesh units), at most: what `SceneList` culls by and
---the shadow map takes a caster in by.
---@param meshes MeshWithMaterial[]
---@return number
local function reachOf(meshes)
    local reach = 0
    for mi = 1, #meshes do
        local mesh = meshes[mi].mesh
        mesh:getCenter(scratchCenter)
        reach = math.max(reach, mesh:getRadius() + scratchCenter:length())
    end
    return reach
end

---What is drawn of a `RenderComponent`, read out once: `buildPassLists` asks it of every body each frame, and it
---stays the same for minutes.
---@class RenderLook
---@field fn function|nil Its render function, instead of meshes
---@field shadowFn function|nil
---@field passes table<integer, true>|nil
---@field meshes MeshWithMaterial[]|nil
---@field n integer How many meshes; they themselves are kept from 1 on, so that what `scene` points to lives on
---@field lods Mesh[]|nil
---@field shadowLods Mesh[]|nil
---@field perDraw (function|false)[] What fills the draw values of each mesh (`Material.perDraw`)
---@field scene ffi.cdata* The same for `SceneList:addBodies` (`SceneLook`), and the level of detail drawn last
---@field parts ffi.cdata* The arrays `scene` points to
---@field levels ffi.cdata*|nil
---@field levelPx ffi.cdata*|nil

---@param numbers number[]
---@return ffi.cdata*, integer
local function doublesOf(numbers)
    local n = #numbers
    local out = DoubleArray(math.max(n, 1))
    for i = 1, n do out[i - 1] = numbers[i] end
    return out, n
end

---@param look RenderLook
---@param rend RenderComponent
local function fillLook(look, rend)
    local meshes, lods, n = look.meshes, look.lods, look.n
    local parts, perDraw, materials = PartArray(math.max(n, 1)), {}, {}
    for mi = 1, n do
        local part, material = meshes[mi], meshes[mi].material
        local p = parts[mi - 1]
        look[mi], materials[mi], perDraw[mi] = part.mesh, material, material.perDraw or false
        p.mesh, p.material = part.mesh, material.handle
        p.detail, p.perDraw = part.detail and 1 or 0, material.perDraw and 1 or 0
    end
    local scene = LookStruct()
    scene.parts, scene.partCount, scene.reach = parts, n, reachOf(meshes)
    scene.lodAt = rend:getLodAt()
    if lods and #lods > 0 then
        local levels = MeshArray(#lods)
        for i = 1, #lods do levels[i - 1] = lods[i] end
        scene.lods, scene.lodCount, look.levels = levels, #lods, levels
        if rend.lodPx then
            local px, count = doublesOf(rend.lodPx)
            scene.lodPx, scene.lodPxCount, look.levelPx = px, count, px
        end
    end
    look.parts, look.perDraw, look.materials, look.scene = parts, perDraw, materials, scene
end

---@param rend RenderComponent
---@return RenderLook
local function makeLook(rend)
    local meshes = rend:getMeshes()
    local look = {
        fn = rend:getRenderFn() or false, shadowFn = rend:getShadowFn(), passes = rend.passes,
        meshes = meshes or false, n = meshes and #meshes or 0,
        lods = rend.lods or false, shadowLods = rend:getShadowLods(),
    }
    if meshes and not look.fn then fillLook(look, rend) end
    rend.look = look
    return look
end

--- How long a frame counts for what follows the camera, the fades and the exposure: its simulated time, or the
--- clock's while the game is paused or in slow motion. The camera still moves then (photo mode): a body come near
--- would stay a flat dot of its own size, and the picture be exposed for what was in view before.
---@param dt number The frame's simulated time
---@return number
function RenderCoreSystem:viewTime(dt)
    local now = Engine:getTime()
    local real = math.min(now - (self.viewedAt or now), 0.1)
    self.viewedAt = now
    return (GameState.paused or GameState.timeScale < 1) and real or dt
end

---Notes an entity's render function for this frame's passes, and its shadow function for the shadow map.
---@param self RenderCoreSystem
---@param look RenderLook
---@param id integer
---@param casts boolean
local function addRenderFn(self, look, id, casts)
    local fns = self.passRenderFns
    local n = fns.n + 1
    fns.n = n
    local fnEntry = fns[n]
    if not fnEntry then
        fnEntry = {}
        fns[n] = fnEntry
    end
    local entity = Registry:handleOf(id)
    fnEntry.fn, fnEntry.passes, fnEntry.entity = look.fn, look.passes, entity
    if not (casts and look.shadowFn) then return end
    local shadowFns = self.shadowFns
    local k = shadowFns.n + 1
    shadowFns.n = k
    local e = shadowFns[k]
    if not e then
        e = {}
        shadowFns[k] = e
    end
    e.fn, e.entity = look.shadowFn, entity
end

---What all bodies of the frame share (`SceneFrame`): the eye, the levels of detail and the star's shadow map as it
---was last drawn, by which `SceneList:addBodies` leaves out casters that can't show in it.
---@param casts boolean
---@return ffi.cdata*
function RenderCoreSystem:sceneFrameOf(casts)
    local f = self.sceneFrame
    local eye, forward = CameraManager:getEye(), CameraManager:getViewRot():getForward()
    f.eye[0], f.eye[1], f.eye[2] = eye.x, eye.y, eye.z
    f.forward[0], f.forward[1], f.forward[2] = forward.x, forward.y, forward.z

    local cfg = Config.render.lods
    f.pxPerUnit = cfg and self.pxPerUnit or 0
    if cfg and self.lodPxOf ~= cfg.px then
        self.lodPxOf = cfg.px
        self.lodPx, f.lodPxCount = doublesOf(cfg.px)
        f.lodPx = self.lodPx
    end
    f.hysteresis = cfg and cfg.hysteresis or 0

    local shadow = self.shadowFrameData
    f.casters, f.cascades = casts and 1 or 0, shadow and shadow.count or 0
    f.casterMaxRadius = Config.render.spaceLight.shadows.casterMaxRadius
    if f.cascades > 0 then
        f.right[0], f.right[1], f.right[2] = shadow.rx, shadow.ry, shadow.rz
        f.up[0], f.up[1], f.up[2] = shadow.ux, shadow.uy, shadow.uz
        for k = 1, shadow.count do
            f.half[k - 1], f.texel[k - 1] = shadow.cascades[k].half, shadow.cascades[k].texel
        end
    end
    return f
end

--- Collect what the scene passes draw, once per frame (the passes run 3x and
--- each submits its own bucket). The bodies to draw go into one array, in the
--- order they draw, and `SceneList:addBodies` does the rest for all of them in
--- one call: a transform each, its level of detail, an item per mesh and
--- whether it casts the star's shadow. The frustum culling, sorting and
--- per-draw values happen in `SceneList:submit`.
---@param dt number|nil The frame's time for the fades (`viewTime`, `Config.render.fade`)
function RenderCoreSystem:buildPassLists(dt)
    local scene = self.scene

    -- Bodies fade in as they appear and cross-fade between mesh and dot (none in a jump's lane scene).
    local fade = Config.render.fade
    scene:setFade(dt or 0, (fade and fade.enabled and not self.only and dt) and fade.seconds or 0)
    scene:reset()
    self.passRenderFns.n = 0
    self.shadowCasters.n = 0
    self.shadowFns.n = 0
    self:setFarDots()

    local casts = self.settings.deferredLighting and self.settings.starShadows or false
    local only, unseen = self.only, self.unseen
    -- The components themselves and their fields, not `view`, `get` and the getters: this runs for every hull,
    -- turret, wreck and rock each frame. Its loop calls nothing in the engine.
    local drawn, count = Registry:arraysOf(RenderComp)
    local _, _, bodies = Registry:arraysOf(RigidBodyComponent)
    if count > self.sceneRoom then
        self.sceneRoom = 2 * count
        self.sceneBodies = BodyArray(self.sceneRoom)
    end
    local list, ids, looks, n = self.sceneBodies, self.sceneIds, self.sceneLooks, 0
    for di = 1, count do
        local rend = drawn[di]
        if not rend.visibleMesh then goto next_entity end
        local id = rend.entityId
        -- A scene drawn alone (a jump's lane): only its entities.
        if only and not only[id] then goto next_entity end
        if unseen and unseen[id] then goto next_entity end

        local look = rend.look or makeLook(rend)
        if look.fn then
            addRenderFn(self, look, id, casts)
        elseif look.meshes then
            -- (A mesh swapped or added in the list itself makes the look anew.)
            local meshes = look.meshes
            if #meshes ~= look.n or look.n > 0 and not rawequal(meshes[1].mesh, look[1]) then look = makeLook(rend) end
            -- All meshes of an entity (hull, thrusters) share its rigid body's transform. Without a body it is drawn
            -- at the eye's origin and never culled.
            local rbc = bodies[id]
            local b = list[n]
            n = n + 1
            b.body, b.look, b.showNow = rbc and rbc.rigidBody or nil, look.scene, 0
            if rend.atOnce and b.body ~= nil then
                rend.atOnce = false
                b.showNow = 1
            end
            ids[n], looks[n] = id, look
        end
        ::next_entity::
    end
    -- What was drawn past this frame's end is let go of.
    for i = n + 1, self.sceneCount do ids[i], looks[i] = nil, nil end
    self.sceneCount = n

    scene:addBodies(list, n, self:sceneFrameOf(casts))
    if casts then
        local casters, found = scene:casters()
        for k = 0, found - 1 do
            local c = casters[k]
            local at = c.body + 1
            self:addShadowCaster(c, looks[at], HullCut.of(ids[at]))
        end
    end
    SubscriberProfile:count("render: far bodies as dots", tonumber(scene:getDottedCount()))
    SubscriberProfile:count("render: shadow casters", self.shadowCasters.n)
    SubscriberProfile:count("render: entity render functions", self.passRenderFns.n)
    SubscriberProfile:count("render: scene items", tonumber(scene:getItemCount()))
    SubscriberProfile:count("render: scene transforms", tonumber(scene:getTransformCount()))
end

--- The scene list's rule for far bodies as dots (`Config.render.farDots`), in the scene pass's pixels
--- (the supersampled resolution). Off for a jump's lane scene (`only`) and when the config says so.
function RenderCoreSystem:setFarDots()
    local cfg = Config.render.farDots
    -- The screen's pixels per unit of size over distance: what the levels of detail are picked by.
    self.pxPerUnit = self.resY and 0.5 * self.resY / math.tan(math.rad(CameraManager:getFov()) * 0.5) or nil
    if not cfg or not cfg.enabled or self.only or not self.resY then
        self.scene:setDots(0, 0, 0, 0)
        return
    end
    local passH = self.ssResY or self.resY
    local ss = passH / self.resY
    local pxPerUnit = 0.5 * passH / math.tan(math.rad(CameraManager:getFov()) * 0.5)
    self.scene:setDots(pxPerUnit, cfg.belowPx * ss, cfg.abovePx * ss, cfg.cullPx * ss)
end

--- The far bodies' dots (`setFarDots`) into the open alpha pass, lit by the star.
function RenderCoreSystem:drawFarDots()
    local cfg = Config.render.farDots
    if not cfg or not cfg.enabled or self.scene:getDotCount() == 0 then return end
    local light = self.directionalLights and self.directionalLights[1]
    local c = light and light.color
    local k = cfg.brightness
    local r, g, b = (c and c.x or 1) * k, (c and c.y or 1) * k, (c and c.z or 1) * k
    local ss = (self.ssResY or self.resY or 1) / (self.resY or 1)
    self.scene:drawDots(Renderer, r, g, b, 1, cfg.footprint, cfg.minPx * ss)
end

--- Remember an entity's meshes as a caster of the star's shadow. (Planets and
--- moons are too big for the shadow map, `casterMaxRadius`: their shadows are
--- the analytic occluders of the directional light.)
---@param from ffi.cdata* its SceneCaster
---@param look RenderLook its meshes, and the same body by level of detail (RenderComponent:setShadowLods)
---@param cut HullCutPlane|nil the plane that cuts it
function RenderCoreSystem:addShadowCaster(from, look, cut)
    local casters = self.shadowCasters
    local n = casters.n + 1
    casters.n = n
    local c = casters[n]
    if not c then
        c = { world = ffi.new('float[16]') }
        casters[n] = c
    end
    ffi.copy(c.world, from.world, 64)
    c.meshes = look.meshes
    c.lods = look.shadowLods
    c.cut = cut
    c.cx, c.cy, c.cz = from.cx, from.cy, from.cz
    c.radius = from.radius
end

-- Post-processing helpers
function RenderCoreSystem:swap()
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer1] =
        self.buffers[Enums.BufferName.buffer1], self.buffers[Enums.BufferName.buffer0]
end

---The scene's depth of the frame drawn last: each pixel's distance from the eye, 0 where nothing was drawn.
---@return TextureView|nil
function RenderCoreSystem:sceneDepth()
    local depth = self.buffers and self.buffers[Enums.BufferName.zBufferL]
    return depth and depth:mipView(0)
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
    local byTex = self.passDescCache[tex]
    if not byTex then
        byTex = {}
        self.passDescCache[tex] = byTex
    end
    local byLabel = byTex[label]
    if not byLabel then
        byLabel = {}
        byTex[label] = byLabel
    end
    local key = level * 2 + (clear and 1 or 0)
    local desc = byLabel[key]
    if not desc then
        desc = RenderPassDesc.Create(label)
        desc:color(0, tex:mipView(level), clear and LoadOp.Clear or LoadOp.Load, 0, 0, 0, 0)
        byLabel[key] = desc
    end
    return desc
end

--- Clears `tex` (mip 0) to a colour, in a pass of its own (no draw): for a
--- buffer that a switched-off effect leaves at its neutral value.
---@param label string
---@param tex Tex2D
---@param r number
---@param g number
---@param b number
---@param a number
function RenderCoreSystem:clearTarget(label, tex, r, g, b, a)
    local byTex = self.passDescCache[tex]
    if not byTex then
        byTex = {}
        self.passDescCache[tex] = byTex
    end
    local key = label .. '#clear'
    local desc = byTex[key]
    if not desc then
        desc = RenderPassDesc.Create(label)
        desc:color(0, tex:mipView(0), LoadOp.Clear, r, g, b, a)
        byTex[key] = desc
    end
    Renderer:beginPass(desc):finish()
end


---Fills a per-material vec4 (light/*.glsl `materialLane`: Diffuse, Metal, Ice, NoShade) from a table
---keyed by material name; a material it doesn't name gets 0.
---@param v Vec4f
---@param lanes table<string, number>
local function packMaterialLanes(v, lanes)
    v.x, v.y, v.z, v.w = lanes.Diffuse or 0, lanes.Metal or 0, lanes.Ice or 0, lanes.Paint or 0
end

--- The bodies that shade a light (CelestialLightingSystem's LightOccluder list)
--- into a Params block: `occluders` (centre, radius), `occluderCount` and, when
--- `withAlbedo`, `occluderShine` (the colour each reflects). Arrays are float
--- lanes, 4 per vec4.
---@param p ffi.cdata*
---@param occluders LightOccluder[]|nil
---@param withAlbedo boolean|nil
local function packOccluders(p, occluders, withAlbedo)
    local n = occluders and math.min(#occluders, 8) or 0
    for i = 1, n do
        local o, b = occluders[i], (i - 1) * 4
        p.occluders[b], p.occluders[b + 1], p.occluders[b + 2], p.occluders[b + 3] = o.x, o.y, o.z, o.radius
        if withAlbedo then
            local c = o.albedo
            p.occluderShine[b], p.occluderShine[b + 1], p.occluderShine[b + 2] = c.x, c.y, c.z
        end
    end
    p.occluderCount = n
end

--- The star's shadow into the directional light's Params (`frame`: what
--- `starShadows` rendered; nil leaves the light unshadowed).
---@param p ffi.cdata*
---@param frame table|nil
local function packShadow(p, frame)
    if not frame then
        p.shadowInfo.x = 0
        return
    end
    local cfg = Config.render.spaceLight.shadows
    p.shadowR.x, p.shadowR.y, p.shadowR.z = frame.rx, frame.ry, frame.rz
    p.shadowU.x, p.shadowU.y, p.shadowU.z = frame.ux, frame.uy, frame.uz
    p.shadowF.x, p.shadowF.y, p.shadowF.z = frame.fx, frame.fy, frame.fz
    for k = 1, frame.count do
        local cas, b = frame.cascades[k], (k - 1) * 4
        p.shadowCascades[b], p.shadowCascades[b + 1] = cas.x, cas.y
        p.shadowCascades[b + 2], p.shadowCascades[b + 3] = cas.half, cas.texel
    end
    p.shadowInfo.x, p.shadowInfo.y = frame.count, frame.size
    p.shadowInfo.z, p.shadowInfo.w = cfg.normalOffset, cfg.depthBias
end

--- One post-processing filter pass: the current level of `buffer0` through
--- `filter/<fragName>` into the same level of `buffer1`, then the two swap.
--- `fill(p)` writes the filter's group-2 `Params` block (nil for a filter
--- without one). `extra` is a second sampled view (slot 1).
---@param fragName string
---@param fill fun(p: ffi.cdata*)|nil
---@param extra TexView|nil
function RenderCoreSystem:applyFilter(fragName, fill, extra, extra2, extra3)
    local pass, shader = self:beginFilter(fragName, extra, extra2, extra3)
    if fill then
        fill(allocParams(pass, shader, fragName))
    end
    self:closeFilter(pass)
end

---Starts the filter pass `applyFilter` describes: write its params, then `closeFilter`.
---@param fragName string
---@param extra TexView|nil
---@param extra2 TexView|nil
---@param extra3 TexView|nil
---@return RenderPass pass
---@return ffi.cdata* params The filter's group-2 `Params` block
function RenderCoreSystem:openFilter(fragName, extra, extra2, extra3)
    local pass, shader = self:beginFilter(fragName, extra, extra2, extra3)
    return pass, allocParams(pass, shader, fragName)
end

---Draws the filter pass and swaps the buffers.
---@param pass RenderPass
function RenderCoreSystem:closeFilter(pass)
    pass:drawFullscreen()

    pass:finish()
    self:swap()
end

---@private
---@return RenderPass pass
---@return Shader shader
function RenderCoreSystem:beginFilter(fragName, extra, extra2, extra3)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/' .. fragName)
    local level = self.level or 0
    local target = self.buffers[Enums.BufferName.buffer1]
    local pass = Renderer:beginPass(self:colorPassDesc('Post.' .. fragName, target, level, false))

    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    local src = self.buffers[Enums.BufferName.buffer0]:mipView(level)
    if extra3 then
        pass:setInputs(src, Samplers.LinearClamp, extra, Samplers.LinearClamp,
            extra2, Samplers.LinearClamp, extra3, Samplers.LinearClamp)
    elseif extra then
        pass:setInputs(src, Samplers.LinearClamp, extra, Samplers.LinearClamp)
    else
        pass:setInputs(src, Samplers.LinearClamp)
    end
    return pass, shader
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
---@param lights table[] Array of { dir: Vec3f (normalized, toward scene), color: Vec3f,
---  occluders: LightOccluder[]|nil (the bodies that shadow it and light what is near them, at
---  most 8 used), distance: number|nil, radius: number|nil (the star's, for the god rays) }
function RenderCoreSystem:setDirectionalLights(lights)
    self.directionalLights = lights
end

--- The scene's share of the sky's light (SpaceLightConfig `ambientScale`), over every material's
--- weights: the wormhole lane lowers it while it runs. Nil restores the config's.
---@param diffuse number|nil
---@param reflection number|nil
function RenderCoreSystem:setAmbientScale(diffuse, reflection)
    self.ambientScaleDiffuse, self.ambientScaleReflection = diffuse, reflection
end

--- What the air round the eye lets through of the sky's light: the share of the ambient light lit things take.
---@param share number 1: no air
function RenderCoreSystem:setAirShare(share)
    self.airShare = share
end

---A soft ellipsoid of gas or of dust in the space fog.
---@class NebulaRenderBlob
---@field x number its middle, camera-relative
---@field y number
---@field z number
---@field radii Vec3f
---@field density number x the space haze's; < 0 carves the others
---@field color Vec3f the gas's deep glow, or the share of the light the dust's grains send on
---@field glow Vec3f|nil the gas's hot glow (`color` without one)
---@field dust boolean|nil dust, which glows nowhere, not gas
---@field dist number from the eye to its surface

--- The soft ellipsoids of gas and dust nearest the eye, for the space fog; nil or empty for none.
---@param blobs NebulaRenderBlob[]|nil
function RenderCoreSystem:setNebulaBlobs(blobs)
    self.nebulaBlobs = blobs
end

--- The dust clouds round the eye (NebulaCloudSystem:cloudsNear), for the space fog; empty for none.
---@param clouds DustCloudNear[]
function RenderCoreSystem:setDustClouds(clouds)
    self.dustClouds = clouds
    DustCloudVolumes:update(clouds, self.settings.nebulaClouds and self.fogNoiseTex or nil, Engine:getTime())
end

--- The ion storms of the system, as they are this frame, for the space fog; empty for none.
---@param storms StormNear[]
---@param eye Position
function RenderCoreSystem:setStorms(storms, eye)
    StormVolumes:update(storms, eye, Engine:getTime())
end

--- The planets' rings round the eye (AsteroidFieldSystem:dustFieldsNear, at
--- most 2): their dust is one of the space fog's media, lit past the star's
--- shadow map, so the rocks, ships and stations carve light shafts into it.
---@param fields AsteroidDustField[]|nil
function RenderCoreSystem:setDustFields(fields)
    self.dustFields = fields
end

--- The dense fields of rocks round the eye (AsteroidFieldSystem:gravelDust, at most 2): their dust is one of the
--- space fog's media.
---@param fields AsteroidGravelDust[]|nil
function RenderCoreSystem:setGravelDust(fields)
    self.gravelDust = fields
end

--- The dense fields' dust into light/fog_fill's Params.
---@param p ffi.cdata*
function RenderCoreSystem:packGravelDust(p)
    local cfg = Config.render.spaceLight.gravelDust
    local fields = self.gravelDust
    local n = cfg.depth > 0 and fields and math.min(#fields, 2) or 0
    for i = 1, n do
        local f, k = fields[i], (i - 1) * 4
        p.gravelPos[k], p.gravelPos[k + 1], p.gravelPos[k + 2], p.gravelPos[k + 3] = f.x, f.y, f.z, f.radius
        p.gravelLook[k], p.gravelLook[k + 1] = f.height, cfg.depth * f.share / f.radius
        p.gravelLook[k + 2], p.gravelLook[k + 3] = cfg.cell * f.radius, f.seed
    end
    p.gravelCount, p.gravelTint = n, cfg.tint
    p.gravelLight.x, p.gravelLight.y = cfg.scatter, cfg.ambient
    p.gravelLight.z, p.gravelLight.w = cfg.phaseMax, cfg.torn
end

-- LTHEORY_NO_DUST_BANDS=1 leaves the rings' dust from afar out (for before/after captures)
local NO_DUST_BANDS = os.getenv('LTHEORY_NO_DUST_BANDS') == '1'

--- Every ring's band (AsteroidFieldSystem:dustBands): the space fog draws their dust
--- from afar (light/fog_detail), past the reach of the dust round the eye (`setDustFields`).
---@param bands AsteroidDustBand[]|nil
function RenderCoreSystem:setDustBands(bands)
    self.dustBands = bands
end

--- The rings' bands into light/fog_detail's Params: where each lies (camera-relative),
--- its dust's extinction where densest, whether the froxel grid holds its dust round the eye, and the
--- share of the star's light its dust scatters.
---@param p ffi.cdata*
function RenderCoreSystem:packDustBands(p)
    local cfg = Config.render.spaceLight.dustBands
    local shadows = Config.render.spaceLight.shadows
    local bands = cfg.enable and not NO_DUST_BANDS and self.dustBands
    local n = bands and math.min(#bands, cfg.maxBands, 4) or 0
    -- The fields whose dust the grid holds round the eye (light/fog_fill)
    local near = {}
    if shadows.shaftDust > 0 and self.dustFields then
        for i = 1, math.min(#self.dustFields, 2) do near[self.dustFields[i].entity.id] = true end
    end
    for i = 1, n do
        local b, k = bands[i], (i - 1) * 4
        p.bandOrigin[k], p.bandOrigin[k + 1], p.bandOrigin[k + 2], p.bandOrigin[k + 3] = b.x, b.y, b.z, b.radius
        p.bandAxis[k], p.bandAxis[k + 1], p.bandAxis[k + 2], p.bandAxis[k + 3] = b.nx, b.ny, b.nz, b.halfWidth
        -- Its extinction where densest: `depth` straight across its plane (a gaussian of its sigma:
        -- include/field_band), by its density and, a ring's, by its optical depth's share of a dense
        -- ring's (a faint ring's dust is faint from afar too); never denser than the dust round the eye
        local depth = cfg.depth * (b.density / 0.5) * (b.depth and math.min(1, b.depth) or 1)
        local ext = depth / (b.sigma * math.sqrt(2 * math.pi))
        if shadows.shaftDust > 0 then ext = math.min(ext, shadows.shaftDust) end
        p.bandLook[k], p.bandLook[k + 1] = ext, near[b.entity.id] and 1 or 0
        -- The share of the light it scatters: `albedo` for an icy ring's or a belt's dust, a ring's by its
        -- particles' albedo (`RingOptics`) against an icy ring's 0.6
        p.bandLook[k + 2], p.bandLook[k + 3] = cfg.albedo * (b.albedo and b.albedo / 0.6 or 1), b.sigma
    end
    p.bandCount = n
    p.bandSteps = cfg.steps
    p.bandReach = shadows.cascades[#shadows.cascades]
    p.bandAmbient, p.bandPhaseMax, p.bandMaxDepth = cfg.ambient, cfg.phaseMax, cfg.maxDepth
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

-- Deferred lighting pass: global environment + directional + point lights
-- accumulate in one pass (additive pipelines after the global term), then
-- composite with albedo
-- The point lights of the frame (vertex/point_light), and the quad each is drawn with.
local lightList, lightQuad = InstanceList(), nil

function RenderCoreSystem:deferredLighting()
    local buffer0 = self.buffers[Enums.BufferName.buffer0]   -- albedo
    local buffer1 = self.buffers[Enums.BufferName.buffer1]   -- normals/material
    local buffer2 = self.buffers[Enums.BufferName.buffer2]   -- lighting accumulation
    local zBufferL = self.buffers[Enums.BufferName.zBufferL] -- linear depth

    local eye = CameraManager:getEye()
    local normalMat = buffer1:mipView(0)
    local depth = zBufferL:mipView(0)

    -- 0. Ambient occlusion at the downsampled resolution (dsBuffer1 is free
    -- until the god rays)
    local ao = self.buffers[Enums.BufferName.dsBuffer1]
    self:ambientOcclusion(ao, normalMat, depth)
    ExposureManager:meterWhite(normalMat, self.ssResX, self.ssResY)
    -- The star's shadow of the ships, rocks and stations
    self:starShadows()
    local shadowView = self:shadowView() -- before the lighting pass opens (a stand-in is cleared in a pass of its own)
    local aoView = ao:mipView(0)

    -- The debug view's white (cleared in a pass of its own, so before the lighting pass opens).
    -- LTHEORY_LIGHT_VIEW=light shows the light gathered alone (the light passes see a white albedo),
    -- =albedo the albedo alone (the composite takes it for the light): for judging the lighting
    -- apart from the surfaces
    if LIGHT_VIEW and not self.whiteTex then
        self.whiteTex = Tex2D.Create(1, 1, TexFormat.RGBA16F)
        self.whiteTex:clear(1, 1, 1, 1)
    end
    local albedo = buffer0:mipView(0)
    if LIGHT_VIEW == 'light' then albedo = self.whiteTex:view() end

    -- The space fog's froxel grid, before the lighting pass opens: the global light takes the light
    -- of the clouds and storms round each surface from its media (light/global `cloudLight`), and
    -- every pass after the lighting reads the fog itself (include/fog)
    local fogOn = self.settings.volumetricFog and self:fogNoise()
    if fogOn then self:fogGrid(eye) end
    local cur = fogOn and self.fogAtlas.frame % 2 + 1
    local media = fogOn and self.fogAtlas.media[cur]:mipView(0) or nil
    local mediaHaze = fogOn and self.fogAtlas.haze[cur]:mipView(0) or nil
    if not media then
        if not self.noMediaTex then
            -- No media anywhere: no clouds' light (a grid of 0 cells tells the shader as much)
            self.noMediaTex = Tex2D.Create(1, 1, TexFormat.RGBA16F)
            self.noMediaTex:clear(0, 0, 0, 0)
        end
        media = self.noMediaTex:view()
        mediaHaze = media
    end

    -- 1. Global lighting (environment from irMap/envMap), per material (SpaceLightConfig `ambient`)
    local pass = Renderer:beginPass(self:colorPassDesc('Lighting', buffer2, 0, true))
    local globalShader = Cache.Shader('fullscreen_ray', 'light/global')
    pass:setPipeline(Pipelines.get(globalShader, FullscreenState))
    pass:setInputs(albedo, Samplers.LinearClamp,                                  -- texAlbedo
        normalMat, Samplers.LinearClamp, depth, Samplers.LinearClamp,             -- texNormalMat, texDepth
        aoView, Samplers.LinearClamp,                                             -- texAO
        media, Samplers.LinearClamp, mediaHaze, Samplers.LinearClamp)             -- texMedia, texHaze
    local ambient = Config.render.spaceLight.ambient
    local gp = pass:alloc(globalShader:blockType('Params'))
    packMaterialLanes(gp.ambientDiffuse, ambient.diffuse)
    packMaterialLanes(gp.ambientReflection, ambient.reflection)
    -- The scene's share of it (`setAmbientScale`), over every material's weights
    local scale = Config.render.spaceLight.ambientScale
    local air = self.airShare or 1 -- what the air round the eye lets through of the sky (`setAirShare`)
    local sd = (self.ambientScaleDiffuse or scale.diffuse) * air
    local sr = (self.ambientScaleReflection or scale.reflection) * air
    local d, r = gp.ambientDiffuse, gp.ambientReflection
    d.x, d.y, d.z, d.w = d.x * sd, d.y * sd, d.z * sd, d.w * sd
    r.x, r.y, r.z, r.w = r.x * sr, r.y * sr, r.z * sr, r.w * sr
    packMaterialLanes(gp.ambientF0, ambient.f0)
    packMaterialLanes(gp.ambientHaze, ambient.haze)
    packMaterialLanes(gp.ambientCloud, ambient.cloud)
    local cloudGrid = gp.cloudGrid
    if fogOn and self.settings.cloudLight then
        cloudGrid.x, cloudGrid.y = self.fogAtlas.x, self.fogAtlas.y
        cloudGrid.z, cloudGrid.w = ambient.cloudReach, ambient.cloudSpread
    else
        cloudGrid.x, cloudGrid.y, cloudGrid.z, cloudGrid.w = 0, 0, 0, 0
    end
    -- The star that lights the haze (the first directional light)
    local star = self.directionalLights and self.directionalLights[1]
    if star then
        local d = gp.hazeLightDir
        d.x, d.y, d.z, d.w = -star.dir.x, -star.dir.y, -star.dir.z, 1
        gp.hazeLightColor.x, gp.hazeLightColor.y, gp.hazeLightColor.z = star.color.x, star.color.y, star.color.z
    else
        gp.hazeLightDir.w = 0
    end
    pass:drawFullscreen()

    -- 2. Directional lights (star - no distance falloff, like the sun)
    local directional = self.directionalLights
    if directional and #directional > 0 then
        local dirShader = Cache.Shader('fullscreen_ray', 'light/directional')
        pass:setPipeline(Pipelines.get(dirShader, FullscreenAdditive))
        pass:setInputs(albedo, Samplers.LinearClamp, normalMat, Samplers.LinearClamp, depth, Samplers.LinearClamp,
            aoView, Samplers.LinearClamp, shadowView, Samplers.LinearClamp)
        local DirParams = dirShader:blockType('Params')
        for i, light in ipairs(directional) do
            local p = pass:alloc(DirParams)
            p.lightDir.x, p.lightDir.y, p.lightDir.z = light.dir.x, light.dir.y, light.dir.z
            p.lightColor.x, p.lightColor.y, p.lightColor.z = light.color.x, light.color.y, light.color.z
            -- The bodies that shade the light and light what is near them
            packOccluders(p, light.occluders, true)
            -- The shadow map is of the first light (the star)
            packShadow(p, i == 1 and self.shadowFrame or nil)
            local specular = Config.render.spaceLight.starSpecular
            packMaterialLanes(p.specular, specular.strength)
            packMaterialLanes(p.specularF0, specular.f0)
            pass:drawFullscreen()
        end
    end

    -- 3. Point lights (stations, engines, weapon effects, etc.)
    local pointLights = LightManager:getPointLights()
    if #pointLights > 0 then
        -- One draw for all of them; each lights only the pixels its radius can reach
        -- (vertex/point_light), the whole screen only with the eye inside its reach.
        lightQuad = lightQuad or Primitive.Billboard(-1, -1, 1, 1)
        lightList:reset()
        for i = 1, #pointLights do
            local light = pointLights[i]
            local radius = light.radius or 0.0
            if radius > 0 then
                local at, color, intensity = light.pos, light.color, light.intensity or 1.0
                local m, tint = lightList:add()
                m[0], m[1], m[2], m[3] = at.x - eye.x, at.y - eye.y, at.z - eye.z, radius
                tint[0], tint[1], tint[2] = color.x * intensity, color.y * intensity, color.z * intensity
                tint[3] = light.limited or 0
            end
        end
        pass:setPipeline(Pipelines.get(Cache.Shader('point_light', 'light/point'), LightsAdditive))
        pass:setInputs(albedo, Samplers.LinearClamp, normalMat, Samplers.LinearClamp, depth, Samplers.LinearClamp)
        lightList:draw(pass, lightQuad)
    end
    pass:finish()

    -- 4. The nebulae's and storms' detail for the composite (the grid is filled before the lighting pass)
    local detail
    if fogOn then
        detail = self:fogDetail(depth, eye)
    else
        detail = self.buffers[Enums.BufferName.dsBuffer0]
        self:clearTarget('Fog.detail', detail, 0, 0, 0, 1) -- no detail, everything seen through
        self.fogPrev = nil -- the grid's history is stale when the fog comes back
        if self.fogDetailTex then self.fogDetailTex.fresh = true end -- and the detail's
    end

    -- What lies in front of the backdrop, for what draws the backdrop anew over the lit picture (`addOverLit`)
    self.litDetail = detail

    -- 5. Composite: the light passes' radiance, through the fog -> buffer1 (reuse as temp)
    pass = Renderer:beginPass(self:colorPassDesc('Lighting.composite', buffer1, 0, false))
    local compShader = Cache.Shader('fullscreen_ray', 'light/composite')
    pass:setPipeline(Pipelines.get(compShader, FullscreenState))
    local albedoView, lightingView = buffer0:mipView(0), buffer2:mipView(0)
    if LIGHT_VIEW == 'albedo' then lightingView = albedoView end
    pass:setInputs(
        albedoView, Samplers.LinearClamp,         -- texAlbedo
        depth, Samplers.LinearClamp,              -- texDepth
        lightingView, Samplers.LinearClamp,       -- texLighting
        detail:mipView(0), Samplers.LinearClamp)  -- texDetail
    -- The planets and moons, which the haze veils less than other things
    local comp = pass:alloc(compShader:blockType('Params'))
    packOccluders(comp, star and star.occluders)
    local skyLook, skyStar = comp.skyLook, comp.skyStar
    skyLook.x, skyLook.y, skyLook.z, skyLook.w, skyStar.x, skyStar.y, skyStar.z, skyStar.w = self:skyLook()
    pass:drawFullscreen()
    pass:finish()

    -- A discharge's light on its storm's gas (at a quality without the detail march the grid has it). What is
    -- drawn over the picture from here on (atmospheres, plumes, shields) covers the gas in front of it and
    -- takes the light there from the grid: it has to be in it now.
    if fogOn and (self:fogQuality().detail or 0) > 0 and StormVolumes:brightestStrike() then
        self:strikeLight(depth, eye, buffer1)
        self:accumulateFog(eye, true)
    end

    -- What the blasts and engines light of the haze round them
    self:hazeGlow(depth, eye, buffer1, fogOn)

    -- Swap buffer1 (lit result) into buffer0 (main scene buffer)
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer1] =
        self.buffers[Enums.BufferName.buffer1], self.buffers[Enums.BufferName.buffer0]
end

--- The view the directional light reads the star's shadow from: the atlas,
--- or a 1x1 stand-in before there is one (the light ignores it then).
---@return TexView
function RenderCoreSystem:shadowView()
    if self.shadowMap then return self.shadowMap:view() end
    if not self.noShadowMap then
        self.noShadowMap = Tex2D.Create(1, 1, TexFormat.R32F)
        self.noShadowMap:clear(1e30, 0, 0, 0)
    end
    return self.noShadowMap:view()
end

---@class StarShadowCascade
---@field x number centre along R (camera-relative, world units)
---@field y number centre along U
---@field half number half extent (world units)
---@field texel number world units per texel
---@field range number depth range along F (+-, world units)
---@field rx number the axis across the light
---@field ry number the axis across the light
---@field rz number the axis across the light
---@field ux number the other one
---@field uy number the other one
---@field uz number the other one
---@field fx number along the light, toward the scene
---@field fy number along the light, toward the scene
---@field fz number along the light, toward the scene

---Draws a caster's mesh into the shadow map.
---@param pass RenderPass
---@param DrawBlock ffi.ctype*
---@param block ffi.cdata* the cascade's block, copied into the draw's
---@param size integer the block's bytes
---@param eye Position
---@param world ffi.cdata* the caster's transform
---@param mesh Mesh
---@param cut HullCutPlane|nil the plane that cuts it
local function drawCaster(pass, DrawBlock, block, size, eye, world, mesh, cut)
    local d = pass:alloc(DrawBlock)
    ffi.copy(d, block, size)
    ffi.copy(d.mWorld, world, 64)
    if cut then
        local user, n = d.drawUser, cut.normal
        user[16], user[17], user[18], user[19] = n.x, n.y, n.z, HullCut.distance(cut, eye)
    end
    pass:drawMesh(mesh)
end

--- The star's shadow map: the casters `buildPassLists` collected, seen along
--- the star's light (orthographic), into an atlas of up to three cascades centred on
--- the eye (light/shadow_depth: the distance along the light). Sets
--- `shadowFrame` (the light-space frame and cascades) for the directional
--- light, or nil when nothing casts.
function RenderCoreSystem:starShadows()
    self.shadowFrame = nil
    local light = self.directionalLights and self.directionalLights[1]
    local casters = self.shadowCasters
    local shadowFns = self.shadowFns
    if not (self.settings.starShadows and light and (casters.n > 0 or shadowFns.n > 0)) then return end

    local cfg = Config.render.spaceLight.shadows
    local size = cfg.size
    local count = math.min(#cfg.cascades, 3) -- the shaders' array size
    if self.shadowMapSize ~= size or self.shadowMapCount ~= count then
        self.shadowMap = Tex2D.Create(count * size, size, TexFormat.R32F)
        self.shadowDepth = Tex2D.Create(count * size, size, TexFormat.Depth32F)
        local desc = RenderPassDesc.Create('Lighting.shadows')
        desc:color(0, self.shadowMap:view(), LoadOp.Clear, 1e30, 0, 0, 0) -- nothing in the way
        desc:depth(self.shadowDepth:view(), LoadOp.Clear, 1.0)
        self.shadowPassDesc = desc
        self.shadowMapSize, self.shadowMapCount = size, count
    end

    -- The light's frame: F along the light (toward the scene), R and U across it
    local fx, fy, fz = light.dir.x, light.dir.y, light.dir.z
    local fl = math.sqrt(fx * fx + fy * fy + fz * fz)
    fx, fy, fz = fx / fl, fy / fl, fz / fl
    local ux, uy, uz = 0, 1, 0
    if math.abs(fy) > 0.9 then ux, uy, uz = 1, 0, 0 end
    local rx, ry, rz = fy * uz - fz * uy, fz * ux - fx * uz, fx * uy - fy * ux
    local rl = math.sqrt(rx * rx + ry * ry + rz * rz)
    rx, ry, rz = rx / rl, ry / rl, rz / rl
    ux, uy, uz = ry * fz - rz * fy, rz * fx - rx * fz, rx * fy - ry * fx

    -- Each cascade centred on the eye, snapped to its texels in absolute
    -- coordinates (double precision) so the shadows don't crawl as the camera moves
    local eye = CameraManager:getEye()
    local eR = eye.x * rx + eye.y * ry + eye.z * rz
    local eU = eye.x * ux + eye.y * uy + eye.z * uz
    local frame = self.shadowFrameData
    if not frame then
        frame = { cascades = { {}, {}, {} } }
        self.shadowFrameData = frame
    end
    frame.rx, frame.ry, frame.rz = rx, ry, rz
    frame.ux, frame.uy, frame.uz = ux, uy, uz
    frame.fx, frame.fy, frame.fz = fx, fy, fz
    frame.size, frame.count = size, count
    frame.serial = (frame.serial or 0) + 1
    -- The eye it was made round: what reads it in a later frame moves its points by the eye's move since
    frame.eyeX, frame.eyeY, frame.eyeZ = eye.x, eye.y, eye.z
    for k = 1, count do
        local cas = frame.cascades[k]
        local half = cfg.cascades[k]
        local texel = 2 * half / size
        cas.half, cas.texel, cas.range = half, texel, cfg.depthRange
        cas.rx, cas.ry, cas.rz = rx, ry, rz
        cas.ux, cas.uy, cas.uz = ux, uy, uz
        cas.fx, cas.fy, cas.fz = fx, fy, fz
        cas.x = math.floor(eR / texel) * texel - eR
        cas.y = math.floor(eU / texel) * texel - eU
    end

    local shader = Cache.Shader('shadow', 'light/shadow_depth')
    local DrawBlock = shader:blockType('DrawBlock')
    -- A caster with LODs draws, per cascade, the coarsest mesh whose grid is still
    -- finer than `casterTexelsPerCell` texels, and nothing in a cascade it covers
    -- fewer than `casterMinTexels` texels of
    local minTexels, perCell = cfg.casterMinTexels or 0, cfg.casterTexelsPerCell or 2
    local finestLod = cfg.casterFinestLod or 1
    local lodFor = require("Modules.CelestialObjects.Systems.AsteroidMeshPool").lodFor
    for i = 1, casters.n do
        local c = casters[i]
        c.cascadeMesh = c.cascadeMesh or {}
        if c.lods then
            for k = 1, count do
                local across = 2 * c.radius / frame.cascades[k].texel
                local finest = math.min(#c.lods, finestLod)
                c.cascadeMesh[k] = across >= minTexels
                    and c.lods[math.max(finest, lodFor(across / perCell, #c.lods))]
            end
        end
    end
    -- Upload the meshes first: an upload between `alloc` and the draw would flush the block early
    for i = 1, casters.n do
        local c = casters[i]
        if c.lods then
            for k = 1, count do
                if c.cascadeMesh[k] then c.cascadeMesh[k]:resourceId(Renderer) end
            end
        else
            local meshes = c.meshes
            for mi = 1, #meshes do meshes[mi].mesh:resourceId(Renderer) end
        end
    end

    local range = cfg.depthRange
    -- The cascade's frame, the same in every caster's block: filled once per
    -- cascade, copied into each draw's block with the caster's transform
    local block, blockSize = ffi.new(DrawBlock), ffi.sizeof(DrawBlock)
    local pass = Renderer:beginPass(self.shadowPassDesc)
    local pipeline = Pipelines.get(shader, Pipelines.ShadowCaster)
    for k = 1, count do
        local cas = frame.cascades[k]
        pass:setViewport((k - 1) * size, 0, size, size)
        pass:setPipeline(pipeline)
        local u = block.drawUser
        u[0], u[1], u[2], u[3] = rx, ry, rz, cas.x
        u[4], u[5], u[6], u[7] = ux, uy, uz, cas.y
        u[8], u[9], u[10], u[11] = fx, fy, fz, range
        u[12] = cas.half
        for i = 1, casters.n do
            local c = casters[i]
            local reach = cas.half + c.radius
            local lx = c.cx * rx + c.cy * ry + c.cz * rz - cas.x
            local ly = c.cx * ux + c.cy * uy + c.cz * uz - cas.y
            -- In the cascade, and more than a texel across
            if math.abs(lx) <= reach and math.abs(ly) <= reach and c.radius > cas.texel then
                if c.lods then
                    local mesh = c.cascadeMesh[k]
                    if mesh then drawCaster(pass, DrawBlock, block, blockSize, eye, c.world, mesh, c.cut) end
                else
                    local meshes = c.meshes
                    for mi = 1, #meshes do
                        local meshmat = meshes[mi]
                        if meshmat.material.blend == BlendMode.Disabled then
                            drawCaster(pass, DrawBlock, block, blockSize, eye, c.world, meshmat.mesh, c.cut)
                        end
                    end
                end
            end
        end
        -- Belts and rings: their rocks in this cascade, in view or not
        for i = 1, shadowFns.n do
            local e = shadowFns[i]
            e.fn(e.entity, pass, cas, frame)
        end
    end
    pass:finish()
    self.shadowFrame = frame
end

--- Screen-space ambient occlusion into `target` (r: the share of the sky each
--- point sees) for the ambient and planetshine light; all ones when it is off.
---@param target Tex2D
---@param normalMat any the normal/material view
---@param depth any the linear depth view
function RenderCoreSystem:ambientOcclusion(target, normalMat, depth)
    if not self.settings.ambientOcclusion then
        self:clearTarget('Lighting.ao', target, 1, 1, 1, 1) -- every point sees all its sky
        return
    end
    local pass = Renderer:beginPass(self:colorPassDesc('Lighting.ao', target, 0, false))
    local shader = Cache.Shader('fullscreen_ray', 'light/ssao')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(normalMat, Samplers.LinearClamp, depth, Samplers.LinearClamp) -- texNormalMat, texDepth
    local ao = Config.render.spaceLight.ambientOcclusion
    local p = allocParams(pass, shader, 'ssao')
    p.radius, p.strength, p.maxDistance, p.bias = ao.radius, ao.strength, ao.maxDistance, ao.bias
    p.radiusPerDistance = ao.radiusPerDistance
    pass:drawFullscreen()
    pass:finish()
end

--- A 1x1 grid that holds no fog (nothing scattered, everything seen through), bound while the
--- fog is off or not yet filled this frame.
---@return Tex2D
function RenderCoreSystem:noFogGrid()
    if not self.noFog then
        self.noFog = Tex2D.Create(1, 1, TexFormat.RGBA16F)
        self.noFog:clear(0, 0, 0, 1)
    end
    return self.noFog
end

--- The froxel atlases (include/fog_grid: a slice per tile), made for the grid's size across the
--- screen; remade when the supersampled resolution's aspect changes it.
---@return table
function RenderCoreSystem:fogAtlases()
    local gx = self:fogQuality().grid
    local gy = math.max(1, math.floor(gx * self.ssResY / self.ssResX + 0.5))
    local atlases = self.fogAtlas
    if atlases and atlases.x == gx and atlases.y == gy then return atlases end
    local w, h = gx * FOG_TILES_X, gy * FOG_TILES_Y
    local function make(fmt) return Tex2D.Create(w, h, fmt) end
    -- The media twice: each frame's fill blends with the frame before (`fogGrid`)
    atlases = { x = gx, y = gy, frame = 0,
        media = { make(TexFormat.RGBA16F), make(TexFormat.RGBA16F) },
        haze = { make(TexFormat.RGBA16F), make(TexFormat.RGBA16F) },
        segment = make(TexFormat.RGBA16F), segmentHaze = make(TexFormat.RGBA16F),
        fog = make(TexFormat.RGBA16F) }
    atlases.fillDesc = {}
    for i = 1, 2 do
        local fill = RenderPassDesc.Create('Fog.fill')
        fill:color(0, atlases.media[i]:mipView(0), LoadOp.Clear, 0, 0, 0, 0)
        fill:color(1, atlases.haze[i]:mipView(0), LoadOp.Clear, 0, 1, 0, 0)
        atlases.fillDesc[i] = fill
    end
    local segment = RenderPassDesc.Create('Fog.segment')
    segment:color(0, atlases.segment:mipView(0), LoadOp.Clear, 0, 0, 0, 1)
    segment:color(1, atlases.segmentHaze:mipView(0), LoadOp.Clear, 0, 0, 1, 0)
    atlases.segmentDesc = segment
    local integrate = RenderPassDesc.Create('Fog.integrate')
    integrate:color(0, atlases.fog:mipView(0), LoadOp.Clear, 0, 0, 0, 1)
    atlases.integrateDesc = integrate
    -- No history yet
    self.fogPrev = nil
    self.fogAtlas = atlases
    return atlases
end

--- The fog's quality (Config.render.spaceLight.fog.qualities): LTHEORY_FOG_QUALITY's, else the
--- Volumetric Quality setting's, else the config's `quality`.
---@return table { grid, halfRate, detail, detailScale, detailSparse }
function RenderCoreSystem:fogQuality()
    local fog = Config.render.spaceLight.fog
    local setting = UserSettings.volumeQualities[GameState.render.volumeQuality or 0]
    local name = os.getenv('LTHEORY_FOG_QUALITY') or (setting and setting.quality) or fog.quality
    return fog.qualities[name] or fog.qualities[fog.quality]
end

--- The fog's tiling noise volume (fragment/gen/fog_noise: smooth, ridged, billowed and a second
--- smooth fBm, with mips), or nil while it is being baked. The first call starts the bake: a
--- FrameScheduler task that renders FOG_NOISE_SLICES_PER_FRAME slices a frame, so it costs no
--- frame a hitch and is done behind the menu or the loading screen. The fog is off until then. The
--- explosions and the fires read it too.
---@return Tex3D|nil
function RenderCoreSystem:fogNoise()
    if not self.fogNoiseTex and not self.fogNoiseTask then self:startFogNoise() end
    return self.fogNoiseTex
end

---(On its own: LuaJIT can't compile a function that makes a closure, and `fogNoise` is asked many times a frame.)
---@private
function RenderCoreSystem:startFogNoise()
    self.fogNoiseTask = FrameScheduler:spawn("Fog noise bake", function() self:bakeFogNoise() end)
end

--- Renders the fog's noise volume a slice per pass, yielding to the next frame every
--- FOG_NOISE_SLICES_PER_FRAME slices (run as a FrameScheduler task, see `fogNoise`).
function RenderCoreSystem:bakeFogNoise()
    local size = FOG_NOISE_SIZE
    local tex = Tex3D.Create(size, size, size, TexFormat.RGBA8, { mips = true })
    local shader = Cache.Shader('fullscreen_ndc', 'gen/fog_noise')
    local pipeline = Pipelines.get(shader, FullscreenState)
    for z = 0, size - 1 do
        local desc = RenderPassDesc.Create('Fog.noise')
        desc:color(0, tex:layerView(z), LoadOp.Clear, 0, 0, 0, 0)
        local pass = Renderer:beginPass(desc)
        pass:setPipeline(pipeline)
        local p = allocParams(pass, shader, 'fog_noise')
        p.slice, p.size = z, size
        pass:drawFullscreen()
        pass:finish()
        if (z + 1) % FOG_NOISE_SLICES_PER_FRAME == 0 then coroutine.yield() end
    end
    tex:genMipmap()
    self.fogNoiseTex = tex
end

--- Where the eye sits in the fog's noise volume tiled at `cell` world units per cell (in cells,
--- 0..FOG_NOISE_CELLS), worked out in double precision, into the vec4 `o` (w: the cell).
local function packNoiseOrigin(o, eye, cell)
    local period = FOG_NOISE_CELLS
    o.x, o.y, o.z, o.w = (eye.x / cell) % period, (eye.y / cell) % period, (eye.z / cell) % period, cell
end

--- The previous frame's camera into light/fog_fill's Params (its view-projection's rows, the eye's
--- move since, how much of the history to keep), and this frame's kept for the next. The history
--- is dropped when the eye jumps (`historyCut`); where a turn moves froxels off the previous
--- frame's grid, light/fog_fill finds no history for them.
---@param p ffi.cdata*
---@param eye Position
function RenderCoreSystem:packFogHistory(p, eye)
    local viewProj = CameraManager:getProjectionMatrix():product(CameraManager:getViewMatrix())
    local prev = self.fogPrev
    local keep = 0
    if prev then
        local dx, dy, dz = eye.x - prev.eye.x, eye.y - prev.eye.y, eye.z - prev.eye.z
        p.eyeMove.x, p.eyeMove.y, p.eyeMove.z = dx, dy, dz
        if dx * dx + dy * dy + dz * dz < Config.render.spaceLight.fog.historyCut ^ 2 then
            keep = Config.render.spaceLight.fog.history
        end
        for r = 0, 3 do
            local row, b = prev.rows[r + 1], r * 4
            p.prevViewProj[b], p.prevViewProj[b + 1], p.prevViewProj[b + 2], p.prevViewProj[b + 3] = row.x, row.y, row.z, row.w
        end
    end
    p.eyeMove.w = keep
    -- As packed, for the passes after the grid that keep a history of their own (`fogDetail`)
    local packed = self.fogHistoryPacked or {}
    for i = 0, 15 do packed[i] = p.prevViewProj[i] end
    packed.x, packed.y, packed.z, packed.keep = p.eyeMove.x, p.eyeMove.y, p.eyeMove.z, keep
    self.fogHistoryPacked = packed
    prev = prev or { rows = { Vec4f(), Vec4f(), Vec4f(), Vec4f() } }
    for r = 0, 3 do viewProj:getRow(r, prev.rows[r + 1]) end
    prev.eye = Position(eye.x, eye.y, eye.z)
    self.fogPrev = prev
end

--- The light toward the star of the fog passes' Params (the first directional light's, else
--- the star's direction).
local function packLight(p, light)
    if light then
        p.lightDir.x, p.lightDir.y, p.lightDir.z = -light.dir.x, -light.dir.y, -light.dir.z
        p.lightColor.x, p.lightColor.y, p.lightColor.z = light.color.x, light.color.y, light.color.z
    else
        local s = CameraManager:getStarDir()
        p.lightDir.x, p.lightDir.y, p.lightDir.z = s.x, s.y, s.z
        p.lightColor.x, p.lightColor.y, p.lightColor.z = 1.5, 1.4, 1.2
    end
end

--- The blobs and the dust clouds into a fog pass's Params (light/fog_fill, light/fog_detail;
--- include/nebula, include/dust_cloud): the blobs nearest the eye (arrays are float lanes, 4 per
--- vec4), where the eye sits in their noise, and how they look; then the baked clouds.
---@param p ffi.cdata*
---@param eye Position
function RenderCoreSystem:packNebulae(p, eye)
    local clouds = Config.render.spaceLight.nebulaClouds
    packNoiseOrigin(p.nebulaOrigin, eye, clouds.cellScales[1])
    packNoiseOrigin(p.nebulaDetail, eye, clouds.cellScales[2])
    p.nebulaLook.x, p.nebulaLook.y = clouds.glow, clouds.gasOpacity
    p.nebulaLook.z, p.nebulaLook.w = clouds.dustOpacity, clouds.dust
    local blobs = self.settings.nebulaClouds and self.nebulaBlobs or nil
    local nb = blobs and math.min(#blobs, 16) or 0
    for i = 1, nb do
        local b, k = blobs[i], (i - 1) * 4
        p.blobPos[k], p.blobPos[k + 1], p.blobPos[k + 2], p.blobPos[k + 3] = b.x, b.y, b.z, b.density
        p.blobRadii[k], p.blobRadii[k + 1], p.blobRadii[k + 2] = b.radii.x, b.radii.y, b.radii.z
        p.blobColor[k], p.blobColor[k + 1], p.blobColor[k + 2] = b.color.x, b.color.y, b.color.z
        p.blobColor[k + 3] = b.dust and 1 or 0
        local glow = b.glow or b.color
        p.blobGlow[k], p.blobGlow[k + 1], p.blobGlow[k + 2] = glow.x, glow.y, glow.z
    end
    p.blobCount = nb
    p.blobScatter, p.blobAmbient = clouds.scatter, clouds.ambient
    p.blobSelfShadow, p.blobWisp = clouds.selfShadow, clouds.wispiness
    if self.settings.nebulaClouds then DustCloudVolumes:pack(p) else p.dustCount = 0 end
end

-- The pixel of each 2x2 a sparse detail march takes, frame by frame (each in turn, diagonals apart)
local SPARSE_ORDER = { { 0, 0 }, { 1, 1 }, { 1, 0 }, { 0, 1 } }

--- The detail's targets, at the fog quality's `detailScale` (the screen's pixels across one of
--- theirs): this frame's march (with `detailSparse` one texel per 2x2 of them) with the distance
--- each texel's detail lies at, a discharge's light (`strikeLight`), and the accumulated detail twice
--- over (each frame's resolve blends with the frame before).
---@return table
function RenderCoreSystem:fogDetailTargets()
    local quality = self:fogQuality()
    local scale = quality.detailScale or self.settings.downSampleRate
    local w, h = math.ceil(self.resX / scale), math.ceil(self.resY / scale)
    local sparse = quality.detailSparse == true
    local t = self.fogDetailTex
    if t and t.w == w and t.h == h and t.sparse == sparse then return t end
    local mw, mh = w, h
    if sparse then mw, mh = math.ceil(w / 2), math.ceil(h / 2) end
    t = { w = w, h = h, sparse = sparse, frame = 0, fresh = true,
        march = Tex2D.Create(mw, mh, TexFormat.RGBA16F),
        dist = Tex2D.Create(mw, mh, TexFormat.R32F),
        strike = Tex2D.Create(mw, mh, TexFormat.RGBA16F),
        history = { Tex2D.Create(w, h, TexFormat.RGBA16F), Tex2D.Create(w, h, TexFormat.RGBA16F) },
        -- The depth each texel of them is for
        depths = { Tex2D.Create(w, h, TexFormat.R32F), Tex2D.Create(w, h, TexFormat.R32F) }, resolveDescs = {} }
    self.fogDetailTex = t
    return t
end

--- The nebulae's and the storms' detail at the fog quality's resolution (light/fog_detail): what the
--- froxel grid can't hold of them (their filaments, rims, lanes and fronts), for the composite. Each
--- frame marches at another depth in each step; light/fog_detail_resolve blends it with the frame before (reprojected, kept to
--- what this frame's neighbourhood holds), so a still view converges to a smooth one. Returns
--- the resolved detail.
---@param depth any the linear depth view
---@param eye Position
---@return Tex2D
function RenderCoreSystem:fogDetail(depth, eye)
    local targets = self:fogDetailTargets()
    targets.frame = targets.frame + 1
    local current = targets.march
    local light = self.directionalLights and self.directionalLights[1]

    -- 1. This frame's detail, and how far away it lies
    local desc = targets.marchDesc
    if not desc then
        desc = RenderPassDesc.Create('Fog.detail')
        desc:color(0, current:mipView(0), LoadOp.Clear, 0, 0, 0, 1)
        desc:color(1, targets.dist:mipView(0), LoadOp.Clear, 0, 0, 0, 0)
        targets.marchDesc = desc
    end
    local dust, dustLight = DustCloudVolumes:textures()
    local pass = Renderer:beginPass(desc)
    local shader = Cache.Shader('fullscreen_ray', 'light/fog_detail')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        depth, Samplers.LinearClamp,                         -- texDepth
        self.fogNoiseTex:view(), Samplers.LinearMipRepeat,   -- fogNoise
        dust:view(), Samplers.LinearMipClamp,                -- dustDensity
        dustLight:view(), Samplers.LinearClamp)              -- dustLight
    StormVolumes:bind(pass, shader, 'fog_detail')
    local p = allocParams(pass, shader, 'fog_detail')
    packLight(p, light)
    p.steps = self:fogQuality().detail or 0
    local atlases = self.fogAtlas
    p.grid.x, p.grid.y = atlases.x, atlases.y
    -- The frame, for where along each step it marches; the detail's pixels down, for their size
    p.grid.z = targets.frame % 64
    p.grid.w = targets.h
    -- Sparsely, the pixel of each 2x2 marched this frame
    local sub = SPARSE_ORDER[targets.frame % 4 + 1]
    local sx, sy = 0, 0
    if targets.sparse then sx, sy = (sub[1] - 0.5) * 0.5, (sub[2] - 0.5) * 0.5 end
    p.sparse.x, p.sparse.y, p.sparse.z, p.sparse.w = sx, sy, targets.sparse and 1 or 0, 0
    packOccluders(p, light and light.occluders)
    self:packNebulae(p, eye)
    StormVolumes:pack(p, eye)
    self:packDustBands(p)
    pass:drawFullscreen()
    pass:finish()

    -- 2. Blended with the frame before
    local cur, prev = targets.frame % 2 + 1, (targets.frame + 1) % 2 + 1
    desc = targets.resolveDescs[cur]
    if not desc then
        desc = RenderPassDesc.Create('Fog.detailResolve')
        desc:color(0, targets.history[cur]:mipView(0), LoadOp.Clear, 0, 0, 0, 1)
        desc:color(1, targets.depths[cur]:mipView(0), LoadOp.Clear, 0, 0, 0, 0)
        targets.resolveDescs[cur] = desc
    end
    pass = Renderer:beginPass(desc)
    shader = Cache.Shader('fullscreen_ray', 'light/fog_detail_resolve')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        current:mipView(0), Samplers.LinearClamp,               -- texCurrent
        targets.dist:mipView(0), Samplers.LinearClamp,          -- texDist
        targets.history[prev]:mipView(0), Samplers.LinearClamp, -- texHistory
        depth, Samplers.LinearClamp,                            -- texDepth
        targets.depths[prev]:mipView(0), Samplers.LinearClamp)  -- texHistoryDepth
    p = allocParams(pass, shader, 'fog_detail_resolve')
    local packed = self.fogHistoryPacked
    local keep = 0
    if packed and not targets.fresh then
        for i = 0, 15 do p.prevViewProj[i] = packed[i] end
        p.eyeMove.x, p.eyeMove.y, p.eyeMove.z = packed.x, packed.y, packed.z
        keep = packed.keep > 0 and Config.render.spaceLight.fog.detailHistory or 0
    end
    p.eyeMove.w = keep
    p.sparse.x, p.sparse.y, p.sparse.z, p.sparse.w = sub[1], sub[2], targets.sparse and 1 or 0, 0
    pass:drawFullscreen()
    pass:finish()
    targets.fresh = false
    return targets.history[cur]
end

-- The lights the haze glows round (light/haze_glow), and those of them that are no point light's.
local glowList, glowSources = InstanceList(), InstanceList()

--- A light the haze round it glows in, in the next frame's picture: an engine's (a point light has its own).
---@param x number its place against the eye
---@param y number
---@param z number
---@param reach number how far it lights the haze (world units)
---@param red number its colour times its strength
---@param green number
---@param blue number
function RenderCoreSystem:addHazeLight(x, y, z, reach, red, green, blue)
    if glowSources.count >= Config.render.spaceLight.hazeGlow.most then return end
    local m, tint = glowSources:add()
    m[0], m[1], m[2], m[3] = x, y, z, reach
    tint[0], tint[1], tint[2] = red, green, blue
end

--- The glow of the blasts', fires' and engines' light in the haze round them, added to `picture`.
---@param depth any the linear depth view
---@param eye Position
---@param picture Tex2D
---@param fogOn boolean
function RenderCoreSystem:hazeGlow(depth, eye, picture, fogOn)
    local cfg = Config.render.spaceLight.hazeGlow
    local gain = Math.Clamp(tonumber(GameState.render.hazeGlow) or cfg.gain, 0, 2)
    if gain <= 0 then fogOn = false end
    glowList:reset()
    if fogOn and cfg.engines > 0 then
        for i = 0, glowSources.count - 1 do
            local from, m, tint = glowSources.instances[i], glowList:add()
            for k = 0, 3 do m[k] = from.model_matrix[k] end
            for k = 0, 2 do tint[k] = from.color[k] * cfg.engines * gain end
            tint[3] = cfg.core
        end
    end
    glowSources:reset()
    if fogOn and cfg.lights > 0 then
        local lights = LightManager:getPointLights()
        for i = 1, #lights do
            local light = lights[i]
            local at = light.pos
            local x, y, z = at.x - eye.x, at.y - eye.y, at.z - eye.z
            local reach = light.radius * cfg.reach
            if reach > cfg.least * math.sqrt(x * x + y * y + z * z) then
                local m, tint = glowList:add()
                m[0], m[1], m[2], m[3] = x, y, z, reach
                local strength = cfg.lights * gain * light.intensity
                tint[0], tint[1], tint[2] = light.color.x * strength, light.color.y * strength, light.color.z * strength
                tint[3] = cfg.core
                if glowList.count >= cfg.most then break end
            end
        end
    end
    if glowList.count == 0 or not self.fogNoiseTex then return end
    lightQuad = lightQuad or Primitive.Billboard(-1, -1, 1, 1)
    local pass = Renderer:beginPass(self:colorPassDesc('Fog.glow', picture, 0, false))
    local shader = Cache.Shader('point_light', 'light/haze_glow')
    pass:setPipeline(Pipelines.get(shader, LightsAdditive))
    pass:setInputs(
        depth, Samplers.LinearClamp,                       -- texDepth
        self.fogNoiseTex:view(), Samplers.LinearMipRepeat) -- fogNoise
    packNoiseOrigin(allocParams(pass, shader, 'haze_glow').origin, eye, cfg.cell)
    glowList:draw(pass, lightQuad)
    pass:finish()
end

--- The light a storm's discharge gives its gas, added to `picture`: marched at the detail march's
--- resolution (light/fog_strike), then upsampled by depth (light/fog_strike_apply).
---@param depth any the linear depth view
---@param eye Position
---@param picture Tex2D
function RenderCoreSystem:strikeLight(depth, eye, picture)
    local target = self:fogDetailTargets().strike
    local pass = Renderer:beginPass(self:colorPassDesc('Fog.strike', target, 0, true))
    local shader = Cache.Shader('fullscreen_ray', 'light/fog_strike')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        depth, Samplers.LinearClamp,                       -- texDepth
        self.fogNoiseTex:view(), Samplers.LinearMipRepeat) -- fogNoise
    StormVolumes:bind(pass, shader, 'fog_strike')
    local p = allocParams(pass, shader, 'fog_strike')
    p.grid.x = target:getSize().y
    StormVolumes:packGas(p, eye)
    StormVolumes:packStrike(p, eye)
    pass:drawFullscreen()
    pass:finish()

    pass = Renderer:beginPass(self:colorPassDesc('Fog.strikeApply', picture, 0, false))
    pass:setPipeline(Pipelines.get(Cache.Shader('fullscreen_ray', 'light/fog_strike_apply'), FullscreenAdditive))
    pass:setInputs(
        depth, Samplers.LinearClamp,               -- texDepth
        target:mipView(0), Samplers.LinearClamp)   -- texStrike
    pass:drawFullscreen()
    pass:finish()
end

--- The space fog as a froxel grid (include/fog_grid): light/fog_fill puts the media in each
--- froxel (the global haze with its nebula wisps, the dust clouds and blobs, the ion
--- storms), lit by the star past the planets and the star's shadow map and by the nebula;
--- light/fog_segment and light/fog_integrate accumulate them from the eye. The result is bound for every later pass
--- (`Renderer:setFogGrid`): the composite and every translucent shader look up the fog at their
--- own depth.
---@param eye Position
function RenderCoreSystem:fogGrid(eye)
    local atlases = self:fogAtlases()
    local fog = Config.render.spaceLight.fog
    local light = self.directionalLights and self.directionalLights[1]

    -- 1. The media per froxel, blended with the previous frame's (the other atlas of the pair)
    atlases.frame = atlases.frame + 1
    local cur, prev = atlases.frame % 2 + 1, (atlases.frame + 1) % 2 + 1
    local shadow = self:shadowView()
    local noise = self.fogNoiseTex
    local dust, dustLight = DustCloudVolumes:textures()
    local pass = Renderer:beginPass(atlases.fillDesc[cur])
    local shader = Cache.Shader('fullscreen_ray', 'light/fog_fill')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        shadow, Samplers.LinearClamp,                         -- texShadow
        atlases.media[prev]:mipView(0), Samplers.LinearClamp, -- historyMedia
        atlases.haze[prev]:mipView(0), Samplers.LinearClamp,  -- historyHaze
        noise:view(), Samplers.LinearMipRepeat,               -- fogNoise
        dust:view(), Samplers.LinearMipClamp,                 -- dustDensity
        dustLight:view(), Samplers.LinearClamp)               -- dustLight
    StormVolumes:bind(pass, shader, 'fog_fill')
    local p = allocParams(pass, shader, 'fog_fill')
    packLight(p, light)
    -- Where in its slice each froxel is sampled this frame (golden-ratio steps)
    p.grid.x, p.grid.y, p.grid.z = atlases.x, atlases.y, (atlases.frame * 0.6180339887) % 1.0
    -- At half rate the even and the odd slices take turns
    p.grid.w = self:fogQuality().halfRate and atlases.frame % 2 or -1
    self:packFogHistory(p, eye)
    -- With nothing kept from the frame before, a new place every frame would flicker
    if p.eyeMove.w == 0 then p.grid.z = 0.5 end
    -- The map's camera crosses many of the haze's banks a frame: each frame would show others, so the haze is even there
    local forms = CameraManager.activeCamera == "Map" and 0 or 1
    p.hazeForms = forms
    p.wispContrast = fog.wispContrast * forms

    -- Where the eye sits in the haze's noise
    packNoiseOrigin(p.hazeOrigin, eye, fog.cellScale)
    packOccluders(p, light and light.occluders)
    -- The star's shadow map is of the first light (the star)
    packShadow(p, self.shadowFrame)
    self:packNebulae(p, eye)

    -- The dust of the rings round the eye (camera-relative)
    local shadows = Config.render.spaceLight.shadows
    local fields = self.dustFields
    local nf = (shadows.shaftDust > 0 and fields) and math.min(#fields, 2) or 0
    for i = 1, nf do
        local f, k = fields[i], (i - 1) * 4
        p.dustOrigin[k], p.dustOrigin[k + 1], p.dustOrigin[k + 2], p.dustOrigin[k + 3] = f.x, f.y, f.z, f.radius
        p.dustAxis[k], p.dustAxis[k + 1], p.dustAxis[k + 2], p.dustAxis[k + 3] = f.nx, f.ny, f.nz, f.halfWidth
        if i == 1 then p.dustSigma.x = f.sigma else p.dustSigma.y = f.sigma end
    end
    p.dustFieldCount = nf
    p.shaftDust, p.dustAmbient = shadows.shaftDust, shadows.dustAmbient
    p.dustPhaseMax = shadows.dustPhaseMax or 1e3
    p.dustReach = shadows.cascades[#shadows.cascades]

    self:packGravelDust(p)
    StormVolumes:pack(p, eye)
    pass:drawFullscreen()
    pass:finish()

    -- 2. Accumulated from the eye; a discharge's light with it unless `strikeLight` adds that
    self:accumulateFog(eye, (self:fogQuality().detail or 0) == 0)

    Renderer:setFogGrid(atlases.fog)
end

--- The froxels' media accumulated from the eye into the fog's grid.
---@param eye Position
---@param strikes boolean with the light a storm's discharge gives its gas
function RenderCoreSystem:accumulateFog(eye, strikes)
    local atlases = self.fogAtlas
    local light = self.directionalLights and self.directionalLights[1]
    local cur = atlases.frame % 2 + 1

    -- 1. Within each group of slices (a row of tiles)...
    local pass = Renderer:beginPass(atlases.segmentDesc)
    local shader = Cache.Shader('fullscreen_ray', 'light/fog_segment')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        atlases.media[cur]:mipView(0), Samplers.Point, -- texMedia
        atlases.haze[cur]:mipView(0), Samplers.Point)  -- texHaze
    local p = allocParams(pass, shader, 'fog_segment')
    p.grid.x, p.grid.y = atlases.x, atlases.y
    if strikes then StormVolumes:packStrike(p, eye) else p.strikeLook.x = -1 end
    pass:drawFullscreen()
    pass:finish()

    -- 2. ...then from the eye, the haze lit per view ray
    pass = Renderer:beginPass(atlases.integrateDesc)
    shader = Cache.Shader('fullscreen_ray', 'light/fog_integrate')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        atlases.segment:mipView(0), Samplers.Point,     -- texSegment
        atlases.segmentHaze:mipView(0), Samplers.Point) -- texSegmentHaze
    p = allocParams(pass, shader, 'fog_integrate')
    packLight(p, light)
    local glow = Config.render.spaceLight.fog.glow
    p.lightColor.x, p.lightColor.y, p.lightColor.z = p.lightColor.x * glow, p.lightColor.y * glow, p.lightColor.z * glow
    p.grid.x, p.grid.y = atlases.x, atlases.y
    pass:drawFullscreen()
    pass:finish()
end

-- The noise the travel drive's gas is shaped with (light/travel_volume.glsl): 64^3 random lattice
-- values in four independent channels, tiling.
local function travelNoise(self)
    if self.travelNoiseTex then return self.travelNoiseTex end
    local ffi = require("ffi")
    local n = 64 * 64 * 64 * 4
    local bytes = ffi.new("uint8_t[?]", n)
    local x = 0x9e3779b9
    for i = 0, n - 1 do
        -- xorshift32
        x = bit.bxor(x, bit.lshift(x, 13))
        x = bit.bxor(x, bit.rshift(x, 17))
        x = bit.bxor(x, bit.lshift(x, 5))
        bytes[i] = bit.band(x, 255)
    end
    local tex = Tex3D.Create(64, 64, 64, TexFormat.RGBA8)
    tex:setDataBytes(Bytes.FromData(bytes, n), PixelFormat.RGBA, DataFormat.U8)
    self.travelNoiseTex = tex
    return tex
end

--- The quality the travel drive's gas is drawn at (Config.render.travelFx.sheath.volume.qualities):
--- LTHEORY_GAS_QUALITY's, else the Volumetric Quality setting's, else the config's `quality`.
---@return table
function RenderCoreSystem:travelVolumeQuality()
    local volume = Config.render.travelFx.sheath.volume
    local setting = UserSettings.volumeQualities[GameState.render.volumeQuality or 0]
    return volume.qualities[os.getenv('LTHEORY_GAS_QUALITY') or ''] or volume.qualities[setting and setting.quality or '']
        or volume.qualities[volume.quality] or volume.qualities.high
end

--- The travel drive's glow round the ships under way (`travelVolumes`): marched at a share of the
--- resolution (the quality's `resolution`) into its own target, then the scene in buffer0 seen
--- through it into buffer1 (the two swap) with a depth-aware upsample, so its wisps stay
--- sharp against the hulls. With `temporal` the march alternates halves of a checkerboard between
--- two targets, each keeping the other half from the frame before.
function RenderCoreSystem:travelVolumesPass()
    local gas = self:travelVolumesMarch()
    local scene = self.buffers[Enums.BufferName.buffer0]
    local out = self.buffers[Enums.BufferName.buffer1]
    local pass = Renderer:beginPass(self:colorPassDesc('TravelVolumes.apply', out, 0, false))
    pass:setPipeline(Pipelines.get(Cache.Shader('fullscreen_ray', 'light/drive_gas_apply'), FullscreenState))
    pass:setInputs(
        scene:mipView(0), Samplers.LinearClamp,                                       -- texScene
        self.buffers[Enums.BufferName.zBufferL]:mipView(0), Samplers.LinearClamp,     -- texDepth
        gas:mipView(0), Samplers.LinearClamp)                                         -- texGas
    pass:drawFullscreen()
    pass:finish()
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer1] = out, scene
end

--- Marches the ships' gas (`travelVolumes`) into its own target, the quality's `resolution` times
--- coarser than the screen; the target.
function RenderCoreSystem:travelVolumesMarch()
    local volumes, q = self.travelVolumes, self:travelVolumeQuality()
    local eye = CameraManager:getEye()
    local depth = self.buffers[Enums.BufferName.zBufferL]:mipView(0)
    local w = math.max(1, math.floor(self.ssResX / q.resolution))
    local h = math.max(1, math.floor(self.ssResY / q.resolution))
    local targets = self.travelVolumeTargets
    if not targets or targets.w ~= w or targets.h ~= h then
        targets = { w = w, h = h, Tex2D.Create(w, h, TexFormat.RGBA16F), Tex2D.Create(w, h, TexFormat.RGBA16F),
            current = 1, frame = 0 }
        targets[1]:clear(0, 0, 0, 1)
        targets[2]:clear(0, 0, 0, 1)
        self.travelVolumeTargets = targets
    end
    targets.frame = targets.frame + 1
    -- With `temporal` the march writes the other target each frame and reads the last one; without,
    -- it keeps to one, and the other (never read then) is bound in its place.
    if q.temporal then targets.current = 3 - targets.current end
    local target, prev = targets[targets.current], targets[3 - targets.current]

    local pass = Renderer:beginPass(self:colorPassDesc('TravelVolumes.march', target, 0, false))
    local shader = Cache.Shader('fullscreen_ray', 'light/travel_volume')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    local HullFieldAtlas = require("Shared.Helpers.HullFieldAtlas")
    pass:setInputs(depth, Samplers.LinearClamp,              -- texDepth
        HullFieldAtlas.upload():view(), Samplers.LinearClamp, -- fieldAtlas
        travelNoise(self):view(), Samplers.LinearRepeat,      -- noiseTex
        prev:mipView(0), Samplers.Point)                      -- prevVolume
    local p = allocParams(pass, shader, 'travelVolumes')
    local n = math.min(#volumes, 8)
    for i = 1, n do
        local v, b = volumes[i], (i - 1) * 4
        p.hullPos[b], p.hullPos[b + 1], p.hullPos[b + 2], p.hullPos[b + 3] = v.x - eye.x, v.y - eye.y, v.z - eye.z, v.scale
        p.hullFwd[b], p.hullFwd[b + 1], p.hullFwd[b + 2], p.hullFwd[b + 3] = v.fx, v.fy, v.fz, v.seed
        p.hullUp[b], p.hullUp[b + 1], p.hullUp[b + 2], p.hullUp[b + 3] = v.ux, v.uy, v.uz, v.steps
        p.hullSpan[b], p.hullSpan[b + 1], p.hullSpan[b + 2], p.hullSpan[b + 3] = v.middle, v.length, v.radius, v.nz
        p.fieldLo[b], p.fieldLo[b + 1], p.fieldLo[b + 2], p.fieldLo[b + 3] = v.lo[1], v.lo[2], v.lo[3], v.centerX
        p.fieldHi[b], p.fieldHi[b + 1], p.fieldHi[b + 2], p.fieldHi[b + 3] = v.hi[1], v.hi[2], v.hi[3], v.centerY
        p.fieldSlot[b], p.fieldSlot[b + 1], p.fieldSlot[b + 2], p.fieldSlot[b + 3] = v.slotX, v.slotY, v.nx, v.ny
        p.volumeLook[b], p.volumeLook[b + 1], p.volumeLook[b + 2], p.volumeLook[b + 3] = v.strength, v.drift, v.dissolve, v.ball
        p.volumeShape[b], p.volumeShape[b + 1], p.volumeShape[b + 2], p.volumeShape[b + 3] = v.size, v.density, v.kind,
            v.shield
        p.volumeShake[b] = v.shake
        -- The air it burns through (AirBurnSystem)
        local air = v.air
        p.airWay[b + 3], p.airLook[b + 2] = 0, 0
        if air then
            local standoff, reach = require("Modules.Constructs.Systems.AirBurnSystem").shape(air)
            p.airWay[b], p.airWay[b + 1], p.airWay[b + 2], p.airWay[b + 3] = air.x, air.y, air.z, air.kelvin
            p.airLook[b], p.airLook[b + 1], p.airLook[b + 2] = standoff, reach, air.hull
        end
    end
    p.volumeCount = n
    local ownAir = self.travelOwnAir
    p.ownAir.w = 0
    if ownAir then p.ownAir.x, p.ownAir.y, p.ownAir.z, p.ownAir.w = ownAir.x, ownAir.y, ownAir.z, ownAir.kelvin end
    -- The ship the eye is in (a radius of 0: none)
    local own = self.travelOwn
    p.ownUp.w = 0
    if own then
        p.ownFwd.x, p.ownFwd.y, p.ownFwd.z, p.ownFwd.w = own.fx, own.fy, own.fz, own.seed
        p.ownUp.x, p.ownUp.y, p.ownUp.z, p.ownUp.w = own.ux, own.uy, own.uz, own.radius
        p.ownLook.x, p.ownLook.y, p.ownLook.z, p.ownLook.w = own.strength, own.shield, own.dissolve, own.ball
        p.ownShape.x, p.ownShape.y, p.ownShape.z, p.ownShape.w = own.size, own.density, own.kind, own.shake
    end
    p.time = Engine:getTime() % 1000
    p.march.x, p.march.y, p.march.z = q.stepRadii, q.skip, q.temporal and (targets.frame % 2) or -1
    p.atlasSize.x, p.atlasSize.y, p.atlasSize.z = HullFieldAtlas.size()
    local HullField = require("Shared.Helpers.HullField")
    local sheath = Config.render.travelFx.sheath
    p.fieldRange.x, p.fieldRange.y, p.fieldRange.z, p.fieldRange.w = HullField.LOW, HullField.SPAN, sheath.outS, sheath.leftS
    p.march.w = sheath.volume.wake
    pass:drawFullscreen()
    pass:finish()

    return target
end

--- Screen-space god rays: the light round the star that nothing blocks,
--- marched toward the star on screen (dsBuffer1, free until bloom), added to
--- the scene in buffer0.
function RenderCoreSystem:godRays()
    local light = self.directionalLights and self.directionalLights[1]
    if not (light and light.distance) then return end

    -- Nothing to do unless the star is near the screen (the shaders' godRayFade:
    -- in front of the camera and within half a screen of its edge)
    local toStar = Vec3f(-light.dir.x, -light.dir.y, -light.dir.z)
    local ndcX, ndcY, along = CameraManager:projectDirection(toStar, self.resX / self.resY, true)
    if along < 0.05 or math.max(math.abs(ndcX), math.abs(ndcY)) >= 2 then return end

    local raysBuf = self.buffers[Enums.BufferName.dsBuffer1]
    local scene = self.buffers[Enums.BufferName.buffer0]
    local depth = self.buffers[Enums.BufferName.zBufferL]:mipView(0)

    local rays = Config.render.spaceLight.godRays

    -- 1. The march toward the star, gathering the unblocked light round it
    local pass = Renderer:beginPass(self:colorPassDesc('GodRays.march', raysBuf, 0, false))
    local shader = Cache.Shader('fullscreen_ray', 'light/godray_march')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(scene:mipView(0), Samplers.LinearClamp, depth, Samplers.LinearClamp)
    local p = allocParams(pass, shader, 'godray_march')
    p.starDistance, p.starRadius = light.distance, light.radius or 0
    p.glowPower, p.sourceCap = rays.glowPower, rays.sourceCap
    p.reach, p.decay = rays.reach, rays.decay
    pass:drawFullscreen()
    pass:finish()

    -- 2. Onto the scene
    pass = Renderer:beginPass(self:colorPassDesc('GodRays.apply', scene, 0, false))
    shader = Cache.Shader('fullscreen_ray', 'light/godray_apply')
    pass:setPipeline(Pipelines.get(shader, FullscreenAdditive))
    pass:setInputs(raysBuf:mipView(0), Samplers.LinearClamp)
    p = allocParams(pass, shader, 'godray_apply')
    p.tint.x, p.tint.y, p.tint.z = rays.strength, rays.strength, rays.strength
    pass:drawFullscreen()
    pass:finish()
end

---The bloom's three blurs, each round's kept for the composite, at the downsampled size.
---@return Tex2D[]
function RenderCoreSystem:bloomBlurs()
    local blurs = self.bloomRounds
    if blurs and blurs.x == self.dsResX and blurs.y == self.dsResY then return blurs end
    blurs = { x = self.dsResX, y = self.dsResY }
    local w, h = math.max(1, math.floor(self.dsResX)), math.max(1, math.floor(self.dsResY))
    for i = 1, 3 do blurs[i] = Tex2D.Create(w, h, TexFormat.RGBA16F) end
    self.bloomRounds = blurs
    return blurs
end

---A photo's streaks against the setting's (`photoFx.streak`); 1 for the setting's.
---@return number
function RenderCoreSystem:streakShare()
    local usual, own = self.postSettings.streak.strength, self.photoFx.active and self.photoFx.streak
    return own and usual > 0 and own / usual or 1
end

---The frame's light at the downsampled size, into dsBuffer0: what the bloom spreads, and a film's halation.
function RenderCoreSystem:brightExtract()
    local shader = Cache.Shader('fullscreen_ndc', 'filter/bloompre')
    local target = self.buffers[Enums.BufferName.dsBuffer0]
    local pass = Renderer:beginPass(self:colorPassDesc('Post.bloompre', target, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0), Samplers.LinearClamp)
    local p = allocParams(pass, shader, 'bloompre')
    p.size.x, p.size.y = self.resX, self.resY
    pass:drawFullscreen()
    pass:finish()
end

---What the tone curve will multiply the frame's light by.
---@return number
function RenderCoreSystem:postExposure()
    local exposure = self.postSettings.tonemap.exposure * (self.starExposure or 1)
    return self.photoFx.active and exposure * self.photoFx.exposure or exposure
end

---A film's halation (`photoFx.halation`): the light of bright things comes back from behind the emulsion and
---leaves a red rim round them (filter/halation), added to the frame before the tone curve.
function RenderCoreSystem:halation()
    local strength = self.photoFx.active and self.photoFx.halation or 0
    if strength <= 0 then return end
    -- The bloom has made the extract; with the player's bloom off it is made here
    if not self.postSettings.bloom.enable then self:brightExtract() end
    local cfg = Config.render.photo.halation
    local shader = Cache.Shader('fullscreen_ndc', 'filter/halation')
    local pass = Renderer:beginPass(self:colorPassDesc('Post.halation', self.buffers[Enums.BufferName.buffer0],
        self.level or 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenAdditive))
    pass:setInputs(self.buffers[Enums.BufferName.dsBuffer0]:mipView(0), Samplers.LinearClamp)
    local p = allocParams(pass, shader, 'halation')
    p.radius.x, p.radius.y = cfg.radius, cfg.radius * self.resX / self.resY
    p.strength, p.exposure = strength * cfg.strength, self:postExposure()
    p.threshold, p.most = cfg.threshold, cfg.most
    pass:drawFullscreen()
    pass:finish()
end

function RenderCoreSystem:bloom(radius)
    if not self.postSettings.bloom.enable then return end

    local width = radius * 0.2
    local A = self.buffers[Enums.BufferName.dsBuffer0]
    local B = self.buffers[Enums.BufferName.dsBuffer1]

    self:brightExtract()

    -- Each round blurs the last round's blur again (wider each time), and the composite adds the three one
    -- after the other: the glow over three widths falls off with a long, soft tail
    local settings = self.postSettings.bloom
    local tint = settings.glowTint
    local photo = self.photoFx.active and self.photoFx or nil
    local glow = photo and photo.glow or settings.glow
    local blurs = self:bloomBlurs()
    for i = 1, 3 do
        self:blur(B, i == 1 and A or blurs[i - 1], 1, 0, radius, width)
        self:blur(blurs[i], B, 0, 1, radius, width)
    end
    local pass, p = self:openFilter('bloomcomposite', blurs[1]:mipView(0), blurs[2]:mipView(0), blurs[3]:mipView(0))
    p.spread = settings.spread
    p.haze = settings.haze
    p.glow = glow / 3
    p.glowTint.x, p.glowTint.y, p.glowTint.z, p.glowTint.w = tint[1], tint[2], tint[3], tint[4]
    self:closeFilter(pass)
end

-- The narrowest level of the streak's chain (texels across): its light spread over the whole frame.
local STREAK_NARROWEST = 8

---The streak's levels for the frame's size: `down` from a quarter of its width, each half as wide as the one
---before, all as tall; `up` the same but the last. `widths` are those of `down`.
function RenderCoreSystem:streakLevels()
    local levels = self.streaks
    if levels and levels.x == self.dsResX and levels.y == self.dsResY then return levels end
    levels = { x = self.dsResX, y = self.dsResY, down = {}, up = {}, widths = {} }
    local w, h = math.max(1, math.floor(self.dsResX)), math.max(1, math.floor(self.dsResY))
    repeat
        local n = #levels.down + 1
        levels.down[n], levels.widths[n] = Tex2D.Create(w, h, TexFormat.RGBA16F), w
        if w >= 2 * STREAK_NARROWEST then levels.up[n] = Tex2D.Create(w, h, TexFormat.RGBA16F) end
        w = math.floor(w / 2)
    until w < STREAK_NARROWEST
    self.streaks = levels
    return levels
end

---Starts one pass of the streak's chain into `target`: write its params, then `closeStreakPass`.
---@return RenderPass pass
---@return ffi.cdata* params
function RenderCoreSystem:openStreakPass(name, target, src, wide)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/' .. name)
    local pass = Renderer:beginPass(self:colorPassDesc('Post.' .. name, target, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    if wide then
        pass:setInputs(src, Samplers.LinearClamp, wide:mipView(0), Samplers.LinearClamp)
    else
        pass:setInputs(src, Samplers.LinearClamp)
    end
    return pass, allocParams(pass, shader, name)
end

---@param pass RenderPass
function RenderCoreSystem:closeStreakPass(pass)
    pass:drawFullscreen()
    pass:finish()
end

---The streaks an anamorphic lens draws out of small, very bright lights (filter/streak_pre picks them), added
---to the frame before the tone curve.
function RenderCoreSystem:streak()
    local settings = self.postSettings.streak
    local strength = settings.enable and self.postSettings.bloom.enable and settings.strength or 0
    if self.photoFx.active and self.photoFx.streak then strength = self.photoFx.streak end
    if strength <= 0 then return end
    local levels = self:streakLevels()
    local down, up, widths = levels.down, levels.up, levels.widths
    local exposure = self:postExposure()
    local frame = self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0)

    local pass, p = self:openStreakPass('streak_pre', down[1], frame)
    p.size.x, p.size.y = self.resX, self.resY
    -- (never the UI, up to white before the exposure: a raised brightness would streak its text)
    p.exposure, p.threshold, p.most = exposure, math.max(settings.threshold, 1.5 * exposure), settings.most
    self:closeStreakPass(pass)
    for i = 2, #down do
        pass, p = self:openStreakPass('streak_down', down[i], down[i - 1]:mipView(0))
        p.texel = 1 / widths[i - 1]
        self:closeStreakPass(pass)
    end
    local wide = down[#down]
    for i = #down - 1, 1, -1 do
        pass, p = self:openStreakPass('streak_up', up[i], down[i]:mipView(0), wide)
        p.texel, p.stretch = 1 / widths[i + 1], settings.stretch
        self:closeStreakPass(pass)
        wide = up[i]
    end

    local shader = Cache.Shader('fullscreen_ndc', 'filter/streak')
    pass = Renderer:beginPass(self:colorPassDesc('Post.streak', self.buffers[Enums.BufferName.buffer0],
        self.level or 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenAdditive))
    pass:setInputs(wide:mipView(0), Samplers.LinearClamp)
    p = allocParams(pass, shader, 'streak')
    local coating = settings.coating
    p.coating.x, p.coating.y, p.coating.z, p.coating.w = coating[1], coating[2], coating[3], coating[4]
    -- A photo's stronger streaks may also shine brighter than the setting's
    local over = settings.strength > 0 and math.max(1, strength / settings.strength) or 1
    p.strength, p.limit, p.exposure = strength, settings.limit * math.sqrt(over), exposure
    pass:drawFullscreen()
    pass:finish()
end

function RenderCoreSystem:blur(dst, src, dx, dy, radius, variance)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/blur')
    local size = src:getSize()
    local pass = Renderer:beginPass(self:colorPassDesc('Post.blur', dst, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(src:mipView(0), Samplers.LinearClamp)
    local p = allocParams(pass, shader, 'blur')
    p.variance = variance
    p.dir.x, p.dir.y = dx, dy
    p.size.x, p.size.y = size.x, size.y
    p.radius = radius
    pass:drawFullscreen()
    pass:finish()
end

---The Panini projection (`CameraManager:getPanini`, `Shared/Helpers/PaniniProjection`): each pixel
---of the screen from where its direction lands in the frame the scene was drawn into, at its full
---(supersampled) size. Nothing when it is off.
function RenderCoreSystem:panini()
    local p = CameraManager:getPanini()
    if not p then return end
    local shader = Cache.Shader('fullscreen_ndc', 'filter/panini')
    local pass = Renderer:beginPass(self:colorPassDesc('Post.panini', self.buffers[Enums.BufferName.buffer2], 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(0), Samplers.LinearClamp)
    local params = allocParams(pass, shader, 'panini')
    params.extents.x, params.extents.y = p.ex, p.ey
    params.distance, params.scale = p.distance, p.scale
    pass:drawFullscreen()
    pass:finish()
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer2] =
        self.buffers[Enums.BufferName.buffer2], self.buffers[Enums.BufferName.buffer0]
end

function RenderCoreSystem:fxaa()
    if not self.postSettings.fxaa.enable then return end

    local settings = self.postSettings.fxaa

    local pass, p = self:openFilter('fxaa')
    p.fxaaQualitySubpix = settings.strength
    p.fxaaQualityEdgeThreshold = settings.edgeThreshold or 0.125
    p.fxaaQualityEdgeThresholdMin = settings.edgeThresholdMin or 0.0312
    p.size.x, p.size.y = self.resX, self.resY
    self:closeFilter(pass)
end

function RenderCoreSystem:sharpen()
    if not self.postSettings.sharpen.enable then return end

    local settings = self.postSettings.sharpen

    -- Single-pass CAS
    local pass, p = self:openFilter('sharpen_cas')
    p.casSharpness = settings.strength
    p.size.x, p.size.y = self.resX, self.resY -- pixel size for offsets
    self:closeFilter(pass)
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
    local pass, p = self:openFilter('radialblur', self.buffers[Enums.BufferName.zBufferL]:mipView(0))
    p.strength = strength
    p.center.x, p.center.y = cx, cy
    p.reach = 1 + MOTION_BLUR_REACH * fx.radialBlur
    p.clearCenter.x, p.clearCenter.y = fx.blurClearX, 1 - fx.blurClearY
    p.clearRadius = fx.blurClearRadius
    p.aspect = self.resX / self.resY
    self:closeFilter(pass)
end

--- The travel drive overlay (filter/traveldrive.glsl): a pulsing ring in
--- front of the ship and star streaks, added after tone mapping (its colours are
--- display colours; before bloom it blew out to white). Runs only while
--- `motionFx.travelDrive` or `travelCharge` is above 0.
function RenderCoreSystem:travelDrive()
    local fx = self.motionFx
    if fx.travelDrive <= 0 and fx.travelCharge <= 0 then return end
    local pass, p = self:openFilter('traveldrive', self.buffers[Enums.BufferName.zBufferL]:mipView(0))
    p.driveSpeed = fx.driveSpeed
    p.time = Engine:getTime() % 1000 -- keeps the float's precision
    p.aspect = self.resX / self.resY
    p.ringCenter.x, p.ringCenter.y = fx.ringX, 1 - fx.ringY
    p.ringDistance = fx.ringDistance
    p.charge = fx.travelCharge
    local tc = Config.render.speedFeel.travelDrive
    p.firstPerson = fx.firstPerson and 1 or 0
    -- In third person space bends gently round the ship, not across the whole view.
    p.warp = fx.travelDrive * math.max(0, math.min(1, (fx.driveSpeed - 2) / tc.warpFullMult))
        * (fx.firstPerson and 1 or Config.render.speedFeel.thirdPerson.warp)
    self:closeFilter(pass)
end

--- Sensor interference (filter/interference.glsl): torn rows, split colours, static and the
--- lightning's flash over the finished picture, the HUD with it. Runs only while
--- `motionFx.interference` or its flash is above 0.
function RenderCoreSystem:interference()
    local fx = self.motionFx
    if fx.interference <= 0 and fx.interferenceFlash <= 0 then return end
    local pass, p = self:openFilter('interference')
    p.strength = math.min(1, fx.interference)
    p.flash = fx.interferenceFlash
    p.time = Engine:getTime() % 1000
    p.aspect = self.resX / self.resY
    self:closeFilter(pass)
end

-- How fast the exposure follows a star's adaptation (`adaptToStar`): the share of the way a second.
local STAR_ADAPT_RATE = 4

---Adapts the exposure to a bright star filling the view (`LensFlareSystem:drawStar`), as an eye does:
---`exposure` multiplies the tonemap's, the lowest asked for since the last tonemap; it eases there
---and back to 1 once no star asks. With the auto exposure on (ExposureManager) the star's disc darkens
---the view through it, and this is not applied.
---@param exposure number
function RenderCoreSystem:adaptToStar(exposure)
    self.starExposureWanted = math.min(self.starExposureWanted or 1, exposure)
end

---@param dt number seconds the star's exposure follows by (`viewTime`)
function RenderCoreSystem:tonemap(dt)
    if not self.postSettings.tonemap.enable then return end

    local settings = self.postSettings.tonemap
    local exposure = settings.exposure
    if self.photoFx.active then exposure = exposure * self.photoFx.exposure end
    local wanted, current = self.starExposureWanted or 1, self.starExposure or 1
    self.starExposureWanted = nil
    if ExposureManager:isEnabled() then wanted = 1 end
    self.starExposure = current + (wanted - current) * math.min(dt * STAR_ADAPT_RATE, 1)
    exposure = exposure * self.starExposure

    self.toneExposure = exposure

    local lut, lutSize = self:colorLut(settings.lut.file)
    -- (a photo's table comes last, in a pass of its own: `colorTable`)
    local lutStrength = lutSize > 2 and not self:photoTable() and settings.lut.strength or 0
    local pass, p = self:openFilter('tonemap', lut:view())
    self:fillTonemap(p, lutStrength, lutSize)
    self:closeFilter(pass)
end

---@private
---@param p ffi.cdata* filter/tonemap's Params
---@param lutStrength number the colour table's (0: none)
---@param lutSize integer
function RenderCoreSystem:fillTonemap(p, lutStrength, lutSize)
    local settings = self.postSettings.tonemap
    local curve = settings.limitTheory
    local grade = settings.splitTone
    local strength = grade.enable and grade.strength or 0
    if self.photoFx.active and self.photoFx.splitTone then strength = self.photoFx.splitTone end
    local vignette = self.postSettings.vignette
    p.mode = TONEMAPPER_IDS[settings.mode] or 0
    p.exposure = self.toneExposure
    p.size.x, p.size.y = self.resX, self.resY
    p.ltCurve.x, p.ltCurve.y, p.ltCurve.z, p.ltCurve.w = curve.k, curve.power, curve.scale, curve.black
    p.ltShape.x, p.ltShape.y = curve.toe, curve.keepHue
    p.grade.x = strength
    p.vignette.x, p.vignette.y = vignette.beforeCurve and self:vignetteStrength() or 0, vignette.hardness
    p.lutParams.x, p.lutParams.y = lutStrength, lutSize
    if p.grade.x > 0 then packSplitTone(p, grade, self.systemGrade) end
end

--- The colour table `file` names (PostFxConfig `tonemap.lut`, `ColorTables`): its volume and its size. With no
--- file, or one that can't be used, one that changes nothing, of size 2 (the tonemap skips it).
---@param file string|nil
---@return Tex3D, integer
function RenderCoreSystem:colorLut(file)
    local entry = file and file ~= "" and ColorTables.get(file)
    if entry then return entry.tex, entry.size end
    return ColorTables.identity()
end

---The star system's own mood, as the original Limit Theory gave every system (Josh Parnell, dev logs of
---October 2014 and May 2017): its split-tone grade's control points (PostFxConfig `tonemap.splitTone`)
---each moved by a Gaussian of `splitTone.perSystem.amplitude`, at most 2.5 of them, drawn from `rng`.
---nil: no mood, the points as configured.
---@param rng RNG|nil
function RenderCoreSystem:setSystemGrade(rng)
    local amplitude = Config.render.postFx.tonemap.splitTone.perSystem.amplitude
    for i = 1, 3 do
        local m = self.systemGrade[i]
        for c = 1, 3 do
            m[c] = rng and amplitude * Math.Clamp(rng:getGaussian(), -2.5, 2.5) or 0
        end
    end
end

---@return number the vignette's strength: the setting's, or a photo's in its place (0: none)
function RenderCoreSystem:vignetteStrength()
    local settings = self.postSettings.vignette
    if self.photoFx.active and self.photoFx.vignette then return self.photoFx.vignette end
    return settings.enable and settings.strength or 0
end

function RenderCoreSystem:vignette()
    local settings = self.postSettings.vignette
    -- Before the curve (`beforeCurve`), the tonemap darkens the corners in its place
    local strength = settings.beforeCurve and 0 or self:vignetteStrength()
    -- The speed part is round (the setting's darkens per axis: squarish)
    local round = math.min(1, self.motionFx.vignette)
    if strength <= 0 and round <= 0 then return end
    local pass, p = self:openFilter('vignette')
    p.strength = strength
    p.hardness = settings.hardness
    p.roundStrength = round
    p.aspect = self.resX / self.resY
    self:closeFilter(pass)
end

function RenderCoreSystem:aberration()
    local settings = self.postSettings.aberration
    local fx = self.motionFx
    local base = settings.enable and settings.strength or 0
    if self.photoFx.active and self.photoFx.aberration then base = self.photoFx.aberration end
    local strength = math.min(1, base + fx.aberration)
    if strength <= 0 then return end
    local pass, p = self:openFilter('aberration')
    p.strength = strength
    p.split = MOTION_ABERRATION_SPLIT * fx.aberration
    self:closeFilter(pass)
end

function RenderCoreSystem:dither()
    if not self.postSettings.dither.enable then return end

    local pass, p = self:openFilter('dither')
    p.strength = self.postSettings.dither.strength
    self:closeFilter(pass)
end

function RenderCoreSystem:colorgrade()
    local settings = self.postSettings.colorgrade
    local photo = self.photoFx.active and self.photoFx or nil
    -- A photo's grade applies even with the setting's off
    if not settings.enable and not (photo and (photo.grade or photo.saturation)) then return end

    local pass, p = self:openFilter('colorgrade')
    self:fillColorgrade(p, photo and photo.grade or settings.mode, photo and photo.grade and photo.tableStrength or 1)
    self:closeFilter(pass)
end

---@private
---@param p ffi.cdata* filter/colorgrade's Params
---@param mode string Enums.ColorGrades
---@param strength number how much of the mode's grade (0..1)
function RenderCoreSystem:fillColorgrade(p, mode, strength)
    local settings = self.postSettings.colorgrade
    local photo = self.photoFx.active and self.photoFx or nil
    -- A photo's shadows, midtones and highlights move the setting's lift, gamma and gain on every channel
    local lift = photo and photo.shadows or 0
    local gamma = 2 ^ (photo and photo.midtones or 0)
    local gain = 1 + (photo and photo.highlights or 0)
    p.mode = COLOR_GRADE_IDS[mode] or 0
    p.strength = strength
    p.preExposure = settings.preExposure
    p.temperature = photo and photo.temperature or settings.temperature
    p.tint = settings.tint
    p.saturation = photo and photo.saturation or settings.saturation
    p.contrast = photo and photo.contrast or settings.contrast
    p.brightness = settings.brightness
    p.vibrance = settings.vibrance
    p.lift.x, p.lift.y, p.lift.z = settings.lift[1] + lift, settings.lift[2] + lift, settings.lift[3] + lift
    p.gamma.x, p.gamma.y, p.gamma.z =
        settings.gamma[1] * gamma, settings.gamma[2] * gamma, settings.gamma[3] * gamma
    p.gain.x, p.gain.y, p.gain.z = settings.gain[1] * gain, settings.gain[2] * gain, settings.gain[3] * gain
end

--- Depth of field (`photoFx.dof`): buffer0 blurred by its distance from the
--- focus (filter/dof), at the scene's resolution, into buffer2; the two swap.
function RenderCoreSystem:depthOfField()
    local fx = self.photoFx
    local cfg = Config.render.photo.dof
    -- The settings are in pixels of the window; the scene may be drawn larger or smaller, a hi-res shot's among them
    local ss = self.ssResY / Window:height()
    local rings, spread = fx.table and cfg.photoRings or cfg.rings, 0
    if fx.table then
        -- A photo's blur reads the frame at the mip its taps lie apart at, so a small light fills the lens's shape
        self.buffers[Enums.BufferName.buffer0]:genMipmap()
        spread = math.max(0, math.log(fx.maxBlur * ss / rings) / math.log(2) + 0.3)
    end
    local target = self.buffers[Enums.BufferName.buffer2]
    local pass = Renderer:beginPass(self:colorPassDesc('Post.dof', target, 0, false))
    local shader = Cache.Shader('fullscreen_ndc', 'filter/dof')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(
        fx.table and self.buffers[Enums.BufferName.buffer0]:view() or self.buffers[Enums.BufferName.buffer0]:mipView(0),
        Samplers.LinearMipClamp,
        self.buffers[Enums.BufferName.zBufferL]:mipView(0), Samplers.Point)
    local p = allocParams(pass, shader, 'dof')
    p.rings, p.spread, p.shape = rings, spread, (fx.blurShape or 1) - 1
    p.size.x, p.size.y = self.ssResX, self.ssResY
    p.focus = fx.focus
    p.aperture = fx.aperture * ss
    p.maxRadius = fx.maxBlur * ss
    p.nearScale = cfg.nearScale
    if self.shotFrame then
        -- In bands: a driver may take one draw of a hi-res shot's many taps for a hang, and end it
        local height = math.ceil(self.ssResY / cfg.shotBands)
        for y = 0, self.ssResY - 1, height do
            pass:setScissor(0, y, self.ssResX, math.min(height, self.ssResY - y))
            pass:drawFullscreen()
        end
    else
        pass:drawFullscreen()
    end
    pass:finish()
    self.buffers[Enums.BufferName.buffer0], self.buffers[Enums.BufferName.buffer2] =
        self.buffers[Enums.BufferName.buffer2], self.buffers[Enums.BufferName.buffer0]
end

--- What `setOverPicture` was given for this frame, onto the finished picture.
---@private
function RenderCoreSystem:drawOverPicture()
    local fn = self.overPicture
    if not fn then return end
    self.overPicture = nil
    local pass = Renderer:beginPass(self:colorPassDesc('Post.over', self.buffers[Enums.BufferName.buffer0],
        self.level or 0, false))
    fn()
    pass:finish()
end

--- The key of a photo's colour table (`photoFx.table`), in place of the setting's (`tonemap.lut`); nil for the
--- setting's, which stays under a colour grade.
---@return string|nil
function RenderCoreSystem:photoTable()
    local fx = self.photoFx
    return fx.active and not fx.grade and fx.table or nil
end

---@param p ffi.cdata* filter/lut's Params
---@param size integer the table's entries along a side
---@param strength number
---@param flip boolean|nil upside down
local function fillLut(p, size, strength, flip)
    p.strength, p.size, p.flip = strength, size, flip and 1 or 0
end

--- A photo's colour table over the finished picture (filter/lut), the flares and the darkened corners in it.
function RenderCoreSystem:colorTable()
    local key = self:photoTable()
    local strength = key and self.photoFx.tableStrength or 0
    if strength <= 0 then return end
    local entry = ColorTables.get(key)
    if not entry then return end
    local pass, p = self:openFilter('lut', entry.tex:view())
    fillLut(p, entry.size, strength)
    self:closeFilter(pass)
end

--- The picture in every colour look side by side (`Config.render.photo.previews`), in the order of
--- `ColorTables.list`, its first row at the top of the texture as `Gui:image` shows it; nil before the first. Drawn in
--- the frames `photoFx.previews` is set for.
---@return Tex2D|nil
function RenderCoreSystem:tablePreviews()
    return self.previews and self.previews.tex
end

---@private
---@return boolean whether this frame draws the previews
function RenderCoreSystem:previewsDue()
    return self.photoFx.active and self.photoFx.previews and not self.shotFrame
end

--- One small copy of the frame's light before its colour grade, for the previews.
---@private
function RenderCoreSystem:keepPreviewScene()
    if not self:previewsDue() then return end
    local cfg = Config.render.photo.previews
    local rows = math.ceil(#ColorTables.list() / cfg.columns)
    local kept = self.previews
    if not kept or kept.rows ~= rows then
        local function small(format) return Tex2D.Create(cfg.width, cfg.height, format) end
        kept = {
            rows = rows,
            tex = Tex2D.Create(cfg.columns * (cfg.width + cfg.gap) - cfg.gap, rows * (cfg.height + cfg.gap) - cfg.gap,
                TexFormat.RGBA8),
            scene = small(TexFormat.RGBA16F),
            graded = small(TexFormat.RGBA16F),
            shown = small(TexFormat.RGBA8),
        }
        self.previews = kept
    end
    -- The middle of the picture, as wide and tall as the preview's shape lets it be
    local wide = (self.resX / self.resY) / (cfg.width / cfg.height)
    self:previewPass('thumbnail', kept.scene, self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0), nil,
        function(p)
            p.share.x, p.share.y = math.min(1, 1 / wide), math.min(1, wide)
            p.texel.x, p.texel.y = 1 / cfg.width, 1 / cfg.height
        end)
end

---@private
---@param name string the filter
---@param target Tex2D
---@param src TexView
---@param lut Tex3D|nil
---@param fill fun(p: ffi.cdata*)
---@param x number|nil where in the target the preview goes, texels; nil: it fills it
---@param y number|nil
function RenderCoreSystem:previewPass(name, target, src, lut, fill, x, y)
    local cfg = Config.render.photo.previews
    local shader = Cache.Shader('fullscreen_ndc', 'filter/' .. name)
    local pass = Renderer:beginPass(self:colorPassDesc('Preview.' .. name, target, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    if x then pass:setViewport(x, y, cfg.width, cfg.height) end
    if lut then
        pass:setInputs(src, Samplers.LinearClamp, lut:view(), Samplers.LinearClamp)
    else
        pass:setInputs(src, Samplers.LinearClamp)
    end
    fill(allocParams(pass, shader, name))
    pass:drawFullscreen()
    pass:finish()
end

---A small picture's light as the screen would show it: through the bloom, the smoothing, the sharpening, the
---colour grade and the tone curve in force, without what belongs to the whole screen (the vignette, the grain).
---The picture counts as a piece of the screen at its own pixels, so the effects reach as far as on the screen.
---@param light Tex2D RGBA16F
---@param shown Tex2D RGBA8 of its size
function RenderCoreSystem:finishPreview(light, shown)
    local post = self.postSettings
    local work = self:previewWork(light:getSize())
    local source = light
    local function into(name, fill, ...)
        local target = source == work.a and work.b or work.a
        self:previewFilter(name, target, fill, source:view(), Samplers.LinearClamp, ...)
        source = target
    end
    if post.bloom.enable then
        local bloom, tint = post.bloom, post.bloom.glowTint
        self:previewFilter('bloompre', work.bright, function(p) p.size.x, p.size.y = work.width, work.height end,
            light:view(), Samplers.LinearClamp)
        for i = 1, 3 do
            self:blur(work.across, i == 1 and work.bright or work.rounds[i - 1], 1, 0, bloom.radius, bloom.radius * 0.2)
            self:blur(work.rounds[i], work.across, 0, 1, bloom.radius, bloom.radius * 0.2)
        end
        into('bloomcomposite', function(p)
            p.spread, p.haze, p.glow = bloom.spread, bloom.haze, bloom.glow / 3
            p.glowTint.x, p.glowTint.y, p.glowTint.z, p.glowTint.w = tint[1], tint[2], tint[3], tint[4]
        end, work.rounds[1]:view(), Samplers.LinearClamp, work.rounds[2]:view(), Samplers.LinearClamp,
            work.rounds[3]:view(), Samplers.LinearClamp)
    end
    if post.fxaa.enable then
        local fxaa = post.fxaa
        into('fxaa', function(p)
            p.fxaaQualitySubpix = fxaa.strength
            p.fxaaQualityEdgeThreshold = fxaa.edgeThreshold or 0.125
            p.fxaaQualityEdgeThresholdMin = fxaa.edgeThresholdMin or 0.0312
            p.size.x, p.size.y = work.width, work.height
        end)
    end
    if post.sharpen.enable then
        into('sharpen_cas', function(p)
            p.casSharpness = post.sharpen.strength
            p.size.x, p.size.y = work.width, work.height
        end)
    end
    if post.colorgrade.enable then
        into('colorgrade', function(p) self:fillColorgrade(p, post.colorgrade.mode, 1) end)
    end
    local lut, lutSize = self:colorLut(post.tonemap.lut.file)
    self:previewFilter('tonemap', shown, function(p)
        self:fillTonemap(p, lutSize > 2 and post.tonemap.lut.strength or 0, lutSize)
        p.exposure = self:postExposure()
        p.vignette.x = 0
    end, source:view(), Samplers.LinearClamp, lut:view(), Samplers.LinearClamp)
end

---The textures `finishPreview` works in, for a picture of `size`.
---@private
function RenderCoreSystem:previewWork(size)
    local work = self.previewTextures
    if work and work.width == size.x and work.height == size.y then return work end
    local down = self.settings.downSampleRate
    local function texture(w, h)
        return Tex2D.Create(math.max(1, math.floor(w)), math.max(1, math.floor(h)), TexFormat.RGBA16F)
    end
    work = {
        width = size.x, height = size.y,
        a = texture(size.x, size.y), b = texture(size.x, size.y),
        bright = texture(size.x / down, size.y / down), across = texture(size.x / down, size.y / down),
        rounds = {},
    }
    for i = 1, 3 do work.rounds[i] = texture(size.x / down, size.y / down) end
    self.previewTextures = work
    return work
end

---One filter over a whole target of `finishPreview`, its inputs as `setInputs` takes them.
---@private
function RenderCoreSystem:previewFilter(name, target, fill, ...)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/' .. name)
    local pass = Renderer:beginPass(self:colorPassDesc('Preview.' .. name, target, 0, false))
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(...)
    fill(allocParams(pass, shader, name))
    pass:drawFullscreen()
    pass:finish()
end

--- The previews, of the kept copy: each colour grade as the picture's grade and tone curve would have it, the game's
--- colour table over it; each colour table over the game's own grade.
---@private
function RenderCoreSystem:drawTablePreviews()
    local kept = self.previews
    if not (kept and self:previewsDue()) then return end
    self.photoFx.previews = false
    local cfg, post = Config.render.photo.previews, self.postSettings
    local own, ownSize = self:colorLut(post.tonemap.lut.file)

    -- The scene through a grade and the tone curve
    local function show(mode, lutStrength)
        self:previewPass('colorgrade', kept.graded, kept.scene:mipView(0), nil,
            function(p) self:fillColorgrade(p, mode, 1) end)
        self:previewPass('tonemap', kept.shown, kept.graded:mipView(0), own,
            function(p) self:fillTonemap(p, lutStrength, ownSize) end)
    end
    local function draw(i, entry)
        local column, row = (i - 1) % cfg.columns, math.floor((i - 1) / cfg.columns)
        self:previewPass('lut', kept.tex, kept.shown:mipView(0), entry.tex,
            function(p) fillLut(p, entry.size, 1, true) end,
            column * (cfg.width + cfg.gap), row * (cfg.height + cfg.gap))
    end
    local tables = ColorTables.list()
    for i, entry in ipairs(tables) do
        if entry.grade then
            show(entry.grade, ownSize > 2 and post.tonemap.lut.strength or 0)
            draw(i, entry)
        end
    end
    show(post.colorgrade.enable and post.colorgrade.mode or Enums.ColorGrades.Neutral, 0)
    for i, entry in ipairs(tables) do
        if entry.tex and not entry.grade then draw(i, entry) end
    end
end

--- Film grain and letterbox bars (`photoFx`), last in the chain.
function RenderCoreSystem:film()
    local fx = self.photoFx
    -- The photo look's grain and bars over the settings' grain (PostFxConfig `film`, a look's, unless the player
    -- turned Film Grain off)
    local film = self.postSettings.film
    local grain = fx.active and fx.grain or (film.enable and film.grain or 0)
    local letterbox = fx.active and fx.letterbox or 0
    if grain <= 0 and letterbox <= 0 then return end
    local pass, p = self:openFilter('film')
    p.size.x, p.size.y = self.resX, self.resY
    p.grain = grain
    -- The grain keeps its size on screen in a hi-res shot
    p.grainSize = (self.photoFx.active and Config.render.photo.grainSize or self.postSettings.film.grainSize)
        * self.shotScale
    p.letterbox = letterbox
    p.seed = (Engine:getTime() * 7.31) % 61
    self:closeFilter(pass)
end

--- The look of photos and cinematic shots on top of the post settings: a
--- table its owner changes in place (see `resetPhotoFx` for the fields).
---@return table
function RenderCoreSystem:getPhotoFx()
    return self.photoFx
end

--- Turns the photo look off and back to its defaults: nothing in place of the settings.
function RenderCoreSystem:resetPhotoFx()
    local fx = self.photoFx
    fx.active      = false
    fx.exposure    = 1.0   -- multiplies the tonemap's exposure
    fx.grade       = nil   -- an Enums.ColorGrades mode in place of the setting's, nil = the setting's
    fx.table       = nil   -- a colour look's key (`ColorTables`) in place of the setting's (tonemap.lut), as the last of
                           -- the picture's colour; nil = the setting's. A photo's (not a cinematic shot's) has one.
    fx.tableStrength = 1   -- how much of it, or of `grade` (0..1)
    fx.previews    = false -- draw the colour tables' previews in the next frame (`tablePreviews`)
    fx.vignette    = nil   -- the vignette's strength in place of the setting's, nil = the setting's
    fx.saturation  = nil   -- the colour grade's saturation (0..2) in place of the setting's
    fx.contrast    = nil   -- the colour grade's contrast (0..2) in place of the setting's
    fx.temperature = nil   -- the colour grade's temperature (-1 blue .. 1 orange) in place of the setting's
    fx.aberration  = nil   -- the chromatic aberration's strength (0..1) in place of the setting's
    fx.glow        = nil   -- the bloom's HDR glow in place of the setting's (bloom.glow)
    fx.splitTone   = nil   -- the split tone's strength (0..1) in place of the setting's (0 when it is off)
    fx.shadows     = 0     -- added to the colour grade's lift on every channel
    fx.midtones    = 0     -- the colour grade's gamma times 2^this on every channel (stops)
    fx.highlights  = 0     -- the colour grade's gain times 1 + this on every channel
    fx.dof         = false -- depth of field on
    fx.focus       = 100   -- focus distance, world units
    fx.aperture    = 12    -- blur at infinity, pixels of the screen
    fx.maxBlur     = 16    -- the most blur, pixels of the screen
    fx.blurShape   = 1     -- the lens's opening (index into Config.render.photo.dof.shapes)
    fx.halation    = 0     -- film halation round bright things (0..1), 0 = none
    fx.streak      = nil   -- the anamorphic streaks' strength in place of the setting's
    fx.grain       = 0     -- film grain strength, 0 = none
    fx.letterbox   = 0     -- the aspect ratio to crop to (wider: bars above and below, narrower: at the sides), 0 = none
    self.previews, self.overPicture = nil, nil
end

--- Save the next frame at `scale` times the window's resolution to `path`, as
--- drawn; its ending names the format (.webp, lossless, or .png). The scale is
--- lowered to what fits the texture limit. The frame renders the scene without
--- supersampling, and the buffers are made for it and back after it, so the
--- frame takes longer. A thread compresses and writes the file.
---@param path string
---@param scale integer 2 or more
---@param done fun(path: string, width: integer, height: integer)|nil called once it is on disk, or could not be saved
function RenderCoreSystem:requestHiResShot(path, scale, done)
    self.hiResShot = { path = path, scale = scale, done = done }
end

---@return boolean pending a hi-res shot will be taken on the next frame, or is being written
function RenderCoreSystem:isHiResShotPending()
    return self.hiResShot ~= nil or self.writingShot ~= nil
end

--- The largest scale up to `scale` at which a window of `rx` x `ry` fits the
--- texture limit (1: none does).
---@param rx integer
---@param ry integer
---@param scale integer
---@return integer
function RenderCoreSystem:fittingShotScale(rx, ry, scale)
    scale = math.floor(scale or 1)
    while scale > 1 and math.max(rx, ry) * scale > MAX_TEXTURE_DIMENSION do
        scale = scale - 1
    end
    return (math.max(1, scale))
end

--- Save the frame just drawn, the finished image in buffer0, for the pending hi-res shot. A thread writes it.
function RenderCoreSystem:saveHiResShot()
    local shot = self.hiResShot
    self.hiResShot = nil
    if not shot then return end
    -- The buffers keep their first row at the bottom (the window is y-up), a
    -- PNG at the top: turn the image over into buffer2, then save that.
    local flipped = self.buffers[Enums.BufferName.buffer2]
    local pass = Renderer:beginPass(self:colorPassDesc('Shot.flip', flipped, 0, false))
    local shader = Cache.Shader('fullscreen_ndc', 'filter/flip_y')
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(0), Samplers.Point)
    pass:drawFullscreen()
    pass:finish()
    Renderer:sync()
    flipped:saveAsync(shot.path)
    self.writingShot = { path = shot.path, done = shot.done, w = self.resX, h = self.resY }
end

--- Tells of the hi-res shot being written once that is over.
function RenderCoreSystem:finishHiResShot()
    if Tex2D.SavesRunning() > 0 then return end
    local shot = self.writingShot
    self.writingShot = nil
    if File.Exists(shot.path) then
        Log.Info('Hi-res screenshot (%dx%d) saved to <%s>', shot.w, shot.h, shot.path)
    end
    if shot.done then shot.done(shot.path, shot.w, shot.h) end
end

---The fit of the finished picture to the screen (include/screen_fit), from the player's screen setup; both 0
---while the screen is taken as it is.
---@return number dark
---@return number bright
function RenderCoreSystem:screenFit()
    local reach = Config.render.screenFit.reach
    local dark, bright = tonumber(GameState.render.screenDark) or 0, tonumber(GameState.render.screenBright) or 0
    return Math.Clamp(dark, -1, 1) * reach, -Math.Clamp(bright, -1, 1) * reach
end

--- Draw the final image over the whole window. The `fullscreen_ndc` quad has
--- uv.y = 0 at the bottom row, which is how the window is y-up in GL: no flip
--- is needed (the old y-down flipped rectangle did exactly this).
---@param pass RenderPass the open backbuffer pass
function RenderCoreSystem:present(pass)
    local win = Window:size()
    if self.resX < win.x and not self.shotFrame then
        local upscale = Cache.Shader('fullscreen_ndc', 'filter/upscale')
        pass:setPipeline(Pipelines.get(upscale, FullscreenState))
        pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0), Samplers.Point)
        local p = allocParams(pass, upscale, 'upscale')
        p.size.x, p.size.y = self.resX, self.resY
        p.stretch = Config.render.general.upscaleStretch
        p.fit.x, p.fit.y = self:screenFit()
        pass:drawFullscreen()
        return
    end
    local dark, bright = self:screenFit()
    local fitted = dark ~= 0 or bright ~= 0
    local sh = Cache.Shader('fullscreen_ndc', fitted and 'filter/screen_fit' or 'filter/identity')
    pass:setPipeline(Pipelines.get(sh, FullscreenState))
    -- The buffer is the size of the window, so this is a copy: sample exactly one texel per
    -- pixel. (A linear filter at texel centres is a copy only up to the rounding of the
    -- interpolated uv, which differs between GL and wgpu: GL blurred every pixel a little,
    -- and let a NaN texel poison its neighbours.)
    -- On a hi-res shot's frame the image is larger than the window: filter it down.
    local sampler = self.shotFrame and Samplers.LinearClamp or Samplers.Point
    pass:setInputs(self.buffers[Enums.BufferName.buffer0]:mipView(self.level or 0), sampler)
    if fitted then
        local p = allocParams(pass, sh, 'screen_fit')
        p.fit.x, p.fit.y = dark, bright
    end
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
    return self.frameRate.currentFPS
end

---@param inMs boolean
function RenderCoreSystem:getFrameTime(inMs)
    if inMs then
        return self.frameRate.currentFrameTime * 1000
    else
        return self.frameRate.currentFrameTime
    end
end

---@param inMs boolean
function RenderCoreSystem:getSmoothFrameTime(inMs)
    if inMs then
        return self.frameRate.smoothFrameTime * 1000
    else
        return self.frameRate.smoothFrameTime
    end
end

function RenderCoreSystem:getSmoothFPS()
    return self.frameRate.smoothFPS
end

return RenderCoreSystem()
