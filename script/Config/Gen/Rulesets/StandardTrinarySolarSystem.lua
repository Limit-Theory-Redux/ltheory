local StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem")

local Ruleset = DeepClone(StandardSolarSystem)
Ruleset.name = "StandardTrinarySolarSystem"

Ruleset.starSystems.count = { type = Enums.Gen.Rule.Fixed, value = 1 }
Ruleset.stars.count = { type = Enums.Gen.Rule.Fixed, value = 3 }
-- A close trinary: the stars 0.12 AU from the centre, a third of a turn apart (AU, as the orbits),
-- the planets round all three from 0.5 AU out.
Ruleset.stars.aspects.position = {
    type = Enums.Gen.Rule.Fixed,
    condition = {
        type = Enums.Gen.Condition.StarIndex,
        ranges = {
            { min = 1, max = 1, value = { x = 0, y = 0, z = 0.12 } },
            { min = 2, max = 2, value = { x = -0.104, y = 0, z = -0.06 } },
            { min = 3, max = 3, value = { x = 0.104, y = 0, z = -0.06 } }
        }
    },
    default = { x = 0, y = 0, z = 0 }
}
Ruleset.starSystems.aspects.metallicity = {
    type = Enums.Gen.Rule.Range,
    min = 0.03,
    max = 0.06,
    default = 0.04
}
Ruleset.planets.count = {
    type = Enums.Gen.Rule.Weighted,
    values = {
        { value = 1, weight = 0.2 },
        { value = 2, weight = 0.3 },
        { value = 3, weight = 0.3 },
        { value = 4, weight = 0.15 },
        { value = 5, weight = 0.05 }
    }
}
Ruleset.planets.aspects.orbitRadius = {
    type = Enums.Gen.Rule.Range,
    min = 0.7,
    max = 4.0
}
Ruleset.asteroidBelts.count = { type = Enums.Gen.Rule.Chance, value = 0.3 }

return Ruleset
