-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) SDF
---@field Create fun(sx: integer, sy: integer, sz: integer): SDF
SDF = {}

---@param sx integer
---@param sy integer
---@param sz integer
---@return SDF
function SDF.Create(sx, sy, sz) end

---@return Mesh
function SDF:toMesh() end

---@param value number
function SDF:clear(value) end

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
