--- Parameters of the celestial body materials (`PlanetBaked`, `PlanetAir`,
--- `PlanetRing`), written once into their `MaterialParams`.
--- The values used to come from the entity's gen component and rigid body
--- through per-instance shader variables every frame.
local PlanetMaterials = {}

--- A baked planet (PlanetBake.lua) and its atmosphere.
---@param matPlanet MaterialInstance a `PlanetBaked` instance
---@param matAtmo MaterialInstance|nil a `PlanetAir` instance (nil: airless)
---@param maps PlanetMaps
---@param look PlanetBakedLook its recipe's
---@param atmoScale number atmosphere radius / planet radius
---@param airless boolean|nil true: no air at all (it draws no air shell)
function PlanetMaterials.baked(matPlanet, matAtmo, maps, look, atmoScale, airless)
    matPlanet:setTexture("surface", maps.surface)
    -- No detail or cloud map: the slot needs a cube, and the shader does not read it
    matPlanet:setTexture("detail", maps.detail or maps.surface)
    matPlanet:setTexture("clouds", maps.clouds or maps.surface)
    local p = matPlanet:params()
    p.glowColor, p.glow, p.nightOnly = look.glowColor, maps.detail and look.glow or 0, look.nightOnly
    p.cloudTint, p.cloudSpeed = look.cloudTint, look.cloudSpeed
    p.cloudOpacity = maps.clouds and look.cloudOpacity or 0
    p.atmoTint, p.atmoScale = look.atmoTint, atmoScale
    p.sunLight = look.sunLight
    -- An airless world (no air shell) has no air on its face either
    p.airDensity = airless and 0 or look.airDensity
    p.haze = airless and 0 or look.haze
    p.airSteps = Config.game.planetAirSteps
    p.motion = Config.game.planetMotion and 1 or 0
    p.eyeball, p.eyeHot = look.eyeball, look.eyeHot
    p.jets, p.jetSpeed, p.stormSpeed = look.jets, look.jetSpeed, look.stormSpeed
    p.storm1, p.storm2, p.storm3 = look.storm1, look.storm2, look.storm3
    matPlanet:commit()

    if matAtmo then
        local pa = matAtmo:params()
        pa.atmoScale, pa.atmoTint, pa.sunLight = atmoScale, look.atmoTint, look.sunLight
        pa.airDensity, pa.haze, pa.airSteps = look.airDensity, look.haze, Config.game.planetAirSteps
        matAtmo:commit()
    end
end

---@type table<MaterialInstance, boolean>
local ringMaterials = setmetatable({}, { __mode = "k" })
---@type Tex2D|nil
local currentSceneDepth = nil
---@type Tex2D|nil
local fallbackSceneDepth = nil

---@return Tex2D|nil
local function getSceneDepth()
    if currentSceneDepth then return currentSceneDepth end
    if not fallbackSceneDepth and rawget(_G, "Tex2D") and rawget(_G, "TexFormat") then
        local t = Tex2D.Create(1, 1, TexFormat.R32F, { mips = false })
        t:clear(0, 0, 0, 0)
        fallbackSceneDepth = t
    end
    return fallbackSceneDepth
end

--- Supply the opaque pass linear depth buffer (`zBufferL`) to all live and
--- future `PlanetRing` materials so volumetric raymarching clips cleanly
--- against planets, moons, asteroids, and ships. Called by RenderCoreSystem
--- on startup and whenever buffers are reallocated on resize.
---@param tex Tex2D|nil
function PlanetMaterials.setSceneDepth(tex)
    currentSceneDepth = tex
    if not tex then return end
    for mat in pairs(ringMaterials) do
        mat:setTexture("sceneDepth", tex, Samplers.Point, false)
        mat:commit()
    end
end

--- The procedural volumetric band of a planetary ring.
---@param matRing MaterialInstance a `PlanetRing` instance
---@param innerRadius number
---@param outerRadius number
---@param seed GameSeed the ring entity's seed
---@param look RingLook its recipe's (RingRecipes.lua)
---@param sigma number|nil vertical Gaussian spread about the ring plane
---@param planetRadius number|nil parent planet radius (for umbra shadow & occlusion)
function PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, look, sigma, planetRadius)
    local p = matRing:params()
    local width = math.max(outerRadius - innerRadius, 0.1)
    p.rMin = innerRadius
    p.rMax = outerRadius
    p.seed = tonumber(seed) or 0
    p.ringHeight = (sigma and sigma > 0) and sigma or (width * 0.015)
    p.planetRadius = (planetRadius and planetRadius > 0) and planetRadius or (innerRadius * 0.55)
    p.colInner, p.colMain, p.colOuter = look.colInner, look.colMain, look.colOuter
    p.colAccent, p.colDust = look.colAccent, look.colDust
    p.opacity, p.innerEnd, p.mainEnd = look.opacity, look.innerEnd, look.mainEnd
    p.narrow, p.haze, p.clumps, p.sparkle = look.narrow, look.haze, look.clumps, look.sparkle
    local depthTex = getSceneDepth()
    if depthTex then
        matRing:setTexture("sceneDepth", depthTex, Samplers.Point, false)
    end
    ringMaterials[matRing] = true
    matRing:commit()
end

--- Bind the live opaque scene depth buffer (`zBufferL`) to any volumetric
--- material declaring `sceneDepth` (e.g. PlanetRing, GasCloud) and keep it
--- updated across window resizes.
---@param mat MaterialInstance
function PlanetMaterials.bindSceneDepth(mat)
    if not mat then return end
    local depthTex = getSceneDepth()
    if depthTex then
        mat:setTexture("sceneDepth", depthTex, Samplers.Point, false)
    end
    ringMaterials[mat] = true
    mat:commit()
end

return PlanetMaterials
