-- The trade convoys' settings (`Modules/Convoys`, doc/script/convoys.md): when one sets off, what flies
-- in it, what it carries and pays, and how raiders answer. Times are economy seconds.
return {
    tickS = 5,

    -- How soon after a convoy the next may set off, when a leader wants one (`StrategyConfig.convoys`): after
    -- `calmEveryS` on a route without danger, `lawlessEveryS` on the most dangerous.
    calmEveryS = 2400,
    lawlessEveryS = 900,
    -- Convoys in the system, or on their way to it or from it, at once.
    maxHere = 3,

    -- What flies in it: the kinds that carry (`ShipKindDefs`), the largest first; how many of them, from
    -- a calm route to the most dangerous; and the kind and number of its own guards.
    cargoKinds = { "ContainerShip", "BulkFreighter", "Freighter", "Hauler" },
    cargoShips = { 2, 4 },
    guardKind = "Fighter",
    guards = { 1, 5 },
    -- A faction keeps this many of its cargo ships, and this share of its fighters, for its own work.
    keepHome = 1,
    keepFighters = 0.5,
    -- A neighbour with this many stations or more sends a freighter at the head of its convoy.
    freighterStations = 4,

    -- What it trades with: a share of its faction's account (or its system's credits), at most this much.
    purseShare = 0.35,
    purseMost = 150000,
    -- The share of the purse a convoy from elsewhere keeps back from its cargo, for its escorts here.
    purseKept = 0.1,
    -- A good is carried when it brings at least this share over its price, and a convoy sets off when its
    -- cargo is worth at least this many credits.
    minMargin = 0.05,
    minValue = 4000,
    -- How far from the price it saw it still trades at a station.
    priceSlack = 0.15,
    -- Stations a ship calls at, at most, to sell what it brought.
    maxStops = 3,

    -- The history's market in the live economy's terms: one of its units stands for as much of an item as
    -- this many times its base price in credits buys. A convoy buys from the stock until the price has
    -- risen by `drift`, and sells until it has fallen by it.
    unitLot = 10,
    drift = 0.3,

    -- Escorts for hire: at most one a cargo ship, and this many at least, as far as it has ships. Each is
    -- paid this share of the cargo's value, more on a dangerous route (twice at the most dangerous),
    -- within these credits.
    hireLeast = 2,
    hireShare = 0.04,
    hirePay = { 400, 6000 },
    hireS = 1800,
    -- At the gate it waits this long, for its escorts to be paid.
    payOffS = 12,

    -- Its flight, in metres: the gathering point's distance from its station, a ship's place there from
    -- the next one's, when it counts as gathered, and as at the gate.
    gatherM = 4000,
    placeM = 500,
    gatheredM = 2500,
    atGateM = 8000,
    -- A jump, trading at the far end, and coming out behind a player it jumped with.
    jumpS = 180,
    tradeS = 240,
    followS = 20,
    -- It comes out this many mouth radii in front of the gate.
    arriveRadii = 3,
    -- How long each part of the way may take before it goes on with the ships that are ready.
    loadMostS = 900,
    gatherMostS = 300,
    flyMostS = 2400,
    -- Its leading ship waits at the gate this long, at most, for the others, and for its guards to fight
    -- raiders off.
    closeUpMostS = 180,
    crossMostS = 120,

    -- Raiders: a marauder chief goes for a convoy when the loot times their odds comes to half of `raidValue`,
    -- and the odds are at least `raidOdds`. A bold one makes do with less of both, down by these shares (a
    -- careful one wants as much more). They send as many ships as this, and at most two more than it has
    -- guards. They wait this far (metres) in front of the gate, and strike when the convoy is this near.
    raidValue = 5000,
    raidOdds = 0.35,
    boldLoot = 0.5,
    boldOdds = 0.5,
    raidersLeast = 2,
    raidersMost = 6,
    ambushM = 25000,
    strikeM = 60000,
    -- What the danger the threat board sees along the way weighs: this much is as bad as no law at all.
    threatFull = 4,
}
