-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) LodMesh
---@field Create fun(): LodMesh
---@field FromMesh fun(mesh: Mesh, lod1Dist: number, lod1Ratio: number, lod2Dist: number, lod2Ratio: number): LodMesh
LodMesh = {}

---@return LodMesh
function LodMesh.Create() end

-- Build a 1-, 2-, or 3-tier `LodMesh` automatically from `mesh` using
-- quadric-error decimation. `mesh` is cloned (shared `Rf` handle) for LOD 0
-- and never mutated, keeping full-detail geometry intact for physics.
--
-- Pass `lod2_dist <= lod1_dist` or `lod2_ratio <= 0.0` for a 2-tier chain.
---@param mesh Mesh
---@param lod1Dist number
---@param lod1Ratio number
---@param lod2Dist number
---@param lod2Ratio number
---@return LodMesh
function LodMesh.FromMesh(mesh, lod1Dist, lod1Ratio, lod2Dist, lod2Ratio) end

---@return LodMesh
function LodMesh:clone() end

---@param mesh Mesh
---@param distanceMin number
---@param distanceMax number
function LodMesh:add(mesh, distanceMin, distanceMax) end

---@param distanceSquared number
---@return Mesh?
function LodMesh:get(distanceSquared) end

---@return integer
function LodMesh:levelCount() end
