local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")
local Frontier = require("Config.Gen.Rulesets.Frontier")

--- Frost Reach: a dim, cool star and wide, cold orbits. Past the first world
--- (a cold rock with a ring of the basic ores) it is ice worlds and ice
--- giants, icy moons and icy belts: water, hydrogen, helium and the frozen
--- gases in plenty, metal scarce. A fuel and volatiles start.
local Ruleset = DeepClone(Frontier)
Ruleset.name = "FrostReach"

local T = Enums.Gen.PlanetTypes
local Ring = Enums.Gen.AsteroidRingTypes
local B = Enums.Gen.AsteroidBeltTypes

Ruleset.stars.aspects.mass = { type = Enums.Gen.Rule.Range, min = 0.8, max = 0.9 }

Ruleset.planets.count = {
    type = Enums.Gen.Rule.Weighted,
    values = { { value = 3, weight = 0.35 }, { value = 4, weight = 0.4 }, { value = 5, weight = 0.25 } },
}
Ruleset.planets.aspects.orbitRadius = { type = Enums.Gen.Rule.Range, min = 1.2, max = 20.0 }
Ruleset.planets.aspects.type = {
    type = Enums.Gen.Rule.Custom,
    default = T.Icy,
    ---@param rng RNG
    ---@param _rule Rule
    ---@param context GenerationContext
    ---@return string
    fn = function(rng, _rule, context)
        if context:get("planetIndex") == 1 then return T.Rocky end
        return PlanetTables.pick(rng, { [T.Icy] = 0.4, [T.IceGiant] = 0.35, [T.Barren] = 0.15, [T.GasGiant] = 0.1 }) or T.Icy
    end,
}
Ruleset.asteroidRings.aspects.type = PlanetTables.ringRule({ [1] = Ring.Rocky })

Ruleset.moons.aspects.type = {
    type = Enums.Gen.Rule.Weighted,
    values = {
        { value = Enums.Gen.MoonTypes.Icy, weight = 0.85 },
        { value = Enums.Gen.MoonTypes.Rocky, weight = 0.15 },
    },
}

Ruleset.asteroidBelts.count = { type = Enums.Gen.Rule.Fixed, value = 2 }
Ruleset.asteroidBelts.aspects.type = { type = Enums.Gen.Rule.Fixed, value = B.Icy, default = B.Icy }

return Ruleset
