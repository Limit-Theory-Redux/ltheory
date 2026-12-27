local Generator = require('Shared.Generation.Generator')
local ColorLUT = require('Shared.Generation.ColorLUT')
local GenUtil = require('Core.ECS.Mesh.Util.GenUtil')

-- The noise's iterations (gen/nebula `kIterations`), and the size its values are drawn at.
local ITERATIONS, NOISE_SIZE = 22, 32

---Writes what each iteration of the sky's noise adds into its Params (`injected`).
---@param p ffi.cdata* gen/nebula's Params, its seed set
local function setNoise(p)
    local shader = Cache.Shader('fullscreen_ndc', 'gen/nebula_noise')
    local params = shader:blockType('Params')()
    params.seed = p.seed
    local cube = TexGen.Cube {
        label = 'Nebula.Noise', shader = shader, size = NOISE_SIZE, format = TexFormat.RGBA32F, params = params,
    }
    local row = Renderer:readSync(cube:faceMipView(0, 0), 0, 0, NOISE_SIZE, 1, TexFormat.RGBA32F)
    row:rewind()
    for i = 0, ITERATIONS * 4 - 1 do p.injected[i] = row:readF32() end
end

local function generateNebulaIFS(rng, res, starDir)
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

    p.brightnessScale = Config.gen.nebulaBrightnessScale

    p.roughness = 0.65 + 0.05 * rng:getSign() * rng:getUniform() ^ 2

    p.seed = rng:getUniformRange(1, 1000)

    local lutR = ColorLUT(rng, 5, 0.30, 0.6)
    local lutG = ColorLUT(rng, 5, 0.30, 0.6)
    local lutB = ColorLUT(rng, 5, 0.30, 0.6)
    p.genStarDir.x, p.genStarDir.y, p.genStarDir.z = starDir.x, starDir.y, starDir.z

    setNoise(p)

    -- Nearest, like the LUTs always were: uploading a Tex1D's data resets its
    -- filters (the Linear ones ColorLUT sets before the upload never applied).
    local inputs = {
        { lutR:view(), Samplers.Point },
        { lutG:view(), Samplers.Point },
        { lutB:view(), Samplers.Point },
        { TexCube.Create(1, TexFormat.RGBA16F):view(), Samplers.LinearClamp }, -- the near samples don't read it
    }
    -- The nearer half of the samples, at half the resolution: smooth there (gen/nebula `kNear`)
    p.nearOnly = 1
    local near = GenUtil.GenerateCube {
        label = 'Nebula.Near', shader = shader, size = math.max(1, math.floor(res / 2)), format = TexFormat.RGBA16F,
        params = p, inputs = inputs,
    }
    p.nearOnly = 0
    inputs[4] = { near:view(), Samplers.LinearClamp }

    local self = GenUtil.GenerateCube {
        label  = 'Nebula.IFS',
        shader = shader,
        size   = res,
        -- No alpha is read, nor negative values: half the memory of RGBA16F
        format = TexFormat.RG11B10F,
        params = p,
        inputs = inputs,
        mips   = true,
    }
    near:free()

    return self
end

Generator.Add('Nebula', 1.0, generateNebulaIFS)
