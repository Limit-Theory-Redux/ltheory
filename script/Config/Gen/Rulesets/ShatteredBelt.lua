local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")
local Frontier = require("Config.Gen.Rulesets.Frontier")

--- Shattered Belt: a world that broke apart, or never formed. Three planets
--- on wide orbits and three dense belts in the gaps between them, the inner
--- ones the metal-rich rubble of a broken core. Ore everywhere, and little
--- else: a miner's start.
local Ruleset = DeepClone(Frontier)
Ruleset.name = "ShatteredBelt"

Ruleset.planets.count = { type = Enums.Gen.Rule.Fixed, value = 3 }
-- Wide apart, so each gap holds a belt (UniverseManager:_beltGaps)
Ruleset.planets.aspects.orbitRadius = { type = Enums.Gen.Rule.Range, min = 0.9, max = 9.0 }

Ruleset.asteroidBelts.count = { type = Enums.Gen.Rule.Fixed, value = 3 }
local B = Enums.Gen.AsteroidBeltTypes
Ruleset.asteroidBelts.aspects.type = {
    type = Enums.Gen.Rule.Custom,
    default = B.Metallic,
    ---@param rng RNG
    ---@param _rule Rule
    ---@param context GenerationContext
    ---@return string
    fn = function(rng, _rule, context)
        local orbit = context:get("beltOrbit") or 2.7
        local weights = orbit < 5.0 and { [B.Metallic] = 0.6, [B.Rocky] = 0.4 }
            or { [B.Rocky] = 0.5, [B.Icy] = 0.5 }
        return PlanetTables.pick(rng, weights) or B.Metallic
    end,
}
Ruleset.asteroidBelts.aspects.density = { type = Enums.Gen.Rule.Range, min = 0.7, max = 1.0, default = 0.85 }
Ruleset.asteroidBelts.aspects.width = { type = Enums.Gen.Rule.Range, min = 1.5, max = 5.0, default = 3.0 }

return Ruleset
