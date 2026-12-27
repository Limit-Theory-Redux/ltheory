--- A small picture of what a setting changes, drawn into a texture of its own through the renderer's colour
--- grade and tone curve with the values in force:
---
---   -- every frame, outside any render pass (a UI component's build is one):
---   Gui:image(PicturePreview.sky(widthInPixels, heightInPixels, RenderCoreSystem:skyGain()))
local Cache = require("Render.Cache")
local Pipelines = require("Render.Pipelines")

local PicturePreview = {}

-- The sky picture's view: where it looks, and the tangent of half the angle across it.
PicturePreview.look = { 0.55, 0.12, -0.83 }
local HALF_WIDE = math.tan(math.rad(40))

local kept -- { width, height, light, graded, shown }
local blockType, drawState

---@param width integer
---@param height integer
local function targets(width, height)
    if not kept or kept.width ~= width or kept.height ~= height then
        kept = {
            width = width,
            height = height,
            light = Tex2D.Create(width, height, TexFormat.RGBA16F),
            graded = Tex2D.Create(width, height, TexFormat.RGBA16F),
            shown = Tex2D.Create(width, height, TexFormat.RGBA8),
        }
    end
    return kept
end

---The sky of the scene's environment, as bright as `gain` makes it, under the haze in force.
---@param width integer pixels
---@param height integer
---@param gain number
---@return Tex2D
function PicturePreview.sky(width, height, gain)
    -- (asked for here: `Render` is loaded at boot, before what the renderer needs is there)
    local RenderCoreSystem = require("Modules.Rendering.Systems.RenderCoreSystem")
    local t = targets(width, height)
    local shader = Cache.Shader('fullscreen_ndc', 'filter/preview_sky')
    drawState = drawState or { vertex = VertexLayout.Fullscreen }
    blockType = blockType or shader:blockType('Params')

    local forward = Vec3f(PicturePreview.look[1], PicturePreview.look[2], PicturePreview.look[3]):normalize()
    local right = forward:cross(Vec3f(0, 1, 0)):normalize()
    local up = right:cross(forward)
    local pass = Renderer:beginPass(RenderCoreSystem:colorPassDesc('Preview.sky', t.light, 0, false))
    pass:setPipeline(Pipelines.get(shader, drawState))
    local p = pass:alloc(blockType)
    p.forward.x, p.forward.y, p.forward.z = forward.x, forward.y, forward.z
    p.right.x, p.right.y, p.right.z = right.x * HALF_WIDE, right.y * HALF_WIDE, right.z * HALF_WIDE
    local high = HALF_WIDE * height / width
    p.up.x, p.up.y, p.up.z = up.x * high, up.y * high, up.z * high
    p.gain, p.haze = gain, RenderCoreSystem:hazeStrength()
    pass:drawFullscreen()
    pass:finish()

    RenderCoreSystem:finishPreview(t.light, t.graded, t.shown)
    return t.shown
end

return PicturePreview
