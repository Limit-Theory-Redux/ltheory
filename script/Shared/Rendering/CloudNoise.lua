--- The clouds' tiling noise volume (gen/cloud_noise; include/planet_weather), baked once on first use.
local CloudNoise = {}

local Cache     = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

-- Texels a side, its billows' cells a side, and its noise's salt.
local SIZE, CELLS, SALT = 128, 4, 3100
local volume

---The volume, baked now if it is not yet (a slice a pass, outside any pass).
---@return Tex3D
function CloudNoise.volume()
    if volume then return volume end
    local tex = Tex3D.Create(SIZE, SIZE, SIZE, TexFormat.RGBA8, { mips = true })
    local shader = Cache.Shader('fullscreen_ndc', 'gen/cloud_noise')
    local pipeline = Pipelines.get(shader, { vertex = VertexLayout.Fullscreen })
    local Params = shader:blockType('Params')
    for z = 0, SIZE - 1 do
        local desc = RenderPassDesc.Create("Planet.cloudNoise")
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

return CloudNoise
