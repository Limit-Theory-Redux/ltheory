-- How alike two shapes look from afar: their silhouettes as cells filled by their vertices, and the share
-- of cells two of them share. Tests of generated hulls' variety compare seeds by it.

local MeshSilhouette = {}

---A mesh's silhouettes, down its z axis (x, y) and across it (x, z), as a set of filled cells: each vertex
---marks its cell, the views scaled to the mesh's largest extent and centred on its bounds.
---@param mesh Mesh
---@param c integer the cells across a view
---@return table<integer, boolean>
function MeshSilhouette.of(mesh, c)
    local n = mesh:getVertexCount()
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    for i = 0, n - 1 do
        local v = mesh:getVertex(i)
        lo[1], hi[1] = math.min(lo[1], v.px), math.max(hi[1], v.px)
        lo[2], hi[2] = math.min(lo[2], v.py), math.max(hi[2], v.py)
        lo[3], hi[3] = math.min(lo[3], v.pz), math.max(hi[3], v.pz)
    end
    local size = math.max(hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3], 1e-9)
    local cells = {}
    local function cell(view, a, b, k1, k2)
        local i = math.floor(((a - (lo[k1] + hi[k1]) / 2) / size + 0.5) * (c - 1e-6))
        local j = math.floor(((b - (lo[k2] + hi[k2]) / 2) / size + 0.5) * (c - 1e-6))
        cells[view * c * c + i * c + j] = true
    end
    for i = 0, n - 1 do
        local v = mesh:getVertex(i)
        cell(0, v.px, v.py, 1, 2)
        cell(1, v.px, v.pz, 1, 3)
    end
    return cells
end

---How far apart two silhouettes are: 1 minus the share of their filled cells they share (0 the same).
---@return number
function MeshSilhouette.apart(a, b)
    local both, either = 0, 0
    for k in pairs(a) do
        either = either + 1
        if b[k] then both = both + 1 end
    end
    for k in pairs(b) do if not a[k] then either = either + 1 end end
    return either == 0 and 0 or 1 - both / either
end

return MeshSilhouette
