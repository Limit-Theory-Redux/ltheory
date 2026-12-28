--- StandardShips: which features a generated ship's hull has, rolled once per design (its seed), in
--- the rules of the system rulesets (`Enums.Gen.Rule`, evaluated by `RuleEvaluator`). The `features`
--- apply to every ship; a style's rules (`styles`, by `HullStyleDefs` style name) override them, and a
--- kind's (`kinds`, by `ShipKindDefs` name) override both. A rule fixed to false turns a feature off.
---
---   * windows: rows of panes along the main body's sides (only there: not on wings, nacelles or
---     fittings);
---   * litShare: how many of the window runs are lit (the rest are dark glass);
---   * decks: how many decks (3.5 m apart, about the hull's middle) have windows;
---   * bridgeWindows: long window bands, deck over deck, on a bridge tower;
---   * canopy: a cockpit canopy drawn as glass;
---   * markings: accent pinstripes and bands in the style's accent colour;
---   * weathering: how much of the hull rust or oxide patches cover (0 none, 1 much; the style's
---     material's when not rolled);
---   * scratches: how many fine scratches show the bare metal through the paint (0..1);
---   * tone, warmth: the hull's own paint within its style: its brightness (a factor on the style's colour)
---     and how far it leans warm (above 0) or cool (below);
---   * plateScale: its plates larger (above 1) or smaller than its style's.
---
--- A station's rules (`stations`) follow the style's, and its kind's (`stationKinds`, by
--- `StationEconomyDefs` name) follow those: heavy works are grimier than colonies, which are lit brighter.
---
--- The big working ships' layouts (`layouts`, by kind; `FreighterHull`), rolled once per design. A big ship
--- is a spine with its cargo clamped all round it, a crew drum, a shield and a drive block:
---
---   * spine: the spine under the cargo ("box", "truss" or "keel");
---   * sections: how many cargo sections at a steady pitch;
---   * crew: where the crew drum is ("nose", "aft" ahead of the drive, or "both");
---   * cargo: the sections' class ("modules", "containers", "spheres", "cylinders", "hopper",
---     "process", "gantry"); with `mix`, every other section is the `secondary` class;
---   * around: how many copies of a primary section stand round the spine (by class otherwise);
---   * tiers: how many containers high a bay is (as many as fit at most);
---   * nozzles, radiators, cranes: how many engine bells, radiator pairs and cranes;
---   * boom, pipes, drill, flare: an unloading boom, pipe runs, a drill head at the nose, a flare;
---   * lengthToBeam: how long the ship is against the cargo's breadth.
local Rule = Enums.Gen.Rule

---A weighted choice among values, given as a flat list of value, weight pairs.
local function choose(list)
    local values = {}
    for i = 1, #list, 2 do values[#values + 1] = { value = list[i], weight = list[i + 1] } end
    return { type = Rule.Weighted, values = values }
end
local function fixed(value) return { type = Rule.Fixed, value = value } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end

local Ruleset = {
    name = "StandardShips",
    features = {
        windows = { type = Rule.Chance, value = 0.7 },
        litShare = { type = Rule.Range, min = 0.08, max = 0.35 },
        decks = { type = Rule.Count, min = 1, max = 2 },
        bridgeWindows = { type = Rule.Chance, value = 0.85 },
        canopy = { type = Rule.Chance, value = 0.9 },
        markings = { type = Rule.Chance, value = 0.5 },
        scratches = { type = Rule.Range, min = 0.1, max = 0.45 },
    },
    styles = {
        -- Grown hulls: no painted markings and no glass canopy; their "windows" are glowing pores.
        Alien = {
            markings = { type = Rule.Fixed, value = false },
            canopy = { type = Rule.Fixed, value = false },
            scratches = { type = Rule.Fixed, value = 0 },
            windows = { type = Rule.Chance, value = 0.5 },
        },
        -- Inlays are part of the hull; painted markings are rare.
        Ancient = {
            markings = { type = Rule.Chance, value = 0.15 },
            weathering = { type = Rule.Range, min = 0.1, max = 0.6 },
            scratches = { type = Rule.Range, min = 0.2, max = 0.6 },
            windows = { type = Rule.Chance, value = 0.5 },
        },
        Crystalline = {
            markings = { type = Rule.Chance, value = 0.8 },
        },
    },
    -- Stations (after the style's rules): crewed and lived in, usually marked. Every deck has windows.
    stations = {
        windows = { type = Rule.Fixed, value = true },
        litShare = { type = Rule.Range, min = 0.5, max = 0.8 },
        markings = { type = Rule.Chance, value = 0.6 },
        -- Decades out in the open: rust here and there; scratches would be finer than a pixel at a station's size.
        weathering = { type = Rule.Range, min = 0.1, max = 0.35 },
        scratches = { type = Rule.Fixed, value = 0 },
        -- No two alike within a style: their own paint tone and plate size.
        tone = range(0.82, 1.12),
        warmth = range(-0.05, 0.05),
        plateScale = range(0.75, 1.3),
    },
    -- By station kind (after `stations`): how grimy its work leaves it and how much of it is lit.
    stationKinds = {
        OreWorks = { weathering = range(0.25, 0.55), litShare = range(0.3, 0.55) },
        Refinery = { weathering = range(0.2, 0.5), litShare = range(0.3, 0.55) },
        Foundry = { weathering = range(0.25, 0.5), litShare = range(0.3, 0.5) },
        PowerPlant = { weathering = range(0.1, 0.3) },
        Fabricator = { weathering = range(0.08, 0.25) },
        PartsFactory = { weathering = range(0.05, 0.2) },
        Shipyard = { weathering = range(0.1, 0.3) },
        Den = { weathering = range(0.3, 0.6), litShare = range(0.2, 0.45) },
        Colony = { weathering = range(0, 0.06), litShare = range(0.7, 0.9) },
        Outpost = { weathering = range(0.05, 0.2) },
    },
    kinds = {
        -- One seat: no cabin windows.
        Fighter = { windows = { type = Rule.Fixed, value = false } },
        Bomber = { windows = { type = Rule.Fixed, value = false } },
        -- Crewed but cramped: few have windows, and fewer of them lit.
        Miner = {
            windows = { type = Rule.Chance, value = 0.35 },
            litShare = { type = Rule.Range, min = 0.05, max = 0.2 },
        },
        Hauler = { windows = { type = Rule.Chance, value = 0.75 } },
        Frigate = {
            windows = { type = Rule.Chance, value = 0.9 },
            litShare = { type = Rule.Range, min = 0.15, max = 0.45 },
            decks = { type = Rule.Count, min = 1, max = 3 },
        },
        Corvette = { windows = chance(0.8), litShare = range(0.15, 0.4), decks = count(1, 2) },
        Destroyer = { windows = fixed(true), litShare = range(0.15, 0.4), decks = count(2, 3) },
        Cruiser = { windows = fixed(true), litShare = range(0.2, 0.45), decks = count(2, 4) },
        -- A town's crew each: always lit somewhere, though most of a hull is armour.
        Battleship = { windows = fixed(true), litShare = range(0.2, 0.45), decks = count(2, 5) },
        Dreadnought = { windows = fixed(true), litShare = range(0.2, 0.45), decks = count(4, 8) },
    },
    layouts = {
        -- A general freighter: cargo modules or container bays, mixed on some.
        Freighter = {
            spine = choose({ "truss", 0.5, "box", 0.3, "keel", 0.2 }), sections = count(4, 7),
            crew = choose({ "nose", 0.5, "aft", 0.3, "both", 0.2 }),
            cargo = choose({ "modules", 0.5, "containers", 0.5 }), mix = chance(0.4),
            secondary = choose({ "containers", 0.5, "cylinders", 0.3, "modules", 0.2 }), tiers = count(2, 4),
            nozzles = count(2, 4), radiators = count(1, 2), cranes = count(0, 2), lengthToBeam = range(4, 6.5),
        },
        -- An ore and bulk carrier: a long run of cargo modules, three or four round the spine, a boom on some.
        BulkFreighter = {
            spine = choose({ "box", 0.6, "truss", 0.4 }), sections = count(7, 12),
            crew = choose({ "aft", 0.5, "both", 0.3, "nose", 0.2 }), cargo = fixed("modules"),
            around = choose({ 4, 0.6, 3, 0.4 }), mix = chance(0.15), secondary = fixed("hopper"),
            nozzles = count(3, 6), radiators = count(1, 3), cranes = count(0, 2), boom = chance(0.3),
            lengthToBeam = range(5, 8),
        },
        -- Container bays the whole length, four or six round the spine.
        ContainerShip = {
            spine = choose({ "truss", 0.6, "box", 0.4 }), sections = count(6, 10),
            crew = choose({ "nose", 0.4, "aft", 0.4, "both", 0.2 }), cargo = fixed("containers"),
            around = choose({ 4, 0.7, 6, 0.3 }), tiers = count(3, 6), nozzles = count(4, 6),
            radiators = count(1, 3), lengthToBeam = range(4, 6),
        },
        -- Spheres or long cylinders round the spine, pipe runs between them.
        Tanker = {
            spine = choose({ "truss", 0.6, "keel", 0.4 }), sections = count(3, 6),
            crew = choose({ "nose", 0.5, "aft", 0.5 }), cargo = choose({ "spheres", 0.6, "cylinders", 0.4 }),
            mix = chance(0.2), secondary = fixed("cylinders"), pipes = fixed(true), nozzles = count(2, 4),
            radiators = count(1, 2), lengthToBeam = range(4.5, 7),
        },
        -- A short broad ship of ore hoppers round the spine, a drill head out ahead, the crew aft.
        MiningBarge = {
            spine = choose({ "box", 0.6, "truss", 0.4 }), sections = count(2, 4), crew = fixed("aft"),
            cargo = fixed("hopper"), around = choose({ 3, 0.5, 4, 0.5 }), drill = fixed(true),
            cranes = count(1, 2), nozzles = count(2, 4), radiators = count(1, 2), lengthToBeam = range(3, 4.5),
        },
        -- Process stacks among tanks, many radiators, a flare on most.
        IndustryShip = {
            spine = choose({ "box", 0.5, "truss", 0.5 }), sections = count(4, 7),
            crew = choose({ "aft", 0.5, "nose", 0.3, "both", 0.2 }), cargo = fixed("process"), mix = chance(0.6),
            secondary = choose({ "cylinders", 0.5, "spheres", 0.3, "hopper", 0.2 }), radiators = count(2, 4),
            flare = chance(0.6), pipes = chance(0.4), nozzles = count(4, 6), lengthToBeam = range(3.5, 5),
        },
        -- A short, stout ship for a long way: tanks and modules round a truss, a crane to unload with, large radiators
        -- for its drive.
        ExpeditionShip = {
            spine = choose({ "truss", 0.7, "box", 0.3 }), sections = count(3, 4),
            crew = choose({ "nose", 0.7, "both", 0.3 }), cargo = fixed("modules"), mix = fixed(true),
            secondary = choose({ "cylinders", 0.6, "spheres", 0.4 }),
            nozzles = count(3, 4), radiators = count(2, 4), cranes = count(1, 2), lengthToBeam = range(3, 4.5),
        },
        -- An open gantry cage round the spine the length of the ship, cranes on it.
        Constructor = {
            spine = choose({ "truss", 0.6, "box", 0.4 }), sections = count(3, 5),
            crew = choose({ "nose", 0.5, "aft", 0.5 }), cargo = fixed("gantry"), cranes = count(2, 4),
            radiators = count(1, 2), nozzles = count(3, 5), lengthToBeam = range(4, 5.5),
        },
    },
}
-- Each style's build of the big working ships, laid over the kinds' layouts (`styleLayouts`, by style name):
-- Crystalline hex shards round a faceted keel, six to a section; Alien grown forms, a keel with pods hanging
-- round it in odd numbers, the crew deep aft; Ancient terraced blocks, four-square round a box spine, crewed at
-- both ends. Industrial keeps the kinds' own.
Ruleset.styleLayouts = {
    Crystalline = { spine = fixed("keel"), around = choose({ 6, 0.6, 3, 0.4 }) },
    Alien = { spine = fixed("keel"), around = choose({ 3, 0.5, 5, 0.5 }), crew = choose({ "aft", 0.7, "nose", 0.3 }),
        radiators = count(0, 1) },
    Ancient = { spine = fixed("box"), around = fixed(4), crew = fixed("both"), lengthToBeam = range(3.5, 5) },
}

-- The big working ships are crewed and lived in: windows on several decks.
for kind in pairs(Ruleset.layouts) do
    Ruleset.kinds[kind] = {
        windows = fixed(true),
        litShare = range(0.2, 0.5),
        decks = count(2, 4),
    }
end

return Ruleset
