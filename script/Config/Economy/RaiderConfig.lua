-- Where marauders' raiders live and how they raid (`RaiderSystem`, doc/script/factions.md): metres and
-- economy seconds.
return {
    -- Prey a raider goes for is within this of it.
    reachM = 200e3,
    -- How long it lies in wait at a place, and at most how much longer while it is after its prey.
    waitS = 240,
    chaseS = 120,
    -- The most raiders that lie in wait at one place. They go where others wait already: one alone can't hold a
    -- ship with a working travel drive.
    perPlace = 4,
    -- How often the places and what goes on there are looked at again.
    placesS = 60,
    -- Where a raider waits: off an ore field's middle, on a gate's axis, and off a station toward the next one,
    -- out of its guards' way.
    fieldM = 15e3,
    gateM = 25e3,
    laneEndM = 80e3,
    -- The circle it flies there. It has arrived once it is within `arrivedM` of it.
    circleM = 5e3,
    arrivedM = 20e3,
    -- What a place is worth without any traffic, in ships at work there.
    quiet = 0.25,
    -- Guards within this of a place count against it.
    guardsM = 40e3,
    -- A building depot with this many of them is left alone.
    depotGuards = 2,

    -- The hold-up (`HoldUp`). Raiders within `joinM` of each other go for prey together. Each takes a place
    -- `behindM` behind its hull and `asideM` off to a side. They strike once enough are there to hold it, or
    -- `matesS` after the first.
    joinM = 60e3,
    behindM = 1000,
    asideM = 500,
    matesS = 20,
    -- They shoot past its shield only while its drive is charged to this share or more, and not at all at a hull
    -- below `spareHull` of the whole.
    leaveCharge = 0.15,
    spareHull = 0.3,
    -- They fire in bursts that come to the damage a second of a fight far from the camera (`HoldUp:rateOf`): beside a
    -- ship that flies straight on nearly every shot hits. All beside a ship share one budget. Seconds of that damage
    -- they begin with, save up at most, and have before they fire again.
    burstS = 1,
    saveS = 4,
    againS = 0.25,
    -- A ship whose drive is charged less than this gives up its cargo when their time beside it is over;
    -- one they shouldn't be able to hold, by their number, only `standS` after they struck.
    heldCharge = 0.5,
    standS = 20,
    -- How often what is kept of raids that are over is dropped.
    pruneS = 60,

    -- How long a raider rests at home (its captain draws a time round this one).
    restS = 90,
    -- Those without a port at home wait this far off it.
    holdM = 5e3,
    -- An attack on the home, or on one of its ships within `defendM` of its hull, brings out those that rest there,
    -- until this long after the last hit.
    defendM = 6e3,
    defendS = 60,
    -- A raider has been shot at while its last hit is no older than this.
    underFireS = 20,
}
