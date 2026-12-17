-- Checks a world's climate map (`ClimateMap`) on an Earth-like world's own terrain, and draws its maps
-- (equirectangular, a pixel a degree and a half) to screenshot/climate/:
-- - land.png: its land by its height, and its seas;
-- - mean.png: each place's mean through the year, cooled by its height;
-- - june.png and december.png: at its northern summer's and winter's solstices;
-- - range.png: its range through the year;
-- - rain.png: its rain and snow through the year, from dry tan to wet blue, its seas darker;
-- - wind.png: its winds, the mean of its solstices': red east, blue west, brighter green north.
-- The checks:
-- - its land's share is its look's;
-- - at 45 to 65 degrees north, land swings with the year over twice as far as sea, and a continent's
--   heart further than its coasts; the tropics barely swing;
-- - at the northern summer's solstice the north's land is warmer than its mean and the south's colder;
-- - a tidally locked world's map is hottest under its star and coldest opposite, without seasons;
-- - its winds: westerlies at 35 to 55 degrees, trades at 5 to 25; a slow world's surface air flowing
--   toward its equator everywhere; a locked world's toward its substellar point;
-- - its rain: about Earth's in all, every drop evaporated somewhere, wet tropics and dry subtropics,
--   more on mountains' windward slopes than their lee; none on a world without seas;
-- - a request advanced a few sweeps a frame gives the map solved at once;
-- - its textures hold the map, and its cells lie where its surface's cube map's texels do.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/ClimateMapTest
local Application = require("States.Application")
local Climate = require("Modules.CelestialObjects.Climate")
local ClimateMap = require("Modules.CelestialObjects.ClimateMap")
local ClimateRain = require("Modules.CelestialObjects.ClimateRain")
local ClimateWind = require("Modules.CelestialObjects.ClimateWind")
local PlanetHeight = require("Modules.CelestialObjects.PlanetHeight")

---@class GenClimateMapTest: Application
local ClimateMapTest = Subclass("GenClimateMapTest", Application)

local OUT = "screenshot/climate"
local WIDTH, HEIGHT = 240, 120

local LOOK = {
    seed = 0.21, style = 0, craters = 0, bands = 0, storms = 0, ocean = 0.62, cracks = 0, maria = 0, rays = 0,
    lava = 0, volcanoes = 0, relief = 1,
}
local EARTH = {
    flux = 1361, albedo = 0.3, greenhouse = 0.84, pressure = 1, ocean = 0.62, tilt = 23.44, day = 24,
    year = 8766, eccentricity = 0.0167, radius = 6.371e6, gravity = 9.81,
}
local LOCKED = {
    flux = 0.65 * 1361, albedo = 0.3, greenhouse = 0.84, pressure = 1, ocean = 0, tilt = 0, day = 267,
    year = 267, radius = 7.1e6, gravity = 10.8, locked = true,
}

---A copy of `inputs` with `changes`.
local function with(inputs, changes)
    local copy = {}
    for k, v in pairs(inputs) do copy[k] = v end
    for k, v in pairs(changes) do copy[k] = v end
    return copy
end

function ClimateMapTest:onInit()
    self.passed, self.failed, self.frame = 0, 0, 0
end

function ClimateMapTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenClimateMapTest: " .. what .. " FAILED", ...)
    end
end

---The cell a latitude and longitude (degrees) fall in.
local function cellAt(n, lat, lon)
    local la, lo = math.rad(lat), math.rad(lon)
    return ClimateMap.cellOf(n, math.cos(la) * math.cos(lo), math.sin(la), -math.cos(la) * math.sin(lo))
end

---A colour for `t` (K): deep blue through white at freezing to deep red.
local STOPS = {
    { 220, 0.05, 0.05, 0.35 }, { 250, 0.2, 0.45, 0.9 }, { 273.15, 0.95, 0.95, 0.95 }, { 290, 0.95, 0.85, 0.3 },
    { 305, 0.9, 0.35, 0.1 }, { 325, 0.45, 0.05, 0.05 },
}
local function heat(t)
    if t <= STOPS[1][1] then return STOPS[1][2], STOPS[1][3], STOPS[1][4] end
    for s = 2, #STOPS do
        local a, b = STOPS[s - 1], STOPS[s]
        if t <= b[1] then
            local f = (t - a[1]) / (b[1] - a[1])
            return a[2] + (b[2] - a[2]) * f, a[3] + (b[3] - a[3]) * f, a[4] + (b[4] - a[4]) * f
        end
    end
    local last = STOPS[#STOPS]
    return last[2], last[3], last[4]
end

---Draws `colour(k)` (r, g, b in 0..1 for cell `k`) over the globe to `name`.png.
local function draw(map, name, colour)
    local ffi = require("ffi")
    local data = ffi.new("uint8_t[?]", WIDTH * HEIGHT * 4)
    for y = 0, HEIGHT - 1 do
        for x = 0, WIDTH - 1 do
            local k = cellAt(map.n, 90 - (y + 0.5) * 180 / HEIGHT, (x + 0.5) * 360 / WIDTH - 180)
            local r, g, b = colour(k)
            local o = 4 * (y * WIDTH + x)
            data[o], data[o + 1], data[o + 2], data[o + 3] = r * 255, g * 255, b * 255, 255
        end
    end
    local tex = Tex2D.Create(WIDTH, HEIGHT, TexFormat.RGBA8)
    tex:setDataBytes(Bytes.FromData(data, WIDTH * HEIGHT * 4), PixelFormat.RGBA, DataFormat.U8)
    tex:save(OUT .. "/" .. name .. ".png")
end

function ClimateMapTest:drawMaps(map)
    Directory.Create("screenshot")
    Directory.Create(OUT)
    local function cooled(k, t) return t - ClimateMap.LAPSE * map.elevation[k] end
    draw(map, "land", function(k)
        if map.land[k] < 0.5 then return 0.05, 0.15, 0.4 end
        local e = math.min(1, map.elevation[k] / 4000)
        return 0.25 + 0.6 * e, 0.4 + 0.45 * e, 0.15 + 0.7 * e
    end)
    draw(map, "mean", function(k) return heat(cooled(k, map.mean[k])) end)
    draw(map, "june", function(k) return heat(cooled(k, ClimateMap.at(map, k, 0.25))) end)
    draw(map, "december", function(k) return heat(cooled(k, ClimateMap.at(map, k, 0.75))) end)
    draw(map, "rain", function(k)
        local f, shade = math.min(1, map.rain[k] / 3000), 1 - 0.35 * (1 - map.land[k])
        if f < 0.1 then return shade * (0.75 - f), shade * (0.6 - f), shade * (0.4 - f) end
        return shade * 0.6 * (1 - f), shade * (0.3 + 0.4 * (1 - f)), shade * (0.2 + 0.7 * f)
    end)
    draw(map, "wind", function(k)
        return 0.5 + map.u[k] / 14, 0.3 + map.v[k] / 14, 0.5 - map.u[k] / 14
    end)
    draw(map, "range", function(k)
        local f = math.min(1, ClimateMap.swing(map, k) / 60)
        return f, f * f, 0.2 * (1 - f)
    end)
end

function ClimateMapTest:checkEarth()
    local n = ClimateMap.N
    local m = n * 4
    local patches = {}
    for face = 1, 6 do
        patches[face] = PlanetHeight.readNow(LOOK, face, { x = 0, y = 0, w = 1, h = 1 }, m, math.pi / 2 / m)
    end
    local land, elevation = ClimateMap.landFrom(LOOK, patches, n, EARTH.radius)
    Log.Info("GenClimateMapTest: heights read")
    local summary = Climate.solve(EARTH)
    local started = TimeStamp.Now()
    local map = ClimateMap.solve(EARTH, summary, land, n, nil, elevation)
    Log.Info("GenClimateMapTest: solved in %d sweeps, %.1f ms", map.iterations,
        started:getElapsedMs())
    self.map, self.summary = map, summary

    local grid = ClimateMap.grid(n)
    local heights = {}
    for k = 1, grid.count do
        if land[k] > 0.9 then heights[#heights + 1] = elevation[k] end
    end
    table.sort(heights)
    local function q(f) return heights[math.max(1, math.floor(#heights * f))] or 0 end
    Log.Info("GenClimateMapTest: its land's height: 10%% %.0f m, half %.0f m, 90%% %.0f m", q(0.1), q(0.5), q(0.9))
    local share = 0
    for k = 1, grid.count do share = share + land[k] end
    share = share / grid.count
    self:check(math.abs(share - (1 - LOOK.ocean)) < 0.1, "its land's share near its look's (%.2f)", share)

    local landSwing, seaSwing, landCount, seaCount = 0, 0, 0, 0
    local heart, coast, heartCount, coastCount = 0, 0, 0, 0
    local tropics = 0
    local warmNorth, coldSouth, north, south = 0, 0, 0, 0
    for k = 1, grid.count do
        local lat = math.deg(math.asin(grid.y[k]))
        local swing = ClimateMap.swing(map, k)
        if lat > 45 and lat < 65 then
            if land[k] > 0.9 then
                landSwing, landCount = landSwing + swing, landCount + 1
                local inland = true
                for _, a in ipairs(grid.near[k]) do
                    for _, b in ipairs(grid.near[a]) do
                        if land[b] < 0.9 then inland = false end
                    end
                end
                if inland then
                    heart, heartCount = heart + swing, heartCount + 1
                else
                    coast, coastCount = coast + swing, coastCount + 1
                end
            elseif land[k] < 0.1 then
                seaSwing, seaCount = seaSwing + swing, seaCount + 1
            end
        end
        if math.abs(lat) < 10 then tropics = math.max(tropics, swing) end
        if land[k] > 0.9 and math.abs(lat) > 35 and math.abs(lat) < 65 then
            local warmer = ClimateMap.at(map, k, 0.25) > map.mean[k]
            if lat > 0 then
                north, warmNorth = north + 1, warmNorth + (warmer and 1 or 0)
            else
                south, coldSouth = south + 1, coldSouth + (warmer and 0 or 1)
            end
        end
    end
    landSwing, seaSwing = landSwing / math.max(landCount, 1), seaSwing / math.max(seaCount, 1)
    heart, coast = heart / math.max(heartCount, 1), coast / math.max(coastCount, 1)
    Log.Info("GenClimateMapTest: 45-65 N: land %.1f K (%d cells), sea %.1f K (%d); heart %.1f (%d), coast %.1f (%d)",
        landSwing, landCount, seaSwing, seaCount, heart, heartCount, coast, coastCount)
    self:check(landCount > 0 and seaCount > 0 and landSwing > 2 * seaSwing,
        "land at 45 to 65 N swinging over twice as far as sea (%.1f, %.1f)", landSwing, seaSwing)
    self:check(heartCount > 0 and heart > coast, "a continent's heart swinging further than its coasts (%.1f, %.1f)",
        heart, coast)
    self:check(tropics < 10, "the tropics barely swinging (at most %.1f K)", tropics)
    self:check(north > 0 and south > 0 and warmNorth == north and coldSouth == south,
        "at June's solstice the north's land warmer than its mean (%d of %d), the south's colder (%d of %d)",
        warmNorth, north, coldSouth, south)
    Log.Info("GenClimateMapTest: Earth-like map drawn")
    self:drawMaps(map)
    self:checkWinds(map, grid)
    self:checkRain(map, grid, land, elevation)

    local cube, windCube = ClimateMap.textures(map)
    local last = n * n
    local bytes = cube:getDataBytes(CubeFace.NZ, 0, TexFormat.RGBA32F, DataFormat.Float)
    local windBytes = windCube:getDataBytes(CubeFace.NZ, 0, TexFormat.RGBA32F, DataFormat.Float)
    -- The last face's last texel: its map's last cell.
    bytes:setCursor((last - 1) * 16)
    windBytes:setCursor((last - 1) * 16)
    local t, _, _, rain = bytes:readF32(), bytes:readF32(), bytes:readF32(), bytes:readF32()
    local u = windBytes:readF32()
    local k = 6 * n * n
    -- Half floats: 11 bits of precision.
    self:check(cube:getSize() == n and math.abs(t - map.mean[k]) < 0.5
        and math.abs(rain - map.rain[k]) < 1 + 0.002 * map.rain[k] and math.abs(u - map.u[k]) < 0.01,
        "its textures holding its map (%.2f, %.2f; rain %.0f, %.0f; wind %.2f, %.2f)", t, map.mean[k], rain,
        map.rain[k], u, map.u[k])

    self:checkAlignment(map)

    self.request = ClimateMap.request(LOOK, EARTH, summary)
    self.waitFrom = self.frame
end

---Its cells against its surface's own cube map (`PlanetLook.bake`, as shaders sample it): each cell's
---land as the bake's texels over it give it, for the cells all land or all sea.
function ClimateMapTest:checkAlignment(map)
    local PlanetLook = require("Modules.CelestialObjects.PlanetLook")
    local n, per = map.n, 4
    local m = n * per
    local bake = PlanetLook.bake(LOOK, m)
    local faces = { CubeFace.PX, CubeFace.NX, CubeFace.PY, CubeFace.NY, CubeFace.PZ, CubeFace.NZ }
    local agree, compared = {}, {}
    for face = 1, 6 do
        local bytes = bake:getDataBytes(faces[face], 0, TexFormat.RGBA32F, DataFormat.Float)
        bytes:rewind()
        local heights = {}
        for t = 1, m * m do
            heights[t] = bytes:readF32()
            bytes:readF32(); bytes:readF32(); bytes:readF32()
        end
        agree[face], compared[face] = 0, 0
        for j = 0, n - 1 do
            for i = 0, n - 1 do
                local count = 0
                for b = 0, per - 1 do
                    for a = 0, per - 1 do
                        if heights[(j * per + b) * m + i * per + a + 1] >= 0.5 then count = count + 1 end
                    end
                end
                local share = map.land[(face - 1) * n * n + j * n + i + 1]
                if share == 0 or share == 1 then
                    compared[face] = compared[face] + 1
                    if math.abs(count / (per * per) - share) < 0.5 then agree[face] = agree[face] + 1 end
                end
            end
        end
    end
    local worst = 1
    local shares = {}
    for face = 1, 6 do
        local share = agree[face] / math.max(compared[face], 1)
        worst = math.min(worst, share)
        shares[face] = string.format("%.2f", share)
    end
    Log.Info("GenClimateMapTest: cells against the surface's cube map, by face: %s", table.concat(shares, " "))
    self:check(worst > 0.9, "its cells lying where its surface's cube map's texels do (worst face %.2f)", worst)
end

---The mean of `values` over the cells whose latitude (degrees, both hemispheres) is within `lo`..`hi`
---and that `keep` keeps.
local function band(grid, values, lo, hi, keep)
    local sum, count = 0, 0
    for k = 1, grid.count do
        local lat = math.abs(math.deg(math.asin(grid.y[k])))
        if lat >= lo and lat <= hi and (not keep or keep(k)) then sum, count = sum + values[k], count + 1 end
    end
    return count > 0 and sum / count or 0
end

function ClimateMapTest:checkWinds(map, grid)
    local westerlies, trades = band(grid, map.u, 35, 55), band(grid, map.u, 5, 25)
    Log.Info("GenClimateMapTest: winds east: %.1f m/s at 35-55, %.1f at 5-25", westerlies, trades)
    self:check(westerlies > 1 and trades < -1, "westerlies at 35 to 55 degrees (%.1f m/s), trades at 5 to 25 (%.1f)",
        westerlies, trades)

    local n = ClimateMap.N
    local slow = with(EARTH, { day = 2400 })
    local slowMap = ClimateMap.solve(slow, Climate.solve(slow), map.land, n, nil, map.elevation)
    local poleward = 0
    for k = 1, grid.count do
        local lat = math.deg(math.asin(grid.y[k]))
        if math.abs(lat) > 10 and math.abs(lat) < 80 and slowMap.v[k] * lat > 0 then poleward = poleward + 1 end
    end
    self:check(poleward == 0, "a slow world's surface air flowing toward its equator everywhere (%d cells not)",
        poleward)
end

function ClimateMapTest:checkRain(map, grid, land, elevation)
    local total = 0
    for k = 1, grid.count do total = total + map.rain[k] end
    total = total / grid.count
    local tropics, subtropics, middle = band(grid, map.rain, 0, 10), band(grid, map.rain, 18, 32),
        band(grid, map.rain, 40, 60)
    Log.Info("GenClimateMapTest: rain %.0f mm a year; tropics %.0f, subtropics %.0f, 40-60 %.0f", total, tropics,
        subtropics, middle)
    self:check(total > 700 and total < 1400, "rain about Earth's in all (%.0f mm a year)", total)
    self:check(subtropics < 0.6 * tropics and subtropics < middle,
        "the subtropics drier than the tropics and the middle latitudes (%.0f, %.0f, %.0f)", subtropics, tropics,
        middle)

    -- Every drop evaporated somewhere: its rain at its June solstice against its evaporation.
    local winds = ClimateWind.at(EARTH, self.summary, map, grid, 0.25)
    local job = ClimateRain.start(EARTH, map, grid, winds, 0.25)
    while not ClimateRain.step(job, 64, land) do end
    local given, fallen = 0, 0
    for k = 1, grid.count do
        given = given + job.sea[k] * math.max(0, 1 - job.W[k] / job.saturated[k]) + 0.4 * job.P[k] * land[k]
        fallen = fallen + job.P[k]
    end
    self:check(math.abs(given - fallen) < 0.03 * fallen, "every drop of rain evaporated somewhere (%.3f, %.3f)",
        given / grid.count, fallen / grid.count)

    -- Mountains: their windward slopes wetter than their lee.
    local geo = ClimateWind.geometry(grid)
    local windward, lee, nw, nl = 0, 0, 0, 0
    for k = 1, grid.count do
        if land[k] > 0.9 then
            local gx, gy = ClimateWind.slope(map, grid, geo, k, EARTH.radius)
            local steep = math.sqrt(gx * gx + gy * gy)
            if steep > 0.002 then
                local climb = (map.u[k] * gx + map.v[k] * gy) / steep
                if climb > 1 then
                    windward, nw = windward + map.rain[k], nw + 1
                elseif climb < -1 then
                    lee, nl = lee + map.rain[k], nl + 1
                end
            end
        end
    end
    windward, lee = windward / math.max(nw, 1), lee / math.max(nl, 1)
    Log.Info("GenClimateMapTest: mountains' windward slopes %.0f mm a year (%d cells), lee %.0f (%d)", windward,
        nw, lee, nl)
    self:check(nw > 0 and nl > 0 and windward > 1.5 * lee,
        "mountains' windward slopes wetter than their lee (%.0f, %.0f)", windward, lee)

    local dry = with(EARTH, { ocean = 0 })
    local dryMap = ClimateMap.solve(dry, Climate.solve(dry), land, ClimateMap.N, nil, elevation)
    local wettest = 0
    for k = 1, grid.count do wettest = math.max(wettest, dryMap.rain[k]) end
    self:check(wettest == 0, "no rain on a world without seas (%.1f)", wettest)
end

function ClimateMapTest:checkLocked()
    local n = ClimateMap.N
    local land = {}
    for k = 1, 6 * n * n do land[k] = 1 end
    local map = ClimateMap.solve(LOCKED, Climate.solve(LOCKED), land, n)
    local hottest, coldest, seasons = -math.huge, math.huge, 0
    for k = 1, #map.mean do
        hottest, coldest = math.max(hottest, map.mean[k]), math.min(coldest, map.mean[k])
        seasons = math.max(seasons, ClimateMap.swing(map, k))
    end
    local under, opposite = ClimateMap.cellOf(n, 1, 0, 0), ClimateMap.cellOf(n, -1, 0, 0)
    self:check(map.mean[under] > hottest - 1 and map.mean[opposite] < coldest + 1 and seasons == 0,
        "a locked world's map hottest under its star (%.1f) and coldest opposite (%.1f), without seasons",
        map.mean[under], map.mean[opposite])

    -- Its winds toward its substellar point: from cells 20 to 80 degrees from it.
    local grid = ClimateMap.grid(n)
    local geo = ClimateWind.geometry(grid)
    local away = 0
    for k = 1, grid.count do
        local angle = math.deg(math.acos(math.min(1, grid.x[k])))
        if angle > 20 and angle < 80 then
            local e, no = geo.east[k], geo.north[k]
            local wx = map.u[k] * e[1] + map.v[k] * no[1]
            -- The way to the substellar point (+x) along the surface has a positive x.
            if wx <= 0 then away = away + 1 end
        end
    end
    self:check(away == 0, "a locked world's winds blowing toward its substellar point (%d cells not)", away)
end

function ClimateMapTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:checkEarth()
        self:checkLocked()
    elseif self.request then
        local got = ClimateMap.update(self.request, 8)
        if got == nil and self.frame - self.waitFrom < 600 then return end
        local same = got and #got.re == #self.map.re
        if same then
            for k = 1, #got.re do
                same = same and got.re[k] == self.map.re[k] and got.im[k] == self.map.im[k]
                    and got.mean[k] == self.map.mean[k] and got.rain[k] == self.map.rain[k]
                    and got.u[k] == self.map.u[k]
            end
        end
        self:check(same, "a request advanced over %d frames giving the map solved at once",
            self.frame - self.waitFrom)
        self.request = nil
        Log.Info("GenClimateMapTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
    end
end

return ClimateMapTest
