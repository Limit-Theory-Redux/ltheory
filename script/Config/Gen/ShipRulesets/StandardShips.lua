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
---   * markings: accent pinstripes and bands in the style's accent colour.
local Rule = Enums.Gen.Rule

local Ruleset = {
    name = "StandardShips",
    features = {
        windows = { type = Rule.Chance, value = 0.7 },
        litShare = { type = Rule.Range, min = 0.08, max = 0.35 },
        decks = { type = Rule.Count, min = 1, max = 2 },
        bridgeWindows = { type = Rule.Chance, value = 0.85 },
        canopy = { type = Rule.Chance, value = 0.9 },
        markings = { type = Rule.Chance, value = 0.5 },
    },
    styles = {
        -- Grown hulls: no painted markings and no glass canopy; their "windows" are glowing pores.
        Alien = {
            markings = { type = Rule.Fixed, value = false },
            canopy = { type = Rule.Fixed, value = false },
            windows = { type = Rule.Chance, value = 0.5 },
        },
        Crystalline = {
            markings = { type = Rule.Chance, value = 0.8 },
        },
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
    },
}

return Ruleset
