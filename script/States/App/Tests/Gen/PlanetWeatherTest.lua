-- The weather of a terrain world (include/planet_weather), read back over its whole globe (gen/planet_weather_probe)
-- from the one function its ground, its sky and its drops take it from:
-- - rain falls only from cloud, over a part of the world at a time, and as much of it as its climate has in a year;
-- - it falls as snow where it is freezing and nowhere warm, half of it at 1 C;
-- - snow lies where it is cold and wet and nowhere warm, new snow under a snowstorm and where one has passed;
-- - a world without seas has no rain, one without dust in its rules no storms, a dry one with it some;
-- - mist thins as the star climbs;
-- - thick clouds shade the ground under them, and a world without clouds has neither shade nor rain;
-- - a giant's clouds drift by the same clock as a terrain world's;
-- - mist seen from over it hides the ground as much from two kilometres as from ten, and the sky only along the
--   horizon;
-- - the weather holds from one second to the next and has moved on after days, on a clock that has run for years
--   too, and its clouds are drawn out no more by then than they were at first.
local Application     = require('States.Application')
local Cache           = require('Render.Cache')
local Pipelines       = require('Render.Pipelines')
local Materials       = require('Shared.Registries.Materials')
local PlanetLook      = require('Modules.CelestialObjects.PlanetLook')
local PlanetMaterials = require('Shared.Rendering.PlanetMaterials')
local PlanetTerrainSystem = require('Modules.CelestialObjects.Systems.PlanetTerrainSystem')
local CameraManager   = require('Modules.Cameras.Managers.CameraManager')
local MarketplaceSystem = require('Modules.Economy.Systems.MarketplaceSystem')

---@class PlanetWeatherTest: Application
local PlanetWeatherTest = Subclass('PlanetWeatherTest', Application)

local EARTH_M = 6371e3
local WIDTH, HEIGHT = 256, 128
local SURFACE_RES = 256
-- The hours of a year, for a year's rain at a rate an hour.
local YEAR = 8766
local DAY = 86400
-- The most a place's rain may change in a second (mm an hour): a small part of a downpour's 10, too little to see.
local RAIN_STEP = 0.2
-- A clock that has run for some years.
local LATE = 1234.5 * DAY

---The look of a terrain world with `over`'s values.
local function world(over)
    local look = {
        name = "Weather", seed = 0.21, style = 0, craters = 0, bands = 0, storms = 0, ocean = 0.62, cracks = 0,
        maria = 0, rays = 0, lava = 0, volcanoes = 0, relief = 1, ice = 0, clouds = 0.5, air = 1, haze = 0.2,
        atmoScale = 1.02, low = Vec3f(0.2, 0.2, 0.1), high = Vec3f(0.3, 0.25, 0.2), peak = Vec3f(0.4, 0.4, 0.4),
        oceanColor = Vec3f(0.02, 0.05, 0.1), cloudColor = Vec3f(1, 1, 1), sky = Vec3f(1, 1, 1),
    }
    for k, v in pairs(over) do look[k] = v end
    return look
end

function PlanetWeatherTest:onInit()
    self.passed, self.failed = 0, 0
    self.frame = 0
end

function PlanetWeatherTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlanetWeatherTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("PlanetWeatherTest: FAILED: %s", text)
    end
end

---A world's material with its surface's map, as its body is given it.
local function materialOf(look)
    local material = Materials.PlanetSurface:instance()
    material:setTexture("surface", PlanetLook.bake(look, SURFACE_RES))
    PlanetMaterials.planet(material, nil, look)
    return material
end

---One part of what gen/planet_weather_probe gives of `material`'s world, its star at the sine `mu` of its elevation.
---@return Bytes its texels (RGBA32F, row by row)
local function probe(material, part, mu)
    local shader = Cache.Shader('fullscreen_ndc', 'gen/planet_weather_probe')
    local tex = Tex2D.Create(WIDTH, HEIGHT, TexFormat.RGBA32F)
    local desc = RenderPassDesc.Create("Test.weather")
    desc:color(0, tex:view(), LoadOp.Clear, 0, 0, 0, 0)
    local pass = Renderer:beginPass(desc)
    pass:setPipeline(Pipelines.get(shader, { vertex = VertexLayout.Fullscreen }))
    pass:setMaterial(material.handle)
    local p = pass:alloc(shader:blockType('Params'))
    p.size.x, p.size.y = WIDTH, HEIGHT
    p.mu, p.part, p.radiusM = mu, part, EARTH_M
    pass:drawFullscreen()
    pass:finish()
    local bytes = Renderer:readSync(tex:view(), 0, 0, WIDTH, HEIGHT, TexFormat.RGBA32F)
    bytes:rewind()
    return bytes
end

---The weather of `material`'s world at `time`, its star at the sine `mu` of its elevation: a list of places.
local function weather(material, time, mu)
    PlanetMaterials.weatherTime(material, time)
    local places = {}
    for part = 0, 1 do
        local bytes = probe(material, part, mu)
        for k = 1, WIDTH * HEIGHT do
            local a, b, c, d = bytes:readF32(), bytes:readF32(), bytes:readF32(), bytes:readF32()
            if part == 0 then
                places[k] = { rain = a, snow = b, dust = c, mist = d }
            else
                local w = places[k]
                w.cover, w.temperature, w.lit, w.yearly = a, b, c, d
            end
        end
    end
    return places
end

---The snow lying on `material`'s world at `time`: a list of places.
local function snow(material, time)
    PlanetMaterials.weatherTime(material, time)
    local places, bytes = {}, probe(material, 5, 0.6)
    for k = 1, WIDTH * HEIGHT do
        places[k] = { depth = bytes:readF32(), dense = bytes:readF32(), fresh = bytes:readF32(),
            cover = bytes:readF32() }
    end
    return places
end

---The mean over `places` of `value`.
local function mean(places, value)
    local sum = 0
    for _, w in ipairs(places) do sum = sum + value(w) end
    return sum / #places
end

local function share(places, is)
    return mean(places, function(w) return is(w) and 1 or 0 end)
end

---How much faster the clouds' cover changes along a latitude than across it, over the lower latitudes: about 1
---for clouds as long as they are wide, less the more they are drawn out along the latitudes.
local function roundness(places)
    local along, across = 0, 0
    for row = HEIGHT / 4, 3 * HEIGHT / 4 - 1 do
        local y = 1 - 2 * (row + 0.5) / HEIGHT
        local r = math.sqrt(1 - y * y)
        -- The steps between texels, on the sphere.
        local dx, dy = 2 * math.pi * r / WIDTH, 2 / HEIGHT / r
        for col = 0, WIDTH - 1 do
            local here = places[row * WIDTH + col + 1].cover
            local east = places[row * WIDTH + (col + 1) % WIDTH + 1].cover
            local south = places[(row + 1) * WIDTH + col + 1].cover
            along, across = along + math.abs(east - here) / dx, across + math.abs(south - here) / dy
        end
    end
    return along / across
end

---Checks the snow on `wet`'s world against its weather, now and a second later.
function PlanetWeatherTest:snowLies(wet)
    local at, lies, later = weather(wet, 0, 0.6), snow(wet, 0), snow(wet, 1)
    local cold, coldBare, warmWhite, falling, bare, passed, wrong, step = 0, 0, 0, 0, 0, 0, 0, 0
    local mixed, mixedShare = 0, 0
    for k, w in ipairs(at) do
        local s = lies[k]
        if not (s.depth >= 0 and s.depth <= 6 and s.dense >= 100 and s.dense <= 320 and s.cover >= 0 and s.cover <= 1)
        then wrong = wrong + 1 end
        if w.temperature < 263 and w.yearly > 200 then
            cold = cold + 1
            if s.cover < 0.9 then coldBare = coldBare + 1 end
        end
        if w.temperature > 283 and s.cover > 0.01 then warmWhite = warmWhite + 1 end
        if w.snow > 0.99 and w.rain > 0.5 then
            falling = falling + 1
            if s.fresh < 0.05 then bare = bare + 1 end
        end
        if w.rain == 0 and s.fresh > 0.5 then passed = passed + 1 end
        if math.abs(w.temperature - 274.15) < 0.3 then
            mixed, mixedShare = mixed + 1, mixedShare + w.snow
        end
        step = math.max(step, math.abs(later[k].cover - s.cover))
    end
    self:check(wrong == 0, "snow is as deep and as dense as snow is everywhere (%d places not)", wrong)
    self:check(cold > 0 and coldBare == 0, "it lies all over cold wet land (%d of %d places bare)", coldBare, cold)
    self:check(warmWhite == 0, "and nowhere past 10 C (%d places)", warmWhite)
    self:check(falling > 0 and bare == 0, "new snow lies where it is snowing (%d of %d places bare)", bare, falling)
    self:check(passed > 0, "and where a snowstorm has passed (%d places)", passed)
    self:check(step < 0.05, "it covers or bares %.4f more of the ground in a second at most", step)
    self:check(mixed > 0 and math.abs(mixedShare / mixed - 0.5) < 0.1, "at 1 C %.2f of what falls is snow (%d places)",
        mixedShare / math.max(mixed, 1), mixed)
end

function PlanetWeatherTest:run()
    local wet = materialOf(world({}))
    -- Over some weeks, so a storm more or less at one time doesn't count.
    local rain, yearly, raining, dry, cold, warm, dusty = 0, 0, 0, 0, 0, 0, 0
    local TIMES = 6
    for k = 0, TIMES - 1 do
        local at = weather(wet, k * 9 * DAY, 0.6)
        rain = rain + mean(at, function(w) return w.rain end) * YEAR / TIMES
        yearly = yearly + mean(at, function(w) return w.yearly end) / TIMES
        raining = raining + share(at, function(w) return w.rain > 0.1 end) / TIMES
        dry = math.max(dry, share(at, function(w) return w.rain > 0.1 and w.cover < 0.5 end))
        cold = math.max(cold, share(at, function(w) return w.temperature < 271 and w.snow < 0.99 end))
        warm = math.max(warm, share(at, function(w) return w.temperature > 277 and w.snow > 0.01 end))
        dusty = math.max(dusty, share(at, function(w) return w.dust > 0 end))
    end
    self:check(raining > 0.01 and raining < 0.2, "it rains over %.3f of a wet world at a time", raining)
    self:check(rain > 0.5 * yearly and rain < 2 * yearly, "as much falls in a year as its climate has: %.0f mm (%.0f)",
        rain, yearly)
    self:check(dry == 0, "rain falls only from cloud (%.4f of the world without)", dry)
    self:check(cold == 0 and warm == 0, "it is snow where it freezes and nowhere warm (%.4f and %.4f else)", cold, warm)
    self:snowLies(wet)
    self:check(dusty == 0, "no dust storms without dust in its rules (%.4f)", dusty)

    local low, high = weather(wet, 0, 0.05), weather(wet, 0, 0.7)
    local mistLow = mean(low, function(w) return w.mist end)
    local mistHigh = mean(high, function(w) return w.mist end)
    self:check(mistLow > 0 and mistHigh < 0.5 * mistLow, "mist thins as the star climbs: %.4f to %.4f", mistLow,
        mistHigh)

    local under, open = 0, 1
    for _, w in ipairs(high) do
        if w.cover > 0 then under = math.max(under, 1 - w.lit) end
    end
    local clearSky = weather(materialOf(world({ clouds = 0 })), 0, 0.7)
    for _, w in ipairs(clearSky) do open = math.min(open, w.lit) end
    self:check(under > 0.5, "thick cloud takes %.2f of the star's light", under)
    local still = snow(materialOf(world({ clouds = 0 })), 0)
    self:check(share(still, function(w) return w.fresh > 0 end) == 0, "without clouds no new snow lies")
    self:check(open == 1 and share(clearSky, function(w) return w.rain > 0 or w.cover > 0 end) == 0,
        "a world without clouds has no shade and no rain")

    local second, week = weather(wet, 1, 0.7), weather(wet, 7 * DAY, 0.7)
    local step, moved = 0, 0
    for k, w in ipairs(high) do
        step = math.max(step, math.abs(second[k].rain - w.rain))
        moved = moved + math.abs(week[k].cover - w.cover) / #high
    end
    self:check(step < RAIN_STEP, "the rain changes by %.4f mm an hour in a second at most", step)
    self:check(moved > 0.05, "a week later the clouds have moved (cover off by %.3f on the mean)", moved)

    local late, lateSecond = weather(wet, LATE, 0.7), weather(wet, LATE + 1, 0.7)
    step = 0
    for k, w in ipairs(late) do step = math.max(step, math.abs(lateSecond[k].rain - w.rain)) end
    self:check(step > 0 and step < RAIN_STEP, "and by %.4f after some years", step)
    local first = roundness(high)
    for _, days in ipairs({ 1, 7, LATE / DAY }) do
        local after = roundness(weather(wet, days * DAY, 0.7))
        self:check(math.abs(after / first - 1) < 0.2,
            "clouds are drawn out no more after %.0f days: %.2f (%.2f at first)", days, after, first)
    end

    local desert = weather(materialOf(world({ ocean = 0, dusty = 1 })), 0, 0.6)
    local storms = share(desert, function(w) return w.dust > 0.1 end)
    self:check(share(desert, function(w) return w.rain > 0 end) == 0, "a world without seas has no rain")
    self:check(storms > 0.005 and storms < 0.25, "dust storms blow over %.3f of a dry one", storms)

    local through, least, most = probe(wet, 2, 0.7), 1, 0
    for _ = 1, WIDTH do
        local passed = through:readF32()
        for _ = 1, 3 do through:readF32() end
        least, most = math.min(least, passed), math.max(most, passed)
    end
    self:check(least > 0.3 and most < 0.8 and most - least < 0.01,
        "the thickest mist lets through %.3f to %.3f of the ground, from 500 m to 10 km over it", least, most)
    -- Its sky from 2300 m up: the mist stands along the horizon and leaves the sky over it clear.
    local sky, edge, clear = probe(wet, 3, 0.7), 1, 1
    for i = 1, WIDTH do
        local passed = sky:readF32()
        for _ = 1, 3 do sky:readF32() end
        if i == 1 then edge = passed end
        if i > WIDTH / 3 then clear = math.min(clear, passed) end
    end
    self:check(edge < 0.2 and clear > 0.95, "mist from over it lets through %.3f of the sky at the horizon, and %.3f "
        .. "or more past a third of the way up to level", edge, clear)
    -- From within it, land that has none itself: hidden by the mist before it.
    local land, shown = probe(wet, 4, 0.7), 0
    for _ = 1, WIDTH do
        shown = math.max(shown, land:readF32())
        for _ = 1, 3 do land:readF32() end
    end
    self:check(shown < 0.7, "from within it, it lets through %.3f at most of clear land 1 km off and farther", shown)

    local giant = materialOf(world({ style = PlanetLook.Styles.Bands, bands = 8, ocean = 0, clouds = 0.1 }))
    local planet = { isValid = function() return true end }
    PlanetTerrainSystem:drift(planet, { air = 1, clouds = 0.1 }, giant)
    -- A frame a week on, without a camera: the terrain waits for one, the clouds drift all the same.
    local now, getEye = MarketplaceSystem.now, CameraManager.getEye
    MarketplaceSystem.now = function() return 7 * DAY end
    CameraManager.getEye = function() return nil end
    PlanetTerrainSystem:onPreRender(nil)
    MarketplaceSystem.now, CameraManager.getEye = now, getEye
    planet.isValid = function() return false end
    local a, b = giant:params().weatherTurn, wet:params().weatherTurn
    weather(wet, 7 * DAY, 0.7)
    self:check(a.y ~= 0 and a.x == b.x and a.y == b.y and a.z == b.z and a.w == b.w,
        "a giant's clouds drift as a terrain world's (turned by %.3f and %.3f)", a.y, a.w)
end

function PlanetWeatherTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame ~= 3 then return end
    self:run()
    Log.Info("PlanetWeatherTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlanetWeatherTest
