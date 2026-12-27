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
    -- What a site bids more for a good made in the system that keeps it waiting, in `steps` equal steps: one each
    -- `afterS` simulated seconds the good doesn't come; once `endShare` of the goods' mass is there, one at once and
    -- one each `endAfterS`. All of them are `share` of the usual bid, and `trip` credits over all units missing: the
    -- last few make a load that wouldn't pay a hauler's trip (`EconomyAgentSystem.minProfit`). So that holding goods
    -- back for it doesn't pay, `share` stays under what a haul contract pays a unit anyway (`ProjectMethods.feeShare`),
    -- and `trip` under what a good load earns. A project sets the most of it aside.
    late = { afterS = 600, endShare = 0.9, endAfterS = 120, steps = 4, share = 0.1, trip = 100 },

    -- The mass of goods one construction drone builds in a second, and how near the site (metres) the drone bay it
    -- flies from must be: farther than the outermost ring a station is built on (`placeM`, `placeRings`).
    drone = { massPerS = 0.4, reachM = 65000 },
    -- The construction ship an owner with no drone bay in reach hires (as many drones build as the bay in its loadout
    -- holds): its pay for a whole site, as a share of the goods' start prices. A site whose goods lie unbuilt for
    -- `afterS` simulated seconds, its owner's drones gone, hires one too.
    crew = { ship = "IndustryShip", share = 0.1, afterS = 600 },
    -- A hired ship (`Contractors`): it parks this far off the hull it works at (metres) and is there within
    -- `arriveM` of its spot; with its hirer in another system its flight there takes `flightS`. With no gate to
    -- leave by it flies `leaveM` out, and it is gone after `leaveMostS` at the latest (simulated seconds). It is paid
    -- as it works, each `payShare` of its pay; after one was lost the next comes `againS` later.
    hired = { gapM = 400, arriveM = 1000, flightS = 300, leaveM = 30000, leaveMostS = 1800, payShare = 0.1,
        againS = 180 },
    -- The depot a new station's goods are brought to while it is built (`Depots`): its hull is that of the station kind
    -- `body` (`Rulesets/Stations/StationBodies`), `radiusM` large (metres), with large berths for ships up to
    -- `berthLengthM` long. It stands `gapM` off the site's hull, and at least `clearRadii` of the site's radii from
    -- its centre: navigation keeps ships that near to a station from flying on. A hired ship brings it for `credits`;
    -- it unfolds and folds up in `unfoldS` simulated seconds, and has `hullShare` of a station's hull strength. Of the
    -- goods not built in yet `driftShare` is left adrift when it is destroyed, the rest burns. Raiders rob one at most
    -- every `robbedS` simulated seconds. Its racks are seen to be full once `fullShare` of all the site's goods, by
    -- mass, lies there unbuilt.
    depot = { body = "Depot", radiusM = 200, gapM = 1000, clearRadii = 1.5, berthLengthM = 1100, berthBeamM = 300,
        credits = 500, unfoldS = 60, hullShare = 0.1, driftShare = 0.5, robbedS = 1800, fullShare = 0.25 },
    -- What the realm that holds a place asks of an owner that is none of its own: the standing
    -- (`StandingDefs`) its ruler has to have of them, and the credits a new station pays it once it is founded.
    permit = { level = "Friendly", fee = 5000 },

    -- The frame a new station's modules are mounted in, for each kilometre of its kind's middle radius
    -- (item group, item, count).
    framePerKm = {
        { "Intermediates", "StructuralAlloy", 40 },
        { "RefinedMaterials", "Steel", 30 },
        { "RefinedMaterials", "Glassiron", 10 },
    },

    -- A station built beside another: on rings this far apart round it (metres), at most so many, and this far clear
    -- of the hulls of stations and planets. One at a planet stands `placeRadii` of its radii from its centre, one at
    -- an ore or gas field `clearM` outside it, the next rings as far apart.
    placeM = 30000,
    placeRadii = 2.6,
    placeRings = 2,
    clearM = 8000,
    -- How much farther from the star than the system's outermost planet, gate, station or field one may stand, as a
    -- share of that distance: past it haulers would fly for too long.
    edgeShare = 0.1,

    -- While its owner is in another system, a site gets the goods made here at a rate that brings a whole site's in
    -- this long (simulated seconds).
    awaySupplyS = 3600,

    -- A site that got no goods and no work for this long (simulated seconds) is given up.
    giveUpS = 7200,
    -- A Supply project for one of its goods is given up, and opened again, after this long.
    supplyGiveUpS = 1800,

    -- The share of a station's hull strength its site has.
    siteHullShare = 0.2,
    -- The most production modules a station has: past them a new station is needed.
    maxModules = 6,
}
