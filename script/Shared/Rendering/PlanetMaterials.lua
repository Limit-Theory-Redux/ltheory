--- Parameters of the celestial body materials (`PlanetSurface`, `PlanetAtmosphere`,
--- `PlanetRing`, `Star`, `StarCorona`), written once into their `MaterialParams`.
--- The values used to come from the entity's gen component and rigid body
--- through per-instance shader variables every frame.
local PlanetMaterials = {}

--- A planet or a moon, and its atmosphere.
---@param matPlanet Material a `PlanetSurface` instance
---@param matAtmo Material|nil a `PlanetAtmosphere` instance
---@param look PlanetLookValues the body's look (`PlanetLook.draw`)
--- The radii come from the draw's scale (`drawScale`), so they follow the body
--- when it is rescaled after creation (Benchmark scales its planet to Earth size).
function PlanetMaterials.planet(matPlanet, matAtmo, look)
    local p = matPlanet:params()
    p.colorLow, p.colorHigh, p.colorPeak = look.low, look.high, look.peak
    p.oceanColor, p.lavaColor, p.cloudColor, p.sky = look.oceanColor, look.lavaColor, look.cloudColor, look.sky
    p.ocean, p.ice, p.cracks, p.lava, p.clouds = look.ocean, look.ice, look.cracks, look.lava, look.clouds
    p.air, p.haze, p.relief = look.air, look.haze, look.relief
    p.style, p.bands, p.storms = look.style, look.bands, look.storms
    p.rays = look.rays or 0
    p.atmoScale = look.atmoScale
    matPlanet:commit()

    if matAtmo then
        local a = matAtmo:params()
        a.atmoScale, a.sky, a.haze, a.air = look.atmoScale, look.sky, look.haze, look.air
        matAtmo:commit()
    end
end

--- The ring a planet carries, so the planet's surface lies in its shadow.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param normal Vec3f the ring plane's normal (world)
---@param innerRadius number
---@param outerRadius number
---@param seed integer the ring's seed (as given to `PlanetMaterials.ring`)
function PlanetMaterials.planetRing(matPlanet, normal, innerRadius, outerRadius, seed)
    local p = matPlanet:params()
    p.ringNormal.x, p.ringNormal.y, p.ringNormal.z = normal.x, normal.y, normal.z
    p.ringInner = innerRadius
    p.ringOuter = outerRadius
    p.ringSeed = seed
    matPlanet:commit()
end

--- A star's surface and its corona.
---@param matStar Material a `Star` instance
---@param matCorona Material|nil a `StarCorona` instance
---@param look StarLookValues the star's look (`StarLook.draw`)
---@param coronaScale number the corona's shell radius over the star's
function PlanetMaterials.star(matStar, matCorona, look, coronaScale)
    -- Its surface brightness by its temperature (T^4, the Sun's 1), on a log scale so a red dwarf
    -- glows dimmer and a blue star brighter without either leaving the picture's range.
    local glow = Math.Clamp(1 + 0.4 * math.log10(look.temperature / 5772), 0.45, 1.25)
    local p = matStar:params()
    p.color, p.glow = look.color, glow
    p.granules, p.spots, p.activity, p.limb = look.granules, look.spots, look.activity, look.limb
    p.style, p.bands, p.seed = look.style, look.bands, look.seed
    matStar:commit()

    if matCorona then
        local c = matCorona:params()
        c.color, c.activity, c.coronaScale, c.seed = look.color, look.activity, coronaScale, look.seed
        matCorona:commit()
    end
end

--- The procedural band of a planetary ring.
---@param matRing Material a `PlanetRing` instance
---@param innerRadius number
---@param outerRadius number
---@param seed integer the ring entity's seed
---@param planetRadius number the radius of the planet at the ring's centre (it shades the ring)
--- The radii are in the ring mesh's units (the ring entity is not scaled).
function PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, planetRadius)
    local p = matRing:params()
    p.rMin = innerRadius
    p.rMax = outerRadius
    p.planetRadius = planetRadius
    -- Up close the band is a volume this thick: far thicker than a real ring,
    -- so flying through it there is a haze for the belt's rocks to sit in.
    p.thickness = (outerRadius - innerRadius) * 0.04
    p.seed = seed
    matRing:commit()
end

return PlanetMaterials
