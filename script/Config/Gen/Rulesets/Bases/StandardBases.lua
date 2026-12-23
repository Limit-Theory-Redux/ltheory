-- What an asteroid base is built of, by its type (`AsteroidBaseGenerator`): a station kind and who builds
-- it, where it is found, the rock it is carved into, its cave, the station-kit modules placed on the
-- rock, how hard it is to find and how many ships it berths. Each rule is drawn by `RuleEvaluator` on
-- the generator's stream for its stage (host, carve, kit, placement, look), so a base of a seed is built
-- the same every time.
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
local function fixed(value) return { type = Rule.Fixed, value = value } end

-- A gun emplacement's mount, by weight: a line gun, point defence or a heavy mount (`Enums.Weapon`
-- `MountRole` and `MountSizeClass` names).
local MOUNTS = weighted({
    { { type = "line", role = "Line", size = "M" }, 3 },
    { { type = "pointDefense", role = "PointDefense", size = "SM" }, 2 },
    { { type = "heavy", role = "Heavy", size = "L" }, 1 },
})

-- A hollow crag kept by raiders: a long bent tunnel to a small chamber behind a blast door, a few rough
-- modules low round the mouth (a half-sunk bunker, an antenna cluster, guns behind blast walls, scrap, a
-- salvaged hull section, armour plates and camouflage on the rock), a faint signal, few dim lamps.
local den = {
    -- The station kind it runs as (`StationEconomyDefs`).
    kind = fixed("Den"),
    -- Who builds it: an `Enums.FactionType` name, or "independent" for no faction.
    builders = weighted({ { "Marauders", 1 } }),
    -- Where it is found.
    where = weighted({ { "belt", 3 }, { "ring", 2 }, { "oreField", 1 } }),
    host = {
        -- The rock's archetype (`AsteroidProcMesh.ARCHETYPES`). Elongated, metallic and slab rocks are
        -- mostly too thin for a tunnel (their caves fall back to dents), so they are rare.
        archetype = weighted({ { "crag", 5 }, { "chunk", 3 }, { "cratered", 2.5 }, { "rubble", 1.5 },
            { "binary", 1.5 }, { "shard", 0.8 }, { "elongated", 0.3 }, { "metallic", 0.2 }, { "slab", 0.2 } }),
        -- Its radius, metres.
        radiusM = range(1400, 2000),
    },
    -- Its cave (`Config.gen.asteroids.carve`, in the rock's units, about 1 across): the tunnel's radius,
    -- its length in capsules (each bent off the straight line by `bend` of the way to the chamber),
    -- the chamber's radius and the light shafts, each a range the rock's roll draws from.
    cave = {
        tunnelR = range(0.068, 0.078),
        capsules = fixed({ 4, 5 }),
        bend = fixed({ 0.2, 0.36 }),
        chamberR = fixed({ 0.12, 0.24 }),
        shafts = fixed({ 0, 1 }),
    },
    -- How large a kit unit (a station's girth scale) is, metres.
    kitUnitM = range(52, 60),
    -- The modules placed on the rock, in order (the large first), how many of each (`BaseModules`).
    kit = {
        { module = "bunker", count = count(1, 1) },
        { module = "hullChunk", count = count(0, 1) },
        { module = "camo", count = count(1, 2) },
        { module = "scrap", count = count(1, 2) },
        { module = "antennas", count = count(1, 1) },
        { module = "battery", count = count(2, 3) },
        { module = "plating", count = count(2, 3) },
    },
    -- How far from the mouth's axis the modules stand, degrees round the rock's middle.
    spread = { from = range(18, 22), to = range(48, 58) },
    -- A gun emplacement's mount.
    mount = MOUNTS,
    -- How large a thing its signal is (`DiscoveryThings`: a station is 1): heard and located only near.
    stealth = fixed(0.35),
    -- Berths in its chamber (its hangar's on a dent), and outside on its docking frame.
    berths = count(2, 4),
    outerBerths = count(1, 1),
    -- The largest ship a berth in the cave takes (its radius, metres): fighters and haulers dock inside;
    -- frigates and larger only outside, on berths sized for `outerShipRadiusM`.
    caveShipRadiusM = fixed(40),
    outerShipRadiusM = fixed(130),
    -- The fewest weapon sockets it has: emplacements are added until it has them.
    minSockets = fixed(2),
    -- How it looks, drawn on a stream of its own (doc/script/asteroid-bases.md, "Look").
    look = {
        -- Its entrance in the cave's throat: a `Hulls/Bases/Entrances` one (blastDoor, hangarSlot, headframe).
        entrance = weighted({ { "blastDoor", 3 }, { "hangarSlot", 1 } }),
        -- Its lamps (round its entrance, on its modules) and how many round its entrance: a
        -- `HullBuilder.Light` name.
        lamp = weighted({ { "DimRed", 2 }, { "DimAmber", 1 } }),
        lamps = count(2, 3),
        -- The guides along its tunnel and the lights by its berths.
        guide = fixed("DimAmber"),
        berthLight = fixed("DimRed"),
        -- How rough it is, 0..1: plates missing, askew and patched round its entrance, blast walls round
        -- its guns.
        rough = range(0.45, 0.65),
        -- Its hull's age and upkeep, 0..1 (the hull material's wear: faded, chipped, rusted, patched),
        -- and how grimed its hull is, 0..1 (paint, accent and metal darker, fewer windows lit): grime, not
        -- age, darkens it (faded paint goes pale).
        age = range(0.6, 0.8),
        upkeep = range(0.03, 0.15),
        grime = range(0.5, 0.65),
        -- How its entrance is cut into the rock: how far back in the throat it sits, in the way
        -- through's radii, and how far its slot's outline follows the throat's rim, 0..1.
        sink = range(0.3, 0.5),
        rim = range(0.45, 0.7),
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

        -- A den kept by independents: the same hidden crag behind a hangar door, cobbled together from
        -- scrap and containers (stacks of them, storage tanks, a salvaged hull section), more berths, a
        -- slightly louder signal.
        smugglerHideout = variant(den, {
            builders = weighted({ { "independent", 1 } }),
            kit = {
                { module = "bunker", count = count(0, 1) },
                { module = "containers", count = count(2, 3) },
                { module = "tanks", count = count(0, 1) },
                { module = "hullChunk", count = count(1, 1) },
                { module = "scrap", count = count(1, 2) },
                { module = "antennas", count = count(1, 1) },
                { module = "battery", count = count(2, 2) },
                { module = "plating", count = count(1, 2) },
                { module = "camo", count = count(0, 1) },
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
                sink = range(0.2, 0.35),
                rim = range(0.35, 0.6),
            },
            stealth = fixed(0.45),
            berths = count(3, 5),
        }),

        -- A mining outpost on a belt's biggest bodies: a short wide tunnel to a large chamber with shafts
        -- under a headframe, industrial modules spread over the rock (tanks, a smelter, a reactor, ore
        -- hoppers, conveyors and pipes into the rock, floodlight masts), a mast and piers; it wants to be
        -- found, and is lit bright.
        miningOutpost = {
            kind = fixed("Outpost"),
            builders = weighted({ { "Corporation", 2 }, { "TradingGuild", 2 }, { "independent", 1 } }),
            where = weighted({ { "belt", 3 }, { "oreField", 2 }, { "ring", 1 } }),
            host = {
                archetype = weighted({ { "chunk", 4 }, { "cratered", 3 }, { "crag", 2.5 }, { "binary", 1.5 },
                    { "rubble", 1 }, { "shard", 0.6 }, { "metallic", 0.4 }, { "elongated", 0.3 }, { "slab", 0.2 } }),
                radiusM = range(2200, 3000),
            },
            cave = {
                tunnelR = range(0.078, 0.09),
                capsules = fixed({ 3, 4 }),
                bend = fixed({ 0.08, 0.22 }),
                chamberR = fixed({ 0.15, 0.3 }),
                shafts = fixed({ 1, 3 }),
            },
            kitUnitM = range(58, 66),
            kit = {
                { module = "smelter", count = count(1, 1) },
                { module = "hab", count = count(1, 2) },
                { module = "tanks", count = count(1, 2) },
                { module = "reactor", count = count(0, 1) },
                { module = "tower", count = count(1, 1) },
                { module = "pier", count = count(0, 1) },
                { module = "hopper", count = count(1, 2) },
                { module = "conveyor", count = count(1, 2) },
                { module = "pipes", count = count(1, 1) },
                { module = "floodMast", count = count(2, 3) },
                { module = "antenna", count = count(1, 1) },
                { module = "battery", count = count(2, 3) },
            },
            spread = { from = range(18, 22), to = range(60, 75) },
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
