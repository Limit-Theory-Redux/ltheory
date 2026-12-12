-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class MeshBakeJob
MeshBakeJob = {}

-- Hands the GPU the next part of the bake, sized to take about `seconds`
-- on it, and returns without waiting: true once the mesh has its result.
-- Call it again on a later frame until then. The first bake of a run
-- measures the GPU first, which stalls that one frame briefly.
---@param r Renderer
---@param seconds number
---@return boolean
function MeshBakeJob:step(r, seconds) end

-- How much is done, 0..1.
---@return number
function MeshBakeJob:progress() end
