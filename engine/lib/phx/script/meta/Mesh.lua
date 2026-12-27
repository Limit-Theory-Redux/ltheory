-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Mesh
Mesh = {}

---@return Mesh
function Mesh.Create() end

---@return Mesh
function Mesh:clone() end

---@param name string
---@return Mesh
function Mesh.Load(name) end

---@param path string
function Mesh:save(path) end

---@return Bytes
function Mesh:toBytes() end

---@param buf Bytes
---@return Mesh
function Mesh.FromBytes(buf) end

---@param bytes string
---@return Mesh
function Mesh.FromObj(bytes) end

---@param res integer
---@return Mesh
function Mesh.Box(res) end

---@param res integer
---@return Mesh
function Mesh.BoxSphere(res) end

---@param origin Vec3f
---@param du Vec3f
---@param dv Vec3f
---@param resU integer
---@param resV integer
---@return Mesh
function Mesh.Plane(origin, du, dv, resU, resV) end

---@param newIndex integer
function Mesh:addIndex(newIndex) end

---@param other Mesh
function Mesh:addMesh(other) end

---@param i1 integer
---@param i2 integer
---@param i3 integer
---@param i4 integer
function Mesh:addQuad(i1, i2, i3, i4) end

---@param i1 integer
---@param i2 integer
---@param i3 integer
function Mesh:addTri(i1, i2, i3) end

---@param px number
---@param py number
---@param pz number
---@param nx number
---@param ny number
---@param nz number
---@param u number
---@param v number
function Mesh:addVertex(px, py, pz, nx, ny, nz, u, v) end

---@param vertex Vertex
function Mesh:addVertexRaw(vertex) end

-- The mesh's GPU resource id (as a plain scalar: `ResourceId` itself is
-- not an FFI type), lazily creating (or recreating, if the mesh changed)
-- the executor-owned resource just like `draw_bind` does - without also
-- drawing. For code that needs to reference the mesh instead of drawing
-- it itself.
---@param r Renderer
---@return integer
function Mesh:resourceId(r) end

---@param r Renderer
---@param scale number
function Mesh:drawNormals(r, scale) end

---@param out Box3f
function Mesh:getBound(out) end

---@param out Vec3f
function Mesh:getCenter(out) end

---@return integer
function Mesh:getIndexCount() end

-- The index at `index` (0-based; 0 past the end). Lets Lua read the index data without a
-- callback (`LockIndexData`), which LuaJIT can't always run safely from compiled code.
---@param index integer
---@return integer
function Mesh:getIndex(index) end

-- Copies the first indices into `out`, as many as fit and there are: `get_index` for all of
-- them in one call.
---@param out integer[]
---@param out_size integer
function Mesh:copyIndices(out, out_size) end

-- Scales every vertex's first texture coordinate, a hull's occlusion and albedo, by `factor`.
---@param factor number
function Mesh:scaleShade(factor) end

-- The mean of the first texture coordinate over the surface, each face weighing by its area and
-- by its own shade (so one that others cover, which is dark, hardly counts). 1 without any.
---@return number
function Mesh:meanShade() end

---@param f fun(arg1: integer[]): nil
function Mesh:lockIndexData(f) end

---@return number
function Mesh:getRadius() end

---@return integer
function Mesh:getVersion() end

function Mesh:incVersion() end

---@return integer
function Mesh:validate() end

---@param index integer
---@return Vertex
function Mesh:getVertex(index) end

---@return integer
function Mesh:getVertexCount() end

---@param f fun(arg1: Vertex[]): nil
function Mesh:lockVertexData(f) end

---@param capacity integer
function Mesh:reserveIndexData(capacity) end

---@param capacity integer
function Mesh:reserveVertexData(capacity) end

---@return Mesh
function Mesh:center() end

---@return Mesh
function Mesh:invert() end

---@param rads number
---@return Mesh
function Mesh:rotateX(rads) end

---@param rads number
---@return Mesh
function Mesh:rotateY(rads) end

---@param rads number
---@return Mesh
function Mesh:rotateZ(rads) end

---@param yaw number
---@param pitch number
---@param roll number
---@return Mesh
function Mesh:rotateYPR(yaw, pitch, roll) end

---@param x number
---@param y number
---@param z number
---@return Mesh
function Mesh:scale(x, y, z) end

---@param s number
---@return Mesh
function Mesh:scaleUniform(s) end

---@param x number
---@param y number
---@param z number
---@return Mesh
function Mesh:translate(x, y, z) end

---@param matrix Matrix
function Mesh:transform(matrix) end

function Mesh:computeNormals() end

---@param minDot number
function Mesh:splitNormals(minDot) end

-- Builds the mesh's convex decomposition on a thread of its own, unless it
-- is built: poll the job (`CollisionShapeJob:poll`) until it is done, then
-- make the body. A body made before then builds the shape itself.
---@return CollisionShapeJob
function Mesh:collisionJob() end

-- Bakes the mesh's ambient occlusion into its vertices (`uv.x`), and waits for it.
---@param radius number
function Mesh:computeAO(radius) end

-- The ambient occlusion bake of `compute_ao` on threads of its own: poll the job
-- (`MeshBakeJob:poll`) until it is done.
---@param radius number
---@return MeshBakeJob
function Mesh:aoJob(radius) end

-- Bakes how much of the space round each vertex, up to `radius`, is inside the distance field `sdf` into
-- the vertices (`uv.x`), and waits for it.
---@param r Renderer
---@param sdf Tex3D
---@param radius number
function Mesh:computeOcclusion(r, sdf, radius) end

-- The bake of `compute_occlusion` a band a frame: poll the job (`MeshOcclusionJob:poll`) until it is done.
---@param r Renderer
---@param sdf Tex3D
---@param radius number
---@return MeshOcclusionJob
function Mesh:occlusionJob(r, sdf, radius) end
