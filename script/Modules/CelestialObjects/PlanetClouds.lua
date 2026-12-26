local ffi             = require("ffi")
local Cache           = require("Render.Cache")
local Pipelines       = require("Render.Pipelines")
local PlanetMaterials = require("Shared.Rendering.PlanetMaterials")

--- A terrain world's clouds near the eye (include/planet_weather). They are marched once a frame for the sky and
--- the ground alike, at a share of the screen's resolution (light/clouds), between the frame's lighting and its
--- transparent things (`RenderCoreSystem:overLit`), the smoke over its volcanoes with them (include/volcano_plume):
--- then put over the ground and the ships on it
--- (light/clouds_apply), while the air's shell takes them over the sky as it draws (material/atmosphere).
---Design: doc/script/planets.md
---@class PlanetClouds
local PlanetClouds = {}

-- Pixels a side of the block of the screen a texel is marched for. At 2 the clouds, soft as they are, look as at full
-- resolution for a quarter of its rays; at 4 their edges coarsen.
local BLOCK = 2
-- The height over its sea the eye is under for a world's clouds to stand over its ground (metres; `cloudsStand`).
local HIGHEST_M = 30000

local MARCH_STATE = { vertex = VertexLayout.Fullscreen }
local APPLY_STATE = { vertex = VertexLayout.Fullscreen, blend = BlendMode.PreMultAlpha }

local target

---The clouds marched this frame (include/cloud_screen), nil where the eye is under and among none.
---@type Tex2D|nil
PlanetClouds.screen = nil

---Has the passes' pipelines made ahead of the first world seen from near.
---@param core RenderCoreSystem
function PlanetClouds.warm(core)
    if PlanetClouds.warmed then return end
    PlanetClouds.warmed = true
    core:warm("post", { 'fullscreen_clouds', 'light/clouds' }, MARCH_STATE)
    core:warm("post", { 'fullscreen_ray', 'light/clouds_apply' }, APPLY_STATE)
end

---Whether a world of `look` has clouds, or smoke over its volcanoes, that stand over its ground near the eye.
---@param look PlanetLookValues
---@return boolean
function PlanetClouds.has(look)
    if (look.air or 0) <= 0 then return false end
    return (look.clouds or 0) > 0 or (look.volcanoes or 0) > 0 or (look.lava or 0) > 0
end

---Whether `terrain`'s clouds stand over its ground, seen from the eye.
---@param terrain PlanetTerrain updated this frame
---@param radiusM number its radius (metres)
---@return boolean
function PlanetClouds.near(terrain, radiusM)
    local look, e = terrain.look, terrain.eyeLocal
    if not e or not PlanetClouds.has(look) then return false end
    return (math.sqrt(e[1] * e[1] + e[2] * e[2] + e[3] * e[3]) - 1) * radiusM < HIGHEST_M
end

---Marches `terrain`'s clouds, puts them over what is drawn so far and gives them to its air's shell
---(material/atmosphere's `cloudScreen`). Outside any pass.
---@param core RenderCoreSystem
---@param terrain PlanetTerrain drawn this frame
function PlanetClouds.draw(core, terrain)
    local w, h = math.max(1, math.ceil(core.ssResX / BLOCK)), math.max(1, math.ceil(core.ssResY / BLOCK))
    if not target or target.w ~= w or target.h ~= h then
        target = { w = w, h = h, tex = Tex2D.Create(w, h, TexFormat.RGBA16F) }
    end
    local depth = core.buffers[Enums.BufferName.zBufferL]:mipView(0)
    local f = terrain.drawFrame

    local pass = Renderer:beginPass(core:colorPassDesc('Planet.clouds', target.tex, 0, true))
    local shader = Cache.Shader('fullscreen_clouds', 'light/clouds')
    pass:setPipeline(Pipelines.get(shader, MARCH_STATE))
    pass:setMaterial(terrain.material.handle)
    pass:setInputs(depth, Samplers.Point) -- texDepth
    PlanetClouds.blockType = PlanetClouds.blockType or shader:blockType('DrawBlock')
    local b = pass:alloc(PlanetClouds.blockType)
    ffi.copy(b.mWorld, f.m, 64)
    ffi.copy(b.mWorldIT, f.it, 64)
    b.drawScale.x = f.r
    b.drawUser[0], b.drawUser[1] = f.radiusM, terrain.relief * f.radiusM
    pass:drawFullscreen()
    pass:finish()

    local scene = core.buffers[Enums.BufferName.buffer0]
    pass = Renderer:beginPass(core:colorPassDesc('Planet.clouds.apply', scene, 0, false))
    pass:setPipeline(Pipelines.get(Cache.Shader('fullscreen_ray', 'light/clouds_apply'), APPLY_STATE))
    pass:setInputs(
        depth, Samplers.Point,                 -- texDepth
        target.tex:mipView(0), Samplers.Point) -- texClouds
    pass:drawFullscreen()
    pass:finish()
    PlanetMaterials.clouds(terrain.material, target.tex)
    PlanetClouds.screen = target.tex
end

return PlanetClouds
