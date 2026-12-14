-- Rulesets reference Items registry entries (e.g. Items.RawMaterials.SilicateOre),
-- so ItemDefs must be loaded first to populate the registry.
require("Shared.Definitions.ItemDefs")

return {
    StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem"),
    StandardBinarySolarSystem = require("Config.Gen.Rulesets.StandardBinarySolarSystem"),
    StandardTrinarySolarSystem = require("Config.Gen.Rulesets.StandardTrinarySolarSystem"),
    SinglePlanetWithBelt = require("Config.Gen.Rulesets.SinglePlanetWithBelt"),
    PlanetShowcase = require("Config.Gen.Rulesets.PlanetShowcase"),
    -- Galaxy rulesets (a `galaxy` section; `Shared/Galaxy/GalaxyGenerator`). Their systems' rulesets
    -- are the ones above, by name.
    Galaxies = {
        StandardGalaxy = require("Config.Gen.Rulesets.Galaxy.StandardGalaxy"),
        StandardGalaxy3D = require("Config.Gen.Rulesets.Galaxy.StandardGalaxy3D"),
    },
    -- What a signal's site holds (`Modules/Sites/Managers/SiteGenerators`).
    Sites = {
        Standard = require("Config.Gen.Rulesets.Sites.StandardSites"),
    },
    Tests = {
        TwoAsteroidsOnePlayerShip = require("Config.Gen.Rulesets.Tests.TwoAsteroidsOnePlayerShip")
    }
}

---@class Rule
---@field type GenRule
---@field min? number
---@field max? number
---@field value? any
---@field values? { value: any, weight: number }[]
---@field fn? fun(rng: RNG, rule: Rule, context: GenerationContext): any
---@field condition? Condition
---@field default? any
---@field types? table<string, any> ByType: the value for each type
---@field parentKey? string ByType: the context key that holds the type, when `value` gives none

---@class Condition
---@field type GenCondition
---@field ranges? ConditionRange[]
---@field types? table<integer, { min?: number, max?: number, chance?: number, weights?: table<integer, number> }>

---@class ConditionRange
---@field min number
---@field max number
---@field minSize? number
---@field maxSize? number
---@field minTemp? number
---@field maxTemp? number
---@field minGravity? number
---@field maxGravity? number
---@field minWidth? number
---@field maxWidth? number
---@field minDensity? number
---@field maxDensity? number
---@field minDistance? number
---@field maxDistance? number
---@field minLuminosity? number
---@field maxLuminosity? number
---@field weights? table<integer, number>
---@field itemWeights? table<integer, table<string, number>>
---@field value? any

---@class Ruleset
---@field name string
---@field seed? integer
---@field starSystems StarSystemRules
---@field stars StarRules
---@field planets PlanetRules
---@field moons MoonRules
---@field asteroidRings RingRules
---@field asteroidBelts AsteroidBeltRules
---@field starZoneRadius Rule
---@field overrides? { universe?: EntityOverride[], starSystem?: EntityOverride[] }

---@class EntityOverride
---@field type string
---@field position? Position
---@field components? table<string, any>

---@class StarSystemRules
---@field count Rule
---@field aspects { age: Rule, metallicity: Rule, stability: Rule }

---@class StarRules
---@field count Rule
---@field aspects { type: Rule, position: Rule }
---@field bodies? table<string, table> each type's temperature, radius, mass and look rules
---(default `Shared/StarBodies`)

---@class PlanetRules
---@field count Rule
---@field aspects PlanetAspects
---@field bodies? table<string, table> each type's body and look rules (default `Shared/PlanetBodies`)

---@class PlanetAspects
---@field orbitRadius Rule
---@field size Rule
---@field type Rule
---@field atmosphere Rule
---@field asteroidRing Rule
---@field temperature Rule
---@field gravity Rule
---@field rotationPeriod Rule
---@field eccentricity Rule
---@field magneticField Rule
---@field inclination Rule

---@class MoonRules
---@field count Rule
---@field aspects { type: Rule, orbitalRadius: Rule, inclination: Rule }
---@field bodies? table<string, table> each type's body and look rules (default `Shared/MoonBodies`)

---@class RingRules
---@field count Rule
---@field aspects { type: Rule, composition: Rule, density?: Rule, width?: Rule, profile?: Rule }

---@class AsteroidBeltRules
---@field count Rule
---@field aspects { orbitRadius: Rule, type?: Rule, density: Rule, composition: Rule, width: Rule, profile?: Rule }
