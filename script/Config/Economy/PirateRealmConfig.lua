-- What a pirate realm asks in its own space (`PirateRealmSystem`, `GalaxyGates`, doc/script/law.md), in
-- credits and economy seconds.
return {
    -- A crossing of one of its gates, times the gate's size (1 to 3).
    gateToll = 200,
    -- Protection: what a pass costs, and how long it keeps the realm's raiders off its holder's ships.
    passFee = 2500,
    passS = 1800,
    -- How often the realm's books are looked at, and the factions here weigh buying a pass.
    tickS = 10,
    -- A faction buys one only while it holds this many times the fee.
    passReserve = 4,
}
