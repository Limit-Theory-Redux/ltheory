-- Raids on stations (`StationRaids`, doc/script/factions.md "Raids on stations"): metres and economy seconds. How
-- many ships a chief sends, and what they settle for, are the convoy raids' numbers (`ConvoyConfig`).
return {
    -- The most of what is in a station's store that one raid takes.
    share = 0.3,
    -- A station is raided once in this long at most, a system this long after its last raid; none comes in the first
    -- `graceS` after the player arrives.
    everyS = 3600,
    restS = 1800,
    graceS = 600,

    -- How often a raid under way is looked at, and another station weighed while none is.
    tickS = 2,
    weighS = 10,

    -- Where the raiders lie: `offM` off the station's hull at least, as of any other's, `clearM` off anything else, and
    -- `beyondGuns` times as far as its guns reach. They gather there for `gatherMostS` at most; one within `thereM` of
    -- its place is there, and they fly `apartM` apart.
    offM = 40e3,
    clearM = 10e3,
    beyondGuns = 1.15,
    apartM = 600,
    thereM = 8e3,
    gatherMostS = 900,
    -- The station gives in once nobody has stood up to them for `holdS`. They give up after `mostS`.
    holdS = 120,
    mostS = 900,
    -- Then they come in to load, this far off its hull, for `loadMostS` at most, and have `leaveS` to get away
    -- before its guns fire again.
    loadM = 1500,
    loadedM = 5e3,
    loadMostS = 420,
    leaveS = 90,

    -- The share of the time a station's modules run while the player is away, at most: what the stations of a system
    -- that trades on its own reach.
    awayUptime = 0.1,
    -- So many guards keep raiders off a station while the player is away; each fewer lets them have that part more of
    -- their share.
    guardsEnough = 10,
}
