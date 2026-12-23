-- Rulesets reference Items registry entries (e.g. Items.RawMaterials.Desoxene),
-- so ItemDefs must be loaded first to populate the registry.
require("Shared.Definitions.ItemDefs")

return {
    StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem"),
    StandardBinarySolarSystem = require("Config.Gen.Rulesets.StandardBinarySolarSystem"),
    StandardTrinarySolarSystem = require("Config.Gen.Rulesets.StandardTrinarySolarSystem"),
    SinglePlanetWithBelt = require("Config.Gen.Rulesets.SinglePlanetWithBelt"),
    Frontier = require("Config.Gen.Rulesets.Frontier"),
    ShatteredBelt = require("Config.Gen.Rulesets.ShatteredBelt"),
    GiantsHarbour = require("Config.Gen.Rulesets.GiantsHarbour"),
    FrostReach = require("Config.Gen.Rulesets.FrostReach"),
    DyingStar = require("Config.Gen.Rulesets.DyingStar"),
    PlanetShowcase = require("Config.Gen.Rulesets.PlanetShowcase"),
    Tests = {
        TwoAsteroidsOnePlayerShip = require("Config.Gen.Rulesets.Tests.TwoAsteroidsOnePlayerShip")
    }
}

---@alias RuleKey string|integer
---@alias RuleCompositionEntry { id: integer, weight: number }
---@alias RuleValue number|string|boolean|OreEntry[]|RuleCompositionEntry[]|{ type?: RuleKey, [string]: number|string|boolean|nil }

---@class (exact) Rule
---@field type GenRule
---@field name? string
---@field min? number
---@field max? number
---@field value? RuleValue
---@field values? { value: RuleValue, weight: number }[]
---@field types? table<RuleKey, OreEntry[]|RuleCompositionEntry[]>
---@field fn? fun(rng: RNG, rule: Rule, context: GenerationContext): RuleValue|nil
---@field parentKey? string for a ByType rule: the context key holding the type to look up (e.g. "beltType")
---@field condition? Condition
---@field default? RuleValue

---@class (exact) Condition
---@field type GenCondition
---@field criteria? { conditions: { type: GenCondition, min?: number, max?: number, types?: table<RuleKey, boolean> }[], weights?: table<RuleKey, number>, value?: RuleValue, min?: number, max?: number }[]
---@field ranges? { min: number, max: number, minSize?: number, maxSize?: number, minTemp?: number, maxTemp?: number, minGravity?: number, maxGravity?: number, minWidth?: number, maxWidth?: number, minDensity?: number, maxDensity?: number, minDistance?: number, maxDistance?: number, minLuminosity?: number, maxLuminosity?: number, weights?: table<RuleKey, number>, itemWeights?: table<integer, table<string, number>>, value?: RuleValue }[]
---@field types? table<string|integer, { min?: number, max?: number, chance?: number, value?: RuleValue, weights?: table<RuleKey, number> }>

---@class (exact) Ruleset
---@field name string
---@field seed? integer
---@field starSystems StarSystemRules
---@field stars StarRules
---@field planets PlanetRules
---@field moons MoonRules
---@field asteroidRings RingRules
---@field asteroidBelts AsteroidBeltRules
---@field starZoneRadius Rule
---@field planetZoneRadius? Rule
---@field moonZoneRadius? Rule
---@field overrides? { universe?: EntityOverride[], starSystem?: EntityOverride[], planet?: EntityOverride[] }

---@class (exact) EntityOverride
---@field type string
---@field position? Position
---@field components? table<string, number|string|boolean|ItemDefinition>

---@class (exact) StarSystemRules
---@field count Rule
---@field aspects { age: Rule, metallicity: Rule, stability: Rule, type?: Rule }

---@class (exact) StarRules
---@field count Rule
---@field aspects { type: Rule, mass: Rule, luminosity: Rule, position?: Rule }

---@class (exact) PlanetRules
---@field count Rule
---@field aspects { orbitRadius: Rule, size: Rule, type: Rule, atmosphere: Rule, asteroidRing: Rule, temperature: Rule, gravity: Rule, rotationPeriod: Rule, eccentricity: Rule, magneticField: Rule, inclination: Rule, planet?: Rule }

---@class (exact) MoonRules
---@field count Rule
---@field aspects { size: Rule, type: Rule, orbitalRadius: Rule, orbitRadius?: Rule, inclination: Rule }

---@class (exact) RingRules
---@field count Rule
---@field aspects { composition: Rule, thickness: Rule, type?: Rule, density?: Rule, width?: Rule, orbitRadius?: Rule, inclination?: Rule }

---@class (exact) AsteroidBeltRules
---@field count Rule
---@field aspects { density: Rule, composition: Rule, width: Rule, type?: Rule, orbitRadius?: Rule, inclination?: Rule }
