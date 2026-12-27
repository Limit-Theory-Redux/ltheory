--- Bakes a star system's sky from its shape (`SkyShape`): how the light of its stars reaches into the gas,
--- as a volume (gen/sky_light), then the gas marched through it (gen/sky_gas), then the cube map of the sky, that
--- gas before the light of the far stars (gen/sky_nebula). Run in a task (`FrameScheduler`) all of it goes over
--- frames.
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local GenUtil = require("Core.ECS.Mesh.Util.GenUtil")
local Pipelines = require("Render.Pipelines")
local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")

local SkyNebula = {}

-- Texels per side of the light's volume, and how many of its slices a frame bakes.
local LIGHT_CELLS, LIGHT_SLICES_PER_FRAME = 128, 8
-- Texels per side of a face of the gas's map: as fine as the gas's own forms, not as the finished sky.
local GAS_RES = 1536
-- A small sky's gas and light through it (`small`), against its own texels per side.
local SMALL_GAS, SMALL_THROUGH = 0.5, 0.25
-- Texels per side of the map of how much light comes through the gas: the stars behind it read it.
local THROUGH_RES = 512
-- The most texels per side of a face where the adapter can't hold the sky compressed: four times the memory each.
local UNCOMPRESSED_RES = 2048

-- A sky's light is measured on a map this small, then brought toward USUAL_LIGHT (the mean over the sky,
-- linear): the share of the way in the exponent, and at most this much darker or brighter. A shape's
-- `strength` says how bright its sky is; how its gas happens to lie changes that only a little.
local MEASURE_RES = 24
local USUAL_LIGHT, LEVELLING, DARKEST, BRIGHTEST = 0.05, 0.7, 0.3, 2.0

local FullscreenState = { vertex = VertexLayout.Fullscreen }

local function set(v, x, y, z, w) v.x, v.y, v.z, v.w = x, y, z, w end

local function setVec(v, xyz, w) set(v, xyz[1], xyz[2], xyz[3], w) end

---Writes one vec4 of a block's array of them, which Lua sees as its floats in a row.
---@param v ffi.cdata* float[4 * count]
---@param i integer from 0
---@param xyz number[]
---@param w number
local function setItem(v, i, xyz, w)
    v[4 * i], v[4 * i + 1], v[4 * i + 2], v[4 * i + 3] = xyz[1], xyz[2], xyz[3], w
end

---Writes the shape's gas and stars into a new (zeroed) block of either shader: a bank or a star with no
---radius is none.
---@param p ffi.cdata*
---@param shape SkyShape
local function setGas(p, shape)
    for i = 0, 3 do
        local bank, star = shape.banks[i + 1], shape.stars[i + 1]
        if bank then
            setItem(p.skyBank, i, bank.at, bank.radius)
            setItem(p.skyFlat, i, bank.flat, bank.flatness)
        end
        if star then
            setItem(p.skyStar, i, star.at, star.hollow)
            setItem(p.skyShine, i, star.light, star.ionizing)
        end
    end
    setVec(p.skySeed, shape.seed, shape.contrast)
    set(p.skyLook, shape.dust, shape.threads, shape.glow, shape.scatter)
end

---The fog's noise volume, baked now if it isn't yet.
---@return Tex3D
local function noiseVolume()
    if FrameScheduler:inTask() then
        while not RenderCoreSystem:fogNoise() do FrameScheduler:nextFrame() end
    elseif not RenderCoreSystem.fogNoiseTex then
        local bake = coroutine.create(function() RenderCoreSystem:bakeFogNoise() end)
        while coroutine.status(bake) ~= "dead" do assert(coroutine.resume(bake)) end
    end
    return RenderCoreSystem.fogNoiseTex
end

---@param shape SkyShape
---@param noise Tex3D
---@return Tex3D
local function bakeLight(shape, noise)
    local volume = Tex3D.Create(LIGHT_CELLS, LIGHT_CELLS, LIGHT_CELLS, TexFormat.RGBA16F)
    local shader = Cache.Shader("fullscreen_ndc", "gen/sky_light")
    local pipeline = Pipelines.get(shader, FullscreenState)
    local block = shader:blockType("Params")
    for z = 0, LIGHT_CELLS - 1 do
        local desc = RenderPassDesc.Create("Sky.light")
        desc:color(0, volume:layerView(z), LoadOp.Clear, 0, 0, 0, 0)
        local pass = Renderer:beginPass(desc)
        pass:setPipeline(pipeline)
        pass:setInputs(noise:view(), Samplers.LinearMipRepeat) -- fogNoise
        local p = pass:alloc(block)
        setGas(p, shape)
        set(p.volume, LIGHT_CELLS, z, shape.clear, 0)
        pass:drawFullscreen()
        pass:finish()
        if (z + 1) % LIGHT_SLICES_PER_FRAME == 0 and FrameScheduler:inTask() then FrameScheduler:nextFrame() end
    end
    return volume
end

---The texels of a face of a small sky. In a task the frames go on until the GPU has them.
---@param view TexView
---@return Bytes
local function readFace(view)
    if not FrameScheduler:inTask() then
        return Renderer:readSync(view, 0, 0, MEASURE_RES, MEASURE_RES, TexFormat.RGBA32F)
    end
    local ticket = Renderer:readAsync(view, 0, 0, MEASURE_RES, MEASURE_RES, TexFormat.RGBA32F)
    while not ticket:ready() do FrameScheduler:nextFrame() end
    local texels = not ticket:failed() and ticket:data() or nil
    ticket:release()
    return texels or Renderer:readSync(view, 0, 0, MEASURE_RES, MEASURE_RES, TexFormat.RGBA32F)
end

---The mean light of a small sky, linear.
---@param sky TexCube RGBA32F, in display gamma
---@return number
local function meanLight(sky)
    local sum = 0
    for face = 0, 5 do
        local texels = readFace(sky:faceMipView(face, 0))
        texels:rewind()
        for _ = 1, MEASURE_RES * MEASURE_RES do
            local r, g, b = texels:readF32(), texels:readF32(), texels:readF32()
            texels:readF32()
            sum = sum + 0.2126 * r ^ 2.2 + 0.7152 * g ^ 2.2 + 0.0722 * b ^ 2.2
        end
    end
    return sum / (6 * MEASURE_RES * MEASURE_RES)
end

---@param shape SkyShape
---@param res integer texels per side of a face
---@param strength number how bright the sky is, times its shape's own
---@param sun Vec3f|nil the way to the system's own star, for a sky that holds it
---@param small boolean|nil a sky to be seen only in a small part of the view: all its maps as coarse as `res`, no
---mips, uncompressed
---@return TexCube sky in display gamma, HDR; the shape's `brightness` is set with it
---@return TexCube through how much light comes through its gas from behind
function SkyNebula.Create(shape, res, strength, sun, small)
    local noise = noiseVolume()
    local light = bakeLight(shape, noise)

    local gasShader = Cache.Shader("fullscreen_ndc", "gen/sky_gas")
    local shader = Cache.Shader("fullscreen_ndc", "gen/sky_nebula")
    -- Both shaders take the same block (include/sky_params).
    local p = shader:blockType("Params")()
    setGas(p, shape)
    local palette = shape.palette
    setVec(p.skyHot, palette.hot, shape.clear)
    setVec(p.skyBody, palette.body, shape.wide)
    setVec(p.skyEdge, palette.edge, shape.lanes)
    setVec(p.skyBand, shape.axis, shape.far)
    setVec(p.skyBack, palette.back, 1)
    local gas = GenUtil.GenerateCube {
        label = "Sky.gas", shader = gasShader, size = small and res * SMALL_GAS or math.min(res, GAS_RES),
        format = TexFormat.RGBA16F, params = p,
        inputs = {
            { noise:view(), Samplers.LinearMipRepeat }, -- fogNoise
            { light:view(), Samplers.LinearClamp },     -- lightVolume
        },
        mips = true,
    }
    local inputs = {
        { noise:view(), Samplers.LinearMipRepeat }, -- fogNoise
        { gas:view(), Samplers.LinearMipClamp },    -- gas
    }

    local small = TexGen.Cube {
        label = "Sky.measure", shader = shader, size = MEASURE_RES, format = TexFormat.RGBA32F, params = p,
        inputs = inputs,
    }
    local level = (USUAL_LIGHT / math.max(meanLight(small), 1e-6)) ^ LEVELLING
    shape.brightness = shape.strength * strength * Math.Clamp(level, DARKEST, BRIGHTEST)
    p.skyBack.w, p.skyFloor = shape.brightness, shape.floor * strength
    if sun then set(p.skySun, sun.x, sun.y, sun.z, 1) end

    p.onlyThrough = 1
    local through = GenUtil.GenerateCube {
        label = "Sky.through", shader = shader, size = small and res * SMALL_THROUGH or THROUGH_RES,
        format = TexFormat.RGBA8, params = p, inputs = inputs,
    }
    p.onlyThrough = 0
    local compressed = not small and Config.gen.skyCompressed and Renderer:hasCompressedHdr()
    if not compressed then res = math.min(res, UNCOMPRESSED_RES) end
    local format = compressed and TexFormat.BC6H or TexFormat.RG11B10F
    -- A compressed sky is drawn in this format first: the same pipeline, so none is made while the player flies.
    if small and Renderer:hasCompressedHdr() then format = TexFormat.RGBA16F end
    local sky = GenUtil.GenerateCube {
        label = "Sky.nebula", shader = shader, size = res, format = format,
        params = p, inputs = inputs, mips = not small,
    }
    return sky, through
end

return SkyNebula
