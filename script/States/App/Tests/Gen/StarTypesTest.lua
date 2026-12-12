-- Checks the star types as the rulesets give them: every ruleset passes the validator and every type is
-- drawn somewhere; the standard star type rule draws every type by the system's age (red dwarfs the
-- most; hot O and B stars only in young systems, white dwarfs only in old ones); each type's body
-- within its bounds (dwarfs small, giants large) and its luminosity R^2 T^4; colours by temperature
-- (hot stars bluer, cool ones redder); names with their class ("G2 yellow dwarf"); and every
-- generated star with its type, temperature, look and a scale by its radius, the same twice for a
-- seed. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/StarTypesTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local UniverseManager = require("Modules.CelestialObjects.Managers").UniverseManager
local RulesetValidator = require("Modules.CelestialObjects.Managers.UniverseManager.RulesetValidator")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local StarLook = require("Modules.CelestialObjects.StarLook")
local StarBodies = require("Config.Gen.Rulesets.Shared.StarBodies")
local StarTypes = require("Config.UI.StarTypes")
local Blackbody = require("Shared.Rendering.Blackbody")
local Rulesets = require("Config.Gen.Rulesets")

---@class GenStarTypesTest: Application
local StarTypesTest = Subclass("GenStarTypesTest", Application)

local DRAWS = 4000  -- star type draws per system age
local BODIES = 200  -- bodies drawn per type
local SYSTEMS = 12  -- standard systems generated

function StarTypesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenStarTypesTest: " .. what .. " FAILED", ...)
    end
end

---The standard star type rule's draws in a system of `age` years: a count per type.
local function drawTypes(age)
    local rule = Rulesets.StandardSolarSystem.stars.aspects.type
    local rng = RNG.Create(math.floor(age / 1e6) + 17)
    local counts = {}
    for _ = 1, DRAWS do
        local context = GenerationContext()
        context:set("systemAge", age)
        local t = RuleEvaluator.evaluate(rng, rule, context, "stars.aspects.type")
        counts[t] = (counts[t] or 0) + 1
    end
    return counts
end

function StarTypesTest:checkRules()
    local problems = RulesetValidator.validateAll(Rulesets)
    for _, p in ipairs(problems) do Log.Warn("GenStarTypesTest: %s", p) end
    self:check(#problems == 0, "every ruleset passing the validator (%d problems)", #problems)

    local T = Enums.Gen.StarTypes
    local young, middle, old = drawTypes(5e8), drawTypes(4.6e9), drawTypes(1e10)
    local seen = {}
    for _, counts in ipairs({ young, middle, old }) do
        for t in pairs(counts) do seen[t] = true end
    end
    local line = {}
    for _, shown in ipairs(StarTypes.order) do
        line[#line + 1] = string.format("%s %d/%d/%d", shown.type, young[shown.type] or 0,
            middle[shown.type] or 0, old[shown.type] or 0)
    end
    Log.Info("GenStarTypesTest: young/middle/old draws: %s", table.concat(line, ", "))
    for _, t in pairs(T) do
        self:check(seen[t], "star type %s drawn at some system age", t)
    end
    local function most(counts)
        local best, n = nil, -1
        for t, c in pairs(counts) do if c > n then best, n = t, c end end
        return best
    end
    self:check(most(young) == T.M and most(middle) == T.M and most(old) == T.M, "red dwarfs the most at every age")
    self:check((young[T.O] or 0) > 0 and (old[T.O] or 0) == 0 and (old[T.B] or 0) == 0,
        "O stars in young systems, no O or B stars in old ones (%d young, %d old)", young[T.O] or 0, old[T.O] or 0)
    self:check((young[T.WhiteDwarf] or 0) == 0 and (old[T.WhiteDwarf] or 0) > (middle[T.WhiteDwarf] or 0),
        "white dwarfs only in older systems, more in the oldest")
end

function StarTypesTest:checkBodies()
    local bad, lumBad = 0, 0
    local meanKelvin, meanRadius = {}, {}
    for _, t in pairs(Enums.Gen.StarTypes) do
        local body = StarLook.body(nil, t)
        self:check(StarBodies[t] ~= nil, "star type %s with a body", t)
        local rng = RNG.Create(#t * 31 + 5)
        local sumK, sumR = 0, 0
        for _ = 1, BODIES do
            local context = GenerationContext()
            context:set("starType", t)
            local k = RuleEvaluator.evaluate(rng, body.temperature, context, t)
            local r = RuleEvaluator.evaluate(rng, body.radius, context, t)
            local m = RuleEvaluator.evaluate(rng, body.mass, context, t)
            if not (k and r and m and k > 0 and r > 0 and m > 0) then bad = bad + 1 end
            sumK, sumR = sumK + (k or 0), sumR + (r or 0)
            local look = StarLook.draw(rng, body.look or {}, context, k or 5772, t)
            for _, key in ipairs({ "granules", "spots", "activity", "limb", "style" }) do
                local v = look[key]
                if type(v) ~= "number" or v < 0 or v > 1 then
                    bad = bad + 1
                    Log.Warn("GenStarTypesTest: a %s star's %s is %s", t, key, tostring(v))
                end
            end
            local l = StarLook.luminosity(r or 1, k or 5772)
            if math.abs(l - (r or 1) ^ 2 * ((k or 5772) / 5772) ^ 4) > 1e-9 * l then lumBad = lumBad + 1 end
        end
        meanKelvin[t], meanRadius[t] = sumK / BODIES, sumR / BODIES
    end
    self:check(bad == 0, "every star body and look within its bounds (%d out)", bad)
    self:check(lumBad == 0, "luminosity as R^2 T^4 (%d off)", lumBad)

    local T = Enums.Gen.StarTypes
    local order = { T.M, T.K, T.G, T.F, T.A, T.B, T.O }
    local rising = true
    for i = 2, #order do rising = rising and meanKelvin[order[i]] > meanKelvin[order[i - 1]] end
    self:check(rising, "main-sequence classes hotter from M to O")
    self:check(meanRadius[T.WhiteDwarf] < 0.05 and meanRadius[T.BrownDwarf] < 0.2, "dwarf remnants tiny")
    self:check(meanRadius[T.RedGiant] > 5 and meanRadius[T.Supergiant] > meanRadius[T.RedGiant],
        "giants large, supergiants larger (%.1f, %.1f solar radii)", meanRadius[T.RedGiant], meanRadius[T.Supergiant])

    -- Colours: blue over red rising with temperature; the Sun near white, a red dwarf orange-red.
    local last = -1
    local monotonic = true
    for _, k in ipairs({ 1000, 2000, 3000, 4000, 5000, 5772, 7000, 10000, 20000, 40000 }) do
        local r, _, b = Blackbody.rgb(k)
        local ratio = b / math.max(r, 1e-6)
        monotonic = monotonic and ratio >= last
        last = ratio
    end
    self:check(monotonic, "colours bluer as the temperature rises")
    local sr, sg, sb = Blackbody.rgb(5772)
    self:check(sr == 1 and sg > 0.8 and sb > 0.7, "the Sun nearly white (%.2f %.2f %.2f)", sr, sg, sb)
    local mr, mg, mb = Blackbody.rgb(3000)
    self:check(mr == 1 and mg < 0.6 and mb < 0.3, "a red dwarf orange-red (%.2f %.2f %.2f)", mr, mg, mb)

    self:check(StarTypes.label(T.G, 5772) == "G2 yellow dwarf", "the Sun named %s", StarTypes.label(T.G, 5772))
    self:check(StarTypes.label(T.M, 3000) == "M6 red dwarf", "a 3000 K red dwarf named %s", StarTypes.label(T.M, 3000))
    self:check(StarTypes.label(T.WhiteDwarf, 20000) == "White dwarf", "a white dwarf named %s",
        StarTypes.label(T.WhiteDwarf, 20000))
    for _, t in pairs(T) do
        self:check(StarTypes[t] ~= nil, "star type %s with a name", t)
    end
end

---The stars of a universe generated from `ruleset` with `seed`: their type, temperature, radius (from
---their scale), luminosity and look. The universe is destroyed after.
local function starsOf(ruleset, seed)
    local universe = UniverseManager:createUniverse(ruleset, seed)
    local stars = {}
    for entity in Registry:view(CelestialComponents.Star) do
        local t = entity:get(CoreComponents.Type)
        local temp = entity:get(CelestialComponents.Temperature)
        local lum = entity:get(CelestialComponents.Luminosity)
        local gen = entity:get(CelestialComponents.Gen.Star)
        stars[#stars + 1] = {
            type = t and t:getSubtype(), temperature = temp and temp:getTemperature(),
            radius = entity:get(PhysicsComponents.Transform):getScale() / ScaleConfig:solarRadiiToGameUnits(1, "star"),
            luminosity = lum and lum:getLuminosity(), look = gen and gen:getLook(),
        }
    end
    if universe then Registry:destroyEntity(universe, Enums.Registry.EntityDestroyMode.DestroyChildren) end
    return stars
end

function StarTypesTest:checkGenerated()
    local total, bad = 0, 0
    for seed = 1, SYSTEMS do
        for _, s in ipairs(starsOf(Rulesets.StandardSolarSystem, seed)) do
            total = total + 1
            local ok = s.type and Enums.Gen.StarTypes[s.type] and s.temperature and s.look and s.luminosity
                and math.abs(s.luminosity - StarLook.luminosity(s.radius, s.temperature)) < 1e-3 * s.luminosity
                and s.look.temperature == s.temperature
            if not ok then
                bad = bad + 1
                Log.Warn("GenStarTypesTest: a generated star: %s", table.tostring(s))
            end
        end
    end
    Log.Info("GenStarTypesTest: %d stars in %d systems", total, SYSTEMS)
    self:check(total >= SYSTEMS, "a star in every standard system (%d)", total)
    self:check(bad == 0, "every star with its type, temperature, luminosity and look (%d not)", bad)

    -- The Sun of the showcase ruleset: a G2 star of one solar radius and luminosity.
    local sun = starsOf(Rulesets.PlanetShowcase, 3)[1]
    self:check(sun and sun.type == Enums.Gen.StarTypes.G and sun.temperature == 5772
        and math.abs(sun.luminosity - 1) < 1e-6, "the showcase's Sun a G star at 5772 K and 1 sun")

    local a, b = starsOf(Rulesets.StandardSolarSystem, 5), starsOf(Rulesets.StandardSolarSystem, 5)
    local same = #a == #b and #a > 0
    for i = 1, math.min(#a, #b) do
        same = same and a[i].type == b[i].type and a[i].temperature == b[i].temperature
            and a[i].look.seed == b[i].look.seed and a[i].look.spots == b[i].look.spots
    end
    self:check(same, "a seed giving the same stars and looks twice")
end

function StarTypesTest:onInit()
    self.passed, self.failed = 0, 0
    self:checkRules()
    self:checkBodies()
    self:checkGenerated()
    Log.Info("GenStarTypesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return StarTypesTest
