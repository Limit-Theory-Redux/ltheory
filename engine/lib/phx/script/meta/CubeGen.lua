-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class (exact) CubeGen
CubeGen = {}

-- Generate for up to about `budget` seconds of GPU time (at least one
-- slice). Returns true once every face is filled.
---@param r Renderer
---@param budget number
---@return boolean
function CubeGen:step(r, budget) end

-- The cube being filled (whole once `step` has returned true).
---@return TexCube
function CubeGen:cube() end
