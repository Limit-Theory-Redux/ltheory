local PlanetShowcase = require("Config.Gen.Rulesets.PlanetShowcase")
local StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem")

local Rule, Stars = Enums.Gen.Rule, Enums.Gen.StarTypes

--- MenuSystem: the star system behind the main menu, another one on each start: one planet and its star,
--- as in PlanetShowcase, the star from orange to blue-white. Its planet is of a type that its star's light
--- allows (StandardSolarSystem's types by `insolation`): molten or bare round a hot star, with seas or
--- deserts round one like the Sun, icy or a giant round a dim one.
---@type Ruleset
local Ruleset = DeepClone(PlanetShowcase)
Ruleset.name = "MenuSystem"
Ruleset.stars.bodies = nil -- (each type's own, not the Sun's)
Ruleset.stars.aspects.type = { type = Rule.Weighted, values = {
    { value = Stars.K, weight = 0.3 },
    { value = Stars.G, weight = 0.35 },
    { value = Stars.F, weight = 0.2 },
    { value = Stars.A, weight = 0.15 },
} }
Ruleset.planets.aspects.type = DeepClone(StandardSolarSystem.planets.aspects.type)
-- The planet stands at its orbit's start. Its moons are off to one side of it, so that none comes between
-- the intro's camera, on the planet's night side, and the star.
Ruleset.moons.count = { type = Rule.Count, min = 1, max = 2 }
Ruleset.moons.aspects.longitudeOfAscendingNode = { type = Rule.Fixed, value = 0 }
Ruleset.moons.aspects.meanAnomaly = { type = Rule.Range, min = 50, max = 140 }

return Ruleset
