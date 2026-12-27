-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class TexGenVolumeJob
TexGenVolumeJob = {}

-- Draws the next `slices` slices with the frame's other work, without waiting for the GPU. True once
-- every slice is drawn: call it again, on a later frame, until then.
---@param r Renderer
---@param slices integer
---@return boolean
function TexGenVolumeJob:drawSlices(r, slices) end

-- The volume (filled once `draw_slices` has returned true).
---@return Tex3D
function TexGenVolumeJob:volume() end
