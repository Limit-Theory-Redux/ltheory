-- The live history's settings (`Modules/Strategy`, doc/script/strategy.md): how often the live game
-- writes into the history and how fast the history runs while it is played, what the live facts
-- weigh in it, and how much of its decisions the live game takes on at once.
return {
    -- Simulated seconds between ticks: the live system's facts go into the history, its market
    -- steps, and a history year runs once one is due.
    tickS = 600,
    -- A tick comes early, this long after the last, once a station or this many ships were lost since: the leaders
    -- answer to a battle while it goes on.
    urgentTickS = 120,
    urgentLosses = 6,
    -- Simulated seconds a history year takes while the game is played: a year. The calendar runs in real
    -- time, so a ruler lives through a player's career; what changes a galaxy sooner is what happens in it
    -- (losses, trade, the player's deeds), which counts as it happens.
    yearS = 365.25 * 24 * 3600,

    -- What a live fact does to the history.
    -- A pair's tension, a ship one of them destroyed of the other's (0..1 a pair).
    tensionPerLoss = 0.01,
    tensionPerStation = 0.08,
    -- A warring pair's weariness, a ship lost between them.
    wearinessPerLoss = 0.004,
    -- The share of the credits a faction's stations and ships trade in a system that its treasury
    -- earns (the history's tax).
    tradeTax = 0.04,
    -- What a good running as short as can be adds to the tension with a neighbour who has only that; what a credit
    -- traded between two factions takes off theirs.
    tensionPerShortage = 0.4,
    calmPerCredit = 1e-6,
    -- What a ship lost to pirates adds to a system's piracy, of what is left to 1.
    piracyPerRaid = 0.01,
    -- Ships lost between two factions in a tick that make a battle for the chronicle.
    battleLosses = 3,
    -- Ships lost within this many metres of each other were lost in one place: a fight is where most were.
    battleReachM = 100000,
    -- What the live system's law does to its order and piracy in the history (`law.*` signals): each fact
    -- closes this share of the gap to lawless or to orderly, whatever the length of the tick.
    raidOrder = 0.03,
    raidPiracy = 0.02,
    offenceOrder = 0.01,
    clearedOrder = 0.04,
    clearedPiracy = 0.06,
    -- A den destroyed counts as this many raiders.
    denWorth = 6,

    -- The live system's share of the history's decisions: at most this many directives a tick, and
    -- a station or ship ordered only once the history wants a whole live one more.
    directivesPerTick = 4,
    -- When a leader sends a trade convoy to the system next door (`Shared/Strategy/ConvoyChoice`): what it is worth
    -- to them, 0..1 by how far the prices are apart, at least; and what a good their faction is short of adds.
    convoys = { least = 0.1, needWeight = 1 },
    -- What a station the history builds in the live system costs its faction (live credits), and a ship.
    stationCost = 250000,
    shipBudget = 6000,
}
