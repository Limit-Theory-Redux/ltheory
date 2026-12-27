--- Parameters of the celestial body materials (`PlanetSurface`, `PlanetAtmosphere`,
--- `PlanetRing`, `Star`, `StarCorona`, `BlackHole`), written once into their `MaterialParams`.
--- The values used to come from the entity's gen component and rigid body
--- through per-instance shader variables every frame.
local PlanetMaterials = {}

local Cache     = require("Render.Cache")
local Pipelines = require("Render.Pipelines")
local CloudNoise = require("Shared.Rendering.CloudNoise")
local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")

-- A ring's seed as the float its shaders read the bits of (`floatBitsToUint`). The seed may be a 64-bit integer
-- cdata (`RNG:get64`): converted to a Lua number first, never stored into a float field as it is. LuaJIT's ARM64
-- JIT miscompiled that store (the 64-bit value took over a register still in use and crashed the trace), and
-- the planet and its ring must turn the same seed into the same float.
local function ringSeedFloat(seed)
    return tonumber(seed)
end

-- Texels a settlement's record takes (include/city_lights), and the records of a world without any.
local RECORD_TEXELS = 5
local noSettlements, noLights, noClimate, noClouds, noDepth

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

---A target of one texel without clouds (include/cloud_screen: `kOpenSky` and 1), a world's until its clouds are
---marched.
---@return Tex2D
local function emptyClouds()
    if not noClouds then
        noClouds = Tex2D.Create(1, 1, TexFormat.RGBA16F)
        noClouds:clear(0, 0, 0, 3)
    end
    return noClouds
end

---A depth of one texel with nothing at the far plane, an air's until the scene's is given.
---@return Tex2D
local function emptyDepth()
    if not noDepth then
        noDepth = Tex2D.Create(1, 1, TexFormat.R32F)
        noDepth:clear(0, 0, 0, 0)
    end
    return noDepth
end
PlanetMaterials.emptyClouds = emptyClouds

---A light atlas with no light (include/city_lights), made once.
local function emptyLights()
    if not noLights then
        local ffi = require("ffi")
        noLights = Tex2D.Create(1, 1, TexFormat.RGBA8)
        noLights:setDataBytes(Bytes.FromData(ffi.new("uint8_t[4]"), 4), PixelFormat.RGBA, DataFormat.U8)
    end
    return noLights
end

-- How many settlements, and how many highways, share a cap (include/city_lights's `kCityGroup`).
local CITY_GROUP = 8

---The cap round `points` (each a unit direction and how far its light reaches, radians): its middle, and how far from
---it their light reaches; everywhere, once they lie a quarter of the world apart.
---@param points number[][]
---@return number x, number y, number z, number reach
local function capOf(points)
    local x, y, z = 0, 0, 0
    for _, p in ipairs(points) do x, y, z = x + p[1], y + p[2], z + p[3] end
    local size = math.sqrt(x * x + y * y + z * z)
    if size < 1e-6 then return 0, 0, 0, 4 end
    x, y, z = x / size, y / size, z / size
    local reach = 0
    for _, p in ipairs(points) do
        local off = math.sqrt((p[1] - x) ^ 2 + (p[2] - y) ^ 2 + (p[3] - z) ^ 2)
        if off > 1.4 then return x, y, z, 4 end
        reach = math.max(reach, 1.02 * off + p[4])
    end
    return x, y, z, reach
end

---A texture of settlements' records (`Settlements.plan`), a row each, then the highways' between them
---(`Settlements.roads`), at least one row (all zero).
---@param records SettlementRecord[]
---@param roads SettlementRoad[]
---@return Tex2D
local function settlementsTexture(records, roads)
    -- (Neighbours' highways in one cap: by the settlements they join.)
    local order = {}
    for i = 1, #roads do order[i] = i end
    table.sort(order, function(a, b)
        local ra, rb = roads[a], roads[b]
        if ra.a ~= rb.a then return ra.a < rb.a end
        return a < b
    end)
    local first = #records + #roads
    local caps = math.ceil(#records / CITY_GROUP) + math.ceil(#roads / CITY_GROUP)
    local tex = Tex2D.Create(RECORD_TEXELS, math.max(1, first + caps), TexFormat.RGBA32F)
    for x = 0, RECORD_TEXELS - 1 do tex:setTexel(x, 0, 0, 0, 0, 0) end
    for i, r in ipairs(records) do
        tex:setTexel(0, i - 1, r.x, r.y, r.z, r.radius)
        tex:setTexel(1, i - 1, r.decay, r.brightness, r.kind, r.white)
        tex:setTexel(2, i - 1, r.heading, r.culture, r.map and 1 or 0, r.extent or 0)
        tex:setTexel(3, i - 1, r.tileU or 0, r.tileV or 0, r.tileSize or 0, r.lodMax or 0)
        tex:setTexel(4, i - 1, r.texel or 0, r.radianceScale or 0, 0, 0)
    end
    for i, k in ipairs(order) do
        local r = roads[k]
        local y = #records + i - 1
        tex:setTexel(0, y, r.ax, r.ay, r.az, r.width)
        tex:setTexel(1, y, r.bx, r.by, r.bz, r.brightness)
        tex:setTexel(2, y, r.armA, r.armB, r.sea and 1 or 0, #records + k - 1)
        tex:setTexel(3, y, 0, 0, 0, 0)
        tex:setTexel(4, y, 0, 0, 0, 0)
    end
    local y = first
    for from = 1, #records, CITY_GROUP do
        local points = {}
        for i = from, math.min(from + CITY_GROUP - 1, #records) do
            local r = records[i]
            points[#points + 1] = { r.x, r.y, r.z, math.max(5 * r.radius, 1.42 * (r.extent or 0)) }
        end
        tex:setTexel(0, y, capOf(points))
        y = y + 1
    end
    for from = 1, #roads, CITY_GROUP do
        local points = {}
        for i = from, math.min(from + CITY_GROUP - 1, #roads) do
            local r = roads[order[i]]
            points[#points + 1] = { r.ax, r.ay, r.az, 70 * r.width }
            points[#points + 1] = { r.bx, r.by, r.bz, 70 * r.width }
        end
        tex:setTexel(0, y, capOf(points))
        y = y + 1
    end
    return tex
end

-- The sky's light on a world's ground by its star's height (gen/planet_sky_light): its texels, the sines of the
-- star's elevation its material keeps it at (`skyLight0` to `skyLight4`, include/planet_material), and the airs
-- whose light is made or on its way (by their look's sky, haze, thickness and height, and the land under them):
-- { key, ticket, knots, waiting: materials to give it to once it comes }.
local SKY_LIGHT_TEXELS = 64
local SKY_LIGHT_MU = { 0, 0.05, 0.15, 0.4, 1 }
local skyLights = {}
local skyLightsPending = {}
local skyLightsSubscribed = false

---Writes an air's sky light (`knots`, five { r, g, b, mu }) into a planet's material.
local function giveSkyLight(matPlanet, knots)
    local p = matPlanet:params()
    for i, k in ipairs(knots) do
        local f = p["skyLight" .. (i - 1)]
        f.x, f.y, f.z, f.w = k[1], k[2], k[3], k[4]
    end
    matPlanet:commit()
end

---Once a frame while airs' sky light is on its way: those that have come are given to their materials.
local function pollSkyLights()
    for i = #skyLightsPending, 1, -1 do
        local air = skyLightsPending[i]
        local ticket = air.ticket
        if ticket:ready() then
            if not ticket:failed() then
                local bytes = ticket:data()
                local texels = {}
                bytes:rewind()
                for t = 1, SKY_LIGHT_TEXELS do
                    texels[t] = { bytes:readF32(), bytes:readF32(), bytes:readF32() }
                    bytes:readF32()
                end
                air.knots = {}
                for k, mu in ipairs(SKY_LIGHT_MU) do
                    local x = mu * (SKY_LIGHT_TEXELS - 1) + 1
                    local t0 = math.min(math.floor(x), SKY_LIGHT_TEXELS - 1)
                    local f, a, b = x - t0, texels[t0], texels[t0 + 1]
                    air.knots[k] = { a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f, mu }
                end
                for matPlanet in pairs(air.waiting) do giveSkyLight(matPlanet, air.knots) end
            else
                -- Forgotten, so the next world with this air makes it again.
                skyLights[air.key] = nil
                Log.Warn("PlanetMaterials: a world's sky light could not be read; its ground keeps the estimate")
            end
            ticket:release()
            air.ticket, air.tex, air.waiting = nil, nil, nil
            table.remove(skyLightsPending, i)
        end
    end
end

-- The air's material drawn with each planet's surface material.
local airOf = setmetatable({}, { __mode = "k" })
-- And the size its weather was last given: { its radius, its relief } (metres).
local sizeOf = setmetatable({}, { __mode = "k" })

-- How fast the weather's two layers turn (radians a second): about 22 and 13 m/s at most on an Earth. Each turns
-- as a whole, so its clouds keep their shapes however long it has.
local WEATHER_TURNS = { 3.5e-6, 2.0e-6 }

---How often a look's world has rain, dust storms and mist, against the usual: a world of the usual without them set.
---No rain on a lava world: its seas are molten rock.
---@return Vec3f
local function weatherOften(look)
    return Vec3f((look.lava or 0) > 0 and 0 or look.rainy or 1, look.dusty or 0, look.misty or 1)
end

---Gives a planet's material the light its sky casts on its level ground, by its star's height (gen/planet_sky_light):
---made once for each air over each land, at the land's mean height (its material's `surface`), and read back a few
---frames later, so a material made in the meantime waits for it (its shader estimates it until then:
---include/planet_material's `planetSkyShare`).
---None for a world without air.
---@param matPlanet Material a `PlanetSurface` instance
---@param look PlanetLookValues
local function skyLight(matPlanet, look)
    local sky, air, haze, top = look.sky or Vec3f(1, 1, 1), look.air or 0, look.haze or 0, look.atmoScale or 1.1
    if air <= 0 then return end
    -- Only a world with ground stands above its sea's level: bands and decks are drawn on their sphere.
    local surface = matPlanet.textures.surface
    local relief = surface and look.style == 0 and PlanetHeight.terrainScale(look) or 0
    local key = string.format("%.5g %.5g %.5g %.5g %.5g %.5g %.5g %.9g", sky.x, sky.y, sky.z, air, haze, top, relief,
        relief > 0 and look.seed or 0)
    local made = skyLights[key]
    if made then
        if made.knots then
            giveSkyLight(matPlanet, made.knots)
        elseif made.waiting then
            made.waiting[matPlanet] = true
        end
        return
    end
    local tex = Tex2D.Create(SKY_LIGHT_TEXELS, 1, TexFormat.RGBA32F)
    local shader = Cache.Shader('fullscreen_ndc', 'gen/planet_sky_light')
    local desc = RenderPassDesc.Create("Planet.skyLight")
    desc:color(0, tex:view(), LoadOp.Clear, 0, 0, 0, 0)
    local ground = surface or emptyClimate()
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setInput(0, ground:view(), Samplers.LinearMipClamp)
    local p = pass:alloc(shader:blockType('Params'))
    p.sky.x, p.sky.y, p.sky.z = sky.x, sky.y, sky.z
    p.haze, p.air, p.atmoScale, p.width = haze, air, top, SKY_LIGHT_TEXELS
    p.relief, p.ocean = relief, look.ocean or 0
    pass:drawFullscreen()
    pass:clearInput(0)
    pass:finish()
    made = {
        key = key, tex = tex, ticket = Renderer:readAsync(tex:view(), 0, 0, SKY_LIGHT_TEXELS, 1, TexFormat.RGBA32F),
        waiting = setmetatable({ [matPlanet] = true }, { __mode = "k" }),
    }
    skyLights[key] = made
    skyLightsPending[#skyLightsPending + 1] = made
    if not skyLightsSubscribed then
        EventBus:subscribe(Event.PreRender, PlanetMaterials, pollSkyLights)
        skyLightsSubscribed = true
    end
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
    p.beds, p.pebbles = look.beds or 0, look.pebbles or 0
    p.cloudDepth = require("Modules.CelestialObjects.PlanetLook").cloudDepth(look)
    p.atmoScale = look.atmoScale
    p.plants, p.dryColor = look.plants or 0, look.dry or look.high
    local often = weatherOften(look)
    p.weatherOften = often
    p.weatherTurn = Vec4f(1, 0, 1, 0)
    matPlanet:setTexture("cloudNoise", CloudNoise.volume(), nil, false)
    skyLight(matPlanet, look)
    p.drained = select(2, require("Modules.CelestialObjects.PlanetChannelMap").of(look))
    if not matPlanet.textures.climate then
        matPlanet:setTexture("climate", emptyClimate())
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
        a.clouds, a.ocean = look.clouds, require("Modules.CelestialObjects.PlanetLook").water(look)
        a.cloudDepth = p.cloudDepth
        a.dustColor = (look.plants or 0) > 0 and look.dry or look.high
        a.weatherOften, a.seed = often, look.seed or 0
        a.weatherTurn = Vec4f(1, 0, 1, 0)
        a.hasClimate, a.season, a.radiusM, a.reliefM = 0, p.season, 0, 0
        -- (Their mips are made already.)
        matAtmo:setTexture("surface", matPlanet.textures.surface, nil, false)
        matAtmo:setTexture("climate", matPlanet.textures.climate, nil, false)
        matAtmo:setTexture("cloudNoise", CloudNoise.volume(), nil, false)
        matAtmo:setTexture("cloudScreen", emptyClouds(), nil, false)
        matAtmo:setTexture("sceneDepth", emptyDepth(), nil, false)
        matAtmo:commit()
        airOf[matPlanet], sizeOf[matPlanet] = matAtmo, nil
    end
end

--- Another size of a planet's surface map (`PlanetSurfaceMaps`), for its ground and its air.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param surface TexCube
function PlanetMaterials.surface(matPlanet, surface)
    for _, mat in ipairs({ matPlanet, airOf[matPlanet] }) do
        mat:setTexture("surface", surface, nil, false)
        mat:commit()
    end
end

--- A planet's climate map (`ClimateMap.cubes`, `PlanetClimate`): its shading's ice, snow, plants and
--- clouds by its climate.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param climate TexCube its temperatures and rain
---@param relief number m of height per unit of its surface map's (`ClimateMap.relief`)
function PlanetMaterials.climate(matPlanet, climate, relief)
    matPlanet:setTexture("climate", climate)
    local p = matPlanet:params()
    p.hasClimate, p.climateRelief = 1, relief
    matPlanet:commit()
    local matAtmo = airOf[matPlanet]
    if matAtmo then
        local a = matAtmo:params()
        matAtmo:setTexture("climate", climate)
        a.hasClimate, a.season = 1, p.season
        matAtmo:commit()
    end
end

--- A terrain world's size and its ground under the eye, for its weather close up (include/planet_weather): without
--- them its sky shows none.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param radiusM number its radius (metres)
---@param reliefM number metres of height per unit of its surface map's
---@param groundM number the height of its ground under the eye (metres over its sea)
function PlanetMaterials.weather(matPlanet, radiusM, reliefM, groundM)
    local matAtmo = airOf[matPlanet]
    local size = sizeOf[matPlanet]
    if not matAtmo then return end
    if size and size[1] == radiusM and size[2] == reliefM and math.abs(size[3] - groundM) < 0.05 then return end
    sizeOf[matPlanet] = { radiusM, reliefM, groundM }
    local a = matAtmo:params()
    a.radiusM, a.reliefM, a.eyeGroundM = radiusM, reliefM, groundM
    matAtmo:commit()
    matPlanet:params().eyeGroundM = groundM
    matPlanet:commit()
end

--- Gives every air the scene's linear depth, by which it tells the sky behind it from what has a place in the
--- world. Not while a pass is open.
---@param depth Tex2D
function PlanetMaterials.sceneDepth(depth)
    for _, matAtmo in pairs(airOf) do
        if matAtmo.textures.sceneDepth ~= depth then
            matAtmo:setTexture("sceneDepth", depth, nil, false)
            matAtmo:commit()
        end
    end
end

--- The marched clouds a planet's sky shows this frame (`PlanetClouds.draw`), none with nil. Not while a pass is open.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param screen Tex2D|nil
function PlanetMaterials.clouds(matPlanet, screen)
    local matAtmo = airOf[matPlanet]
    screen = screen or emptyClouds()
    if not matAtmo or matAtmo.textures.cloudScreen == screen then return end
    matAtmo:setTexture("cloudScreen", screen, nil, false)
    matAtmo:commit()
end

--- Where a world's weather stands at `time`: how far its layers have turned (include/planet_weather). The turns are
--- made here, in doubles, so a clock that has run for years moves the clouds as smoothly as a new one.
---@param matPlanet Material the planet's `PlanetSurface` instance
---@param time number seconds
function PlanetMaterials.weatherTime(matPlanet, time)
    local a, b = time * WEATHER_TURNS[1], time * WEATHER_TURNS[2]
    local turn = Vec4f(math.cos(a), math.sin(a), math.cos(b), math.sin(b))
    matPlanet:params().weatherTurn = turn
    matPlanet:commit()
    local matAtmo = airOf[matPlanet]
    if matAtmo then
        matAtmo:params().weatherTurn = turn
        matAtmo:commit()
    end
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
---@param optics {depth:number, albedo:number}|nil how it takes the light (`RingOptics`): the normal optical depth of
---its densest zones and its particles' albedo; a dense icy ring's 3 and 0.6 without
function PlanetMaterials.planetRing(matPlanet, normal, innerRadius, outerRadius, seed, optics)
    local p = matPlanet:params()
    p.ringNormal.x, p.ringNormal.y, p.ringNormal.z = normal.x, normal.y, normal.z
    p.ringInner = innerRadius
    p.ringOuter = outerRadius
    p.ringSeed = ringSeedFloat(seed)
    p.ringDepth = optics and optics.depth or 3
    p.ringAlbedo = optics and optics.albedo or 0.6
    matPlanet:commit()
end

-- A brown dwarf's brightness at 1500 K, on that scale, and the least one has.
local DWARF_GLOW, DWARF_GLOW_MIN = 0.2, 0.1

--- A star's surface brightness by its temperature (T^4, the Sun's 1), on a log scale so a red dwarf glows
--- dimmer and a blue star brighter without either leaving the picture's range.
---@param look StarLookValues
---@return number
function PlanetMaterials.starGlow(look)
    -- A brown dwarf's clouds glow far more dimly than any star
    if look.style == 1 then
        return Math.Clamp(DWARF_GLOW * ((look.temperature or 1500) / 1500) ^ 1.2, DWARF_GLOW_MIN, 1)
    end
    return Math.Clamp(1 + 0.4 * math.log10((look.temperature or 5772) / 5772), 0.45, 1.25)
end

-- How a star's convection cells follow its look's `granules` (0..1): from CELLS_FINE of them a radian to
-- CELLS_HUGE; how far their gas lies off its temperature, most on a swollen star; none on a star hotter than
-- CONVECTION_ENDS (kelvin, from the first to the second), whose outer layers don't boil.
local CELLS_FINE, CELLS_HUGE = 700, 2.2
local CELL_CONTRAST, CELL_CONTRAST_SWOLLEN = 0.035, 0.075
local CONVECTION_ENDS = { 7500, 10000 }
-- A star's spot groups at `spots` 1, the largest one's size (radians) and how much cooler its umbra is: small and
-- dark on a Sun, wide and mild on a red dwarf (from the first temperature to the second).
local SPOT_GROUPS = 14
local SPOT_KELVIN, SPOT_SIZE, SPOT_COOL = { 3800, 5800 }, { 0.13, 0.045 }, { 0.14, 0.33 }

local function between(range, x) return Math.Clamp((x - range[1]) / (range[2] - range[1]), 0, 1) end
local function lerp(range, f) return range[1] + (range[2] - range[1]) * f end

--- A star's surface, what stands over its limb, and a black hole.
---@param matStar Material|nil a `Star` instance (none for a black hole)
---@param matCorona Material|nil a `StarCorona` instance
---@param matHole Material|nil a `BlackHole` instance
---@param look StarLookValues the star's look (`StarLook.draw`)
---@param halo number|nil the corona's shell's radius (star radii)
function PlanetMaterials.star(matStar, matCorona, matHole, look, halo)
    local kelvin = look.temperature or 5772
    local glow = PlanetMaterials.starGlow(look)
    if matStar then
        local p = matStar:params()
        p.color, p.glow, p.kelvin, p.seed, p.flares = look.color, glow, kelvin, look.seed, look.flares
        p.cells = CELLS_FINE * (CELLS_HUGE / CELLS_FINE) ^ look.granules
        p.contrast = look.granules > 0
            and lerp({ CELL_CONTRAST, CELL_CONTRAST_SWOLLEN }, look.envelope) * (1 - between(CONVECTION_ENDS, kelvin)) or 0
        p.limb, p.activity, p.bands = look.limb, look.activity, look.bands
        local f = between(SPOT_KELVIN, kelvin)
        p.spots, p.spotSize, p.spotCool = look.spots * SPOT_GROUPS, lerp(SPOT_SIZE, f), lerp(SPOT_COOL, f)
        p.style = look.crust > 0 and 3 or look.style
        p.oblate, p.envelope, p.spin, p.tilt = look.oblate, look.envelope, look.spin, look.tilt
        matStar:commit()
    end
    if matCorona then
        local p = matCorona:params()
        p.color, p.glow, p.kelvin, p.halo, p.seed = look.color, glow, kelvin, halo or look.halo, look.seed
        p.activity, p.flares, p.prominences = look.activity, look.flares, look.prominences
        p.oblate, p.envelope = look.oblate, look.envelope
        matCorona:commit()
    end
    if matHole then
        local p = matHole:params()
        p.kelvin, p.halo, p.seed = kelvin, look.halo, look.seed
        p.spin, p.tilt, p.disc, p.jets = look.spin, look.tilt, look.disc, look.beams
        matHole:commit()
    end
end

--- The gas round a special star.
---@param matGas Material a `StarGas` instance
---@param look StarLookValues
---@param volume Tex3D its baked gas (`StarGasVolumes`)
---@param noise Tex3D the fog's noise volume (`RenderCoreSystem:fogNoise`)
function PlanetMaterials.starGas(matGas, look, volume, noise)
    local p = matGas:params()
    p.color, p.kind, p.halo, p.seed = look.color, look.gas, look.halo, look.seed
    p.spin, p.tilt, p.beams, p.flares = look.spin, look.tilt, look.beams, look.flares
    p.amount, p.disc, p.bakedAt = look.gasAmount, look.disc, Engine:getTime()
    -- Its mips were made as it was baked
    matGas:setTexture("gasVolume", volume, Samplers.LinearMipClamp, false)
    matGas:setTexture("fogNoise", noise, Samplers.LinearMipRepeat, false)
    matGas:commit()
end

local ffi = require("ffi")
local bit = require("bit")
local seedBits = ffi.new("union { float f; int32_t i; }")

-- 32 bit integers multiplied as the shader does, wrapped round
local function imul(a, b)
    return tonumber(ffi.cast("int32_t", ffi.cast("int64_t", a) * b))
end

-- include/planet_ring's ringHash
local function ringHash(x)
    x = imul(bit.bxor(x, bit.rshift(x, 16)), 0x7feb352d)
    x = imul(bit.bxor(x, bit.rshift(x, 15)), 0x846ca68b)
    return bit.bxor(x, bit.rshift(x, 16))
end

--- Where a ring's main division and narrow gaps lie, the numbers include/planet_ring draws from the seed
--- (`ringDivisionAt`, `ringGapAt`): the planet takes its ring's shadow from the same ones.
---@param p { ringDivision: Vec4f, ringGaps: number[] } the ring's material parameters
---@param seed number the ring's seed as its shaders have it
function PlanetMaterials.ringLayout(p, seed)
    seedBits.f = seed
    local bits = seedBits.i
    local function random(index, channel)
        local h = ringHash(bit.bxor(bits, ringHash(bit.tobit(index * 8 + channel + 0x9e3779b9))))
        return bit.rshift(h, 8) / 16777216
    end
    p.ringDivision = Vec4f(0.52 + 0.22 * random(0, 3), 0.012 + 0.014 * random(0, 4),
        random(0, 5) - 0.5, 0.92 + 0.02 * random(0, 6))
    for i = 0, 9 do
        local at = i * 4
        p.ringGaps[at] = 0.08 + 0.82 * random(i + 1, 0)
        p.ringGaps[at + 1] = 0.001 + 0.004 * random(i + 1, 1)
        p.ringGaps[at + 2] = 0.5 + 0.48 * random(i + 1, 2)
        p.ringGaps[at + 3] = 0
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
    PlanetMaterials.ringLayout(p, p.seed)
    matRing:commit()
end

return PlanetMaterials
