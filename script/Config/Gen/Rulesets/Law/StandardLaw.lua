-- What a realm's law holds (`LawLedger.lawFor`, `LawSystem`), drawn by `RuleEvaluator` with the
-- context's `kind`: the `Enums.FactionType` name of the state that keeps it. A crime's cost is the
-- shared one times the kind's `strictness`. Kingdoms and empires are strict, guilds lax, and marauders
-- enforce nothing. "Freehold" is a pirate realm (`CivOrderProcess.FREEHOLD`): marauders that hold space, and
-- keep the peace in it.
-- Design: doc/script/law.md

local Rule = Enums.Gen.Rule

---A value for each kind of state; a kind left out takes the caller's default.
local function byKind(types)
    return { type = Rule.ByType, parentKey = "kind", types = types }
end

local function fixed(value)
    return { type = Rule.Fixed, value = value }
end

return {
    -- Each crime at a strictness of 1: the fine (owed to the realm, paid at its stations), the bounty
    -- (on the offender's head), and the standing the realm takes off the offender (-1..1).
    crimes = {
        -- Hits on one of the realm's ships, past the stray-shot tolerance.
        assault = { fine = 500, bounty = 0, standing = 0.02 },
        -- One of its ships destroyed.
        murder = { fine = 0, bounty = 3000, standing = 0.08 },
        -- Hits on one of its stations, past the tolerance.
        stationAttack = { fine = 0, bounty = 2000, standing = 0.05 },
        -- One of its stations destroyed.
        stationDestroyed = { fine = 0, bounty = 20000, standing = 0.3 },
        -- Cargo or credits taken from one of its ships (a raid, a demand).
        theft = { fine = 0, bounty = 1500, standing = 0.05 },
        -- One of its ships taken over (`SurrenderSystem`).
        piracy = { fine = 0, bounty = 4000, standing = 0.1 },
        -- Goods it bans found aboard (plan step L6).
        contraband = { fine = 1000, bounty = 0, standing = 0.02 },
        -- A distress call with no distress (later, with a player distress beacon).
        falseDistress = { fine = 800, bounty = 0, standing = 0.03 },
    },

    strictness = byKind {
        Empire = 1.5, Kingdom = 1.3, DemocraticUnion = 1.0, Player = 1.0, Corporation = 0.9,
        TribalUnion = 0.8, TradingGuild = 0.6, Freehold = 1.0, Marauders = 0,
    },
    -- Where it acts: "realm" (its own and its sworn factions' ships and stations, and independents in
    -- its space), "stations" (its own stations and the ships at them only) or "none".
    enforces = byKind {
        Empire = "realm", Kingdom = "realm", DemocraticUnion = "realm", Player = "realm",
        TribalUnion = "realm", Freehold = "realm", Corporation = "stations", TradingGuild = "stations",
        Marauders = "none",
    },
    -- A bounty is paid off outside the realm at this many times its sum.
    payoffFactor = byKind {
        Empire = 2.5, Kingdom = 2.2, DemocraticUnion = 2, Player = 2, TribalUnion = 1.8,
        Corporation = 1.8, TradingGuild = 1.5, Freehold = 1.5,
    },
    -- The share of a bounty gone with each day (86,400 economy seconds) without a new offence, once a
    -- day has passed since the last.
    decayPerDay = byKind {
        Empire = 0.05, Kingdom = 0.06, DemocraticUnion = 0.1, Player = 0.1, TribalUnion = 0.1,
        Corporation = 0.12, TradingGuild = 0.2, Freehold = 0.2,
    },
    -- Stray hits forgiven within `toleranceS` (friendly fire, a crossing line of fire).
    toleranceHits = byKind {
        Empire = 2, Kingdom = 3, DemocraticUnion = 4, Player = 4, TribalUnion = 4, Corporation = 4,
        TradingGuild = 6, Freehold = 6,
    },
    toleranceS = fixed(10),
    -- How near the offence its witnesses must be (metres), and how long they take to report it
    -- (economy seconds): a report whose every witness died first is never made.
    witnessM = fixed(5000),
    reportDelayS = fixed(8),
    -- A fine unpaid this long (economy seconds) becomes a bounty.
    fineGraceS = fixed(1800),
    -- The bounty past which the realm wants the offender (its ships engage them, step L3), and past
    -- which it sends hunters (step L4).
    wantedBounty = fixed(1000),
    huntedBounty = fixed(20000),
}
