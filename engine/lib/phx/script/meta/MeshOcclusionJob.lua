-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class MeshOcclusionJob
MeshOcclusionJob = {}

-- Bakes the next band; true once the mesh has its occlusion. Never blocks: poll it once a frame. The
-- mesh keeps its vertices until then.
---@param r Renderer
---@return boolean
function MeshOcclusionJob:poll(r) end

-- Bakes what is left, and waits for it.
---@param r Renderer
function MeshOcclusionJob:wait(r) end
