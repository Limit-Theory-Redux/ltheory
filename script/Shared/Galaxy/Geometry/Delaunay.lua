-- Delaunay triangulation of points in 2D (triangles) and 3D (tetrahedra) by the engine
-- (`Triangulation`, engine/lib/phx/src/procgen/delaunay.rs): its edges, each with whether it lies on
-- the outer boundary.

local ffi = require("ffi")

local Delaunay = {}

---@class DelaunayEdges
---@field a integer[] First point of each edge (1-based point indices)
---@field b integer[] Second point (a < b)
---@field boundary boolean[] On the outer boundary
---@field count integer
---@field hull boolean[] Per point: on the convex hull

local function array(values)
    local n = #values
    local out = ffi.new("double[?]", math.max(n, 1))
    for i = 1, n do out[i - 1] = values[i] end
    return out, n
end

local function edges(t)
    local result = { a = {}, b = {}, boundary = {}, count = t:edgeCount(), hull = {} }
    for i = 1, t:pointCount() do result.hull[i] = t:isHull(i - 1) end
    for i = 1, result.count do
        result.a[i] = t:edgeA(i - 1) + 1
        result.b[i] = t:edgeB(i - 1) + 1
        result.boundary[i] = t:isBoundary(i - 1)
    end
    return result
end

---@param xs number[]
---@param ys number[]
---@return DelaunayEdges
function Delaunay.triangulate2(xs, ys)
    local x, nx = array(xs)
    local y, ny = array(ys)
    return edges(Triangulation.Create2(x, nx, y, ny))
end

---@param xs number[]
---@param ys number[]
---@param zs number[]
---@return DelaunayEdges
function Delaunay.triangulate3(xs, ys, zs)
    local x, nx = array(xs)
    local y, ny = array(ys)
    local z, nz = array(zs)
    return edges(Triangulation.Create3(x, nx, y, ny, z, nz))
end

return Delaunay
