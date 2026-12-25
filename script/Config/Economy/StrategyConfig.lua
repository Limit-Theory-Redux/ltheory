-- The live history's settings (`Modules/Strategy`, doc/script/strategy.md): how often the live game
-- writes into the history and how fast the history runs while it is played, what the live facts
-- weigh in it, and how much of its decisions the live game takes on at once.
return {
    -- Simulated seconds between ticks: the live system's facts go into the history, its market
    -- steps, and a history year runs once one is due.
    tickS = 600,
    -- Simulated seconds a history year takes while the game is played: a long session moves the
    -- history by years, not centuries.
    yearS = 8 * 3600,

    -- What a live fact does to the history.
    -- A pair's tension, a ship one of them destroyed of the other's (0..1 a pair).
    tensionPerLoss = 0.01,
    tensionPerStation = 0.08,
    -- A warring pair's weariness, a ship lost between them.
    wearinessPerLoss = 0.004,
    -- The share of the credits a faction's stations and ships trade in a system that its treasury
    -- earns (the history's tax).
    tradeTax = 0.04,
    -- Ships lost between two factions in a tick that make a battle for the chronicle.
    battleLosses = 3,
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
    -- What a station the history builds in the live system costs its faction (live credits), and a ship.
    stationCost = 250000,
    shipBudget = 6000,
}
