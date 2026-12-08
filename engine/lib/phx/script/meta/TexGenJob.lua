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

-- How much is done, 0..1.
---@return number
function TexGenJob:progress() end

-- The cube map (filled once `step` has returned true).
---@return TexCube
function TexGenJob:cube() end
