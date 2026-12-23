--- Shared opaque linear depth (`zBufferL`) binding helper for volumetric shaders
--- that sample `#group 3` `uniform sampler2D sceneDepth` via `include/scene_depth.glsl`.
--- Falls back to a cached 1x1 zero-depth `R32F` texture when `RenderCoreSystem`
--- buffers are unavailable (for example, in isolated/standalone render states).

---@class (exact) SceneDepth
---@field get fun(): Tex2D|nil
---@field bind fun(pass: RenderPass, slot?: integer): boolean
local SceneDepth = {}

---@type Tex2D|nil
local fallbackDepth

--- Return the live opaque linear depth buffer (`zBufferL`), or a cached 1x1
--- zero-value `R32F` fallback texture when `zBufferL` is unavailable.
---@return Tex2D|nil
function SceneDepth.get()
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local depth = RenderCoreSystem.buffers and RenderCoreSystem.buffers[Enums.BufferName.zBufferL]
    if depth then return depth end
    if not fallbackDepth and rawget(_G, "Tex2D") and rawget(_G, "TexFormat") then
        local t = Tex2D.Create(1, 1, TexFormat.R32F, { mips = false })
        local zero = Bytes.Create(4)
        zero:writeF32(0.0)
        t:setDataBytes(zero, PixelFormat.Red, DataFormat.Float)
        fallbackDepth = t
    end
    return fallbackDepth
end

--- Bind `zBufferL` (or the 1x1 zero-depth fallback) onto `pass` input `slot`
--- (defaults to slot 0) with point sampling.
---@param pass RenderPass
---@param slot? integer
---@return boolean
function SceneDepth.bind(pass, slot)
    local depth = SceneDepth.get()
    if not depth then return false end
    pass:setInput(slot or 0, depth:mipView(0), Samplers.Point)
    return true
end

return SceneDepth
