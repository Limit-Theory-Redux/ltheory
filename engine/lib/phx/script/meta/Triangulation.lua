-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Triangulation
Triangulation = {}

-- The Delaunay triangulation of points `xs[i], ys[i]`.
---@param xs number[]
---@param xs_size integer
---@param ys number[]
---@param ys_size integer
---@return Triangulation
function Triangulation.Create2(xs, xs_size, ys, ys_size) end

-- The Delaunay tetrahedralisation of points `xs[i], ys[i], zs[i]`.
---@param xs number[]
---@param xs_size integer
---@param ys number[]
---@param ys_size integer
---@param zs number[]
---@param zs_size integer
---@return Triangulation
function Triangulation.Create3(xs, xs_size, ys, ys_size, zs, zs_size) end

-- Edges, each between two points (indices from 0, `edge_a < edge_b`), sorted.
---@return integer
function Triangulation:edgeCount() end

---@param i integer
---@return integer
function Triangulation:edgeA(i) end

---@param i integer
---@return integer
function Triangulation:edgeB(i) end

-- Whether the edge lies on the triangulation's outer boundary.
---@param i integer
---@return boolean
function Triangulation:isBoundary(i) end

-- Points triangulated.
---@return integer
function Triangulation:pointCount() end

-- Whether the `i`th point (from 0) lies on the convex hull.
---@param i integer
---@return boolean
function Triangulation:isHull(i) end
