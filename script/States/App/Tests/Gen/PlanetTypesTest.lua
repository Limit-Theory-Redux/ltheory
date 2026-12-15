-- Checks the planet and moon types and their looks as the rulesets give them: every ruleset passes
-- the validator and every type is drawn somewhere; across many standard systems every type appears,
-- each where its rules place it (lava worlds hotter than rocky ones, rocky ones hotter than ice
-- giants; volcanic and hazy moons round giants), with its body (giants large, airless worlds without
-- sky or clouds, captured moons small and lumpy) and a look within its bounds; and a seed gives the
-- same planets, moons and looks twice. Logs each failed check and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/PlanetTypesTest
local Application = require("States.Application")
local Registry = require("Core.ECS.Registry")
local UniverseManager = require("Modules.CelestialObjects.Managers").UniverseManager
local RulesetValidator = require("Modules.CelestialObjects.Managers.UniverseManager.RulesetValidator")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local CoreComponents = require("Modules.Core.Components")
local PhysicsComponents = require("Modules.Physics.Components")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
local PlanetTypes = require("Config.UI.PlanetTypes")
local Rulesets = require("Config.Gen.Rulesets")

---@class GenPlanetTypesTest: Application
local PlanetTypesTest = Subclass("GenPlanetTypesTest", Application)

local SYSTEMS = 80 -- standard systems generated

function PlanetTypesTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("GenPlanetTypesTest: " .. what .. " FAILED", ...)
    end
end

---The planets of a universe generated from `ruleset` with `seed`, and their moons: their type,
---temperature, size (Earth radii), whether they have air, and their look (a moon: its planet's type
---as well). The universe is destroyed after.
local function planetsOf(ruleset, seed)
    local universe = UniverseManager:createUniverse(ruleset, seed)
    local planets, moons = {}, {}
    for entity in Registry:view(CelestialComponents.Planet) do
        local children = entity:get(CoreComponents.Children)
        for child in children and children:iterChildren() or function() end do
            if child:get(CelestialComponents.Moon) then
                local t = child:get(CoreComponents.Type)
                local gen = child:get(CelestialComponents.Gen.Moon)
                local scale = child:get(PhysicsComponents.Transform):getScale()
                moons[#moons + 1] = {
                    type = t and t:getSubtype(), planet = entity:get(CoreComponents.Type):getSubtype(),
                    size = scale / ScaleConfig:earthRadiiToGameUnits(1, "moon"), look = gen and gen:getLook(),
                }
            end
        end
        local t = entity:get(CoreComponents.Type)
        local temp = entity:get(CelestialComponents.Temperature)
        local gen = entity:get(CelestialComponents.Gen.Planet)
        local scale = entity:get(PhysicsComponents.Transform):getScale()
        planets[#planets + 1] = {
            type = t and t:getSubtype(), temperature = temp and temp:getTemperature(),
            size = scale / ScaleConfig:earthRadiiToGameUnits(1, "planet"),
            air = entity:get(CelestialComponents.Atmosphere) ~= nil, look = gen and gen:getLook(),
        }
    end
    if universe then Registry:destroyEntity(universe, Enums.Registry.EntityDestroyMode.DestroyChildren) end
    return planets, moons
end

---Checks the moons: every type appears, each round the planets its rules put it by, with its body
---and a look within its bounds.
function PlanetTypesTest:checkMoons(moons)
    local M, P = Enums.Gen.MoonTypes, Enums.Gen.PlanetTypes
    local counts, bad, misplaced = {}, 0, 0
    for _, m in ipairs(moons) do
        counts[m.type] = (counts[m.type] or 0) + 1
        local look = m.look
        if not look then
            bad = bad + 1
        else
            for _, key in ipairs({ "maria", "rays", "lumpy", "craters", "cracks", "lava", "volcanoes", "haze" }) do
                local v = look[key]
                if type(v) ~= "number" or v < 0 or v > 1 then
                    bad = bad + 1
                    Log.Warn("GenPlanetTypesTest: a %s moon's %s is %s", tostring(m.type), key, tostring(v))
                end
            end
            local hazy = m.type == M.Hazy
            if hazy ~= (look.air > 0) then bad = bad + 1 end
            if (m.type == M.Captured) ~= (look.lumpy > 0) then bad = bad + 1 end
        end
        if m.type == M.Captured and m.size > 0.061 then
            bad = bad + 1
            Log.Warn("GenPlanetTypesTest: a captured moon of %.3f Earth radii", m.size)
        end
        local giant = m.planet == P.GasGiant or m.planet == P.IceGiant
        if (m.type == M.Volcanic or m.type == M.Hazy) and not giant then
            misplaced = misplaced + 1
            Log.Warn("GenPlanetTypesTest: a %s moon round a %s planet", m.type, tostring(m.planet))
        end
    end
    local line = {}
    for _, shown in ipairs(PlanetTypes.moons) do
        line[#line + 1] = string.format("%s %d", shown.type, counts[shown.type] or 0)
    end
    Log.Info("GenPlanetTypesTest: %d moons: %s", #moons, table.concat(line, ", "))
    for _, t in pairs(M) do
        self:check(counts[t] ~= nil, "moon type %s appearing in %d standard systems", t, SYSTEMS)
    end
    self:check(bad == 0, "every moon's body and look fitting its type (%d not)", bad)
    self:check(misplaced == 0, "volcanic and hazy moons only round giants (%d not)", misplaced)
end

function PlanetTypesTest:onInit()
    self.passed, self.failed = 0, 0

    local problems = RulesetValidator.validateAll(Rulesets)
    for _, p in ipairs(problems) do Log.Warn("GenPlanetTypesTest: ruleset problem: %s", p) end
    self:check(#problems == 0, "every ruleset passing the validator (%d problems)", #problems)

    local byType, total = {}, 0
    local lookBad, bodyBad = 0, 0
    local allMoons = {}
    for seed = 1, SYSTEMS do
        local planets, moons = planetsOf(Rulesets.StandardSolarSystem, seed)
        for _, m in ipairs(moons) do allMoons[#allMoons + 1] = m end
        for _, p in ipairs(planets) do
            total = total + 1
            local stats = byType[p.type] or { count = 0, temperature = 0 }
            byType[p.type] = stats
            stats.count = stats.count + 1
            stats.temperature = stats.temperature + (p.temperature or 0)
            local look = p.look
            if not look then
                lookBad = lookBad + 1
            else
                for _, key in ipairs({ "ocean", "ice", "lava", "volcanoes", "clouds", "haze", "craters", "storms",
                    "cracks" }) do
                    local v = look[key]
                    if type(v) ~= "number" or v < 0 or v > 1 then
                        lookBad = lookBad + 1
                        Log.Warn("GenPlanetTypesTest: a %s planet's %s is %s", tostring(p.type), key, tostring(v))
                    end
                end
                -- Its lava glows as a black body hot enough to see.
                if (look.lava or 0) > 0 and not (type(look.lavaHeat) == "number" and look.lavaHeat >= 1000
                        and look.lavaHeat <= 4000) then
                    lookBad = lookBad + 1
                    Log.Warn("GenPlanetTypesTest: a %s planet's lavaHeat is %s", tostring(p.type),
                        tostring(look.lavaHeat))
                end
                if not p.air and (look.air ~= 0 or look.clouds ~= 0) then bodyBad = bodyBad + 1 end
            end
            local giant = p.type == Enums.Gen.PlanetTypes.GasGiant or p.type == Enums.Gen.PlanetTypes.IceGiant
            if giant and p.size < 3 or not giant and p.size > 2.5 then
                bodyBad = bodyBad + 1
                Log.Warn("GenPlanetTypesTest: a %s planet of %.2f Earth radii", tostring(p.type), p.size)
            end
        end
    end
    local line = {}
    for _, shown in ipairs(PlanetTypes.order) do
        local s = byType[shown.type]
        line[#line + 1] = string.format("%s %d", shown.type, s and s.count or 0)
    end
    Log.Info("GenPlanetTypesTest: %d planets in %d systems: %s", total, SYSTEMS, table.concat(line, ", "))
    for _, t in pairs(Enums.Gen.PlanetTypes) do
        self:check(byType[t] ~= nil, "planet type %s appearing in %d standard systems", t, SYSTEMS)
    end
    self:check(lookBad == 0, "every planet's look within its bounds (%d out)", lookBad)
    self:check(bodyBad == 0, "every planet's body fitting its type and air (%d not)", bodyBad)
    self:checkMoons(allMoons)

    local function mean(t)
        local s = byType[t]
        return s and s.temperature / s.count or 0
    end
    local T = Enums.Gen.PlanetTypes
    self:check(mean(T.Lava) > mean(T.Rocky), "lava worlds hotter than rocky ones (%.0f K, %.0f K)",
        mean(T.Lava), mean(T.Rocky))
    self:check(mean(T.Rocky) > mean(T.IceGiant), "rocky worlds hotter than ice giants (%.0f K, %.0f K)",
        mean(T.Rocky), mean(T.IceGiant))
    self:check(mean(T.Rocky) > mean(T.Icy), "rocky worlds hotter than ice worlds (%.0f K, %.0f K)",
        mean(T.Rocky), mean(T.Icy))

    -- A seed gives the same planets, moons and looks twice.
    local a, am = planetsOf(Rulesets.StandardSolarSystem, 7)
    local b, bm = planetsOf(Rulesets.StandardSolarSystem, 7)
    local same = #a == #b and #a > 0 and #am == #bm
    for i = 1, math.min(#am, #bm) do
        local la, lb = am[i].look, bm[i].look
        same = same and am[i].type == bm[i].type and la and lb and la.seed == lb.seed and la.low.x == lb.low.x
    end
    for i = 1, math.min(#a, #b) do
        local la, lb = a[i].look, b[i].look
        same = same and a[i].type == b[i].type and la and lb and la.seed == lb.seed and la.ocean == lb.ocean
            and la.low.x == lb.low.x
    end
    self:check(same, "a seed giving the same planets, moons and looks twice")

    Log.Info("GenPlanetTypesTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return PlanetTypesTest
