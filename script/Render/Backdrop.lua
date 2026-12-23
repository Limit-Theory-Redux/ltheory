--- The backdrop of the scene passes: the nebula skybox in the opaque pass and the
--- star field in the additive one. Both are drawn through the open pass with
--- their own pipeline; the nebula maps (`envMap`, `irMap`) come from group 0
--- (`Renderer:setEnvironment`).
local Pipelines = require("Render.Pipelines")

---@class (exact) Backdrop
---@field draw fun(backdrop: BackdropState, blendMode: BlendMode|nil)
local Backdrop = {}

---@class (exact) StarBackgroundParams
---@field brightnessScale number

---@type ShaderBlockType<StarBackgroundParams>|nil
local starParamsType

--- A generated backdrop (`Shared/Generation/Skybox.lua`).
---@class (exact) BackdropState
---@field starDir Vec3f the main light's direction
---@field envMap TexCube the nebula, which materials reflect
---@field irMap TexCube its irradiance
---@field stars Mesh the starfield

--- Draw the part of the backdrop that belongs to `blendMode`.
---@param backdrop BackdropState
---@param blendMode BlendMode|nil
function Backdrop.draw(backdrop, blendMode)
    if blendMode == BlendMode.Disabled then
        local shader = Cache.Shader('farplane', 'skybox')
        local pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shader, Pipelines.OpaqueBackdrop))
        Imm.Box3(Box3f(-1, -1, -1, 1, 1, 1))
    elseif blendMode == BlendMode.Additive then
        local shader = Cache.Shader('farplane', 'starbg')
        local pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
        starParamsType = starParamsType or shader:blockType('StarBackgroundParams')
        local p = pass:alloc(starParamsType)
        p.brightnessScale = 3
        pass:drawMesh(backdrop.stars)
    end
end

return Backdrop
