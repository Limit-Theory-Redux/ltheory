local OreData = require("Shared.Data.OreData")
local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")
local StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem")

--- Frontier: a quiet single-star system of three to six planets, the kind a
--- career starts in. Its innermost planet is always a temperate rocky world
--- with a rocky ring of the basic ores (the station by it has ore close by on
--- day one); the rest are whatever forms at their distance (PlanetTables),
--- with one or two asteroid belts in the gaps between them.
local Ruleset = DeepClone(StandardSolarSystem)
Ruleset.name = "Frontier"

-- A Sun-like star: no red giants or white dwarfs out here
Ruleset.stars.aspects.type = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.StarTypes.MainSequence }
Ruleset.starSystems.aspects.age = { type = Enums.Gen.Rule.Range, min = 2e9, max = 6e9, default = 4.6e9 }

Ruleset.planets.count = {
    type = Enums.Gen.Rule.Weighted,
    values = {
        { value = 3, weight = 0.25 },
        { value = 4, weight = 0.35 },
        { value = 5, weight = 0.25 },
        { value = 6, weight = 0.15 },
    }
}
-- The innermost at a temperate 0.9 AU, the outermost no further than 10
Ruleset.planets.aspects.orbitRadius = { type = Enums.Gen.Rule.Range, min = 0.9, max = 10.0 }
Ruleset.planets.aspects.type = PlanetTables.typeRule({ [1] = Enums.Gen.PlanetTypes.Rocky })
Ruleset.asteroidRings.aspects.type = PlanetTables.ringRule({ [1] = Enums.Gen.AsteroidRingTypes.Rocky })
Ruleset.asteroidRings.aspects.composition = {
    type = Enums.Gen.Rule.ByType,
    parentKey = "ringType",
    ---@type table<string, OreEntry[]>
    types = {
        [Enums.Gen.AsteroidRingTypes.Rocky] = OreData.composition("basic_rocky"),
        [Enums.Gen.AsteroidRingTypes.Icy] = OreData.composition("standard_ring_icy"),
    }
}

Ruleset.asteroidBelts.count = {
    type = Enums.Gen.Rule.Weighted,
    values = { { value = 1, weight = 0.6 }, { value = 2, weight = 0.4 } }
}

return Ruleset
