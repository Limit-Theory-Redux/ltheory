-- Raids on stations (`StationRaids`, doc/script/factions.md "Raids on stations"): metres and economy seconds. How
-- many ships a chief sends, and what they settle for, are the convoy raids' numbers (`ConvoyConfig`).
return {
    -- The most of what is in a station's store that one raid takes.
    share = 0.3,
    -- A station is raided once in this long at most.
    everyS = 3600,

    -- The share of the time a station's modules run while the player is away, at most: what the stations of a system
    -- that trades on its own reach.
    awayUptime = 0.1,
}
