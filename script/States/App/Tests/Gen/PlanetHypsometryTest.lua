-- How high terrain planets' ground stands, by planet type: each world's look drawn by its type's rules
-- (as the gallery draws it), its whole surface read back (`PlanetHeight`) and weighted by area, its land's
-- heights as the terrain's geometry stands them (`PlanetTerrain.reliefOf`) on an Earth-sized world.
-- - a world with seas has about its sea's share under water (worlds with land enough to measure);
-- - a world with seas and worn continents (`lowlands`) lies as Earth's land does (ETOPO1, Eakins &
--   Sharman 2012): most of it low near its coasts, a thin tail of high mountains;
-- - a dry or cold world keeps more of its relief than one with seas.
-- Each world's percentiles are logged; the checks hold for every world of a type with seas, and for the
-- types' medians.
local Application       = require('States.Application')
local PlanetHeight      = require('Modules.CelestialObjects.PlanetHeight')
local PlanetLook        = require('Modules.CelestialObjects.PlanetLook')
local PlanetTerrain     = require('Modules.CelestialObjects.PlanetTerrain')
local GenerationContext = require('Modules.CelestialObjects.Managers.UniverseManager.GenerationContext')

---@class PlanetHypsometryTest: Application
local PlanetHypsometryTest = Subclass('PlanetHypsometryTest', Application)

local EARTH_M = 6371e3
-- The worlds measured: their type, the temperature their look is drawn for (K) and their name here.
local TYPES = {
    { type = "Terran", temperature = 288, name = "Terran" },
    { type = "Ocean", temperature = 288, name = "Ocean" },
    { type = "Rocky", temperature = 288, name = "Rocky" },
    { type = "Rocky", temperature = 220, name = "ColdRocky" },
    { type = "Desert", temperature = 288, name = "Desert" },
    { type = "Barren", temperature = 288, name = "Barren" },
}
local SEEDS = { 1, 2, 3, 4, 5, 6 }
-- Texels a side of each face read: about 100 km apart on an Earth.
local N = 96
-- A world with seas' land, as Earth's (m): its median's range, its 90th percentile's, the least its 99th
-- reaches (mountains) and the most its highest may. Earth's land (ETOPO1, Eakins & Sharman 2012): median
-- 420 m, mean 796 m; about 73% of it below 1 km, 89% below 2 km, 96% below 3 km, 99% below 4 km (ETOPO5's
-- bands). Read 100 km apart, the peaks are smoothed: the 99th percentile's floor is lower than Earth's. A
-- world's `relief` (0.7..1.2) scales its heights: the bounds are wider than Earth's own numbers, and the 99th
-- percentile's floor is lower by it on a world of less relief than Earth's.
local SEA_MEDIAN = { 300, 800 }
local SEA_P90 = { 1100, 2800 }
local SEA_P99_LEAST = 2800
local SEA_TOP_MOST = 9500

function PlanetHypsometryTest:onInit()
    self.passed, self.failed, self.frame = 0, 0, 0
end

function PlanetHypsometryTest:check(ok, fmt, ...)
    local text = string.format(fmt, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("PlanetHypsometryTest: ok: %s", text)
    else
        self.failed = self.failed + 1
        Log.Warn("PlanetHypsometryTest: FAILED: %s", text)
    end
    return ok
end

---A planet of `planetType` at `seed` and `temperature`: its look as its type's rules draw it.
local function lookOf(planetType, seed, temperature)
    local rng = RNG.Create(seed * 7919 + #planetType)
    local body = PlanetLook.body(nil, planetType)
    local context = GenerationContext()
    context:set("planetType", planetType)
    context:set("temperature", temperature)
    context:set("planetSize", 8)
    return PlanetLook.draw(rng, body.look or {}, context, planetType)
end

---The value below which `share` of `samples` ({ value, weight }, sorted by value, weights summing to `total`)
---lies.
local function percentile(samples, total, share)
    local below = 0
    for _, s in ipairs(samples) do
        below = below + s[2]
        if below >= share * total then return s[1] end
    end
    return samples[#samples] and samples[#samples][1] or 0
end

---A world's heights (m on an Earth-sized world): its land's percentiles and share of the surface, or (dry)
---its whole surface's above its lowest tenth.
function PlanetHypsometryTest:measure(look)
    local perUnit = PlanetTerrain.reliefOf(look) * EARTH_M
    local land, all = {}, {}
    local landWeight, allWeight = 0, 0
    for face = 1, 6 do
        local read = PlanetHeight.readNow(look, face, { x = 0, y = 0, w = 1, h = 1 }, N, 2 / N)
        if not read then return nil end
        local heights = read.heights
        for j = 0, N - 1 do
            for i = 0, N - 1 do
                -- A texel's solid angle over the cube's face.
                local x, y = (2 * i + 1) / N - 1, (2 * j + 1) / N - 1
                local w = (1 + x * x + y * y) ^ -1.5
                local m = (heights[j * N + i + 1] - 0.5) * perUnit
                all[#all + 1] = { m, w }
                allWeight = allWeight + w
                if m > 0 then
                    land[#land + 1] = { m, w }
                    landWeight = landWeight + w
                end
            end
        end
    end
    local function byValue(a, b) return a[1] < b[1] end
    table.sort(all, byValue)
    if (look.ocean or 0) <= 0 then
        -- No sea: heights above its lowest tenth (its basins' floors).
        local floor = percentile(all, allWeight, 0.1)
        land, landWeight = {}, 0
        for _, s in ipairs(all) do
            if s[1] >= floor then
                land[#land + 1] = { s[1] - floor, s[2] }
                landWeight = landWeight + s[2]
            end
        end
    end
    table.sort(land, byValue)
    local mean = 0
    for _, s in ipairs(land) do mean = mean + s[1] * s[2] end
    return {
        share = landWeight / allWeight,
        mean = mean / math.max(landWeight, 1e-9),
        p10 = percentile(land, landWeight, 0.1),
        p50 = percentile(land, landWeight, 0.5),
        p90 = percentile(land, landWeight, 0.9),
        p99 = percentile(land, landWeight, 0.99),
        top = land[#land] and land[#land][1] or 0,
    }
end

local function median(list)
    local copy = {}
    for i, v in ipairs(list) do copy[i] = v end
    table.sort(copy)
    return copy[math.ceil(#copy / 2)] or 0
end

function PlanetHypsometryTest:run()
    local byType = {}
    for _, world in ipairs(TYPES) do
        local planetType = world.name
        local p50s, p90s = {}, {}
        for _, seed in ipairs(SEEDS) do
            local look = lookOf(world.type, seed, world.temperature)
            local m = self:measure(look)
            if not self:check(m ~= nil, "%s seed %d: its heights read back", planetType, seed) then return end
            local sea = look.ocean or 0
            Log.Info("PlanetHypsometryTest: %s seed %d (sea %.2f, relief %.2f): %s %.2f, mean %.0f m, "
                .. "p10 %.0f, p50 %.0f, p90 %.0f, p99 %.0f, top %.0f", planetType, seed, sea, look.relief or 1,
                sea > 0 and "land" or "dry", m.share, m.mean, m.p10, m.p50, m.p90, m.p99, m.top)
            if sea > 0.3 and m.share > 0.1 and (look.lowlands or 0) >= 1 then
                self:check(math.abs(m.share - (1 - sea)) < 0.15, "%s seed %d: land %.2f of it, its sea %.2f",
                    planetType, seed, m.share, sea)
                self:check(m.p50 >= SEA_MEDIAN[1] and m.p50 <= SEA_MEDIAN[2] and m.p90 >= SEA_P90[1]
                    and m.p90 <= SEA_P90[2], "%s seed %d: its land low as Earth's (median %.0f m, 90%% %.0f m)",
                    planetType, seed, m.p50, m.p90)
                self:check(m.p99 >= SEA_P99_LEAST * math.min(1, look.relief or 1) and m.top <= SEA_TOP_MOST,
                    "%s seed %d: its mountains a thin tail (99%% %.0f m, top %.0f m)", planetType, seed, m.p99,
                    m.top)
            end
            p50s[#p50s + 1], p90s[#p90s + 1] = m.p50, m.p90
        end
        byType[planetType] = { p50 = median(p50s), p90 = median(p90s) }
        Log.Info("PlanetHypsometryTest: %s: median p50 %.0f m, p90 %.0f m", planetType, byType[planetType].p50,
            byType[planetType].p90)
    end
    self:check(byType.Desert.p90 > byType.Terran.p90 and byType.Barren.p90 > byType.Terran.p90
        and byType.ColdRocky.p90 > byType.Rocky.p90,
        "dry worlds keep more relief (90%%: Desert %.0f m, Barren %.0f m, cold Rocky %.0f m; Terran %.0f m, "
        .. "Rocky %.0f m)", byType.Desert.p90, byType.Barren.p90, byType.ColdRocky.p90, byType.Terran.p90,
        byType.Rocky.p90)
end

function PlanetHypsometryTest:onInput(data)
    Application.onInput(self, data)
    self.frame = self.frame + 1
    if self.frame == 3 then
        self:run()
        Log.Info("PlanetHypsometryTest: %d checks passed, %d failed", self.passed, self.failed)
        self:quit()
    end
end

return PlanetHypsometryTest
