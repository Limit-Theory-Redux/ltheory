-- How civilization spreads through a galaxy (`Shared/History/Ways`, `Civ/SpreadProcess`): a people learns to leave
-- home, then every new system costs work, a voyage, an outpost and a gate at both ends, paid from a fund of its
-- own. Some ways are easy and some hard, so life fills some regions and leaves others wild.
-- Design: doc/script/history.md ("Ways")

return {
    -- First peoples: one for this many systems, one of them always in the start system's cluster.
    systemsPerFounder = 20,
    -- The era a people builds its first gates in, the hardest way it dares then, and how much harder with each era.
    gateEra = 2,
    reach = 1.4,
    reachPerEra = 0.05,
    -- What makes a way hard: how much a nebula adds over its whole length, a gap between two clusters, and how a
    -- system's life and danger count (`Ways.difficulty`).
    nebula = 3,
    gap = 2.2,
    habitable = 1.2,
    habitableOver = 0.6,
    danger = 0.5,
    ruins = 0.5,
    -- What a system costs at a difficulty of 1, in stations' worth: the voyage, the outpost, a pair of gates. A way
    -- that works already needs only the outpost, a derelict one a repair at a share of the gates.
    voyage = 1.1,
    outpost = 0.65,
    gates = 2.25,
    repair = 0.3,
    -- The share of its tax a realm puts aside for all that, and the years of it the fund holds at most.
    fund = 0.05,
    fundYears = 60,
    -- A new gate between two settled systems looks this much harder than settling, so new systems come first.
    linkPatience = 1.6,
    -- A colony behind a way at least this hard governs itself, sworn to who founded it.
    farAway = 2,
    -- How often a breakaway under a cautious or a just ruler stays on as a vassal, and what a liege that runs its
    -- only gate adds to a vassal's loyalty.
    vassalChance = 0.6,
    onlyGate = 0.1,
    -- An independent realm of at most so many systems seeks a neighbour's shelter at this chance a year: it swears to
    -- one it has at most this share of the strength of, whatever the neighbour's people.
    shelterSystems = 4,
    shelterChance = 0.01,
    shelterRatio = 0.3,
    -- What a stable wormhole in or next to a realm's systems teaches: the chance of a find a year, once for each
    -- wormhole, its worth in the research of the next era, and each further find's against the one before.
    findChance = 0.01,
    findWorth = 0.3,
    findNext = 0.5,
    -- Unstable wormholes: how often one opens in a held system a year, how often settlers go through and are cut off as
    -- it closes, how many links away they come out, and how often the realm learns from any other and what that is
    -- worth against a stable one.
    openingChance = 0.0001,
    openingLost = 0.05,
    openingJumps = { 4, 14 },
    openingFind = 0.5,
    openingWorth = 2,
    -- What a wild system next to a trade route lures of that route's pirates.
    wildLure = 0.3,
    -- The connected settled systems a game starts among, at least.
    startSystems = 3,
}
