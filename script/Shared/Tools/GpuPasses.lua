-- The GPU's render passes in its newest measured frame, read once a frame however many ask: each pass
-- by its label (the passes of one label summed), with that frame's time and the renderer's running
-- average. GPU times come a few frames late; without GPU timing (`LTHEORY_GPU_TIMING=0`, or a backend
-- that can't) there are none.
local ffi = require("ffi")

local GpuPasses = {}

-- The newest measured frame's passes, and that frame's number.
local passes, passesFrame = {}, nil

---The passes of the GPU's newest measured frame, the heaviest first, at most 32: each a table of
---`label`, `ms` (that frame's time) and `smoothMs` (the renderer's running average). Empty without
---GPU timing.
---@return table[]
function GpuPasses.read()
    if not Renderer:statsGpuAvailable() then return {} end
    local frame = tonumber(Renderer:statsGpuFrames())
    if frame == passesFrame then return passes end
    passesFrame, passes = frame, {}
    for i = 0, tonumber(Renderer:statsGpuPassCount()) - 1 do
        passes[#passes + 1] = { label = ffi.string(Renderer:statsGpuPassLabel(i)),
            ms = tonumber(Renderer:statsGpuPassUs(i)) / 1000,
            smoothMs = tonumber(Renderer:statsGpuPassSmoothUs(i)) / 1000 }
    end
    return passes
end

return GpuPasses
