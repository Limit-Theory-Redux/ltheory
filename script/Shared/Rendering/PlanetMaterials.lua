--- Parameters of the celestial body materials (`PlanetSurface`, `PlanetAtmosphere`,
--- `PlanetRing`, `Star`, `StarCorona`, `BlackHole`), written once into their `MaterialParams`.
--- The values used to come from the entity's gen component and rigid body
--- through per-instance shader variables every frame.
local PlanetMaterials = {}

-- A ring's seed as the float its shaders read the bits of (`floatBitsToUint`). The seed may be a 64-bit integer
-- cdata (`RNG:get64`): converted to a Lua number first, never stored into a float field as it is. LuaJIT's ARM64
-- JIT miscompiled that store (the 64-bit value took over a register still in use and crashed the trace), and
-- the planet and its ring must turn the same seed into the same float.
local function ringSeedFloat(seed)
    return tonumber(seed)
end

-- Texels a settlement's record takes (include/city_lights), and the records of a world without any.
local RECORD_TEXELS = 5
local noSettlements, noLights, noClimate

---A climate cube of one texel a face, all zero: a world's until its map comes (`PlanetClimate`).
---@return TexCube
local function emptyClimate()
    if not noClimate then
        local ffi = require("ffi")
        noClimate = TexCube.Create(1, TexFormat.RGBA16F)
        local zero = Bytes.FromData(ffi.new("uint8_t[16]"), 16)
        for _, face in ipairs({ CubeFace.PX, CubeFace.NX, CubeFace.PY, CubeFace.NY, CubeFace.PZ, CubeFace.NZ }) do
            noClimate:setDataBytes(zero, face, 0, TexFormat.RGBA32F, DataFormat.Float)
        end
    end
    return noClimate
end
PlanetMaterials.emptyClimate = emptyClimate

---A light atlas with no light (include/city_lights), made once.
local function emptyLights()
    if not noLights then
        local ffi = require("ffi")
        noLights = Tex2D.Create(1, 1, TexFormat.RGBA8)
        noLights:setDataBytes(Bytes.FromData(ffi.new("uint8_t[4]"), 4), PixelFormat.RGBA, DataFormat.U8)
    end
    return noLights
end

---A texture of settlements' records (`Settlements.plan`), a row each, then the highways' between them
---(`Settlements.roads`), at least one row (all zero).
---@param records SettlementRecord[]
---@param roads SettlementRoad[]
---@return Tex2D
local function settlementsTexture(records, roads)
    local tex = Tex2D.Create(RECORD_TEXELS, math.max(1, #records + #roads), TexFormat.RGBA32F)
    for x = 0, RECORD_TEXELS - 1 do tex:setTexel(x, 0, 0, 0, 0, 0) end
    for i, r in ipairs(records) do
        tex:setTexel(0, i - 1, r.x, r.y, r.z, r.radius)
        tex:setTexel(1, i - 1, r.decay, r.brightness, r.kind, r.white)
        tex:setTexel(2, i - 1, r.heading, r.culture, r.map and 1 or 0, r.extent or 0)
        tex:setTexel(3, i - 1, r.tileU or 0, r.tileV or 0, r.tileSize or 0, r.lodMax or 0)
        tex:setTexel(4, i - 1, r.texel or 0, r.radianceScale or 0, 0, 0)
    end
    for i, r in ipairs(roads) do
        local y = #records + i - 1
        tex:setTexel(0, y, r.ax, r.ay, r.az, r.width)
        tex:setTexel(1, y, r.bx, r.by, r.bz, r.brightness)
        tex:setTexel(2, y, r.armA, r.armB, r.sea and 1 or 0, 0)
        tex:setTexel(3, y, 0, 0, 0, 0)
        tex:setTexel(4, y, 0, 0, 0, 0)
    end
    return tex
end

--- A planet or a moon, and its atmosphere.
---@param matPlanet Material a `PlanetSurface` instance
---@param matAtmo Material|nil a `PlanetAtmosphere` instance
---@param look PlanetLookValues the body's look (`PlanetLook.draw`)
--- The radii come from the draw's scale (`drawScale`), so they follow the body
--- when it is rescaled after creation (Benchmark scales its planet to Earth size).
function PlanetMaterials.planet(matPlanet, matAtmo, look)
    local p = matPlanet:params()
    p.colorLow, p.colorHigh, p.colorPeak = look.low, look.high, look.peak
    p.oceanColor, p.cloudColor, p.sky = look.oceanColor, look.cloudColor, look.sky
    p.ocean, p.ice, p.cracks, p.lava, p.clouds = look.ocean, look.ice, look.cracks, look.lava, look.clouds
    p.lavaHeat, p.volcanoes, p.seed = look.lavaHeat or 0, look.volcanoes or 0, look.seed or 0
    p.air, p.haze, p.relief = look.air, look.haze, look.relief
    p.style, p.bands, p.storms = look.style, look.bands, look.storms
    p.rays = look.rays or 0
    p.craters, p.maria, p.dunes = look.craters or 0, look.maria or 0, look.dunes or 0
    p.lowlands, p.earthRadii = look.lowlands or 0, look.earthRadii or 1
    p.plantColor = look.plantColor or Vec3f(0, 0, 0)
    p.atmoScale = look.atmoScale
    p.plants, p.dryColor = look.plants or 0, look.dry or look.high
    if not matPlanet.textures.climate then
        matPlanet:setTexture("climate", emptyClimate())
        matPlanet:setTexture("climateWind", emptyClimate())
        p.hasClimate = 0
    end
    if not matPlanet.textures.cityData then
        noSettlements = noSettlements or settlementsTexture({}, {})
        matPlanet:setTexture("cityData", noSettlements)
        matPlanet:setTexture("cityLights", emptyLights())
        p.cities, p.roads = 0, 0
    end
    matPlanet:commit()

    if matAtmo then
        local a = matAtmo:params()
        a.atmoScale, a.sky, a.haze, a.air = look.atmoScale, look.sky, look.haze, look.air
        matAtmo:commit()
    end
end

--- A planet's climate map (`ClimateMap.cubes`, `PlanetClimate`): its shading's ice, snow, plants and
--- clouds by its climate.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param climate TexCube its temperatures and rain
---@param wind TexCube its winds
---@param relief number m of height per unit of its surface map's (`ClimateMap.relief`)
function PlanetMaterials.climate(matPlanet, climate, wind, relief)
    matPlanet:setTexture("climate", climate)
    matPlanet:setTexture("climateWind", wind)
    local p = matPlanet:params()
    p.hasClimate, p.climateRelief = 1, relief
    matPlanet:commit()
end

--- A planet's settlements (`Settlements.plan`), the highways between them (`Settlements.roads`) and
--- their light maps (`CityLights`): the lights its colonies' people make on its night side.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param records SettlementRecord[] none: no lights
---@param roads SettlementRoad[]|nil
---@param lights Tex2D|nil their light atlas (`CityLightsPlan.texture`)
function PlanetMaterials.settlements(matPlanet, records, roads, lights)
    roads = roads or {}
    matPlanet:setTexture("cityData", settlementsTexture(records, roads))
    matPlanet:setTexture("cityLights", lights or emptyLights())
    local p = matPlanet:params()
    p.cities, p.roads = #records, #roads
    matPlanet:commit()
end

--- The ring a planet carries, so the planet's surface lies in its shadow.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param normal Vec3f the ring plane's normal (world)
---@param innerRadius number
---@param outerRadius number
---@param seed integer the ring's seed (as given to `PlanetMaterials.ring`)
---@param depth number|nil the normal optical depth of its densest zones (`RingOptics`; a dense ring's 3 without)
function PlanetMaterials.planetRing(matPlanet, normal, innerRadius, outerRadius, seed, depth)
    local p = matPlanet:params()
    p.ringNormal.x, p.ringNormal.y, p.ringNormal.z = normal.x, normal.y, normal.z
    p.ringInner = innerRadius
    p.ringOuter = outerRadius
    p.ringSeed = ringSeedFloat(seed)
    p.ringDepth = depth or 3
    matPlanet:commit()
end

--- A star's surface brightness by its temperature (T^4, the Sun's 1), on a log scale so a red dwarf glows
--- dimmer and a blue star brighter without either leaving the picture's range.
---@param look StarLookValues
---@return number
function PlanetMaterials.starGlow(look)
    return Math.Clamp(1 + 0.4 * math.log10((look.temperature or 5772) / 5772), 0.45, 1.25)
end

--- A star's surface and the shell round it (its corona, beams, wind or disc; a black hole's lens).
---@param matStar Material|nil a `Star` instance (none for a black hole)
---@param matShell Material|nil a `StarCorona` or a `BlackHole` instance
---@param look StarLookValues the star's look (`StarLook.draw`)
function PlanetMaterials.star(matStar, matShell, look)
    if matStar then
        local p = matStar:params()
        p.color, p.glow = look.color, PlanetMaterials.starGlow(look)
        p.granules, p.spots, p.activity, p.limb = look.granules, look.spots, look.activity, look.limb
        p.style, p.bands, p.seed, p.flares = look.style, look.bands, look.seed, look.flares
        matStar:commit()
    end
    if matShell then
        local c = matShell:params()
        c.color, c.seed, c.halo = look.color, look.seed, look.halo
        c.spin, c.tilt, c.disc = look.spin, look.tilt, look.disc
        if look.style ~= 2 then
            c.activity, c.beams, c.flares, c.wind = look.activity, look.beams, look.flares, look.wind
            c.prominences = look.prominences or 0
        end
        matShell:commit()
    end
end

--- The procedural band of a planetary ring.
---@param matRing Material a `PlanetRing` instance
---@param innerRadius number
---@param outerRadius number
---@param seed integer the ring entity's seed
---@param planetRadius number the radius of the planet at the ring's centre (it shades the ring)
---@param optics { depth: number, albedo: number, thickness: number }|nil how it takes the light
---(`RingOptics`: its densest zones' normal optical depth, its particles' albedo) and its full thickness; without,
---a dense icy ring 4% of its width thick
--- The radii are in the ring mesh's units (the ring entity is not scaled).
function PlanetMaterials.ring(matRing, innerRadius, outerRadius, seed, planetRadius, optics)
    local p = matRing:params()
    p.rMin = innerRadius
    p.rMax = outerRadius
    p.planetRadius = planetRadius
    p.depthScale = optics and optics.depth or 3
    p.ringAlbedo = optics and optics.albedo or 0.6
    -- Up close the band is a volume this thick
    p.thickness = optics and optics.thickness or (outerRadius - innerRadius) * 0.04
    p.seed = ringSeedFloat(seed)
    matRing:commit()
end

return PlanetMaterials
