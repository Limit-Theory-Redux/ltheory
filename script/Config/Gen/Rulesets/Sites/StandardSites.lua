-- What a signal's site holds (`SiteGenerators`): how many of what was lost are left, how broken they
-- are, what holds still carry. Each rule is drawn with the site's own RNG (`RuleEvaluator`); its
-- context is the site's spec: `age` (years since it was left), `amount` (how much was lost, as the
-- history tells it) and `sizeM` (how far its pieces spread, metres).
-- Design: doc/script/sites.md

local Rule, Condition = Enums.Gen.Rule, Enums.Gen.Condition

---A condition on the site's age: the first of `ranges` ({ max = years, ... }) it is within.
local function byAge(ranges)
    return { type = Condition.Context, key = "age", ranges = ranges }
end

-- A station left behind, as ruins and a faction's cradle have it: whole in its shape but dark, its
-- pieces barely drifted apart and some of them gone; a hauler or two left at it.
local ruins = {
    -- Its builders' kind of station.
    station = {
        type = Rule.Weighted,
        values = {
            { value = "Outpost", weight = 3 },
            { value = "Refinery", weight = 2 },
            { value = "Foundry", weight = 2 },
            { value = "Colony", weight = 1 },
        },
    },
    -- The share of its pieces still there.
    left = {
        type = Rule.Range, min = 0.6, max = 0.75,
        condition = byAge {
            { max = 100, from = 0.75, to = 0.88 },
            { max = 300, from = 0.68, to = 0.8 },
        },
    },
    -- The haulers left at it.
    haulers = { type = Rule.Count, min = 0, max = 2 },
    -- Whether a hauler there is broken up.
    broken = { type = Rule.Chance, value = 0.3 },
}

return {
    -- A broken-up station's radius by its kind ({ least, most }, metres).
    stationRadiusM = {
        type = Rule.ByType, parentKey = "station",
        types = {
            Outpost = { 400, 700 },
            Refinery = { 600, 900 },
            Foundry = { 600, 900 },
            Colony = { 700, 1000 },
            Den = { 500, 900 },
        },
    },

    -- Goods a hold or a cache may still have (`Items` group and key), and how many units at most.
    goods = {
        type = Rule.Weighted,
        values = {
            { value = { group = "Equipment", key = "ShipComputer", most = 2 }, weight = 1 },
            { value = { group = "Equipment", key = "ShipSensor", most = 2 }, weight = 1 },
            { value = { group = "RefinedMaterials", key = "Steel", most = 40 }, weight = 1.5 },
            { value = { group = "Miscellaneous", key = "EnergyCell", most = 60 }, weight = 1.5 },
            { value = { group = "Miscellaneous", key = "RadioactiveIsotopes", most = 12 }, weight = 0.7 },
        },
    },

    -- Whether a lost ship's hold still has something: an old site's were mostly emptied.
    holdKept = {
        type = Rule.Chance, value = 0.05,
        condition = byAge {
            { max = 50, chance = 0.3 },
            { max = 200, chance = 0.15 },
        },
    },

    kinds = {
        -- Both sides' losses spread over the fight's area: each side's line, wrecks scattered between them.
        battlefield = {
            -- The ships lost, by how much the history says was lost.
            losses = {
                type = Rule.Count, min = 12, max = 18,
                condition = {
                    type = Condition.Context, key = "amount",
                    ranges = {
                        { max = 1, from = 6, to = 9 },
                        { max = 2, from = 8, to = 12 },
                    },
                },
            },
            -- The share of them still there: the years scatter and salvage the rest.
            left = {
                type = Rule.Range, min = 0.5, max = 0.65,
                condition = byAge {
                    { max = 50, from = 0.85, to = 1 },
                    { max = 200, from = 0.65, to = 0.85 },
                },
            },
            -- The site's own side's share of the losses (the losers').
            ownShare = { type = Rule.Range, min = 0.55, max = 0.65 },
            -- Whether a lost ship is broken up, not a whole hulk.
            broken = {
                type = Rule.Chance, value = 0.8,
                condition = byAge {
                    { max = 50, chance = 0.5 },
                    { max = 200, chance = 0.65 },
                },
            },
        },

        -- A station wrecked in a war: broken up and scattered, most of it gone, its defenders' and
        -- attackers' ships round it.
        wreckage = {
            station = ruins.station,
            left = {
                type = Rule.Range, min = 0.25, max = 0.4,
                condition = byAge {
                    { max = 100, from = 0.35, to = 0.55 },
                    { max = 300, from = 0.3, to = 0.45 },
                },
            },
            -- Its defenders' ships lost round it, and its attackers'.
            ownShips = { type = Rule.Count, min = 1, max = 3 },
            otherShips = { type = Rule.Count, min = 1, max = 2 },
            broken = { type = Rule.Chance, value = 0.7 },
        },

        -- A pirates' den, shot to pieces, the ships lost with it round it.
        haven = {
            station = { type = Rule.Fixed, value = "Den" },
            -- How far its pieces drifted apart, against a fresh break (1): torn open, but still seen to be a den.
            spread = { type = Rule.Range, min = 0.035, max = 0.055 },
            -- The share of them that came loose, the smallest, and how far those drifted.
            loose = { type = Rule.Range, min = 0.2, max = 0.3 },
            looseSpread = { type = Rule.Range, min = 0.2, max = 0.3 },
            left = {
                type = Rule.Range, min = 0.5, max = 0.65,
                condition = byAge {
                    { max = 100, from = 0.65, to = 0.8 },
                    { max = 300, from = 0.58, to = 0.72 },
                },
            },
            -- The pirates' ships, more of them where the history had more stations live beside the den.
            ownShips = {
                type = Rule.Count, min = 3, max = 4,
                condition = {
                    type = Condition.Context, key = "amount",
                    ranges = {
                        { max = 1.5, from = 1, to = 2 },
                        { max = 3, from = 2, to = 3 },
                    },
                },
            },
            -- Those of who broke it.
            otherShips = { type = Rule.Count, min = 0, max = 1 },
            broken = { type = Rule.Chance, value = 0.5 },
        },

        ruins = ruins,
        -- Where a faction first rose: a small station left, as ruins are.
        cradle = ruins,

        -- A capital lost in a war and never held again: the seat's colony, a hauler or more left at it.
        capital = {
            station = { type = Rule.Fixed, value = "Colony" },
            left = ruins.left,
            haulers = { type = Rule.Count, min = 1, max = 3 },
            broken = ruins.broken,
        },

        -- What was left of a fleet, adrift where it was lost: most of its hulls whole.
        fleet = {
            ships = { type = Rule.Count, min = 8, max = 12 },
            left = {
                type = Rule.Range, min = 0.6, max = 0.75,
                condition = byAge {
                    { max = 200, from = 0.8, to = 1 },
                },
            },
            broken = { type = Rule.Chance, value = 0.35 },
        },

        -- Sealed canisters hidden in the debris of a broken hauler.
        cache = {
            canisters = { type = Rule.Count, min = 2, max = 4 },
            -- The kinds of goods in the first canister; the others hold one.
            firstGoods = { type = Rule.Fixed, value = 2 },
        },
    },
}
