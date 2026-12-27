--- The backdrop of the scene passes: the nebula skybox in the opaque pass and the star field in the
--- additive one: points dimmed by the gas before them (vertex/sky_star), or soft discs. Both are drawn
--- through the open pass with their own pipeline; the nebula maps (`envMap`, `irMap`) come from group 0
--- (`Renderer:setEnvironment`).
local Pipelines = require("Render.Pipelines")

local Backdrop = {
    -- The stars drawn brighter by this: what the air round the eye would else take from them as from the nebula.
    starGain = 1,
    -- What the sky's stars were drawn from last (`through`, `stars`; none with a `Starfield`).
    sky = nil, ---@type table|nil
    -- Where stars are left out, as something bends the light there and draws them itself: the way to its middle (unit)
    -- and the cosine of how far off that. Held for a frame.
    bent = nil, ---@type { x: number, y: number, z: number, w: number }|nil
}

local starParamsType, skyStarParamsType

---@param stars Mesh `SkyStars`
---@param through TexCube
local function drawSkyStars(stars, through)
    local shader = Cache.Shader('sky_star', 'sky_star')
    local pass = Renderer:currentPass()
    pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
    pass:setInputs(through:view(), Samplers.LinearClamp)
    skyStarParamsType = skyStarParamsType or shader:blockType('SkyStarParams')
    local p, bent = pass:alloc(skyStarParamsType), Backdrop.bent
    p.brightness = Config.gen.skyStarBrightness * Backdrop.starGain
    p.bent.x, p.bent.y, p.bent.z, p.bent.w = 0, 0, 0, 2
    if bent then p.bent.x, p.bent.y, p.bent.z, p.bent.w = bent.x, bent.y, bent.z, bent.w end
    pass:drawMesh(stars)
end

--- Draw the part of the backdrop that belongs to `blendMode`. `placeholder`
--- holds `stars` (a `Starfield`, or `SkyStars` with the map `through` of the light its gas lets through) next
--- to the generated maps.
---@param placeholder table
---@param blendMode BlendMode|nil
function Backdrop.draw(placeholder, blendMode)
    Backdrop.sky = placeholder.through and placeholder or nil
    if blendMode == BlendMode.Disabled then
        local shader = Cache.Shader('farplane', 'skybox')
        local pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shader, Pipelines.OpaqueBackdrop))
        Imm.Box3(Box3f(-1, -1, -1, 1, 1, 1))
    elseif blendMode == BlendMode.Additive and placeholder.through then
        drawSkyStars(placeholder.stars, placeholder.through)
    elseif blendMode == BlendMode.Additive then
        local shader = Cache.Shader('farplane', 'starbg')
        local pass = Renderer:currentPass()
        pass:setPipeline(Pipelines.get(shader, Pipelines.Additive))
        starParamsType = starParamsType or shader:blockType('StarBackgroundParams')
        pass:alloc(starParamsType).brightnessScale = 3 * Backdrop.starGain
        pass:drawMesh(placeholder.stars)
    end
end

return Backdrop
