local Pipelines = require('Render.Pipelines')

---@type PipelineState
local FullscreenState = {
    vertex = VertexLayout.Fullscreen,
    depthTest = false,
    depthWrite = false,
}

--- Computes the 1x1 (mean, stddev) luminance statistics texture for a nebula
--- cubemap so the grading pass can sample it once instead of running the
--- 128-sample Fibonacci sphere loop per output texel.
---@param gas TexCube
---@param sampler integer
---@param lod number
---@param dst Tex2D|nil
---@return Tex2D
local function computeNebulaStats(gas, sampler, lod, dst)
    local target = dst or Tex2D.Create(1, 1, TexFormat.RGBA16F)
    local shader = Cache.Shader('fullscreen_ndc', 'gen/nebula_stats')
    local Params = shader:blockType('Params')
    local desc = RenderPassDesc.Create('Nebula.Stats')
    desc:color(0, target:view(), LoadOp.Clear, 0, 0, 0, 1)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, FullscreenState))
    local p = pass:alloc(Params)
    p.lod = lod
    pass:setInputs(gas:view(), sampler)
    pass:drawFullscreen()
    pass:finish()
    return target
end

return computeNebulaStats
