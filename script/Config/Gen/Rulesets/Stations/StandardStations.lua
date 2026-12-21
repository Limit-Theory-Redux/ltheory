-- What a station's bulk is built of (`StationHull`), from the production modules it runs
-- (`StationEconomyDefs` modules, of `ProductionModuleDefs` types). Each module type gives the looks of the
-- hull modules that house it, by weight, and the features it adds; a column of the bulk draws a module
-- of the station (by size) and then its look, on the hull's stream, so a station of a seed is built the
-- same every time. A station of a new kind, or one that grows a module, is built of what it runs. Each
-- style builds each look in its own shapes (`StationKit` `STYLES`).
--   habitat  drums with lit decks: crew, farms, settlements;
--   works    halls of plain plating: production;
--   tanks    rows of round tanks: refining, storage;
--   power    a mast with panels or radiators out from it: power, cooling.
-- Design: doc/script/station-generators.md

local Rule = Enums.Gen.Rule

---A Weighted rule over `values`, a list of {value, weight}.
local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end

return {
    -- The looks of the hull modules that house a module of each type.
    looks = {
        SolarArray = weighted({ { "power", 1 } }),
        Reactor = weighted({ { "power", 2 }, { "works", 1 } }),
        Smelter = weighted({ { "tanks", 3 }, { "works", 1 } }),
        Foundry = weighted({ { "works", 3 }, { "tanks", 1 } }),
        ElectronicsWorks = weighted({ { "works", 2 }, { "habitat", 1 } }),
        Fabricator = weighted({ { "works", 2 }, { "tanks", 1 }, { "habitat", 1 } }),
        AssemblyHall = weighted({ { "works", 3 }, { "habitat", 1 } }),
        Drydock = weighted({ { "works", 2 }, { "habitat", 1 } }),
        Hydroponics = weighted({ { "habitat", 2 }, { "power", 1 } }),
        Settlement = weighted({ { "habitat", 1 } }),
    },
    -- A station that runs no module (a den): what its bulk houses instead.
    fallback = weighted({ { "habitat", 2 }, { "works", 1 } }),
    -- What a module of a type adds to the station: a reactor at the spire's end (`StationKit:reactor`),
    -- a smelter and radiator fins on the upper spire (`smelter`), an open build frame as long as a
    -- capital hull in place of a column (`buildFrame`).
    features = {
        Reactor = "reactor",
        Foundry = "smelter",
        Fabricator = "smelter",
        ElectronicsWorks = "smelter",
        AssemblyHall = "smelter",
        Drydock = "frame",
    },
    -- The grammars a station of a kind may be grown from (`StationGrammars`), where it has any, by weight
    -- (drawn from its seed): built of `HullGrammar` parts in place of the spire, decks and bulk.
    grammar = {
        OreWorks = { { "Wheel", 2 }, { "Hub", 2 }, { "Stack", 1 }, { "Deck", 1 } },
        Foundry = { { "Hub", 2 }, { "Wheel", 2 }, { "Stack", 1 } },
        Refinery = { { "Wheel", 2 }, { "Hub", 1 }, { "Stack", 1 }, { "Deck", 1 } },
        Fabricator = { { "Wheel", 2 }, { "Deck", 2 }, { "Stack", 1 }, { "Hub", 1 } },
        PartsFactory = { { "Hub", 2 }, { "Deck", 2 }, { "Wheel", 1 } },
        Colony = { { "Stack", 3 }, { "Twin", 2 }, { "Wheel", 2 } },
        PowerPlant = { { "Reactor", 3 }, { "Hub", 1 } },
    },
    -- What a grown station keeps round its core, by kind (`stores`, `StationParts`): containers where
    -- none is given.
    stores = {
        OreWorks = "hoppers",
        Foundry = "smelter",
        Refinery = "tanks",
        PowerPlant = "tanks",
    },
    -- How finished a style builds, 0 rough (bolted together, patched) .. 1 elegant (designed whole), by
    -- form, and how far a station's seed moves it either way (`StationParts`).
    finish = {
        industrial = 0.15,
        ancient = 0.5,
        crystalline = 0.8,
        organic = 0.9,
        spread = 0.06,
    },
    grammars = require("Config.Gen.Rulesets.Stations.StationGrammars"),
    -- What a modular station is laid out by: its blocks, shape families, styles and scores (`StationLayout`).
    layouts = require("Config.Gen.Rulesets.Stations.StationLayouts"),
    -- The bulk: how far out from the spire it reaches, in the spire's lengths (an outpost's, short, more),
    -- and how many columns stand round it.
    bulk = {
        reach = range(0.26, 0.3),
        outpostReach = range(0.3, 0.34),
        columns = count(5, 7),
        outpostColumns = count(4, 5),
    },
}
