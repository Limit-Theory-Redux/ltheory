-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class TexGenJob
TexGenJob = {}

-- Generates for about `seconds` (at least one slice), then returns: true once every face is
-- done. Call it again (on a later frame) until then.
---@param r Renderer
---@param seconds number
---@return boolean
function TexGenJob:step(r, seconds) end

-- Generates the next `rows` rows with the frame's other work, without waiting for the GPU as
-- `step` does: the caller knows what a row costs. True once every face is done.
---@param r Renderer
---@param rows integer
---@return boolean
function TexGenJob:drawRows(r, rows) end

-- The GPU's seconds a row took in the steps so far (0 before the first).
---@return number
function TexGenJob:rowSeconds() end

-- How much is done, 0..1.
---@return number
function TexGenJob:progress() end

-- The cube map (filled once `step` has returned true).
---@return TexCube
function TexGenJob:cube() end
