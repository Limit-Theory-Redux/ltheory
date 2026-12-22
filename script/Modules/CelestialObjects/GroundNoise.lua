local Cache     = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

--- A tiling volume of gradient noise (fragment/gen/ground_noise): the ground's detail where many octaves of
--- it are read at a pixel (include/planet_ground, include/asteroid_ground).
local GroundNoise = {}

-- Texels and lattice cells a side, and the noise's salt.
local SIZE, CELLS, SALT = 64, 16, 1200
local volume

--- The volume, x the noise and yzw its gradient per cell; it repeats (`Samplers.LinearMipRepeat`). Baked on
--- first use, a slice a pass (small enough for one frame), so not while a pass is open.
---@return Tex3D
function GroundNoise.volume()
    if volume then return volume end
    local tex = Tex3D.Create(SIZE, SIZE, SIZE, TexFormat.RGBA16F, { mips = true })
    local shader = Cache.Shader('fullscreen_ndc', 'gen/ground_noise')
    local pipeline = Pipelines.get(shader, { vertex = VertexLayout.Fullscreen })
    local Params = shader:blockType('Params')
    for z = 0, SIZE - 1 do
        local desc = RenderPassDesc.Create("GroundNoise")
        desc:color(0, tex:layerView(z), LoadOp.Clear, 0, 0, 0, 0)
        local pass = Renderer:beginPass(desc)
        pass:setPipeline(pipeline)
        local p = pass:alloc(Params)
        p.slice, p.size, p.cells, p.salt = z, SIZE, CELLS, SALT
        pass:drawFullscreen()
        pass:finish()
    end
    tex:genMipmap()
    volume = tex
    return tex
end

return GroundNoise
