--[[----------------------------------------------------------------------------
  A minimal UV mapper based on per-triangle bin-packing. Destructively modifies
  input mesh due to vertex splitting requirement.

  TODO : Fill is capped at 50% right now since tight-packing of neighboring
         tris is NYI, hence each tri is packed as a full rectangle.
----------------------------------------------------------------------------]]

---@class UVTri
---@field sx number
---@field sy number
---@field oy number
---@field i1 integer
---@field i2 integer
---@field i3 integer
---@field area number
---@field x? number
---@field y? number

---@class UVTriList: List
---@field [integer] UVTri
---@field add fun(self: UVTriList, elem: UVTri): UVTriList
---@field sort fun(self: UVTriList, comp: fun(a: UVTri, b: UVTri): boolean)

---@class UVBin
---@field tris UVTriList
---@field sx number
---@field sy number
---@field x number
---@field y number

---@class UVBinList: List
---@field [integer] UVBin
---@field add fun(self: UVBinList, elem: UVBin): UVBinList

---@class UVVertexRef
---@field x number
---@field y number
---@field z number
---@field u number
---@field v number

---@param a UVTri
---@param b UVTri
---@return boolean
local function sortHeight(a, b)
    return a.sy > b.sy
end


---@param mesh Mesh
---@param res number|nil
---@return Mesh
local function createUVMap(mesh, res)
    Profiler.Begin('Gen.UVMap')
    res = res or 4096
    local self = Mesh.Create()

    do
        mesh:lockVertexData(function(vertices, _vertexCount)
            mesh:lockIndexData(function(indices, indexCount)
                do -- Copy all tris into new mesh without sharing any vertices
                    for i = 0, indexCount - 1 do
                        self:addVertexRaw(vertices + indices[i])
                        self:addIndex(i)
                    end
                end
            end)
        end)
    end

    ---@type UVTriList
    local tris = List()
    ---@type number
    local totalArea = 0
    local totalSX = 0
    local totalSY = 0

    self:lockVertexData(function(vertices, _vertexCount)
        self:lockIndexData(function(indices, indexCount)
            ---@cast indices table<integer, integer>
            do -- Build tri list with oriented local UVs
                for i = 0, indexCount - 1, 3 do
                    ---@type integer
                    local i1 = indices[i + 0]
                    ---@type integer
                    local i2 = indices[i + 1]
                    ---@type integer
                    local i3 = indices[i + 2]
                    ---@type UVVertexRef
                    local v1 = vertices + i1
                    ---@type UVVertexRef
                    local v2 = vertices + i2
                    ---@type UVVertexRef
                    local v3 = vertices + i3
                    ---@type Vec3f
                    local e1 = Vec3f(v2.x - v1.x, v2.y - v1.y, v2.z - v1.z)
                    ---@type Vec3f
                    local e2 = Vec3f(v3.x - v2.x, v3.y - v2.y, v3.z - v2.z)
                    ---@type Vec3f
                    local e3 = Vec3f(v1.x - v3.x, v1.y - v3.y, v1.z - v3.z)
                    local area = 0.5 * e1:cross(e2):length()
                    totalArea = totalArea + area

                    local l1 = e1:length()
                    local l2 = e2:length()
                    local l3 = e3:length()
                    local maxLen = max(l1, max(l2, l3))
                    local oe1, oe2, oe3 = e1, e2, e3
                    local oi1, oi2, oi3 = i1, i2, i3
                    if l1 ~= maxLen then
                        if l2 == maxLen then
                            oe1, oe2, oe3 = e2, e3, e1
                            l1 = l2
                            oi1, oi2, oi3 = i2, i3, i1
                        else
                            oe1, oe2, oe3 = e3, e1, e2
                            l1 = l3
                            oi1, oi2, oi3 = i3, i1, i2
                        end
                    end

                    local e1n = oe1:scale(1.0 / l1)
                    local perp = oe2:reject(e1n):normalize()

                    local v3u = oe2:dot(perp)
                    local v3v = -oe3:dot(e1n)

                    assert(v3v < l1)
                    assert(v3u < l1)
                    assert(v3u > 0)
                    assert(v3v > 0)

                    local tri = {
                        sx = v3u,
                        sy = l1,
                        oy = v3v,
                        i1 = oi1,
                        i2 = oi2,
                        i3 = oi3,
                        area = area,
                    }
                    tris:add(tri)

                    totalSX = totalSX + tri.sx
                    totalSY = totalSY + tri.sy
                end
            end
        end)
    end)

    ---@type number
    local texelScale = 4.0 * res / sqrt(((totalSX + #tris) * (totalSY + #tris)) / #tris)
    do -- Transform to texel space
        for i = 1, #tris do
            local tri = tris[i]
            tri.sx = tri.sx * texelScale
            tri.sy = tri.sy * texelScale
            tri.oy = tri.oy * texelScale
        end
    end

    tris:sort(sortHeight)

    ---@type UVBinList
    local bins = List()

    -- Average-Total-Area heuristic achieves consistently-high fill %
    local maxWidth = sqrt((texelScale * totalSX + #tris) * (texelScale * totalSY + #tris) / #tris)

    local mapSX = 0
    local mapSY = 0

    do -- Very stupid binpack
        for i = 1, #tris do
            local tri = tris[i]
            for j = 1, #bins do
                local bin = bins[j]
                if tri.sy <= bin.sy and (tri.sx + bin.x) <= maxWidth then
                    bin.tris:add(tri)
                    tri.x = bin.x
                    tri.y = bin.y
                    bin.sx = bin.sx + tri.sx + 1
                    bin.x = bin.x + tri.sx + 1
                    if bin.x > mapSX then mapSX = bin.x end
                    goto found
                end
            end

            local bin = {
                tris = List() --[[@as UVTriList]],
                sx = 0,
                sy = tri.sy,
                x = 0,
                y = mapSY,
            }

            bin.tris:add(tri)
            tri.x = bin.x
            tri.y = bin.y
            bin.sx = bin.sx + tri.sx + 1
            bin.x = bin.x + tri.sx + 1
            bins:add(bin)

            mapSY = mapSY + bin.sy + 1
            ::found::
        end
    end

    do -- Print debug info
        local fill = 100 * (texelScale * texelScale * totalArea) / ((mapSX --[[@as number]]) * (mapSY --[[@as number]]))
        Log.Debug('[UVMapper] %d tris packed into %.2f x %.2f with %.2f%% fill', #tris, mapSX, mapSY, fill)
    end

    do -- Transform back to UV space
        local scale = max(mapSX, mapSY)
        for i = 1, #tris do
            local tri = tris[i]
            tri.x = tri.x / scale
            tri.y = tri.y / scale
            tri.sx = tri.sx / scale
            tri.sy = tri.sy / scale
            tri.oy = tri.oy / scale
        end
    end

    self:lockVertexData(function(vertices) -- Write UVs to mesh
        for i = 1, #tris do
            local tri = tris[i]
            ---@type UVVertexRef
            local v1 = vertices + tri.i1
            ---@type UVVertexRef
            local v2 = vertices + tri.i2
            ---@type UVVertexRef
            local v3 = vertices + tri.i3
            v1.u, v1.v = tri.x, tri.y
            v2.u, v2.v = tri.x, tri.y + tri.sy
            v3.u, v3.v = tri.x + tri.sx, tri.y + tri.oy
        end
    end)

    ---@class LegacyFreeableMesh : Mesh
    ---@field free fun(self: LegacyFreeableMesh)
    ---@cast mesh LegacyFreeableMesh
    mesh:free()
    Profiler.End()
    return self
end

return createUVMap
