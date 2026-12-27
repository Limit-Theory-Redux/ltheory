-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class SDF
SDF = {}

---@param sx integer
---@param sy integer
---@param sz integer
---@return SDF
function SDF.Create(sx, sy, sz) end

---@param r Renderer
---@param tex Tex3D
---@return SDF
function SDF.FromTex3D(r, tex) end

-- The mesh of the surface of the volume `tex` (its first channel), made while the frames go on: the
-- one `from_tex3d`, `drop_loose(loose)`, `compute_normals` and `to_mesh` make at once.
---@param r Renderer
---@param tex Tex3D
---@param loose number
---@return SdfMeshJob
function SDF.MeshJob(r, tex, loose) end

---@return Mesh
function SDF:toMesh() end

---@param value number
function SDF:clear(value) end

-- Turns each piece of the inside (values up to 0; NaN is outside) that hangs on nothing into open space, when it is
-- smaller than `share` of the largest piece. Cells that share a face are of one piece. Returns how many
-- pieces went.
---@param share number
---@return integer
function SDF:dropLoose(share) end

function SDF:computeNormals() end

---@param x integer
---@param y integer
---@param z integer
---@param value number
function SDF:set(x, y, z, value) end

---@param x integer
---@param y integer
---@param z integer
---@param normal Vec3f
function SDF:setNormal(x, y, z, normal) end
