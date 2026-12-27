-- What some signals hold besides their credits: old mining lasers that still work (`LaserDesigns`). A
-- laser's numbers are those of `Config.game.mining.lasers`: how far it reaches, how many units of ore a
-- second it takes on a vein, and how long its capacitor burns and refills.
-- Design: doc/script/discovery.md

local Rule = Enums.Gen.Rule

local maker = {
    type = Rule.Weighted,
    values = {
        { value = "Halden Yards", weight = 3 },
        { value = "Orrin Dynamics", weight = 2 },
        { value = "Tamsin Optics", weight = 1 },
    },
}
local archetype = {
    type = Rule.Weighted,
    values = {
        { value = "Prospector", weight = 1 },
        { value = "Rockbiter", weight = 1 },
        { value = "Longvein", weight = 1 },
    },
}

return {
    -- The one every game has, a gutted hauler near the ore field the first flight goes to.
    first = {
        -- How far from the field, as a share of the system's reach, and how far it is heard. A scan at the field
        -- hears it but doesn't locate it (`DiscoveryDefs.Scan.locate`): pinpointing it is the player's to do.
        distance = { type = Rule.Range, min = 0.06, max = 0.09 },
        strength = { type = Rule.Fixed, value = 0.6 },
        -- Years since its ship was lost.
        age = { type = Rule.Range, min = 90, max = 300 },
        -- How far its canisters lie from it at most, twice over (metres).
        sizeM = { type = Rule.Fixed, value = 400 },
        -- Its hull, as a site's piece has it (`SitePieceSpec`): a large one torn open, most of it there, its small
        -- pieces adrift, to be seen from afar for what it is.
        hull = {
            hull = { type = Rule.Fixed, value = "Compact" },
            share = { type = Rule.Fixed, value = 0.8 },
            spread = { type = Rule.Range, min = 0.03, max = 0.045 },
            loose = { type = Rule.Range, min = 0.25, max = 0.35 },
            looseSpread = { type = Rule.Range, min = 0.3, max = 0.45 },
        },
        laser = {
            maker = maker, archetype = archetype,
            rangeM = { type = Rule.Fixed, value = 1200 },
            rate = { type = Rule.Fixed, value = 2.0 },
            burnS = { type = Rule.Fixed, value = 14 },
            rechargeS = { type = Rule.Fixed, value = 5 },
        },
    },

    -- Hidden caches: whether one holds a laser too, and which.
    cache = {
        holdsLaser = { type = Rule.Chance, value = 0.2 },
        age = { type = Rule.Range, min = 60, max = 400 },
        laser = {
            maker = maker, archetype = archetype,
            rangeM = { type = Rule.Range, min = 1000, max = 1400 },
            rate = { type = Rule.Range, min = 1.7, max = 2.4 },
            burnS = { type = Rule.Range, min = 11, max = 16 },
            rechargeS = { type = Rule.Range, min = 5, max = 6 },
        },
    },
}
