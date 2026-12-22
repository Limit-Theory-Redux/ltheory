local Generator = require('Shared.Generation.Generator')
local ColorLUT = require('Shared.Generation.ColorLUT')

local PROBE_RES = 32

---@class NebulaIFSParams : ffi.cdata*
---@field color Vec3f
---@field graded number
---@field meanBrightness number
---@field maxBrightness number
---@field roughness number
---@field seed number
---@field genStarDir Vec3f

---@param rng RNG
---@param res integer
---@param starDir Vec3f|Vec3d
---@return TexCube
local function generateNebulaIFS(rng, res, starDir)
    Profiler.Begin('Nebula.Generate.IFS')
    local shader = Cache.Shader('fullscreen_ndc', 'gen/nebula')
    local P = shader:blockType('Params')
    local p = P() --[[@as NebulaIFSParams]]

    do -- Nebula color
        local h = rng:getUniform()
        local s = rng:getUniformRange(0.2, 0.8)
        local l = rng:getUniformRange(0.2, 0.8)
        local color = Color.FromHSL(h, s, l)
        p.color.x, p.color.y, p.color.z = color.r, color.g, color.b
    end

    p.meanBrightness = Config.gen.nebulaMeanBrightness
    p.maxBrightness = Config.gen.nebulaMaxBrightness

    p.roughness = 0.65 + 0.05 * rng:getSign() * rng:getUniform() ^ 2

    p.seed = rng:getUniformRange(1, 1000)

    local lutR = ColorLUT(rng, 5, 0.30, 0.6)
    local lutG = ColorLUT(rng, 5, 0.30, 0.6)
    local lutB = ColorLUT(rng, 5, 0.30, 0.6)
    p.genStarDir.x, p.genStarDir.y, p.genStarDir.z = starDir.x, starDir.y, starDir.z

    ---@param label string
    ---@param size integer
    ---@param probe TexCube
    ---@return TexCube
    local function generate(label, size, probe)
        return TexGen.Cube {
            label  = label,
            shader = shader,
            size   = size,
            format = TexFormat.RGBA16F,
            params = p,
            -- Nearest, like the LUTs always were: uploading a Tex1D's data resets its
            -- filters (the Linear ones ColorLUT sets before the upload never applied).
            inputs = {
                { lutR:view(), Samplers.Point },
                { lutG:view(), Samplers.Point },
                { lutB:view(), Samplers.Point },
                { probe:view(), Samplers.LinearClamp },
            },
            mips   = true,
        }
    end

    -- The raw gas, small, for the grade to measure (nebula_grade.glsl); it
    -- reads no probe itself
    p.graded = 0
    local probe = generate('Nebula.IFS.Probe', PROBE_RES, TexCube.Create(1, TexFormat.RGBA16F))
    p.graded = 1
    local self = generate('Nebula.IFS', res, probe)

    Profiler.End()
    return self
end

Generator.Add('Nebula', 1.0, generateNebulaIFS)
