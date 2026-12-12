--- Parameters of the celestial body materials (`PlanetSurface`, `PlanetAtmosphere`,
--- `PlanetRing`, `MoonSurface`), written once into their `MaterialParams`.
--- The values used to come from the entity's gen component and rigid body
--- through per-instance shader variables every frame.
local PlanetMaterials = {}

--- A planet and its atmosphere.
---@param matPlanet Material a `PlanetSurface` instance
---@param matAtmo Material|nil a `PlanetAtmosphere` instance
---@param look PlanetLookValues the planet's look (`PlanetLook.draw`)
--- The radii come from the draw's scale (`drawScale`), so they follow the body
--- when it is rescaled after creation (Benchmark scales its planet to Earth size).
function PlanetMaterials.planet(matPlanet, matAtmo, look)
    local p = matPlanet:params()
    p.colorLow, p.colorHigh, p.colorPeak = look.low, look.high, look.peak
    p.oceanColor, p.lavaColor, p.cloudColor, p.sky = look.oceanColor, look.lavaColor, look.cloudColor, look.sky
    p.ocean, p.ice, p.cracks, p.lava, p.clouds = look.ocean, look.ice, look.cracks, look.lava, look.clouds
    p.air, p.haze, p.relief = look.air, look.haze, look.relief
    p.style, p.bands, p.storms = look.style, look.bands, look.storms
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

--- A moon.
---@param matMoon Material a `MoonSurface` instance
---@param gen table `highlandColor`, `mariaColor` (the moon's gen options)
function PlanetMaterials.moon(matMoon, gen)
    local p = matMoon:params()
    p.highlandColor = gen.highlandColor
    p.mariaColor = gen.mariaColor
    matMoon:commit()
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
