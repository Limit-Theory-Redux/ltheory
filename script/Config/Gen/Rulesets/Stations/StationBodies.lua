-- The one-body stations' rules (`StationBodies`; doc/script/station-bodies.md): the families a station of a kind
-- is drawn from, what each family's shape is drawn by (`RuleEvaluator`, on the station's stream; lengths are
-- shares of its radius, angles radians), and the bay each production module opens in its body.

local Rule = Enums.Gen.Rule

local function weighted(values)
    local list = {}
    for i, v in ipairs(values) do list[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = list }
end

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function only(value) return { type = Rule.Fixed, value = value } end
local function chance(value) return { type = Rule.Chance, value = value } end

return {
    -- The families of a kind, by weight: what its work asks for.
    kinds = {
        Colony = { Spindle = 3, Saucer = 3, Crescent = 2, Spine = 2, Stack = 2, Star = 1, Monolith = 1, Shards = 1,
            Bloom = 1 },
        Outpost = { Star = 2, Spindle = 1, Spine = 2, Saucer = 1, Stack = 1, Rig = 1, Shards = 1, Monolith = 1,
            Bloom = 1 },
        Den = { Works = 1, Rig = 1, Stack = 1, Crescent = 1, Spine = 1, Star = 1, Shards = 1 },
        PowerPlant = { Works = 1, Spine = 2, Stack = 2, Star = 1, Crescent = 1, Rig = 1, Shards = 2, Monolith = 1,
            Bloom = 1 },
        Refinery = { Works = 2, Rig = 2, Stack = 2, Spine = 2, Star = 1, Crescent = 1, Monolith = 1, Bloom = 1 },
        Foundry = { Works = 2, Rig = 2, Stack = 2, Star = 1, Spine = 1, Crescent = 1, Monolith = 1, Bloom = 1 },
        OreWorks = { Works = 2, Rig = 2, Star = 2, Stack = 1, Spine = 1, Crescent = 1, Monolith = 1, Bloom = 1 },
        Fabricator = { Star = 2, Saucer = 2, Spindle = 2, Stack = 1, Rig = 1, Crescent = 2, Spine = 1, Shards = 1,
            Bloom = 1, Monolith = 1 },
        PartsFactory = { Star = 3, Rig = 1, Stack = 1, Spine = 2, Crescent = 1, Saucer = 2, Spindle = 1,
            Monolith = 1, Shards = 1, Bloom = 1 },
        Shipyard = { Yard = 5, Crescent = 1, Rig = 1, Star = 1, Stack = 1, Saucer = 1 },
        -- The depot beside a building site (`ConstructionConfig.depot`).
        Depot = { Depot = 1 },
    },
    -- The plant a family is itself: a shipyard built as a slip needs none.
    has = { Yard = "slip" },
    -- How much more, or less, a style's form likes a family (1 without one).
    likes = {
        industrial = { Works = 0.8, Rig = 0.8, Stack = 0.7, Star = 1.1, Saucer = 1.4, Spindle = 1.3, Shards = 0,
            Bloom = 0, Monolith = 0.2 },
        crystalline = { Shards = 2.8, Spindle = 2, Crescent = 1.5, Works = 0.25, Rig = 0.25, Stack = 0.6, Bloom = 0.2,
            Monolith = 0.2 },
        organic = { Bloom = 3.5, Crescent = 2, Star = 1.5, Works = 0.2, Rig = 0, Stack = 0.3, Spine = 0.6, Shards = 0,
            Monolith = 0 },
        ancient = { Monolith = 3.5, Saucer = 1.5, Spindle = 0.6, Works = 0.4, Rig = 0.5, Stack = 0.8, Spine = 0.7,
            Shards = 0, Bloom = 0 },
    },
    -- `beside`: a family's plant (`plants`) lies out from it, level with the system's plane, instead of hanging below.
    families = {
        -- A blade tower through a turning wheel on swept spokes, a still dock ring above it. `twin`: two blades side
        -- by side; `wheels`: how many, each `nested` times the last; `gap`: the rim in arcs, that far apart.
        Spindle = {
            top = range(0.55, 0.95), bottom = range(0.6, 1.05), blade = range(0.07, 0.11), slim = range(0.4, 0.62),
            thick = range(0.38, 0.8), twin = chance(0.25), wheel = range(0.46, 0.76), wheelWidth = range(0.04, 0.07),
            wheels = weighted({ { 1, 5 }, { 2, 3 }, { 3, 1 } }), nested = range(0.6, 0.86),
                secondAt = range(-0.46, -0.3),
            gap = weighted({ { 0, 3 }, { 0.3, 1 }, { 0.75, 1 } }), spokes = count(3, 6), sweep = range(0, 0.95),
            dockAt = range(0.28, 0.42), dockRing = range(0.18, 0.3), dockGap = range(0.35, 1.3), berths = count(3, 6),
            fins = chance(0.6),
        },
        -- Broad arms out of one disc, flat in the system's plane, a thin ring behind them. `spread`: all round, or
        -- fanned over that much of a turn (two arms stand at a `corner`: an L); `other`: every second arm's length;
        -- `curve`: how far an arm sweeps round on its way out; `tower`: a tower out of the disc's court, this high.
        Star = {
            beside = chance(0.7),
            arms = weighted({ { 2, 2 }, { 3, 3 }, { 4, 2 }, { 5, 3 }, { 6, 2 } }), corner = range(1.5, 2.2),
            spread = weighted({ { 6.3, 3 }, { 3.5, 1 }, { 2.6, 1 } }), other = weighted({ { 1, 2 }, { 0.68, 2 } }),
            curve = weighted({ { 0, 3 }, { 0.55, 1 }, { -0.55, 1 }, { 1, 1 } }), prong = range(0.09, 0.2),
            hub = range(0.18, 0.32), reach = range(0.76, 0.92), longer = weighted({ { 1, 2 }, { 1.2, 1 } }),
            width = range(0.07, 0.1), waist = range(0.52, 0.8), head = range(0.95, 1.35), ring = chance(0.55),
            ringAt = range(0.48, 0.68), tower = weighted({ { 0, 2 }, { 0.22, 1 }, { 0.4, 1 } }),
                crown = range(0.24, 0.4),
        },
        -- A rib cage round a slipway on one long keel. `wrap`: how far the ribs close over it, from an open cradle to
        -- a tunnel; `squash`: how wide it is for its height; `command`: where its command tower stands.
        Yard = {
            ribs = count(7, 14), cage = range(0.19, 0.27), taper = range(0.1, 0.6), wrap = range(1.6, 2.85),
            squash = range(0.85, 1.35), lean = range(-0.12, 0.12), blade = range(0.32, 0.55),
                bladeAt = range(-0.3, 0.45),
            slim = range(0.045, 0.062), command = weighted({ { "head", 3 }, { "side", 2 }, { "twin", 1 } }),
                stores = count(2, 4),
            under = range(0.3, 0.7), blocks = count(5, 9), cranes = count(1, 3), craneAt = range(-0.5, -0.2),
        },
        -- One heavy works, its tanks held in its own frame and radiators off its hall. `double`: two hulls `apart`,
        -- framed together; `upper`: a second hall over the first; `stern`: how long
        -- it is aft of its hall, by the usual; `cant`: how its radiators rise from the plane,
        -- `boom`: how far off a furnace stands where it has no plant; `long`: tanks lying along it; `aft`: the crew
        -- tower at its stern.
        Works = {
            girth = range(0.12, 0.22), height = range(0.08, 0.15), hall = range(0.35, 0.7), double = chance(0.45),
            apart = weighted({ { 0, 1 }, { 0.6, 1 }, { 1.1, 1 } }),
            upper = weighted({ { 0, 3 }, { 0.07, 1 }, { 0.12, 1 } }), upperAt = range(0, 1), stern = range(0.9, 1.6),
            tanks = count(2, 5), tankSize = range(0.045, 0.09), long = chance(0.45), frames = count(3, 7),
            radiators = count(1, 4), span = range(0.16, 0.6), cant = weighted({ { 0, 2 }, { 0.8, 2 }, { -0.7, 1 },
                { 1.4, 2 } }), boom = range(0.2, 0.46),
            pierLong = range(0.3, 0.62), pierShort = range(0.12, 0.32), piers = weighted({ { 1, 1 }, { 2, 2 } }),
            tower = range(-0.08, 0.08), towerHigh = range(0.1, 0.42), aft = chance(0.35), portSide = chance(0.5),
        },
        -- One broad deck, its work in `blocks` on both faces (tall on one `side`, opposite sides over and under), a
        -- command `tower` through one end of it (`under`: how much of it is below), piers off its edges; `long`: its
        -- length by its width.
        Rig = {
            wide = range(0.38, 0.58), long = range(1.0, 1.5), thick = range(0.032, 0.048), chamfer = range(0.08, 0.3),
            blocks = count(3, 7), high = range(0.04, 0.13), side = weighted({ { -1, 1 }, { 1, 1 } }),
            tower = range(0.16, 0.42), under = range(0.4, 0.9),
            piers = count(1, 3), pier = range(0.12, 0.34), wings = count(0, 2), span = range(0.4, 0.75),
        },
        -- Halls one behind another along a trunk, round and square by turns, widest at `widest` of its length, `fall`
        -- of that lost to its ends, the square ones hung off it by `shift`; `arms` reach out from the widest, every
        -- second one `other` as far.
        Stack = {
            high = range(0.9, 1.6), halls = count(3, 6), girth = range(0.17, 0.3), fall = range(0.3, 0.65),
            widest = range(0, 0.99), gap = range(0.16, 0.42), first = count(0, 1), deep = range(0.55, 1),
            trunk = range(0.05, 0.09), shift = range(0.15, 0.55), arms = count(2, 5),
            reach = range(0.18, 0.5), other = range(0.45, 1),
            turn = weighted({ { -1, 1 }, { 1, 1 } }), wings = count(0, 4), span = range(0.25, 0.55),
                tower = range(0.1, 0.4),
        },
        -- A dome over a stack of `dishes` (each `dish` of the last's size) on a stem that hangs `drop` below it.
        -- `arms`: thin ones far out off its rim, `armLong` by the dome's radius, every second `armOther` as long.
        Saucer = {
            beside = chance(0.65),
            cap = range(0.55, 0.98), dome = range(0.12, 0.42), under = range(0.08, 0.42),
            halo = weighted({ { 0, 3 }, { 1.14, 1 }, { 1.3, 1 } }), stem = range(0.12, 0.2), drop = range(0.3, 1.0),
            dish = range(0.5, 0.72), dishes = count(0, 4), towers = count(1, 6), tower = range(0.12, 0.6),
            berths = count(5, 9), arms = weighted({ { 0, 2 }, { 2, 1 }, { 3, 2 }, { 4, 1 }, { 5, 1 } }),
                armLong = range(1.1, 1.9), armOther = range(0.45, 1), armSlim = range(0.022, 0.034),
        },
        -- One arc, its harbour inside it: how much of a turn, how thick at its middle, a thin arc `inner` to it (0:
        -- none), towers down its back.
        Crescent = {
            arc = range(2.6, 5.2), radius = range(0.68, 0.86), girth = range(0.1, 0.18), flat = range(0.35, 0.62),
            shift = range(0, 0.15), inner = weighted({ { 0, 2 }, { 0.62, 1 }, { 0.74, 1 } }), struts = count(4, 9),
            tower = range(0.2, 0.62), slim = range(0.35, 0.65), lesser = count(0, 3),
            keel = range(0.4, 0.95), berths = count(2, 4),
        },
        -- A long spine through turning drums, every second one a `wheel` that much broader; `branch`: a second
        -- spine across it (from its head: an L).
        Spine = {
            girth = range(0.045, 0.07), drums = weighted({ { 1, 3 }, { 2, 3 }, { 3, 2 } }),
            drum = range(0.17, 0.34), fall = range(-0.4, 0.5),
            fill = range(0.45, 0.8), broad = count(0, 1), wheel = range(1.15, 1.5),
            branch = weighted({ { "none", 3 }, { "head", 2 }, { "tee", 2 }, { "cross", 1 } }),
            branchAt = range(-0.62, -0.56), reach = range(0.45, 0.8), tower = range(0.12, 0.34),
            under = range(0.4, 0.9), core = range(0.07, 0.12),
            wing = range(0.25, 0.5), sweep = range(0, 0.6),
        },
        -- Terraces foot to foot (`bow`: how they draw in, `cleft`: half the gap at their waist, their core in it),
        -- `masses` of them side by side (`apart` by the foot's size, the others `lesser` as high), each `broad` by its
        -- depth; `hoops` turning round one alone. At the waist a `platform`: a ring, most of one (`arc`, open by `gap`
        -- either way), a square `frame` or two `wharves`. Obelisks out on causeways round it, every second one
        -- `stagger` as high, `hang` of their height below.
        Monolith = {
            beside = chance(0.65), base = range(0.26, 0.42), sides = weighted({ { 4, 2 }, { 6, 1 } }),
            steps = count(3, 6), masses = weighted({ { 1, 5 }, { 2, 3 }, { 3, 2 } }), apart = range(0.72, 1.0),
            lesser = range(0.45, 0.9), broad = weighted({ { 1, 3 }, { 1.7, 1 }, { 2.4, 1 } }),
            top = range(0.4, 1.0), bottom = range(0.45, 1.0), peak = range(0.12, 0.45), bow = range(0.6, 1.8),
            cleft = weighted({ { 0, 3 }, { 0.05, 1 }, { 0.09, 1 } }),
            hoops = weighted({ { 0, 2 }, { 1, 1 }, { 2, 2 } }), hoopAt = range(0.25, 0.65),
            waist = weighted({ { "ring", 3 }, { "arc", 2 }, { "frame", 2 }, { "wharves", 2 } }),
            gap = range(0.35, 0.6), platform = range(0.46, 0.66), reach = range(0.74, 0.95),
            obelisks = weighted({ { 0, 2 }, { 2, 2 }, { 3, 1 }, { 4, 2 }, { 6, 1 }, { 8, 1 } }),
            obelisk = range(0.2, 0.62), hang = range(0.35, 1.1), stagger = weighted({ { 1, 2 }, { 0.5, 1 } }),
        },
        -- Crystals out of one heart: how many lean round the tallest, how steeply, every second one `other` as much.
        Shards = {
            beside = chance(0.65),
            top = range(0.6, 1.05), bottom = range(0.4, 0.95), girth = range(0.11, 0.17), shards = count(3, 7),
            reach = range(0.45, 0.85), tilt = range(0.2, 0.95), other = weighted({ { 1, 1 }, { -0.8, 2 }, { 0.3, 1 } }),
            ring = range(0.42, 0.72), berths = count(4, 7),
        },
        -- Straight crystals with short points (`point` of their own width, `aside` off its middle) out of one `root`,
        -- the longest upright, the others leaning from `upright` to `spread` (radians off it). Only on a rock
        -- (`BaseHulls`).
        Druse = {
            top = range(0.85, 1.15), root = range(0.35, 0.5), girth = range(0.14, 0.2), point = range(0.8, 1.5),
            aside = range(0.25, 0.5), crystals = count(6, 11), upright = range(0.3, 0.5), spread = range(0.95, 1.3),
            first = range(0, 6.28),
            quartersAt = range(0.48, 0.6), berths = count(2, 4),
        },
        -- Petals round a heart over a long root: how far they reach, curl round and lift; a second ring `inner` to
        -- them and one `under`.
        Bloom = {
            heart = range(0.13, 0.2), root = range(0.4, 0.7), stamen = range(0.2, 0.5), petals = count(3, 7),
            reach = range(0.7, 0.95), wide = range(0.12, 0.24), lift = range(-0.12, 0.28), curl = range(-0.6, 0.9),
            inner = chance(0.5), under = chance(0.75), berths = count(3, 6),
        },
        -- A hub `hub` long either way on a mast (both of a `section`), a head of `sides` sides at either end of that.
        -- `racks` of open cells stand out from each rim of the hub, `long` by `deep` and at most `wide` either way,
        -- the first at `turn`; folded they lie `core` off the mast's axis, and the last of them starts to open after
        -- `lag` of the time that takes. In them `rows` of crates (`crate`: their section, `ends`: how far their ends
        -- draw in), which come and go in `loads` steps, as unevenly as `scatter` (rows) from the hub out.
        Depot = {
            section = only("BLOCK"), sides = only(8), racks = weighted({ { 4, 3 }, { 3, 1 } }),
            turn = only(math.pi / 2), lag = only(0.35),
            hub = range(0.32, 0.38), core = range(0.115, 0.135), deep = range(0.16, 0.19), wide = range(0.13, 0.16),
            long = range(0.56, 0.68), rows = count(5, 7), crate = only("BLOCK"), ends = only(0), loads = only(16),
            scatter = range(1.2, 2.4), mix = count(1, 1000000),
        },
    },
    -- What a style's form builds in its own way, over the families' rules (its surfaces are its language's:
    -- `Hulls/HullLanguages`): industry builds straight and bare, an ancient order square, even and high, a grown
    -- one curls.
    forms = {
        industrial = {
            Spindle = { sweep = range(0, 0.08), thick = range(0.6, 0.95), fins = chance(0), twin = chance(0.35) },
            Star = { curve = range(0, 0), waist = range(0.75, 0.95), head = range(1, 1.25) },
        },
        organic = {
            Spindle = { sweep = range(0.8, 1.5), spokes = count(5, 7), gap = weighted({ { 0, 1 }, { 0.4, 2 } }) },
            Star = { curve = weighted({ { 0.7, 1 }, { -0.7, 1 }, { 1.3, 1 } }), waist = range(0.45, 0.6),
                arms = weighted({ { 3, 2 }, { 5, 2 }, { 6, 2 }, { 7, 1 } }) },
            Yard = { wrap = range(2.3, 2.95), lean = range(0.08, 0.2), ribs = count(11, 16) },
            Depot = { section = only("ROUND"), sides = only(40), racks = weighted({ { 3, 1 }, { 5, 2 } }),
                crate = only("ROUND"), ends = only(0.5) },
        },
        crystalline = {
            Depot = { section = only("HEX"), sides = only(6), racks = weighted({ { 3, 2 }, { 6, 1 } }),
                crate = only("HEX"), ends = only(0.6) },
        },
        ancient = {
            Spindle = { sweep = range(0, 0), spokes = weighted({ { 4, 2 }, { 6, 1 } }), thick = range(0.75, 1),
                blade = range(0.1, 0.13), slim = range(0.25, 0.45), gap = weighted({ { 0, 2 }, { 0.2, 1 } }) },
            Star = { arms = weighted({ { 4, 3 }, { 6, 1 } }), curve = range(0, 0), spread = range(6.3, 6.3),
                longer = range(1, 1), tower = range(0.35, 0.6), waist = range(0.8, 1) },
            Depot = { section = only("BOX"), sides = only(4), racks = only(4), crate = only("BOX") },
        },
    },
    -- What moves on a station (`Bodies/Movers`): its rings' weight (g at the rim) and how many quarters stand out of
    -- them, its sensor's make, size and pace (radians a second), its dishes, its cranes' reach, pace and swing.
    movers = {
        gravity = range(0.35, 0.9), pods = count(5, 11),
        sensor = weighted({ { "array", 3 }, { "bar", 2 }, { "hoop", 1 } }), sensorSize = range(0.045, 0.075),
        sensorRate = range(0.3, 0.8), dishes = count(1, 3), dishSize = range(0.022, 0.042),
            dishRate = range(0.05, 0.12),
        jib = range(0.16, 0.26), craneRate = range(0.06, 0.12), craneSwing = range(0.6, 1.0),
    },
    -- A form's own movers, over everyone's.
    moversOf = {
        ancient = { sensor = weighted({ { "hoop", 1 } }), sensorRate = range(0.12, 0.25), pods = count(4, 6) },
        organic = { sensor = weighted({ { "hoop", 2 }, { "array", 1 } }), pods = count(7, 13) },
        crystalline = { sensor = weighted({ { "bar", 2 }, { "array", 1 } }) },
    },
    -- What a kind's work needs outside its hull (`Bodies/Plants`): only what is truly huge, or hot, or cannot be kept
    -- inside. `build` which, `size` its length in the station's radius, the rest its own settings. Factories have none.
    plants = {
        Refinery = { build = "tanks", size = range(0.6, 0.85), ball = range(0.1, 0.145), count = count(3, 5),
            tiers = weighted({ { 1, 1 }, { 2, 3 } }), store = weighted({ { "capsule", 3 }, { "ball", 1 } }),
            tall = range(1.2, 1.6), uneven = weighted({ { 0, 2 }, { 0.3, 1 } }),
                turned = weighted({ { 0, 1 }, { 1, 1 } }) },
        Foundry = { build = "furnace", size = range(0.5, 0.68), wide = range(0.19, 0.26), sails = count(2, 4),
            span = range(0.32, 0.6), pipes = count(8, 14) },
        OreWorks = { build = "intake", size = range(0.55, 0.72), wide = range(0.28, 0.38), drum = range(0.14, 0.19),
            sides = weighted({ { 8, 2 }, { 12, 1 } }), bars = count(5, 9) },
        PowerPlant = { build = "reactor", size = range(0.75, 1.05), ball = range(0.085, 0.115),
            blades = weighted({ { 2, 3 }, { 3, 2 }, { 4, 2 } }), span = range(0.3, 0.52), panels = count(3, 6) },
        Shipyard = { build = "slip", size = range(0.75, 1.0), wide = range(0.24, 0.36), long = range(1.3, 1.9),
            ribs = count(8, 14), wrap = range(1.5, 2.4), crane = range(-0.6, 0.6) },
    },
    -- A form's own settings for a kind's plant, over everyone's.
    plantsOf = {
        crystalline = {
            Refinery = { store = only("prism"), ball = range(0.085, 0.12), tall = range(2.2, 3.2),
                count = count(4, 6), tiers = only(1), uneven = range(0.2, 0.5) },
            OreWorks = { sides = only(6) },
        },
        organic = {
            Refinery = { store = only("pod"), ball = range(0.1, 0.14), tall = range(1.7, 2.3),
                count = count(4, 6), tiers = only(1), uneven = range(0.25, 0.5) },
            OreWorks = { sides = only(36) },
        },
        ancient = {
            Refinery = { store = only("drum"), ball = range(0.1, 0.14), tall = range(1.2, 1.6) },
            OreWorks = { sides = only(4) },
        },
    },
    -- The row a production module opens along the body that houses it (`HullSkinRow`), and what it stands for.
    bays = {
        SolarArray = { kind = "trench", depth = 8 },
        Reactor = { kind = "fins", pitch = 14, height = 5 },
        Smelter = { kind = "fins", pitch = 16, height = 4 },
        Foundry = { kind = "fins", pitch = 20, height = 6 },
        ElectronicsWorks = { kind = "trench", depth = 9 },
        Fabricator = { kind = "doors", pitch = 60 },
        AssemblyHall = { kind = "doors", pitch = 110, depth = 9 },
        Drydock = { kind = "ribs", pitch = 60, depth = 14 },
        Hydroponics = { kind = "glass", pitch = 24 },
        Settlement = { kind = "windows", lit = 0.7 },
    },
}
