local Generator = require('Shared.Generation.Generator')
local ColorLUT = require('Shared.Generation.ColorLUT')

local function generateNebulaIFS(rng, res, starDir)
    Profiler.Begin('Nebula.Generate.IFS')
    local shader = Cache.Shader('fullscreen_ndc', 'gen/nebula')
    local P = shader:blockType('Params')
    local p = P()

    do -- Nebula color: one of the system's muted hues (Config.gen.nebulaHues), a little varied
        local hues = Config.gen.nebulaHues
        local u = rng:getUniform()
        local pick = hues[math.min(#hues, math.floor(u * #hues) + 1)]
        local h = (pick + 0.04 * (u * #hues % 1 - 0.5)) % 1
        local s = rng:getUniformRange(0.25, 0.5)
        local l = rng:getUniformRange(0.3, 0.55)
        local color = Color.FromHSL(h, s, l)
        p.color.x, p.color.y, p.color.z = color.r, color.g, color.b
    end
    -- Graded toward that hue, muted and dimmed, so the local nebulae stand out in front of it
    p.tint, p.saturation, p.dim = Config.gen.nebulaGrade.tint, Config.gen.nebulaGrade.saturation, Config.gen.nebulaGrade.dim

    p.brightnessScale = GameState.gen.nebulaBrightnessScale

    p.roughness = 0.65 + 0.05 * rng:getSign() * rng:getUniform() ^ 2

    p.seed = rng:getUniformRange(1, 1000)

    local lutR = ColorLUT(rng, 5, 0.30, 0.6)
    local lutG = ColorLUT(rng, 5, 0.30, 0.6)
    local lutB = ColorLUT(rng, 5, 0.30, 0.6)
    p.genStarDir.x, p.genStarDir.y, p.genStarDir.z = starDir.x, starDir.y, starDir.z

    local self = TexGen.Cube {
        label  = 'Nebula.IFS',
        shader = shader,
        size   = res,
        -- No alpha is read, nor negative values: half the memory of RGBA16F
        format = TexFormat.RG11B10F,
        params = p,
        -- Nearest, like the LUTs always were: uploading a Tex1D's data resets its
        -- filters (the Linear ones ColorLUT sets before the upload never applied).
        inputs = {
            { lutR:view(), Samplers.Point },
            { lutG:view(), Samplers.Point },
            { lutB:view(), Samplers.Point },
        },
        mips   = true,
    }

    Profiler.End()
    return self
end

Generator.Add('Nebula', 1.0, generateNebulaIFS)
