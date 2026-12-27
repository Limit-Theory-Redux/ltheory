-- Where marauders' raiders live and how they raid (`RaiderSystem`, doc/script/factions.md): metres and
-- economy seconds.
return {
    -- Prey a raider goes for is within this of it.
    reachM = 200e3,
    -- How long it lies in wait at a place, and at most how much longer while it is after its prey.
    waitS = 240,
    chaseS = 120,
    -- The most raiders that lie in wait at one place.
    perPlace = 2,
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
