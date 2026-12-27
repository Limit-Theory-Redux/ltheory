-- The burn of a ship flying fast through a planet's air (AirBurnSystem, light/travel_volume.glsl). Looks only.
Config.render.airBurn = {
    enabled = true,
    -- The air at an Earth's ground (kg/m3); a world's is its look's `air` times it
    seaLevel = 1.2,
    -- The nose the air strikes, as a share of the ship's radius: a blunter nose heats up less
    nose = 0.25,
    -- Ships without the drive fly at a tenth of an entry's speed or less: their speed counts this many times for
    -- the heat, so that a boost through thick air burns and cruising doesn't. The drive's speeds are an entry's own
    flightSpeed = 3,
    -- The glowing air's heat, as a multiple of the heat of the wall it strikes (K / K): before the hull, and before
    -- the front of the drive's gas, which nothing cools
    airOverHull = 2.1,
    airOverField = 4.0,
    hottest = 12000, -- K
    -- Below this heat (K) of the air nothing shows
    least = 2100,
    -- Seconds the glow takes to follow the speed, the hull to heat up, and to cool
    followS = 0.25,
    heatS = 1.6,
    coolS = 5.0,
    -- The streak a ship under its drive leaves glowing in the air, by TravelSheathSystem: how many seconds of its
    -- way, and in how many it goes out once the drive lets go
    streakS = 1.2,
    streakOutS = 0.8,
    -- How often the ships in some planet's air are looked for (seconds)
    lookS = 0.25,
}
