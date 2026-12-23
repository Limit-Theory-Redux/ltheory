--- What each planet type looks like, as a recipe for the planet bake
--- (`gen/planetbake.glsl`, PlanetBake.lua) and the planet's material
--- (`material/planetbaked.glsl`). A recipe draws its values from the
--- planet's own RNG, so a seed always makes the same planet. Every type has one.
local PlanetRecipes = {}

--- The bake's archetypes (`archetype` in gen/planetbake).
PlanetRecipes.Archetype = {
    Terrestrial = 0, -- land and sea
    Arid = 1,        -- dust plains, basalt, canyons
    Cratered = 2,    -- airless rock and metal
    Lava = 3,        -- a dark crust split by molten channels
    Giant = 4,       -- bands and storms, no ground
    Carbon = 5,      -- graphite plains, tar seas, diamond seams
    Crystal = 6,     -- faceted crystal fields in dark rock
    Shattered = 7,   -- plates of crust round a wound open to the mantle
    Living = 8,      -- one veined organism over land and shallows
    City = 9,        -- a city from pole to pole
}

--- The `Params` of gen/planetbake a recipe sets (the seed's offset and the
--- pass are PlanetBake's). Colours are linear albedo.
---@class (exact) PlanetBakeParams
---@field archetype number
---@field seaLevel number raises the sea (0 about half land)
---@field landScale number continent size (1 Earth-like, more: smaller, more of them)
---@field mountains number range height (1 Earth-like)
---@field moisture number wetter (+) or drier (-)
---@field iceCap number sine of the latitude the polar ice starts at (1 none)
---@field cities number how much of the habitable land is lit at night (0 none)
---@field cloudCover number cloud cover (0 none, 1 Earth-like)
---@field relief number bump strength of the terrain in the normal
---@field frozen number 1: the sea is ice (no glint, cracked)
---@field craters number crater density (0 none .. 1 saturated)
---@field melt number how much of a lava world's crust is molten (a giant: its heat's glow)
---@field bands number a giant's bands from equator to pole
---@field turbulence number how far eddies push the bands' edges about (1 Jupiter-like)
---@field storm1 Vec3f a giant's storm (a shattered world's wound): the direction of its centre times its radius (0 none)
---@field storm2 Vec3f
---@field storm3 Vec3f
---@field stain number how strongly minerals colour a cratered world (0 .. 1; a sea: plankton; crystal: its extent)
---@field cloudSoft number 0 clouds with edges .. 1 a soft veil
---@field colDeep Vec3f
---@field colShallow Vec3f
---@field colSand Vec3f
---@field colGrass Vec3f
---@field colForest Vec3f
---@field colRock Vec3f
---@field colTundra Vec3f
---@field colSnow Vec3f

--- The `MaterialParams` of material/planetbaked a recipe sets.
---@class (exact) PlanetBakedLook
---@field glowColor Vec3f the colour of what glows (cities, lava)
---@field glow number how bright it is
---@field nightOnly number 1: it shows only in the dark (lights), 0 always (lava)
---@field cloudTint Vec3f the clouds' albedo
---@field cloudOpacity number 0 no clouds
---@field cloudSpeed number drift of the clouds, radians a second
---@field atmoTint Vec3f the air's colour ((1, 1, 1) a blue sky)
---@field sunLight number the star's light on the surface
---@field airDensity number the air's thickness (1 Earth-like)
---@field haze number Mie haze (dust, smog) in the air (1 Earth-like)
---@field atmoScale number atmosphere radius / planet radius
---@field eyeball number 1: tidally locked, its climate set by where its star stands
---@field eyeHot Vec3f an eyeball world's scorched face (albedo)
---@field jets number a giant's jet streams from equator to pole (0: not a giant)
---@field jetSpeed number how fast they run, radians a second
---@field stormSpeed number how fast its storms turn, radians a second
---@field storm1 Vec3f its storms, as the bake has them
---@field storm2 Vec3f
---@field storm3 Vec3f

---@class (exact) PlanetRecipe
---@field bake PlanetBakeParams
---@field look PlanetBakedLook
---@field clouds boolean whether it has a cloud map

--- The star's light on a surface: the albedos are real ones (dark), so the
--- light is brighter than the older look's. A broad area with an
--- albedo much over 0.3 washes out to white on screen: keep a palette's
--- main colours under that.
PlanetRecipes.sunLight = 3.2

---@param rng RNG
---@param c Vec3f
---@param amount number how far each channel may move (a fraction)
---@return Vec3f
local function vary(rng, c, amount)
    return Vec3f(c.x * (1 + rng:getUniformRange(-amount, amount)),
                 c.y * (1 + rng:getUniformRange(-amount, amount)),
                 c.z * (1 + rng:getUniformRange(-amount, amount)))
end

---@param rng RNG
---@param lo number
---@param hi number
---@return number
local function range(rng, lo, hi)
    return rng:getUniformRange(lo, hi)
end

--- Every field of a recipe, at temperate land-and-sea values: a type's
--- recipe starts here and sets what makes it that type.
---@return PlanetRecipe
local function base()
    return {
        bake = {
            archetype  = PlanetRecipes.Archetype.Terrestrial,
            seaLevel   = 0, landScale = 1, mountains = 1, moisture = 0,
            iceCap     = 1, cities = 0, cloudCover = 0, relief = 0.035,
            frozen     = 0, craters = 0, melt = 0, bands = 0, turbulence = 0, stain = 0,
            cloudSoft  = 0,
            storm1     = Vec3f(0, 0, 0), storm2 = Vec3f(0, 0, 0), storm3 = Vec3f(0, 0, 0),
            colDeep    = Vec3f(0.012, 0.045, 0.110),
            colShallow = Vec3f(0.030, 0.120, 0.160),
            colSand    = Vec3f(0.27, 0.21, 0.13),
            colGrass   = Vec3f(0.075, 0.085, 0.040),
            colForest  = Vec3f(0.028, 0.050, 0.020),
            colRock    = Vec3f(0.13, 0.115, 0.10),
            colTundra  = Vec3f(0.16, 0.15, 0.12),
            colSnow    = Vec3f(0.75, 0.78, 0.80),
        },
        look = {
            glowColor    = Vec3f(1.0, 0.66, 0.32),
            glow         = 0.6,
            nightOnly    = 1,
            cloudTint    = Vec3f(0.85, 0.86, 0.88),
            cloudOpacity = 1,
            cloudSpeed   = 1.8e-4,
            atmoTint     = Vec3f(1, 1, 1),
            sunLight     = PlanetRecipes.sunLight,
            airDensity   = 1,
            haze         = 1,
            atmoScale    = 1.1,
            eyeball      = 0,
            eyeHot       = Vec3f(0.30, 0.17, 0.08),
            jets         = 0, jetSpeed = 0, stormSpeed = 0,
            storm1       = Vec3f(0, 0, 0), storm2 = Vec3f(0, 0, 0), storm3 = Vec3f(0, 0, 0),
        },
        clouds = false,
    }
end

--- Clouds drifting over it: `cover` 0 none .. 1 Earth-like (more: a deck)
---@param r PlanetRecipe
---@param rng RNG
---@param cover number
local function withClouds(r, rng, cover)
    r.clouds = true
    r.bake.cloudCover = cover
    r.look.cloudSpeed = range(rng, 1.2e-4, 2.4e-4)
end

---@type table<string, fun(rng: RNG): PlanetRecipe>
local byType = {}
local PT = Enums.Gen.PlanetTypes

--- Temperate land and sea: continents, mountain ranges, forest and desert
--- by moisture and latitude, polar ice, sometimes the lights of cities.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Rocky] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.seaLevel  = range(rng, -0.08, 0.10)
    b.landScale = range(rng, 0.8, 1.6)
    b.mountains = range(rng, 0.6, 1.3)
    b.moisture  = range(rng, -0.2, 0.2)
    b.iceCap    = range(rng, 0.80, 0.92)
    b.cities    = rng:getUniform() < 0.5 and range(rng, 0.5, 1.0) or 0
    b.colDeep    = vary(rng, b.colDeep, 0.15)
    b.colShallow = vary(rng, b.colShallow, 0.15)
    b.colSand    = vary(rng, b.colSand, 0.12)
    b.colGrass   = vary(rng, b.colGrass, 0.15)
    b.colForest  = vary(rng, b.colForest, 0.15)
    b.colRock    = vary(rng, b.colRock, 0.10)
    b.colTundra  = vary(rng, b.colTundra, 0.10)
    withClouds(r, rng, range(rng, 0.45, 0.8))
    l.airDensity = range(rng, 0.8, 1.2)
    l.haze       = range(rng, 0.6, 1.2)
    return r
end

--- Nearly all sea: scattered islands and archipelagos under heavy cloud.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Ocean] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.seaLevel  = range(rng, 0.22, 0.34)
    b.landScale = range(rng, 1.8, 2.8)
    b.mountains = range(rng, 0.8, 1.4)
    b.moisture  = range(rng, 0.2, 0.4)
    b.iceCap    = range(rng, 0.86, 0.95)
    b.cities    = rng:getUniform() < 0.3 and range(rng, 0.4, 0.8) or 0
    b.colDeep    = vary(rng, Vec3f(0.012, 0.045, 0.110), 0.15)
    b.colShallow = vary(rng, Vec3f(0.030, 0.120, 0.160), 0.15)
    b.colGrass   = vary(rng, b.colGrass, 0.15)
    b.colForest  = vary(rng, b.colForest, 0.15)
    withClouds(r, rng, range(rng, 0.6, 0.85))
    l.airDensity = range(rng, 1.0, 1.3)
    l.haze       = range(rng, 0.8, 1.3)
    return r
end

--- Dry and dusty (Mars): ochre plains, dark basalt, canyons, old craters,
--- polar frost, thin air full of dust, a few wisps of cloud.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Desert] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Arid
    b.landScale = range(rng, 0.8, 1.5)
    b.mountains = range(rng, 0.7, 1.3)
    b.iceCap    = range(rng, 0.90, 0.97)
    b.craters   = range(rng, 0.10, 0.35)
    b.relief    = 0.045
    b.colSand    = vary(rng, Vec3f(0.36, 0.20, 0.10), 0.12)
    b.colRock    = vary(rng, Vec3f(0.24, 0.15, 0.09), 0.12)
    b.colForest  = vary(rng, Vec3f(0.05, 0.042, 0.036), 0.10)
    b.colShallow = vary(rng, Vec3f(0.11, 0.06, 0.035), 0.12)
    b.colTundra  = vary(rng, Vec3f(0.42, 0.30, 0.20), 0.10)
    b.colSnow    = Vec3f(0.70, 0.68, 0.66)
    withClouds(r, rng, range(rng, 0.05, 0.2))
    l.cloudTint  = Vec3f(0.80, 0.74, 0.68)
    l.atmoTint   = Vec3f(1.6, 1.0, 0.6)
    l.airDensity = range(rng, 0.25, 0.4)
    l.haze       = range(rng, 0.5, 0.9)
    return r
end

--- Airless grey rock (the Moon, Mercury): highlands and dark basins,
--- cratered at every scale, the young craters rayed bright.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Barren] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Cratered
    b.seaLevel  = range(rng, 0.0, 0.2)
    b.landScale = range(rng, 0.8, 1.4)
    b.mountains = range(rng, 0.6, 1.2)
    b.craters   = range(rng, 0.6, 0.9)
    b.relief    = 0.05
    local g = range(rng, 0.85, 1.15)
    b.colSand   = vary(rng, Vec3f(0.105 * g, 0.098 * g, 0.09 * g), 0.06)
    b.colRock   = vary(rng, Vec3f(0.045 * g, 0.044 * g, 0.042 * g), 0.06)
    b.colForest = vary(rng, Vec3f(0.085, 0.072, 0.06), 0.10)
    b.colGrass  = b.colSand
    b.stain     = 0.6
    b.colTundra = Vec3f(0.22, 0.22, 0.21)
    l.airDensity, l.haze = 0, 0
    return r
end

--- A stripped metal core: bright bare metal with rusty flats, cratered,
--- glinting in the light.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Iron] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Cratered
    b.seaLevel  = range(rng, 0.1, 0.3)
    b.landScale = range(rng, 1.0, 1.8)
    b.mountains = range(rng, 0.8, 1.4)
    b.craters   = range(rng, 0.3, 0.6)
    b.relief    = 0.05
    b.colSand   = vary(rng, Vec3f(0.095, 0.092, 0.088), 0.05)
    b.colRock   = vary(rng, Vec3f(0.040, 0.038, 0.037), 0.05)
    b.colForest = vary(rng, Vec3f(0.10, 0.040, 0.016), 0.10)
    b.colGrass  = b.colSand
    b.stain     = 0.6
    b.colTundra = Vec3f(0.22, 0.22, 0.23)
    l.airDensity, l.haze = 0, 0
    return r
end

--- Frozen through: a sea of cracked pack ice, grey rock, wide caps, thin
--- cold air.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Icy] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.seaLevel  = range(rng, 0.05, 0.25)
    b.landScale = range(rng, 0.9, 1.8)
    b.mountains = range(rng, 0.7, 1.3)
    b.moisture  = -0.6
    b.iceCap    = range(rng, 0.65, 0.80)
    b.frozen    = 1
    b.craters   = range(rng, 0.0, 0.2)
    -- Ice under the same star as the rest: kept a little darker than real
    -- snow so the whole face does not clip to white
    b.colDeep    = vary(rng, Vec3f(0.17, 0.23, 0.29), 0.08)
    b.colShallow = vary(rng, Vec3f(0.28, 0.33, 0.37), 0.08)
    b.colSand    = vary(rng, Vec3f(0.12, 0.12, 0.13), 0.10)
    b.colRock    = vary(rng, Vec3f(0.08, 0.08, 0.085), 0.10)
    b.colTundra  = vary(rng, Vec3f(0.22, 0.24, 0.26), 0.08)
    b.colSnow    = Vec3f(0.46, 0.49, 0.52)
    withClouds(r, rng, range(rng, 0.2, 0.4))
    l.atmoTint   = Vec3f(0.9, 1.0, 1.1)
    l.airDensity = range(rng, 0.4, 0.7)
    l.haze       = range(rng, 0.4, 0.8)
    return r
end

--- Close to its star: a black crust split by channels of molten rock that
--- glow by day and night, under a smoky sky.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Lava] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Lava
    b.landScale = range(rng, 0.8, 1.4)
    b.melt      = range(rng, 0.4, 0.9)
    b.relief    = 0.04
    b.colForest  = vary(rng, Vec3f(0.018, 0.015, 0.014), 0.10)
    b.colRock    = vary(rng, Vec3f(0.045, 0.038, 0.034), 0.10)
    b.colShallow = vary(rng, Vec3f(0.12, 0.06, 0.04), 0.10)
    withClouds(r, rng, range(rng, 0.15, 0.35))
    l.glowColor    = Vec3f(1.0, 0.32, 0.06)
    l.glow         = 6
    l.nightOnly    = 0
    l.cloudTint    = Vec3f(0.07, 0.065, 0.06)
    l.cloudOpacity = 0.5
    l.atmoTint     = Vec3f(1.5, 0.8, 0.5)
    l.airDensity   = range(rng, 0.25, 0.45)
    l.haze         = range(rng, 0.4, 0.8)
    return r
end

--- Smothered (Venus): a sulphur cloud deck hides the ground altogether.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Toxic] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Arid
    -- What shows through the thin parts of the deck is a lower, darker
    -- layer of cloud, not ground: smooth, and of the deck's own colour
    b.relief     = 0
    b.colSand    = Vec3f(0.13, 0.090, 0.034)
    b.colRock    = Vec3f(0.10, 0.068, 0.026)
    b.colForest  = Vec3f(0.08, 0.052, 0.020)
    b.colShallow = Vec3f(0.09, 0.060, 0.022)
    withClouds(r, rng, range(rng, 1.5, 1.9))
    l.cloudTint    = vary(rng, Vec3f(0.24, 0.180, 0.075), 0.08)
    l.cloudOpacity = 0.85
    l.cloudSpeed   = range(rng, 3.0e-4, 5.0e-4)
    l.atmoTint     = Vec3f(1.3, 1.0, 0.5)
    l.airDensity   = range(rng, 0.7, 1.0)
    l.haze         = range(rng, 0.7, 1.1)
    return r
end

--- Titan: dark methane lakes in orange-brown dunes under a thick orange haze.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Methane] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.seaLevel  = range(rng, -0.12, 0.04)
    b.landScale = range(rng, 1.2, 2.0)
    b.mountains = range(rng, 0.4, 0.9)
    b.moisture  = range(rng, -0.3, 0.1)
    b.iceCap    = range(rng, 0.88, 0.96)
    b.colDeep    = Vec3f(0.018, 0.015, 0.012)
    b.colShallow = Vec3f(0.035, 0.028, 0.020)
    b.colSand    = vary(rng, Vec3f(0.20, 0.12, 0.06), 0.10)
    b.colGrass   = vary(rng, Vec3f(0.13, 0.08, 0.04), 0.10)
    b.colForest  = vary(rng, Vec3f(0.09, 0.06, 0.03), 0.10)
    b.colRock    = vary(rng, Vec3f(0.16, 0.11, 0.07), 0.10)
    b.colTundra  = vary(rng, Vec3f(0.22, 0.16, 0.10), 0.10)
    b.colSnow    = Vec3f(0.45, 0.40, 0.34)
    withClouds(r, rng, range(rng, 0.9, 1.3))
    l.cloudTint    = Vec3f(0.21, 0.110, 0.036)
    l.cloudOpacity = range(rng, 0.55, 0.75)
    l.atmoTint     = Vec3f(2.0, 1.0, 0.35)
    l.airDensity   = range(rng, 0.8, 1.1)
    l.haze         = range(rng, 0.8, 1.2)
    return r
end

--- Tidally locked: a scorched desert face to its star, ice on the far
--- side, a temperate ring of land and sea between (drawn by the material
--- from where the star stands).
---@param rng RNG
---@return PlanetRecipe
byType[PT.Eyeball] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.seaLevel  = range(rng, -0.05, 0.10)
    b.landScale = range(rng, 0.9, 1.6)
    b.mountains = range(rng, 0.6, 1.2)
    b.moisture  = range(rng, 0.0, 0.3)
    b.colGrass  = vary(rng, b.colGrass, 0.15)
    b.colForest = vary(rng, b.colForest, 0.15)
    withClouds(r, rng, range(rng, 0.35, 0.6))
    l.eyeball    = 1
    l.eyeHot     = vary(rng, Vec3f(0.19, 0.105, 0.048), 0.10)
    l.atmoTint   = Vec3f(1.1, 1.0, 0.9)
    l.airDensity = range(rng, 0.9, 1.3)
    return r
end

--- A storm at a random longitude between two latitudes, in either hemisphere.
---@param rng RNG
---@param latMin number sine of the latitude
---@param latMax number
---@param radius number across the bands (a fraction of the planet's radius)
---@return Vec3f
local function storm(rng, latMin, latMax, radius)
    local y = range(rng, latMin, latMax) * (rng:getUniform() < 0.5 and -1 or 1)
    local a = range(rng, 0, 2 * math.pi)
    local c = math.sqrt(1 - y * y)
    return Vec3f(c * math.cos(a) * radius, y * radius, c * math.sin(a) * radius)
end

--- What the giants share: bands on jet streams, storms, no ground, no sea.
---@param rng RNG
---@param bands number
---@param turbulence number
---@param storms Vec3f[] up to three
---@return PlanetRecipe
local function giant(rng, bands, turbulence, storms)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Giant
    b.relief = 0
    b.bands, b.turbulence = bands, turbulence
    b.storm1, b.storm2, b.storm3 = storms[1] or b.storm1, storms[2] or b.storm2, storms[3] or b.storm3
    l.storm1, l.storm2, l.storm3 = b.storm1, b.storm2, b.storm3
    l.glow       = 0
    l.jets       = bands * 0.5
    l.jetSpeed   = range(rng, 3e-4, 5e-4)
    l.stormSpeed = range(rng, 0.004, 0.007)
    l.cloudSpeed = range(rng, 2e-4, 4e-4)
    l.airDensity, l.haze = 0.25, 0.4
    return r
end

--- The band colours of a gas giant: Jupiter's creams and browns, Saturn's
--- pale golds, or a rust-dark one. Cream, tan, brown, white, storm, pole.
---@type Vec3f[][]
local gasPalettes = {
    { Vec3f(0.29, 0.23, 0.16), Vec3f(0.21, 0.13, 0.075), Vec3f(0.12, 0.062, 0.034), Vec3f(0.33, 0.30, 0.25),
      Vec3f(0.24, 0.080, 0.036), Vec3f(0.14, 0.12, 0.105) },
    { Vec3f(0.31, 0.25, 0.15), Vec3f(0.26, 0.195, 0.11), Vec3f(0.20, 0.14, 0.075), Vec3f(0.34, 0.30, 0.21),
      Vec3f(0.30, 0.24, 0.16), Vec3f(0.17, 0.15, 0.11) },
    { Vec3f(0.23, 0.125, 0.065), Vec3f(0.16, 0.070, 0.035), Vec3f(0.075, 0.035, 0.024), Vec3f(0.29, 0.20, 0.13),
      Vec3f(0.28, 0.18, 0.11), Vec3f(0.10, 0.07, 0.055) },
}

---@param rng RNG
---@param b PlanetBakeParams
---@param p Vec3f[] cream, tan, brown, white, storm, pole
---@param amount number
local function bandColors(rng, b, p, amount)
    b.colSand    = vary(rng, p[1], amount)
    b.colRock    = vary(rng, p[2], amount)
    b.colForest  = vary(rng, p[3], amount)
    b.colGrass   = vary(rng, p[4], amount)
    b.colShallow = vary(rng, p[5], amount)
    b.colTundra  = vary(rng, p[6], amount)
end

--- A gas giant: many bands, their edges rolled into eddies, one great storm
--- and up to two small ones.
---@param rng RNG
---@return PlanetRecipe
byType[PT.GasGiant] = function(rng)
    local storms = { storm(rng, 0.25, 0.42, range(rng, 0.11, 0.17)) }
    if rng:getUniform() < 0.7 then storms[2] = storm(rng, 0.45, 0.65, range(rng, 0.04, 0.07)) end
    if rng:getUniform() < 0.5 then storms[3] = storm(rng, 0.10, 0.65, range(rng, 0.03, 0.05)) end
    local r = giant(rng, range(rng, 6, 9), range(rng, 0.8, 1.4), storms)
    bandColors(rng, r.bake, gasPalettes[rng:getInt(1, #gasPalettes)], 0.08)
    r.look.atmoTint = Vec3f(1.6, 1.2, 0.8)
    return r
end

--- An ice giant: a few faint bands of blue, smooth, sometimes a dark spot.
---@param rng RNG
---@return PlanetRecipe
byType[PT.IceGiant] = function(rng)
    local storms = {}
    if rng:getUniform() < 0.6 then storms[1] = storm(rng, 0.25, 0.5, range(rng, 0.08, 0.13)) end
    local r = giant(rng, range(rng, 3, 5), range(rng, 0.3, 0.6), storms)
    -- From Neptune's deep blue to the pale cyan of Uranus
    local pale = rng:getUniform()
    ---@param deep Vec3f
    ---@param light Vec3f
    ---@return Vec3f
    local function between(deep, light)
        return Vec3f(deep.x + (light.x - deep.x) * pale, deep.y + (light.y - deep.y) * pale,
                     deep.z + (light.z - deep.z) * pale)
    end
    bandColors(rng, r.bake, {
        between(Vec3f(0.060, 0.135, 0.260), Vec3f(0.155, 0.265, 0.290)),
        between(Vec3f(0.045, 0.110, 0.235), Vec3f(0.140, 0.250, 0.280)),
        between(Vec3f(0.032, 0.080, 0.190), Vec3f(0.120, 0.225, 0.260)),
        between(Vec3f(0.130, 0.210, 0.300), Vec3f(0.190, 0.290, 0.305)),
        between(Vec3f(0.018, 0.045, 0.110), Vec3f(0.085, 0.170, 0.210)),
        between(Vec3f(0.050, 0.110, 0.200), Vec3f(0.180, 0.270, 0.280)),
    }, 0.05)
    return r
end

--- A giant hugging its star: bands of dark soot by day, its night side
--- aglow with its own heat.
---@param rng RNG
---@return PlanetRecipe
byType[PT.HotJupiter] = function(rng)
    local r = giant(rng, range(rng, 4, 6), range(rng, 1.2, 1.8), { storm(rng, 0.2, 0.4, range(rng, 0.08, 0.14)) })
    local b, l = r.bake, r.look
    bandColors(rng, b, {
        Vec3f(0.075, 0.038, 0.026), Vec3f(0.045, 0.024, 0.020), Vec3f(0.022, 0.014, 0.014),
        Vec3f(0.120, 0.060, 0.034), Vec3f(0.110, 0.045, 0.024), Vec3f(0.030, 0.018, 0.017),
    }, 0.10)
    b.melt       = 0.8
    l.glowColor  = Vec3f(1.0, 0.22, 0.05)
    l.glow       = range(rng, 0.8, 1.2)
    l.atmoTint   = Vec3f(2.0, 0.9, 0.5)
    l.jetSpeed   = l.jetSpeed * 1.8
    return r
end

--- A super-puff: swollen and light, pale soft bands under a deep haze.
---@param rng RNG
---@return PlanetRecipe
byType[PT.SuperPuff] = function(rng)
    local r = giant(rng, range(rng, 2.5, 4), range(rng, 0.3, 0.6), {})
    -- One pale tint, the bands only a little off it
    local tints = { Vec3f(0.27, 0.20, 0.20), Vec3f(0.22, 0.205, 0.27), Vec3f(0.26, 0.235, 0.18), Vec3f(0.19, 0.245, 0.23) }
    local t = tints[rng:getInt(1, #tints)]
    ---@param k number
    ---@return Vec3f
    local function shade(k) return Vec3f(t.x * k, t.y * k, t.z * k) end
    bandColors(rng, r.bake, { shade(1.05), shade(0.92), shade(0.80), shade(1.15), shade(0.9), shade(0.85) }, 0.04)
    r.look.airDensity = range(rng, 0.5, 0.8)
    r.look.haze       = range(rng, 0.8, 1.2)
    return r
end

--- The recipe of a planet type, drawn from `rng`, or nil if the type has
--- none yet.
---@param planetType string|nil an Enums.Gen.PlanetTypes value
---@param rng RNG
---@return PlanetRecipe|nil
function PlanetRecipes.make(planetType, rng)
    local fn = planetType and byType[planetType]
    return fn and fn(rng) or nil
end

--- Carbon-rich: graphite plains tarnished brown, seas of tar, and seams of
--- diamond that glint as the star moves, under a sooty sky.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Carbon] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Carbon
    b.seaLevel  = range(rng, -0.14, -0.02)
    b.landScale = range(rng, 0.8, 1.3)
    b.mountains = range(rng, 0.7, 1.2)
    b.relief    = 0.045
    b.colSand   = vary(rng, Vec3f(0.050, 0.046, 0.043), 0.08)
    b.colRock   = vary(rng, Vec3f(0.016, 0.016, 0.019), 0.08)
    b.colForest = vary(rng, Vec3f(0.080, 0.054, 0.034), 0.12)
    b.colDeep   = Vec3f(0.005, 0.0045, 0.004)
    b.colTundra = Vec3f(0.34, 0.36, 0.39)
    l.atmoTint   = Vec3f(1.5, 1.1, 0.75)
    l.airDensity = range(rng, 0.04, 0.08)
    l.haze       = range(rng, 0.08, 0.16)
    return r
end

--- One ocean and no shore, blooms of plankton in it, under a deep pale sky
--- of hydrogen and soft veils of cloud.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Hycean] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.seaLevel  = 2 -- above any land there could be
    b.mountains = 0
    b.stain     = range(rng, 0.7, 1.0)
    b.colDeep    = vary(rng, Vec3f(0.020, 0.085, 0.150), 0.12)
    b.colShallow = vary(rng, Vec3f(0.045, 0.170, 0.210), 0.12)
    b.colGrass   = vary(rng, Vec3f(0.035, 0.140, 0.105), 0.15)
    withClouds(r, rng, range(rng, 0.7, 0.95))
    b.cloudSoft    = 1
    l.cloudTint    = Vec3f(0.66, 0.80, 0.90)
    l.cloudOpacity = range(rng, 0.7, 0.85)
    l.atmoTint     = Vec3f(0.70, 0.95, 1.25)
    l.airDensity   = range(rng, 1.0, 1.3)
    l.atmoScale    = 1.16
    l.haze         = range(rng, 0.9, 1.3)
    return r
end

--- Struck, and still open: a crust broken into plates round a wound where
--- the mantle glows, its cracks running out from there.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Shattered] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Shattered
    b.landScale = range(rng, 0.9, 1.3)
    b.mountains = range(rng, 0.8, 1.2)
    b.relief    = 0.035
    b.storm1    = storm(rng, 0.0, 0.5, range(rng, 0.22, 0.42))
    b.colSand   = vary(rng, Vec3f(0.100, 0.085, 0.074), 0.10)
    b.colRock   = vary(rng, Vec3f(0.036, 0.032, 0.031), 0.10)
    b.colForest = Vec3f(0.014, 0.011, 0.010)
    l.glowColor  = Vec3f(1.0, 0.30, 0.05)
    l.glow       = 2.5
    l.nightOnly  = 0
    l.atmoTint   = Vec3f(1.5, 0.9, 0.6)
    l.airDensity = range(rng, 0.08, 0.16)
    l.haze       = range(rng, 0.2, 0.4)
    return r
end

--- The two hues of a crystal world's fields.
---@type Vec3f[][]
local crystalPalettes = {
    { Vec3f(0.050, 0.140, 0.210), Vec3f(0.165, 0.080, 0.250) }, -- blue and violet
    { Vec3f(0.045, 0.170, 0.150), Vec3f(0.060, 0.090, 0.230) }, -- green and blue
    { Vec3f(0.220, 0.110, 0.060), Vec3f(0.210, 0.075, 0.150) }, -- amber and rose
}

--- Dark rock broken through by fields of crystal, every facet its own
--- mirror: they flash one after another as it turns.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Crystal] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Crystal
    b.stain     = range(rng, 0.4, 0.8)
    b.mountains = range(rng, 0.7, 1.2)
    b.relief    = 0.035
    local palette = crystalPalettes[rng:getInt(1, #crystalPalettes)]
    b.colGrass  = vary(rng, palette[1], 0.12)
    b.colForest = vary(rng, palette[2], 0.12)
    b.colSnow   = Vec3f(0.32, 0.35, 0.37)
    b.colSand   = vary(rng, Vec3f(0.056, 0.050, 0.060), 0.08)
    b.colRock   = vary(rng, Vec3f(0.020, 0.018, 0.025), 0.08)
    l.atmoTint   = Vec3f(0.9, 0.8, 1.1)
    l.airDensity = range(rng, 0.15, 0.3)
    l.haze       = range(rng, 0.1, 0.3)
    return r
end

--- One organism over all the land and into the shallows: green and red
--- growth, pale veins that light up after dark.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Living] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Living
    b.seaLevel  = range(rng, -0.08, 0.06)
    b.landScale = range(rng, 0.9, 1.5)
    b.mountains = range(rng, 0.4, 0.8)
    b.colGrass   = vary(rng, Vec3f(0.050, 0.072, 0.022), 0.20)
    b.colForest  = vary(rng, Vec3f(0.014, 0.036, 0.020), 0.20)
    b.colSand    = vary(rng, Vec3f(0.115, 0.034, 0.042), 0.20)
    b.colRock    = vary(rng, Vec3f(0.150, 0.135, 0.070), 0.12)
    b.colShallow = vary(rng, Vec3f(0.012, 0.085, 0.076), 0.15)
    b.colDeep    = vary(rng, Vec3f(0.005, 0.020, 0.036), 0.15)
    withClouds(r, rng, range(rng, 0.35, 0.6))
    l.glowColor  = vary(rng, Vec3f(0.10, 0.62, 0.40), 0.35)
    l.glow       = 0.9
    l.airDensity = range(rng, 0.9, 1.3)
    l.haze       = range(rng, 0.8, 1.3)
    return r
end

--- An ecumenopolis: city from pole to pole round dead seas, in smog; by
--- night some districts are lit and the others long dark.
---@param rng RNG
---@return PlanetRecipe
byType[PT.Ecumenopolis] = function(rng)
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.City
    b.seaLevel  = range(rng, -0.22, -0.12)
    b.cities    = range(rng, 0.45, 0.75)
    b.relief    = 0.03
    b.colSand   = vary(rng, Vec3f(0.115, 0.107, 0.096), 0.08)
    b.colRock   = vary(rng, Vec3f(0.036, 0.037, 0.041), 0.08)
    b.colForest = vary(rng, Vec3f(0.095, 0.066, 0.046), 0.10)
    b.colTundra = Vec3f(0.030, 0.030, 0.032)
    b.colDeep   = Vec3f(0.012, 0.018, 0.020)
    withClouds(r, rng, range(rng, 0.2, 0.45))
    l.cloudTint  = Vec3f(0.42, 0.38, 0.34)
    l.glowColor  = Vec3f(1.0, 0.66, 0.34)
    l.glow       = 1.4
    l.atmoTint   = Vec3f(1.3, 1.1, 0.8)
    l.airDensity = range(rng, 0.5, 0.8)
    l.haze       = range(rng, 1.0, 1.6)
    return r
end

--- How a mineral colours the moon that holds it.
---@class (exact) MoonPalette
---@field high Vec3f the highlands
---@field patch Vec3f patches of them
---@field basin Vec3f the dark basins
---@field stain Vec3f the mineral itself
---@field crack Vec3f|nil an icy moon's cracks (nil: rock)

--- By the name of the ore (ores.toml, [composition.moon_icy] and
--- [composition.moon_rocky]). They differ in brightness and pattern as well
--- as hue, so they can be told apart without telling the hues.
---@type table<string, MoonPalette>
local moonPalettes = {
    -- Titanium: the Moon's own colours, stronger: steel-blue seas, warm highlands
    ["Titanite"] = {
        high = Vec3f(0.118, 0.103, 0.088), patch = Vec3f(0.140, 0.098, 0.066),
        basin = Vec3f(0.033, 0.043, 0.062), stain = Vec3f(0.050, 0.070, 0.102),
    },
    -- Rare earths: rose and violet over grey
    ["Neodymite"] = {
        high = Vec3f(0.112, 0.098, 0.106), patch = Vec3f(0.140, 0.096, 0.086),
        basin = Vec3f(0.050, 0.036, 0.058), stain = Vec3f(0.124, 0.068, 0.118),
    },
    -- Deep-frozen ices: bright, teal in the hollows, dark cracks
    ["Cryonite"] = {
        high = Vec3f(0.165, 0.190, 0.198), patch = Vec3f(0.205, 0.215, 0.215),
        basin = Vec3f(0.070, 0.120, 0.135), stain = Vec3f(0.085, 0.155, 0.160), crack = Vec3f(0.035, 0.070, 0.085),
    },
    -- Tarnished silver: pale ice, sooty hollows, bright metal seams
    ["Mournsilver"] = {
        high = Vec3f(0.150, 0.152, 0.164), patch = Vec3f(0.108, 0.106, 0.120),
        basin = Vec3f(0.044, 0.042, 0.054), stain = Vec3f(0.215, 0.215, 0.230), crack = Vec3f(0.026, 0.024, 0.034),
    },
    -- Dust that has soaked up the star's wind for ages: gold over pale ice
    ["Helium-3"] = {
        high = Vec3f(0.180, 0.172, 0.150), patch = Vec3f(0.165, 0.168, 0.170),
        basin = Vec3f(0.110, 0.084, 0.050), stain = Vec3f(0.190, 0.142, 0.068), crack = Vec3f(0.085, 0.058, 0.036),
    },
}

--- The recipe of a moon, coloured by the mineral it holds: airless, cratered,
--- dark basins stained with the mineral; an icy one smoother and cracked.
---@param mineral string|nil the ore's name; one without colours of its own: plain grey rock
---@param rng RNG
---@return PlanetRecipe
function PlanetRecipes.moon(mineral, rng)
    local palette = mineral and moonPalettes[mineral]
    if not palette then return byType[PT.Barren](rng) end
    local r = base()
    local b, l = r.bake, r.look
    b.archetype = PlanetRecipes.Archetype.Cratered
    b.seaLevel  = range(rng, -0.05, 0.12)
    b.landScale = range(rng, 0.8, 1.5)
    b.mountains = range(rng, 0.6, 1.2)
    b.craters   = range(rng, 0.55, 0.9)
    b.relief    = 0.12
    b.stain     = range(rng, 0.6, 0.85)
    b.colSand   = vary(rng, palette.high, 0.06)
    b.colGrass  = vary(rng, palette.patch, 0.06)
    b.colRock   = vary(rng, palette.basin, 0.08)
    b.colForest = vary(rng, palette.stain, 0.08)
    b.colTundra = Vec3f(0.22, 0.22, 0.215)
    if palette.crack then
        -- Ice flows: fewer craters last, and it cracks
        b.frozen     = 1
        b.craters    = range(rng, 0.2, 0.45)
        b.mountains  = range(rng, 0.3, 0.7)
        b.colShallow = palette.crack
        b.colTundra  = Vec3f(0.29, 0.30, 0.31)
    end
    l.airDensity, l.haze = 0, 0
    return r
end

--- Whether a mineral has colours of its own for the moons that hold it.
---@param mineral string
---@return boolean
function PlanetRecipes.hasMoon(mineral)
    return moonPalettes[mineral] ~= nil
end

--- Whether a planet type has a recipe.
---@param planetType string|nil
---@return boolean
function PlanetRecipes.has(planetType)
    return planetType ~= nil and byType[planetType] ~= nil
end

--- The types with a recipe.
---@return string[]
function PlanetRecipes.types()
    local list = {}
    for t in pairs(byType) do list[#list + 1] = t end
    table.sort(list)
    return list
end

return PlanetRecipes
