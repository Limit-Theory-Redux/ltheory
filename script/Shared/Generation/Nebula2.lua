local Generator = require('Shared.Generation.Generator')
local NebulaStats = require('Shared.Generation.NebulaStats')
local Pipelines = require('Render.Pipelines')

local PROBE_RES = 32

---@type PipelineState
local FullscreenState = {
    vertex = VertexLayout.Fullscreen,
    depthTest = false,
    depthWrite = false,
}

---@class (exact) NebulaEmitParams : ffi.cdata*
---@field color Vec3f
---@field rot Vec4f

---@class (exact) NebulaAbsorbParams : ffi.cdata*
---@field density number
---@field seed number
---@field rot Vec4f

---@class (exact) NebulaLevelParams : ffi.cdata*
---@field meanBrightness number
---@field maxBrightness number

--- Downsamples each face of `src` into a `PROBE_RES` cubemap without mips so
--- `NebulaStats` can measure global luminance without allocating mip chains on
--- the full-resolution ping-pong buffers.
---@param src TexCube
---@param res integer
---@return TexCube
local function downsampleCubeToProbe(src, res)
    if res <= PROBE_RES then return src end

    local down4 = Pipelines.get(Cache.Shader('fullscreen_ndc', 'filter/downsample4'), FullscreenState)
    local down2 = Pipelines.get(Cache.Shader('fullscreen_ndc', 'filter/downsample'), FullscreenState)

    ---@type Tex2D[]
    local scratchTex = {}
    ---@type integer[]
    local stepPipe = {}
    local curSize = res
    while curSize > PROBE_RES do
        ---@type integer
        local nextSize
        ---@type integer
        local pipe
        if curSize >= PROBE_RES * 4 then
            nextSize = math.floor(curSize / 4)
            pipe = down4
        else
            nextSize = PROBE_RES
            pipe = down2
        end
        stepPipe[#stepPipe + 1] = pipe
        if nextSize > PROBE_RES then
            scratchTex[#scratchTex + 1] = Tex2D.Create(nextSize, nextSize, TexFormat.RGBA16F)
        end
        curSize = nextSize
    end

    local probe = TexCube.Create(PROBE_RES, TexFormat.RGBA16F, { mips = false })
    local stepCount = #stepPipe
    for f = 0, 5 do
        local face = CubeFace.Get(f)
        local srcView = src:faceView(face)
        for s = 1, stepCount do
            local dstView = s < stepCount and scratchTex[s]:view() or probe:faceView(face)
            local desc = RenderPassDesc.Create('Nebula.Probe.Downsample')
            desc:color(0, dstView, LoadOp.DontCare, 0, 0, 0, 1)
            local pass = Renderer:beginPass(desc)
            pass:setPipeline(stepPipe[s])
            pass:setInputs(srcView, Samplers.LinearClamp)
            pass:drawFullscreen()
            pass:finish()
            srcView = dstView
        end
    end
    return probe
end

---@param rng RNG
---@param res integer
---@param _starDir Vec3f|Vec3d
---@return TexCube
local function generateNebulaLightTransport(rng, res, _starDir)
    Profiler.Begin('Nebula.Generate.LightTransport')
    local buffSrc = TexCube.Create(res, TexFormat.RGBA16F, { mips = false })
    buffSrc:clear(0.05, 0.05, 0.05, 0)

    do
        local buffDst = TexCube.Create(res, TexFormat.RGBA16F, { mips = false })
        local emit   = Cache.Shader('fullscreen_ndc', 'gen/nebula_emit')
        local absorb = Cache.Shader('fullscreen_ndc', 'gen/nebula_absorb')
        local EmitParams = emit:blockType('Params')
        local AbsorbParams = absorb:blockType('Params')

        for _ = 1, 8 do
            for _ = 1, rng:getInt(4, 8) do -- Emission
                local p = EmitParams() --[[@as NebulaEmitParams]]
                local rot = rng:getQuat()
                rng:getDir3() -- preserve RNG sequence
                local T = rng:getUniform()
                local K = Math.Lerp(1600.0, 15000.0, T)
                local C = Color.FromTemperature(K, 2.5):toVec3():normalize():scale(1.0 + rng:getExp())
                p.color.x, p.color.y, p.color.z = C.x, C.y, C.z
                p.rot.x, p.rot.y, p.rot.z, p.rot.w = rot.x, rot.y, rot.z, rot.w
                TexGen.CubeInto(buffDst, {
                    label  = 'Nebula.Emit',
                    shader = emit,
                    params = p,
                    inputs = { { buffSrc:view(), Samplers.LinearClamp } },
                })
                buffSrc, buffDst = buffDst, buffSrc
            end

            for _ = 1, rng:getInt(2, 4) do -- Extinction
                local p = AbsorbParams() --[[@as NebulaAbsorbParams]]
                local rot = rng:getQuat()
                p.density = 1.0 + rng:getExp()
                p.seed = rng:getUniform()
                p.rot.x, p.rot.y, p.rot.z, p.rot.w = rot.x, rot.y, rot.z, rot.w
                TexGen.CubeInto(buffDst, {
                    label  = 'Nebula.Absorb',
                    shader = absorb,
                    params = p,
                    inputs = { { buffSrc:view(), Samplers.LinearClamp } },
                })
                buffSrc, buffDst = buffDst, buffSrc
            end
        end
    end

    -- Downsample to a 32x32 probe for global stats, then drop the unused
    -- ping-pong buffer and probe scratch before allocating the mipmapped result.
    ---@type Tex2D
    local statsTex
    do
        local probe = downsampleCubeToProbe(buffSrc, res)
        statsTex = NebulaStats(probe, Samplers.LinearClamp, 0.0)
    end
    collectgarbage('collect')
    collectgarbage('collect') -- run finalizers to free the unused ping-pong cubemap before allocating the result

    local level = Cache.Shader('fullscreen_ndc', 'gen/nebula_level')
    local levelParams = level:blockType('Params')() --[[@as NebulaLevelParams]]
    levelParams.meanBrightness = Config.gen.nebulaMeanBrightness
    levelParams.maxBrightness = Config.gen.nebulaMaxBrightness
    local result = TexGen.Cube {
        label  = 'Nebula.Level',
        shader = level,
        size   = res,
        format = TexFormat.RGBA16F,
        params = levelParams,
        inputs = {
            { buffSrc:view(), Samplers.LinearClamp },
            { statsTex:view(), Samplers.Point },
        },
        mips   = true,
    }

    Profiler.End()
    return result
end

Generator.Add('Nebula', 0.1, generateNebulaLightTransport)
