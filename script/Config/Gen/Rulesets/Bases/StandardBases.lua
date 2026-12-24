-- What an asteroid base is built of, by its type (`AsteroidBaseGenerator`): a station kind and who builds
-- it, where it is found, the rock it is dug into, its cut and its cave, the works that stand in the cut, how
-- hard it is to find and how many ships it berths. Each rule is drawn by `RuleEvaluator` on the generator's
-- stream for its stage (host, carve, kit, placement, look), so a base of a seed is built the same every time.
-- Design: doc/script/asteroid-bases.md

local Rule = Enums.Gen.Rule

---A Weighted rule over `values`, a list of {value, weight}.
local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
local function fixed(value) return { type = Rule.Fixed, value = value } end

-- A gun emplacement's mount, by weight: a line gun, point defence or a heavy mount (`Enums.Weapon`
-- `MountRole` and `MountSizeClass` names).
local MOUNTS = weighted({
    { { type = "line", role = "Line", size = "M" }, 3 },
    { { type = "pointDefense", role = "PointDefense", size = "SM" }, 2 },
    { { type = "heavy", role = "Heavy", size = "L" }, 1 },
})

-- What the zones of a base's works are for and how they are given their lots (`CutPlan:zone`): how many each has, how
-- much it wants a large one (`area`) and one near the way in (`near`), how high it stands (a share of the cut's
-- depth); `again`: it takes the lots left over.
local function zone(name, count, area, near, high, again)
    return { name = name, count = count, area = area, near = near, high = high, again = again }
end

-- A rift kept by raiders: works low in it that are seen from over it alone, a blast door in its floor, a long
-- bent tunnel to a small chamber, a faint signal, few dim lamps.
local den = {
    -- The station kind it runs as (`StationEconomyDefs`).
    kind = fixed("Den"),
    -- Who builds it: an `Enums.FactionType` name, or "independent" for no faction.
    builders = weighted({ { "Marauders", 1 } }),
    -- Where it is found.
    where = weighted({ { "belt", 3 }, { "ring", 2 }, { "oreField", 1 } }),
    host = {
        -- The rock's archetype (`AsteroidProcMesh.ARCHETYPES`): of those broad enough for a cut and a tunnel.
        archetype = weighted({ { "crag", 5 }, { "chunk", 3 }, { "cratered", 2.5 }, { "rubble", 1.5 },
            { "binary", 0.5 } }),
        -- Its radius, metres.
        radiusM = range(1400, 2000),
    },
    -- Its cave (`Config.gen.asteroids.carve`, in the rock's units, about 1 across): its tunnel's length in
    -- capsules (each bent off the straight line by `bend` of the way to the chamber) and the chamber's radius,
    -- each a range the rock's roll draws from.
    cave = {
        capsules = fixed({ 4, 5 }),
        bend = fixed({ 0.2, 0.36 }),
        chamberR = fixed({ 0.12, 0.24 }),
    },
    -- The cut dug for it (`AsteroidCuts`), in shares of how far its rock's surface lies from its middle: half
    -- its length and width, how round its ends are (a share of the lesser half), its depth, how far along it
    -- the way in lies, that tunnel's radius, the steps its walls go back in and how broken they are. A den's
    -- is a narrow rift.
    cut = {
        long = range(0.36, 0.46), wide = range(0.2, 0.25), round = weighted({ { 0.35, 2 }, { 0.7, 2 }, { 1, 1 } }),
        deep = range(0.2, 0.28), gate = range(-0.17, -0.1), tunnel = range(0.08, 0.088), benches = count(0, 1),
        benchHigh = range(0.09, 0.12), benchWide = range(0.03, 0.045), noise = range(0.035, 0.05),
    },
    -- What it has outside its cut (`AsteroidBaseHulls`): nothing (`pit`), a station's body `grown` out of the rock's
    -- far end or `threaded` out of both, one `bridged` over a gap in it, a band `clasped` round its waist; and the cut of a
    -- base that has something, where it differs.
    outside = weighted({ { "pit", 4 }, { "grown", 2 }, { "threaded", 1 }, { "held", 2 }, { "bridged", 1 },
        { "clasped", 2 } }),
    cutBeside = { long = range(0.27, 0.34), wide = range(0.17, 0.21), gate = range(-0.12, -0.07) },
    -- Its works along the cut's walls (`CutPlan`): how long and deep a lot is and the gap to the next, kit units;
    -- whether both sides are alike; how high its walls are lined (a share of a step), how much of them is left
    -- `bare` rock; galleries over the floor.
    works = {
        lotLong = range(3.4, 6.5), lotDeep = range(1.5, 2.6), lotGap = range(1.2, 3.5), even = chance(0.15),
        lining = range(0.3, 0.7), bare = range(0.45, 0.7), crossings = count(0, 1),
        zones = {
            zone("guns", count(1, 1), 0.2, 1, range(0.4, 0.6)),
            zone("stores", count(1, 2), 0.7, 0, range(0.35, 0.6), true),
            zone("power", count(1, 1), 0.5, -0.6, range(0.4, 0.6)),
            zone("quarters", count(1, 2), 0.4, -0.3, range(0.45, 0.75), true),
        },
    },
    -- How large a kit unit (a station's girth scale) is, metres.
    kitUnitM = range(52, 60),
    -- A gun's mount.
    mount = MOUNTS,
    -- How large a thing its signal is (`DiscoveryThings`: a station is 1): heard and located only near.
    stealth = fixed(0.35),
    -- Berths in its chamber (over its cut's floor where there is no cave), and outside over the pads in its cut.
    berths = count(2, 4),
    outerBerths = count(1, 1),
    -- The largest ship a berth in the cave takes (its radius, metres): fighters and haulers dock inside;
    -- frigates and larger only outside, on berths sized for `outerShipRadiusM`.
    caveShipRadiusM = fixed(40),
    outerShipRadiusM = fixed(130),
    -- The fewest weapon sockets it has: gun towers stand along its walls until it has them.
    minSockets = fixed(2),
    -- How it looks, drawn on a stream of its own (doc/script/asteroid-bases.md, "Look").
    look = {
        -- Its way in, in its cut's floor: a `Hulls/Bases/Entrances` one (blastDoor, hangarSlot, headframe).
        entrance = weighted({ { "blastDoor", 3 }, { "hangarSlot", 1 } }),
        -- Its lamps (round its way in, on its works) and how many round its way in: a
        -- `HullBuilder.Light` name.
        lamp = weighted({ { "DimRed", 2 }, { "DimAmber", 1 } }),
        lamps = count(2, 3),
        -- The guides along its tunnel and the lights by its berths.
        guide = fixed("DimAmber"),
        berthLight = fixed("DimRed"),
        -- How rough it is, 0..1: plates missing, askew and patched, its walls lined unevenly.
        rough = range(0.45, 0.65),
        -- Its hull's age and upkeep, 0..1 (the hull material's wear: faded, chipped, rusted, patched),
        -- and how grimed its hull is, 0..1 (paint, accent and metal darker, fewer windows lit): grime, not
        -- age, darkens it (faded paint goes pale).
        age = range(0.6, 0.8),
        upkeep = range(0.03, 0.15),
        grime = range(0.5, 0.65),
    },
}

---A variant of `base`: its rules with `over`'s laid over them.
local function variant(base, over)
    local v = {}
    for k, rule in pairs(base) do v[k] = rule end
    for k, rule in pairs(over) do v[k] = rule end
    return v
end

return {
    types = {
        den = den,

        -- A den kept by independents: the same rift with a hangar door in its floor, containers stacked by it,
        -- most of it stores, more berths, a slightly louder signal.
        smugglerHideout = variant(den, {
            builders = weighted({ { "independent", 1 } }),
            works = {
                lotLong = range(3.8, 7), lotDeep = range(1.6, 2.8), lotGap = range(0.8, 2.8), even = chance(0.1),
                lining = range(0.35, 0.8), bare = range(0.35, 0.6), crossings = count(1, 2),
                zones = {
                    zone("stores", count(2, 3), 1, 0.2, range(0.35, 0.65), true),
                    zone("guns", count(1, 1), 0, 0.5, range(0.4, 0.6)),
                    zone("control", count(0, 1), 0, 1, range(0.4, 0.55)),
                    zone("power", count(1, 1), 0.4, -0.5, range(0.4, 0.55)),
                    zone("quarters", count(1, 2), 0.3, -0.3, range(0.45, 0.75), true),
                },
            },
            look = {
                entrance = weighted({ { "hangarSlot", 4 }, { "blastDoor", 1 } }),
                lamp = fixed("DimAmber"),
                lamps = count(2, 4),
                guide = fixed("DimAmber"),
                berthLight = fixed("DimAmber"),
                rough = range(0.65, 0.85),
                age = range(0.55, 0.8),
                upkeep = range(0.1, 0.3),
                grime = range(0.4, 0.55),
            },
            stealth = fixed(0.45),
            berths = count(3, 5),
        }),

        -- A mining outpost on a belt's biggest bodies: an open pit dug in steps, its works round it (a plant, its
        -- power, quarters away from both, the control over the way in), a headframe over a short wide tunnel to
        -- a large chamber; it wants to be found, and is lit bright.
        miningOutpost = {
            kind = fixed("Outpost"),
            builders = weighted({ { "Corporation", 2 }, { "TradingGuild", 2 }, { "independent", 1 } }),
            where = weighted({ { "belt", 3 }, { "oreField", 2 }, { "ring", 1 } }),
            host = {
                archetype = weighted({ { "chunk", 4 }, { "cratered", 3 }, { "crag", 2.5 }, { "rubble", 1 },
                    { "binary", 0.5 } }),
                radiusM = range(2200, 3000),
            },
            cave = {
                capsules = fixed({ 3, 4 }),
                bend = fixed({ 0.08, 0.22 }),
                chamberR = fixed({ 0.15, 0.3 }),
            },
            -- An open pit dug in steps, its floor paved.
            cut = {
                long = range(0.38, 0.48), wide = range(0.23, 0.3),
                round = weighted({ { 0.25, 3 }, { 0.6, 2 }, { 1, 2 } }),
                deep = range(0.2, 0.26), gate = range(-0.2, -0.12), tunnel = range(0.074, 0.084), benches = count(1, 2),
                benchHigh = range(0.08, 0.1), benchWide = range(0.03, 0.05), noise = range(0.015, 0.025),
            },
            outside = weighted({ { "pit", 3 }, { "grown", 3 }, { "threaded", 1.5 }, { "held", 2 }, { "bridged", 1 },
                { "clasped", 2.5 } }),
            cutBeside = { long = range(0.28, 0.35), wide = range(0.18, 0.22), gate = range(-0.13, -0.08),
                deep = range(0.17, 0.21) },
            works = {
                lotLong = range(4.2, 8), lotDeep = range(2.2, 3.8), lotGap = range(1.2, 3.4), even = chance(0.35),
                lining = range(0.5, 0.9), bare = range(0.25, 0.5), crossings = count(1, 2),
                zones = {
                    zone("control", count(1, 1), 0, 1, range(0.45, 0.6)),
                    zone("plant", count(1, 2), 1, 0, range(0.45, 0.7), true),
                    zone("power", count(1, 1), 0.5, -0.5, range(0.4, 0.55)),
                    zone("quarters", count(1, 2), 0.4, -0.8, range(0.6, 0.9), true),
                    zone("stores", count(1, 2), 0.5, 0.3, range(0.35, 0.55), true),
                    zone("guns", count(1, 1), 0, 0, range(0.4, 0.55)),
                },
            },
            kitUnitM = range(58, 66),
            mount = MOUNTS,
            stealth = fixed(1.0),
            berths = count(3, 6),
            outerBerths = count(2, 2),
            caveShipRadiusM = fixed(40),
            outerShipRadiusM = fixed(130),
            minSockets = fixed(3),
            look = {
                entrance = fixed("headframe"),
                lamp = fixed("Work"),
                lamps = count(3, 5),
                guide = fixed("Green"),
                berthLight = fixed("Work"),
                rough = range(0.05, 0.15),
                age = range(0.45, 0.7),
                upkeep = range(0.4, 0.6),
                grime = range(0.1, 0.2),
            },
        },
    },
}
