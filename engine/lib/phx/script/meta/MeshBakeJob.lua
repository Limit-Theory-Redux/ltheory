-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class MeshBakeJob
MeshBakeJob = {}

-- Bakes for about `seconds` (at least one band), then returns: true once
-- the mesh has its result. Call it again (on a later frame) until then.
---@param r Renderer
---@param seconds number
---@return boolean
function MeshBakeJob:step(r, seconds) end

-- How much is done, 0..1.
---@return number
function MeshBakeJob:progress() end
