-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class SdfMeshJob
SdfMeshJob = {}

-- True once the mesh is made. Never blocks: poll it once a frame.
---@return boolean
function SdfMeshJob:poll() end

-- Waits until the mesh is made.
---@param r Renderer
function SdfMeshJob:wait(r) end

-- The mesh, once it is made: it is handed over, the job has none after.
---@return Mesh
function SdfMeshJob:takeMesh() end
