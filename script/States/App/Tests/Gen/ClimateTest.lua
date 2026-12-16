-- Checks the climate model (`Climate`) against worlds whose climates are known, and the climates
-- generation gives:
-- - Earth: its mean, its equator's and its poles' annual means, its Hadley cells' reach, its land's
--   and its sea's seasons at 60 degrees, its ice line and its share of liquid water, each within a range
--   of what is observed;
-- - Mars: its mean and its equator's, no liquid water, and its far wider seasons;
-- - Venus: its mean, and its surface the same temperature everywhere;
-- - in its ordering: a world tilted past 54 degrees warms its poles more than its equator through
--   the year, an upright one has no seasons, a faster turn chills its poles and narrows its Hadley
--   cells, a greenhouse warms it;
-- - a tidally locked world with air: its lit and dark halves apart by what GCMs give (Turbet et al.
--   2016, the THAI comparison), its substellar point the hottest; one without air: a night of only
--   its own inner heat and a substellar point in radiative equilibrium;
-- - every solve gives out the heat it takes in;
-- - generated systems: every planet with a surface has a climate and no giant has one, every value is
--   finite, the toxic worlds' greenhouses make them the hottest and the same seed gives the same
--   climates.
-- Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/ClimateTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local UniverseManager = require("Modules.CelestialObjects.Managers").UniverseManager
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents = require("Modules.Core.Components")
local Climate = require("Modules.CelestialObjects.Climate")
local Rulesets = require("Config.Gen.Rulesets")

---@class GenClimateTest: Application
local ClimateTest = Subclass("GenClimateTest", Application)

local SYSTEMS = 40 -- standard systems generated
local SIGMA = 5.6704e-8

local EARTH = {
    flux = 1361, albedo = 0.3, greenhouse = 0.84, pressure = 1, ocean = 0.71, tilt = 23.44, day = 24,
    year = 8766, eccentricity = 0.0167, radius = 6.371e6, gravity = 9.81,
}
local MARS = {
    flux = 586, albedo = 0.25, greenhouse = 0.13, pressure = 0.006, ocean = 0, tilt = 25.2, day = 24.6,
    year = 16488, eccentricity = 0.093, radius = 3.39e6, gravity = 3.71,
}
local VENUS = {
    flux = 2601, albedo = 0.77, greenhouse = 140, pressure = 92, ocean = 0, tilt = 177, day = 2802,
    year = 5393, eccentricity = 0.007, radius = 6.05e6, gravity = 8.87,
}
-- Proxima Centauri b as an aquaplanet with Earth's air (Turbet et al. 2016).
local LOCKED = {
    flux = 0.65 * 1361, albedo = 0.3, greenhouse = 0.84, pressure = 1, ocean = 0.7, tilt = 0, day = 267,
    year = 267, radius = 7.1e6, gravity = 10.8, locked = true,
}
local AIRLESS_LOCKED = {
    flux = 1361, albedo = 0.1, greenhouse = 0, pressure = 0, ocean = 0, tilt = 0, day = 500, year = 500,
    radius = 3e6, gravity = 5, locked = true,
}

function ClimateTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenClimateTest: " .. what .. " FAILED", ...)
    end
end

---A copy of `inputs` with `changes`.
local function with(inputs, changes)
    local copy = {}
    for k, v in pairs(inputs) do copy[k] = v end
    for k, v in pairs(changes) do copy[k] = v end
    return copy
end

---The band of `summary` nearest `angle` (degrees): its temperature, its land's and its sea's swing.
local function at(summary, angle)
    local best, index = math.huge, 1
    for i, a in ipairs(summary.angles) do
        if math.abs(a - angle) < best then best, index = math.abs(a - angle), i end
    end
    return summary.temperature[index], summary.swing[index], summary.seaSwing[index]
end

---Whether `v` is within `lo`..`hi`.
local function within(v, lo, hi)
    return type(v) == "number" and v >= lo and v <= hi
end

---Whether the heat `summary` gives out is within a hundredth of what `inputs` take in.
local function balanced(inputs, summary)
    local out = 0
    for _, t in ipairs(summary.temperature) do out = out + t ^ 4 end
    out = out / #summary.temperature * SIGMA / (1 + 0.75 * inputs.greenhouse)
    local ecc = inputs.eccentricity or 0
    local taken = inputs.flux / math.sqrt(1 - ecc * ecc) / 4 * (1 - inputs.albedo) + 0.09
    return math.abs(out - taken) <= 0.01 * taken
end

function ClimateTest:checkKnownWorlds()
    local earth = Climate.solve(EARTH)
    local _, land60, sea60 = at(earth, 60)
    Log.Info("GenClimateTest: Earth mean %.1f K, equator %.1f, poles %.1f, Hadley %.1f deg, 60N land %.1f sea %.1f, "
        .. "ice line %.1f deg, liquid %.2f", earth.mean, earth.equator, earth.pole, earth.hadley, land60, sea60,
        earth.iceLine, earth.liquid)
    self:check(within(earth.mean, 283, 292), "Earth's mean near 288 K (%.1f)", earth.mean)
    self:check(within(earth.equator, 295, 305), "Earth's equator near 299 K (%.1f)", earth.equator)
    self:check(within(earth.equator - earth.pole, 35, 75), "Earth's poles 35 to 75 K below its equator (%.1f)",
        earth.equator - earth.pole)
    self:check(within(earth.hadley, 25, 35), "Earth's Hadley cells reaching about 30 degrees (%.1f)", earth.hadley)
    self:check(within(land60, 30, 65), "Earth's land at 60 degrees swinging 30 to 65 K a year (%.1f)", land60)
    self:check(within(sea60, 2, 15), "Earth's sea at 60 degrees swinging 2 to 15 K a year (%.1f)", sea60)
    self:check(within(earth.iceLine, 55, 75), "Earth's ice from 55 to 75 degrees (%.1f)", earth.iceLine)
    self:check(earth.liquid > 0.6, "most of Earth holding liquid water (%.2f)", earth.liquid)

    local mars = Climate.solve(MARS)
    local _, marsLand60 = at(mars, 60)
    Log.Info("GenClimateTest: Mars mean %.1f K, equator %.1f, 60N swing %.1f", mars.mean, mars.equator, marsLand60)
    self:check(within(mars.mean, 200, 225), "Mars's mean near 210 K (%.1f)", mars.mean)
    self:check(within(mars.equator, 210, 235), "Mars's equator near 220 K (%.1f)", mars.equator)
    self:check(mars.liquid == 0, "no liquid water on Mars (%.2f)", mars.liquid)
    self:check(marsLand60 > 60 and marsLand60 > land60, "Mars's seasons wider than Earth's (%.1f)", marsLand60)

    local venus = Climate.solve(VENUS)
    Log.Info("GenClimateTest: Venus mean %.1f K, equator %.1f, poles %.1f", venus.mean, venus.equator, venus.pole)
    self:check(within(venus.mean, 700, 760), "Venus's mean near 737 K (%.1f)", venus.mean)
    self:check(math.abs(venus.equator - venus.pole) < 5, "Venus the same temperature everywhere (%.1f K apart)",
        venus.equator - venus.pole)

    local tilted = Climate.solve(with(EARTH, { tilt = 80 }))
    self:check(tilted.pole > tilted.equator, "a world tilted 80 degrees warmest at its poles (%.1f, %.1f)",
        tilted.pole, tilted.equator)
    local upright = Climate.solve(with(EARTH, { tilt = 0 }))
    local _, uprightSwing = at(upright, 60)
    self:check(uprightSwing == 0, "an upright world without seasons (%.1f)", uprightSwing)
    local fast = Climate.solve(with(EARTH, { day = 8 }))
    self:check(fast.pole < earth.pole and fast.hadley < earth.hadley,
        "a faster turn chilling the poles (%.1f) and narrowing the Hadley cells (%.1f)", fast.pole, fast.hadley)
    local bare = Climate.solve(with(EARTH, { greenhouse = 0 }))
    self:check(bare.mean < earth.mean - 20, "a greenhouse warming its world (%.1f without)", bare.mean)

    local locked = Climate.solve(LOCKED)
    Log.Info("GenClimateTest: locked world day %.1f K, night %.1f, substellar %.1f, antistellar %.1f",
        locked.day, locked.night, locked.substellar, locked.pole)
    self:check(within(locked.day - locked.night, 50, 130), "a locked world's halves 50 to 130 K apart (%.1f)",
        locked.day - locked.night)
    local hottest, coldest = -math.huge, math.huge
    for _, t in ipairs(locked.temperature) do hottest, coldest = math.max(hottest, t), math.min(coldest, t) end
    self:check(locked.substellar == hottest and locked.pole == coldest,
        "a locked world hottest under its star and coldest opposite it")
    local airless = Climate.solve(AIRLESS_LOCKED)
    self:check(airless.night < 60, "an airless locked world's night near its inner heat's (%.1f)", airless.night)
    self:check(within(airless.substellar, 350, 400), "its substellar point near 382 K (%.1f)", airless.substellar)

    local unbalanced = 0
    for _, inputs in ipairs({ EARTH, MARS, VENUS, LOCKED, AIRLESS_LOCKED, with(EARTH, { tilt = 80 }) }) do
        if not balanced(inputs, Climate.solve(inputs)) then unbalanced = unbalanced + 1 end
    end
    self:check(unbalanced == 0, "every solve giving out the heat it takes in (%d not)", unbalanced)
end

---The planets of a standard universe from `seed`: their type, whether they are giants, and their climate.
local function planetsOf(seed)
    local universe = UniverseManager:createUniverse(Rulesets.StandardSolarSystem, seed)
    local planets = {}
    for entity in Registry:view(CelestialComponents.Planet) do
        local climate = entity:get(CelestialComponents.Climate)
        planets[#planets + 1] = {
            type = entity:get(CoreComponents.Type):getSubtype(),
            inputs = climate and climate:getInputs(),
            summary = climate and climate:getSummary(),
        }
    end
    if universe then Registry:destroyEntity(universe, Enums.Registry.EntityDestroyMode.DestroyChildren) end
    return planets
end

function ClimateTest:checkGenerated()
    local P = Enums.Gen.PlanetTypes
    local missing, unbalanced, bad, total = 0, 0, 0, 0
    local hottestOther, hottestType, coolestToxic, toxics = 0, nil, math.huge, 0
    for seed = 1, SYSTEMS do
        for _, p in ipairs(planetsOf(seed)) do
            total = total + 1
            local giant = p.type == P.GasGiant or p.type == P.IceGiant
            if giant ~= (p.summary == nil) then missing = missing + 1 end
            local s = p.summary
            if s then
                for _, list in ipairs({ s.temperature, s.swing, s.seaSwing }) do
                    for _, v in ipairs(list) do
                        if v ~= v or v == math.huge or v < 0 then bad = bad + 1 end
                    end
                end
                if not balanced(p.inputs, s) then unbalanced = unbalanced + 1 end
                if p.type == P.Toxic then
                    toxics, coolestToxic = toxics + 1, math.min(coolestToxic, s.mean)
                elseif s.mean > hottestOther then
                    hottestOther, hottestType = s.mean, p.type
                end
            end
        end
    end
    Log.Info("GenClimateTest: %d planets; toxic worlds from %.0f K; the hottest other, a %s world, %.0f K", total,
        coolestToxic, tostring(hottestType), hottestOther)
    self:check(missing == 0, "every planet with a surface with a climate, and no giant (%d not)", missing)
    self:check(bad == 0, "every generated climate's values finite and above 0 K (%d not)", bad)
    self:check(unbalanced == 0, "every generated climate giving out the heat it takes in (%d not)", unbalanced)
    self:check(toxics > 0 and coolestToxic > 450, "toxic worlds' greenhouses keeping them above 450 K (%.0f)",
        coolestToxic)

    local first, again = planetsOf(7), planetsOf(7)
    local same = #first == #again
    for i, p in ipairs(first) do
        local q = again[i]
        if not q or (p.summary and (not q.summary or p.summary.mean ~= q.summary.mean)) then same = false end
    end
    self:check(same, "a seed giving the same climates")
end

function ClimateTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkKnownWorlds()
    self:checkGenerated()
    Log.Info("GenClimateTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return ClimateTest
