-- How stations are built (`Modules/Construction`, doc/script/construction.md): what a site pays for its goods,
-- how fast drones build, and how far a station may grow.
return {
    -- Simulated seconds between a site's steps (its bids posted again, its drones' work added up).
    stepS = 5,
    -- What a site bids for its goods, over the item's reference price on its market.
    bidFactor = 1.4,
    -- An item no station in the system makes comes from outside, at this many times its start price (as a ship does
    -- in a system without a shipyard).
    importFactor = 2,
    -- The share of its goods' cost a project sets aside over it, for prices that rise while it is supplied.
    reserveShare = 0.15,

    -- The mass of goods one construction drone builds in a second, and how near the site (metres) the drone bay it
    -- flies from must be: farther than the outermost ring a station is built on (`placeM`, `placeRings`).
    drone = { massPerS = 0.4, reachM = 65000 },

    -- The frame a new station's modules are mounted in, for each kilometre of its kind's middle radius
    -- (item group, item, count).
    framePerKm = {
        { "Intermediates", "StructuralAlloy", 40 },
        { "RefinedMaterials", "Steel", 30 },
        { "RefinedMaterials", "Glassiron", 10 },
    },

    -- A station built beside another: on rings this far apart round it (metres), at most so many, and this far clear
    -- of the hulls of stations and planets.
    placeM = 30000,
    placeRings = 2,
    clearM = 8000,

    -- A site that got no goods and no work for this long (simulated seconds) is given up.
    giveUpS = 7200,
    -- A Supply project for one of its goods is given up, and opened again, after this long.
    supplyGiveUpS = 1800,

    -- The share of a station's hull strength its site has.
    siteHullShare = 0.2,
    -- The most production modules a station has: past them a new station is needed.
    maxModules = 6,
}
