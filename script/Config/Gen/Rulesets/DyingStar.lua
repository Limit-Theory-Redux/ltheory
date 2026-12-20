local PlanetTables = require("Config.Gen.Rulesets.PlanetTables")
local Frontier = require("Config.Gen.Rulesets.Frontier")

--- Dying Star: an old red giant that swelled and scorched its inner worlds
--- to lava, desert and bare rock. Close in, the metal-rich belts and the
--- rare ores lie deep in its well, where the star's radiation burns a hull
--- that stays too long; further out, the survivors. A risk-for-reward start.
local Ruleset = DeepClone(Frontier)
Ruleset.name = "DyingStar"

local T = Enums.Gen.PlanetTypes
local Ring = Enums.Gen.AsteroidRingTypes
local B = Enums.Gen.AsteroidBeltTypes

Ruleset.stars.aspects.type = { type = Enums.Gen.Rule.Fixed, value = Enums.Gen.StarTypes.RedGiant }
Ruleset.starSystems.aspects.age = { type = Enums.Gen.Rule.Range, min = 7e9, max = 1e10, default = 8e9 }

Ruleset.planets.count = {
    type = Enums.Gen.Rule.Weighted,
    values = { { value = 3, weight = 0.4 }, { value = 4, weight = 0.4 }, { value = 5, weight = 0.2 } },
}
Ruleset.planets.aspects.orbitRadius = { type = Enums.Gen.Rule.Range, min = 0.9, max = 14.0 }
Ruleset.planets.aspects.type = {
    type = Enums.Gen.Rule.Custom,
    default = T.Barren,
    ---@param rng RNG
    ---@param _rule Rule
    ---@param context GenerationContext
    ---@return string
    fn = function(rng, _rule, context)
        local orbit = context:get("orbitRadius") or 1.0
        if context:get("planetIndex") == 1 then
            return PlanetTables.pick(rng, { [T.Barren] = 0.5, [T.Desert] = 0.5 }) or T.Barren
        end
        if orbit < 3.0 then
            return PlanetTables.pick(rng, { [T.Lava] = 0.4, [T.Barren] = 0.3, [T.Desert] = 0.3 }) or T.Lava
        end
        return PlanetTables.pick(rng, { [T.GasGiant] = 0.35, [T.Rocky] = 0.25, [T.Ocean] = 0.15, [T.Icy] = 0.25 }) or T.Rocky
    end,
}
Ruleset.asteroidRings.aspects.type = PlanetTables.ringRule({ [1] = Ring.Rocky })

Ruleset.asteroidBelts.count = { type = Enums.Gen.Rule.Fixed, value = 2 }
Ruleset.asteroidBelts.aspects.type = {
    type = Enums.Gen.Rule.Custom,
    default = B.Metallic,
    ---@param rng RNG
    ---@param _rule Rule
    ---@param context GenerationContext
    ---@return string
    fn = function(rng, _rule, context)
        local orbit = context:get("beltOrbit") or 2.7
        local weights = orbit < 6.0 and { [B.Metallic] = 0.75, [B.Rocky] = 0.25 }
            or { [B.Rocky] = 0.5, [B.Icy] = 0.5 }
        return PlanetTables.pick(rng, weights) or B.Metallic
    end,
}

return Ruleset
