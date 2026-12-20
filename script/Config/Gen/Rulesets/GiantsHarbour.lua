local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")
local Frontier = require("Config.Gen.Rulesets.Frontier")

--- Giant's Harbour: a gas giant close in, the second station in its lee and
--- a crowd of moons around it (ice and frozen gases, each one a deposit), an
--- icy ring, and a deep gravity well to fly in: warp is slow there, and an
--- interdictor can pin you. The inner world and its ring keep the basic ores.
local Ruleset = DeepClone(Frontier)
Ruleset.name = "GiantsHarbour"

local T = Enums.Gen.PlanetTypes
local Ring = Enums.Gen.AsteroidRingTypes

Ruleset.planets.count = {
    type = Enums.Gen.Rule.Weighted,
    values = { { value = 3, weight = 0.5 }, { value = 4, weight = 0.5 } },
}
Ruleset.planets.aspects.orbitRadius = { type = Enums.Gen.Rule.Range, min = 0.9, max = 8.0 }
Ruleset.planets.aspects.type = PlanetTables.typeRule({ [1] = T.Rocky, [2] = T.GasGiant })
Ruleset.asteroidRings.aspects.type = PlanetTables.ringRule({ [1] = Ring.Rocky, [2] = Ring.Icy })

-- The giant's moons: four to six; the rest of the planets one at most
Ruleset.moons.count = {
    type = Enums.Gen.Rule.Custom,
    default = 0,
    ---@param rng RNG
    ---@param _rule Rule
    ---@param context GenerationContext
    ---@return integer
    fn = function(rng, _rule, context)
        if context:get("planetType") == T.GasGiant then return rng:getInt(4, 6) end
        return rng:getInt(0, 1)
    end,
}
Ruleset.moons.aspects.type = {
    type = Enums.Gen.Rule.Weighted,
    values = {
        { value = Enums.Gen.MoonTypes.Icy, weight = 0.65 },
        { value = Enums.Gen.MoonTypes.Rocky, weight = 0.35 },
    },
}

Ruleset.asteroidBelts.count = { type = Enums.Gen.Rule.Fixed, value = 1 }

return Ruleset
