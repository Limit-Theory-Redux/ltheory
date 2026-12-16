-- Checks the rule evaluator's conditions: a Combined criterion's `min` and `max` bound what a Range
-- rule draws, a range condition's matching bounds do not, OrbitRadius, PlanetSize and StarMass draw
-- from their range's `from` and `to` as the other range conditions do, a condition missing its
-- bounds matches instead of failing, and a negative weight counts as none. Logs each failed check
-- and ends with a failure exit code.
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./bin/ltr Gen/RuleConditionsTest
local Application = require("States.Application")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local GenerationContext = require("Modules.CelestialObjects.Managers.UniverseManager.GenerationContext")
local Rulesets = require("Config.Gen.Rulesets")

---@class GenRuleConditionsTest: Application
local RuleConditionsTest = Subclass("GenRuleConditionsTest", Application)

function RuleConditionsTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Error("GenRuleConditionsTest: %s failed", what)
    end
end

---Whether `draws` values of `rule` under `context` all lie within `lo`..`hi`, and not all in one place.
function RuleConditionsTest:spans(rule, context, lo, hi, draws)
    local rng = RNG.Create(7)
    local min, max = math.huge, -math.huge
    for _ = 1, draws do
        local v = RuleEvaluator.evaluate(rng, rule, context, "spans")
        if type(v) ~= "number" or v < lo or v > hi then return false end
        min, max = math.min(min, v), math.max(max, v)
    end
    return max > min
end

function RuleConditionsTest:onInit()
    self.passed, self.failed = 0, 0

    local belts = Rulesets.StandardSolarSystem.asteroidBelts.aspects.orbitRadius
    local context = GenerationContext()
    context:set("starType", Enums.Gen.StarTypes.G)
    self:check(self:spans(belts, context, 1, 15, 300), "a G star's belt lies 1 to 15 AU out")

    local function ranged(condition)
        return { type = Enums.Gen.Rule.Range, min = 2, max = 3, condition = condition }
    end
    context = GenerationContext()
    context:set("density", 0.9)
    self:check(self:spans(ranged({ type = Enums.Gen.Condition.Combined, criteria = {
        { conditions = { { type = Enums.Gen.Condition.Density, min = 0.5, max = 1 } }, min = 20, max = 21 },
    } }), context, 20, 21, 50), "a Combined criterion with min and max draws between them")
    self:check(self:spans(ranged({ type = Enums.Gen.Condition.Combined, criteria = {
        { conditions = { { type = Enums.Gen.Condition.Density, min = 0.5, max = 1 } }, from = 30, to = 31 },
    } }), context, 30, 31, 50), "a Combined criterion with from and to draws between them")
    self:check(self:spans(ranged({ type = Enums.Gen.Condition.Density, ranges = { { min = 0.5, max = 1 } } }),
        context, 2, 3, 50), "a range condition's matching bounds are not what is drawn")
    local fromTo = { { min = 1, max = 3, from = 40, to = 41 } }
    for name, key in pairs({ OrbitRadius = "orbitRadius", PlanetSize = "planetSize", StarMass = "starMass" }) do
        local valued = GenerationContext()
        valued:set(key, 2)
        self:check(self:spans(ranged({ type = Enums.Gen.Condition[name], ranges = fromTo }), valued, 40, 41, 50),
            name .. "'s range draws between its from and to")
    end
    self:check(self:spans(ranged({ type = Enums.Gen.Condition.Combined, criteria = {
        { conditions = { { type = Enums.Gen.Condition.Density } }, min = 20, max = 21 },
    } }), context, 20, 21, 50), "a Combined condition without bounds matches")

    local weighted = { type = Enums.Gen.Rule.Weighted, values = {
        { value = "a", weight = -5 }, { value = "b", weight = 1 }, { value = "c", weight = 0 },
    } }
    local rng = RNG.Create(7)
    local onlyB = true
    for _ = 1, 100 do
        if RuleEvaluator.evaluateWeighted(rng, weighted.values, nil) ~= "b" then onlyB = false end
    end
    self:check(onlyB, "a negative weight counts as none")

    Log.Info("GenRuleConditionsTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return RuleConditionsTest
