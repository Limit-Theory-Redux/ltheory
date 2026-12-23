local Generator = require('Shared.Generation.Generator')
local NebulaStats = require('Shared.Generation.NebulaStats')

---@class NebulaEmitParams : ffi.cdata*
---@field color Vec3f
---@field rot Vec4f

---@class NebulaAbsorbParams : ffi.cdata*
---@field density number
---@field seed number
---@field rot Vec4f

---@class NebulaLevelParams : ffi.cdata*
---@field meanBrightness number
---@field maxBrightness number

---@param rng RNG
---@param res integer
---@param _starDir Vec3f|Vec3d
---@return TexCube
local function generateNebulaLightTransport(rng, res, _starDir)
    Profiler.Begin('Nebula.Generate.LightTransport')
    -- Either cube ends up as the result, so both get a mip chain.
    local buffDst = TexCube.Create(res, TexFormat.RGBA16F, { mips = true })
    local buffSrc = TexCube.Create(res, TexFormat.RGBA16F, { mips = true })
    buffSrc:clear(0.05, 0.05, 0.05, 0)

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

    -- To the level every nebula is drawn at; it measures one of the mips
    buffSrc:genMipmap()
    local statsLod = math.max(0.0, math.log(res / 32.0) / math.log(2.0))
    local statsTex = NebulaStats(buffSrc, Samplers.LinearMipClamp, statsLod)
    local level = Cache.Shader('fullscreen_ndc', 'gen/nebula_level')
    local levelParams = level:blockType('Params')() --[[@as NebulaLevelParams]]
    levelParams.meanBrightness = Config.gen.nebulaMeanBrightness
    levelParams.maxBrightness = Config.gen.nebulaMaxBrightness
    TexGen.CubeInto(buffDst, {
        label  = 'Nebula.Level',
        shader = level,
        params = levelParams,
        inputs = {
            { buffSrc:view(), Samplers.LinearMipClamp },
            { statsTex:view(), Samplers.Point },
        },
    })

    buffDst:genMipmap()
    Profiler.End()
    return buffDst
end

Generator.Add('Nebula', 0.1, generateNebulaLightTransport)
