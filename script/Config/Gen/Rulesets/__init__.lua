-- Rulesets reference Items registry entries (e.g. Items.RawMaterials.SilicateOre),
-- so ItemDefs must be loaded first to populate the registry.
require("Shared.Definitions.ItemDefs")

return {
    StandardSolarSystem = require("Config.Gen.Rulesets.StandardSolarSystem"),
    StandardBinarySolarSystem = require("Config.Gen.Rulesets.StandardBinarySolarSystem"),
    StandardTrinarySolarSystem = require("Config.Gen.Rulesets.StandardTrinarySolarSystem"),
    SinglePlanetWithBelt = require("Config.Gen.Rulesets.SinglePlanetWithBelt"),
    PlanetShowcase = require("Config.Gen.Rulesets.PlanetShowcase"),
    MenuSystem = require("Config.Gen.Rulesets.MenuSystem"),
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
    -- What some signals hold besides their credits (`Modules/Discovery/Systems/SignalSystem`).
    Finds = {
        Standard = require("Config.Gen.Rulesets.Finds.StandardFinds"),
    },
    -- What a station's bulk is built of, from the modules it runs (`Shared/Generation/Hulls/Generators/StationHull`).
    Stations = {
        Standard = require("Config.Gen.Rulesets.Stations.StandardStations"),
    },
    -- What an asteroid base is built of, by its type (`Modules/Constructs/Managers/Generators/AsteroidBaseGenerator`).
    Bases = {
        Standard = require("Config.Gen.Rulesets.Bases.StandardBases"),
        Modules = require("Config.Gen.Rulesets.Bases.BaseModules"),
        Hulls = require("Config.Gen.Rulesets.Bases.BaseHulls"),
    },
    -- What a realm's law holds, by its kind of state (`Shared/Law/LawLedger`).
    Law = {
        Standard = require("Config.Gen.Rulesets.Law.StandardLaw"),
    },
    -- How a faction's emblem is built (`Shared/Generation/Emblems/EmblemRecipe`).
    Factions = {
        Emblems = require("Config.Gen.Rulesets.Factions.StandardEmblems"),
    },
    -- When a beaten captain gives up, and what for (`SurrenderSystem`).
    Combat = {
        Surrender = require("Config.Gen.Rulesets.Combat.Surrender"),
    },
    -- What of a history becomes a legend, and what legends are called (`Shared/History/Legends`).
    History = {
        Legends = require("Config.Gen.Rulesets.History.StandardLegends"),
        -- How civilization spreads, by name (`CivModel.spread`).
        Spread = {
            StandardSpread = require("Config.Gen.Rulesets.History.StandardSpread"),
            OpenSpread = require("Config.Gen.Rulesets.History.OpenSpread"),
        },
    },
    -- What the computed sounds are made of (`SoundBank`).
    Sound = {
        Standard = require("Config.Gen.Rulesets.Sound.StandardSounds"),
        Game = require("Config.Gen.Rulesets.Sound.GameSounds"),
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

---One of a condition's `ranges`: the first that holds the condition's value gives what the rule's
---type takes from it, whatever the condition (RuleEvaluator).
---@class ConditionRange
---@field min? number the lowest value it holds; left out, no bound (SystemAge, StarCount, StarIndex,
---SystemMetallicity and PlanetCount need both bounds)
---@field max? number the highest value it holds; left out, no bound
---@field from? number Range and Count: the lowest value drawn; left out, the rule's `min`
---@field to? number Range and Count: the highest value drawn; left out, the rule's `max`
---@field value? any Fixed: the value
---@field weights? table<any, number> Weighted: the weight of each of the rule's values, by value (a
---table value by its `type`), in place of the rule's own; SystemMetallicity: multipliers on them
---@field chance? number Chance: the chance of true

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
---@field optics? table how its rings take the light, by class (default `Shared/RingOptics`)

---@class AsteroidBeltRules
---@field count Rule
---@field aspects { orbitRadius: Rule, type?: Rule, density: Rule, composition: Rule, width: Rule, profile?: Rule }
