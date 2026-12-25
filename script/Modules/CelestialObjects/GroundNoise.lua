local Cache     = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

--- Tiling volumes the ground's detail is read from, each baked on first use: `volume`, gradient noise
--- (fragment/gen/ground_noise), where many octaves of it are read at a pixel (include/planet_ground,
--- include/asteroid_ground), and `cells`, a field of cells (fragment/gen/ground_cells): its cracks and pebbles
--- (include/ground_marks).
local GroundNoise = {}

-- Texels and lattice cells a side, and the salt, of each.
local NOISE = { shader = 'gen/ground_noise', size = 64, cells = 16, salt = 1200 }
local CELLS = { shader = 'gen/ground_cells', size = 64, cells = 8, salt = 1201 }

---Bakes `kind`'s volume, a slice a pass (small enough for one frame), so not while a pass is open. It repeats
---(`Samplers.LinearMipRepeat`).
---@param kind table
---@return Tex3D
local function bake(kind)
    if kind.tex then return kind.tex end
    local tex = Tex3D.Create(kind.size, kind.size, kind.size, TexFormat.RGBA16F, { mips = true })
    local shader = Cache.Shader('fullscreen_ndc', kind.shader)
    local pipeline = Pipelines.get(shader, { vertex = VertexLayout.Fullscreen })
    local Params = shader:blockType('Params')
    for z = 0, kind.size - 1 do
        local desc = RenderPassDesc.Create("GroundNoise")
        desc:color(0, tex:layerView(z), LoadOp.Clear, 0, 0, 0, 0)
        local pass = Renderer:beginPass(desc)
        pass:setPipeline(pipeline)
        local p = pass:alloc(Params)
        p.slice, p.size, p.cells, p.salt = z, kind.size, kind.cells, kind.salt
        pass:drawFullscreen()
        pass:finish()
    end
    tex:genMipmap()
    kind.tex = tex
    return tex
end

--- The noise, x its value and yzw its gradient per cell.
---@return Tex3D
function GroundNoise.volume()
    return bake(NOISE)
end

--- The cells, x the distance to the nearest border and yzw the place from the cell's centre (lattice cells).
---@return Tex3D
function GroundNoise.cells()
    return bake(CELLS)
end

return GroundNoise
