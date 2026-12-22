--- Parameters of the celestial body materials (`PlanetSurface`, `PlanetAtmosphere`,
--- `PlanetRing`, `MoonSurface`), written once into their `MaterialParams`.
--- The values used to come from the entity's gen component and rigid body
--- through per-instance shader variables every frame.
local PlanetMaterials = {}

--- A planet and its atmosphere.
---@param matPlanet MaterialInstance a `PlanetSurface` instance
---@param matAtmo MaterialInstance|nil a `PlanetAtmosphere` instance
---@param gen table<string, MaterialParamValue|Color> `color1..4`, `oceanLevel`, `atmoScale` (the planet's gen options)
--- The radii come from the draw's scale (`drawScale`), so they follow the body
--- when it is rescaled after creation (Benchmark scales its planet to Earth size).
---   and, from its type (SolarSystemVisualizer), any of `cloudCover`,
---   `oceanColor`, `seaLevel`, `glowColor`, `style`, `cloudTint`, `highlands`,
---   `glow`, `iceCaps`, `glowMode`, `sparkle`, `sparkleColor`, `prism`, `atmoTint` -- left out, the material's default (the look from
---   before planet types)
function PlanetMaterials.planet(matPlanet, matAtmo, gen)
    local p = matPlanet:params()
    p.color1, p.color2, p.color3, p.color4 = gen.color1, gen.color2, gen.color3, gen.color4
    p.oceanLevel = gen.oceanLevel
    p.atmoScale = gen.atmoScale
    local pt = p --[[@as table<string, MaterialParamValue|Color>]]
    for _, key in ipairs({ "cloudCover", "oceanColor", "seaLevel", "glowColor", "style",
                           "cloudTint", "highlands", "glow", "iceCaps", "glowMode", "sparkle",
                           "sparkleColor", "prism", "atmoTint" }) do
        if gen[key] ~= nil then pt[key] = gen[key] end
    end
    matPlanet:commit()

    if matAtmo then
        local pa = matAtmo:params()
        pa.atmoScale = gen.atmoScale
        if gen.atmoTint then pa.atmoTint = gen.atmoTint end
        matAtmo:commit()
    end
end

--- A moon.
---@param matMoon MaterialInstance a `MoonSurface` instance
---@param gen { highlandColor: Vec3f|Color, mariaColor: Vec3f|Color, heightMult?: number } `highlandColor`, `mariaColor`, `heightMult` (the moon's gen options)
function PlanetMaterials.moon(matMoon, gen)
    local p = matMoon:params()
    p.highlandColor = gen.highlandColor
    p.mariaColor = gen.mariaColor
    if gen.heightMult ~= nil then
        p.heightMult = gen.heightMult
    end
    matMoon:commit()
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
---@param layers integer|nil kept for backwards compatibility
---@param sigma number|nil vertical Gaussian spread about the ring plane
---@param planetRadius number|nil parent planet radius (for umbra shadow & occlusion)
function PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, layers, sigma, planetRadius)
    local p = matRing:params()
    local width = math.max(outerRadius - innerRadius, 0.1)
    p.rMin = innerRadius
    p.rMax = outerRadius
    p.seed = tonumber(seed) or 0
    p.ringHeight = (sigma and sigma > 0) and sigma or (width * 0.015)
    p.planetRadius = (planetRadius and planetRadius > 0) and planetRadius or (innerRadius * 0.55)
    p.layers = layers or 1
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
