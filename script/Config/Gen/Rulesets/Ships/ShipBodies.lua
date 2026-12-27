-- The rules ships are built by as one body (`ShipBodies`): which families of form a kind is drawn from, what each
-- family may look like, and what a kind carries. Read by `RuleEvaluator`, as the other generation rules are.
-- Sizes are in the ship's half length; a ship lies nose at -1, tail at 1.

local Rule = Enums.Gen.Rule

local function range(min, max) return { type = Rule.Range, min = min, max = max } end
local function fixed(value) return { type = Rule.Fixed, value = value } end
local function count(min, max) return { type = Rule.Count, min = min, max = max } end
local function chance(value) return { type = Rule.Chance, value = value } end
local function weighted(pairsOf)
    local values = {}
    for i, v in ipairs(pairsOf) do values[i] = { value = v[1], weight = v[2] } end
    return { type = Rule.Weighted, values = values }
end

return {
    -- What a kind is: `long` its length in the metres its detail is made for (`HullSkin`), `crewed` large enough for
    -- decks of windows, how many drives, its families by weight, the chance of each part laid on (`extras`), and how
    -- much of a family's settings it has (`build`): a bomber is stockier than a fighter of its family. `shapes` are
    -- its own rules for a family, over the family's and the form's. `guns`: how much larger against its hull the
    -- plinths of its guns are than a battleship's. `cargo` is what one that hauls carries in plain sight, whatever its
    -- family.
    kinds = {
        Drone = { long = 340, engines = count(1, 2), families = { Pod = 4, Manta = 2, Claw = 1, Blades = 1 },
            extras = {} },
        Fighter = { long = 760, canopy = true, engines = count(1, 3),
            families = { Dart = 4, Twin = 2, Manta = 3, Blades = 2, Claw = 1 }, extras = { spear = 0.08 } },
        Bomber = { long = 950, canopy = true, engines = count(2, 4),
            families = { Twin = 3, Manta = 3, Dart = 2, Claw = 2, Lance = 1 }, extras = { hood = 0.15 },
            build = { width = 1.3, height = 1.4, span = 0.88, tip = 1.3 } },
        Miner = { long = 950, canopy = true, engines = count(2, 4),
            families = { Claw = 5, Barge = 2, Pod = 2, Twin = 1 }, extras = { halo = 0.12, lamps = 0.6 },
            build = { width = 1.12, height = 1.15 } },
        Hauler = { long = 1500, crewed = true, engines = count(2, 6),
            families = { Barge = 6, Twin = 1, Lance = 1 }, extras = { halo = 0.12, hood = 0.12, dish = 0.5 },
            cargo = { rows = count(3, 5), hold = weighted({ { "box", 3 }, { "drum", 1 }, { "tank", 2 } }) } },
        Frigate = { long = 2300, crewed = true, engines = count(3, 6),
            families = { Lance = 6, Blades = 1, Twin = 1, Manta = 1, Claw = 0.4 },
            extras = { spear = 0.2, halo = 0.12, hood = 0.12, dish = 0.4 } },
        -- The larger warships: families of their own, each faction's one it builds most.
        -- A corvette is a hunter: a short lean hull that is mostly drives, no hangar, few decks.
        Corvette = { long = 1500, crewed = true, engines = count(2, 4), guns = 1.8,
            families = { Bastion = 1, Rampart = 1, Talon = 1, Carapace = 1 }, extras = {},
            shapes = {
                Bastion = { masses = weighted({ { 1, 3 }, { 2, 4 } }), width = range(0.12, 0.23),
                    height = range(0.08, 0.15), tiers = fixed(1), below = fixed(0), side = weighted({ { 0, 2 },
                    { 0.35, 1 }, { 0.6, 1 } }), keel = fixed(0), pod = weighted({ { 0, 1 }, { 0.42, 1 }, { 0.62, 2 },
                    { 0.85, 1 } }), bowLong = range(0.2, 0.6), front = range(0.35, 0.7),
                    heavy = weighted({ { "aft", 2 }, { "fore", 1 } }), tower = range(0.3, 0.45),
                    deckHigh = range(0.16, 0.26) },
                Rampart = { blocks = count(2, 3), apart = range(0.06, 0.09), height = range(0.08, 0.16),
                    prow = range(0.3, 0.62), prowHigh = range(0.3, 1), arches = count(0, 2), keep = count(1, 2),
                    keepAt = range(0.45, 0.8), counter = fixed(0), pylon = range(0.4, 1.2),
                    transept = weighted({ { 0, 1 }, { 0.2, 1 }, { 0.34, 2 } }), transeptAft = range(-0.25, 0.12) },
                Talon = { width = weighted({ { 0.13, 2 }, { 0.19, 2 } }), reach = range(0.09, 0.15),
                    thick = range(0.03, 0.045), angles = weighted({ { { 24, -40 }, 2 }, { { 0, 90 }, 1 },
                    { { 90, -22 }, 2 }, { { -28, 48 }, 2 }, { { 0 }, 1 } }), fins = weighted({ { 0.34, 1 },
                    { 0.5, 2 }, { 0.62, 1 } }), gun = range(0.18, 0.3), rings = count(3, 6), core = range(0.07, 0.1) },
                Carapace = { shells = count(3, 4), width = weighted({ { 0.17, 1 }, { 0.24, 2 } }),
                    waist = range(0.62, 0.95), jaws = weighted({ { 2, 2 }, { 3, 1 } }), jaw = range(0.24, 0.5),
                    ribs = count(0, 2), fins = count(1, 2), fin = weighted({ { 0.36, 1 }, { 0.5, 2 } }),
                    comb = fixed(0) },
            } },
        -- A destroyer is a gun line: long and narrow, its sides in plain sight of its turrets, no hangar.
        Destroyer = { long = 2600, crewed = true, engines = count(3, 5), guns = 1.3,
            families = { Bastion = 1, Rampart = 1, Talon = 1, Carapace = 1 }, extras = {},
            shapes = {
                Bastion = { masses = weighted({ { 2, 1 }, { 3, 2 }, { 4, 1 } }), width = range(0.11, 0.18),
                    height = range(0.09, 0.17), keel = fixed(0), side = weighted({ { 0, 1 }, { 0.45, 2 }, { 0.75, 1 },
                    { 1, 1 } }), tiers = count(1, 2), pod = weighted({ { 0, 1 }, { 0.5, 1 }, { 0.8, 1 } }),
                    bowLong = range(0.18, 0.5), front = range(0.4, 0.85) },
                Rampart = { blocks = count(3, 6), height = range(0.1, 0.2), apart = range(0.06, 0.105),
                    prow = range(0.24, 0.56), prowHigh = range(0.3, 1), keep = count(1, 4), keepAt = range(0.3, 0.8),
                    transept = weighted({ { 0, 2 }, { 0.14, 1 }, { 0.24, 2 } }), transeptAft = range(-0.3, 0.12),
                    pylon = range(0.4, 1.4) },
                Talon = { width = weighted({ { 0.08, 2 }, { 0.12, 2 } }), reach = range(0.1, 0.17),
                    fins = weighted({ { 0, 2 }, { 0.3, 2 }, { 0.5, 1 } }), gape = range(0.6, 0.95) },
                Carapace = { width = weighted({ { 0.13, 2 }, { 0.18, 2 } }), height = range(0.1, 0.15),
                    shells = count(5, 6), ribs = count(0, 4), fin = weighted({ { 0.24, 2 }, { 0.44, 1 } }),
                    jaw = range(0.2, 0.45) },
            } },
        -- A cruiser is a small capital: broad, a hangar in its keel, a high command deck.
        Cruiser = { long = 3000, crewed = true, engines = count(3, 6), guns = 1.15,
            families = { Bastion = 1, Rampart = 1, Talon = 1, Carapace = 1 }, extras = {},
            shapes = {
                Bastion = { masses = weighted({ { 2, 3 }, { 3, 2 } }), width = range(0.19, 0.27),
                    keel = weighted({ { 0.5, 1 }, { 0.8, 1 } }), tower = range(0.3, 0.46),
                    side = weighted({ { 0, 3 }, { 0.3, 1 } }) },
                Rampart = { blocks = count(3, 4), prow = range(0.24, 0.42), keep = count(2, 4),
                    keepAt = range(0.3, 0.6), transept = weighted({ { 0, 1 }, { 0.2, 1 }, { 0.32, 2 } }) },
                Talon = { width = weighted({ { 0.14, 2 }, { 0.21, 2 } }), reach = range(0.15, 0.24),
                    fins = weighted({ { 0.3, 1 }, { 0.5, 2 }, { 0.72, 1 } }) },
                Carapace = { width = weighted({ { 0.22, 2 }, { 0.31, 2 } }), shells = count(4, 6),
                    second = range(0.8, 1.1), fins = count(1, 3) },
            } },
        -- The capital ships.
        Battleship = { long = 3400, crewed = true, engines = count(3, 6),
            families = { Bastion = 1, Rampart = 1, Talon = 1, Carapace = 1 }, extras = {} },
        -- A dreadnought's `reactors` stand in the open, in what its family has room for (`CapitalParts.reactor`).
        Dreadnought = { long = 4600, crewed = true, engines = count(4, 8), reactors = count(2, 4),
            families = { Bastion = 1, Rampart = 1, Talon = 1, Carapace = 1 }, extras = {},
            build = { gap = 2.5, core = 0.85 } },
    },
    -- How much more, or less, a style's form likes a family (1 without one): the outline a faction is known by.
    likes = {
        industrial = { Blades = 0.1, Manta = 0.6, Barge = 1.5, Twin = 2, Lance = 0.6,
            Bastion = 6, Rampart = 0.6, Talon = 0.1, Carapace = 0 },
        crystalline = { Blades = 6, Dart = 2, Lance = 0.35, Twin = 0.3, Barge = 0.5, Pod = 0.6, Claw = 0.5,
            Talon = 7, Rampart = 0.3, Bastion = 0.6, Carapace = 0 },
        organic = { Manta = 4, Claw = 4, Twin = 0.1, Lance = 0.6, Dart = 0.5, Blades = 0.3, Barge = 0.5,
            Carapace = 7, Talon = 1, Bastion = 0, Rampart = 0 },
        ancient = { Lance = 1.2, Dart = 0.8, Twin = 1.8, Blades = 0.1, Manta = 0.7,
            Rampart = 6, Bastion = 1, Talon = 0.1, Carapace = 0 },
    },
    -- A form's own rules for a family, over everyone's, and for what its haulers carry (`cargo`).
    forms = {
        -- Blunt and broad, straight wings, slung with work gear.
        industrial = {
            Lance = { width = range(0.19, 0.27), height = range(0.12, 0.16), bow = range(0.45, 0.7),
                full = range(0.3, 0.5), flare = range(0.5, 0.8), decks = count(1, 2),
                sponson = weighted({ { 0.35, 1 }, { 0.55, 1 } }) },
            Twin = { width = range(0.08, 0.17), height = range(0.08, 0.17), nose = range(0.2, 0.5),
                snout = weighted({ { 0.16, 1 }, { 0.45, 2 }, { 0.75, 2 } }),
                span = weighted({ { 0, 1 }, { 0.25, 2 }, { 0.42, 2 } }) },
            Dart = { width = range(0.12, 0.17), nose = range(0.3, 0.42), tip = range(0.45, 0.75),
                sweep = range(0.1, 0.3), curve = range(1, 1) },
            Manta = { tip = range(0.25, 0.7), fall = range(0.9, 1.1), curve = range(1, 1.2), span = range(0.6, 1.05),
                chord = weighted({ { 0.42, 2 }, { 0.62, 2 }, { 0.95, 1 } }), hump = range(0.2, 0.5),
                beak = weighted({ { 0.08, 1 }, { 0.4, 2 }, { 0.75, 2 } }),
                sweep = weighted({ { 0.4, 2 }, { 0.12, 2 }, { -0.25, 1 } }), rise = range(-0.12, 0.1),
                booms = weighted({ { 0, 1 }, { 0.36, 2 }, { 0.5, 1 } }) },
            Barge = { around = weighted({ { 1, 2 }, { 2, 2 }, { 4, 3 }, { 6, 2 } }), frames = chance(0.7) },
            cargo = { hold = weighted({ { "box", 5 }, { "tank", 1 } }) },
        },
        -- Needles and blades: narrow, long in the nose, swept hard either way.
        crystalline = {
            Lance = { width = range(0.1, 0.15), height = range(0.06, 0.09), bow = range(0.08, 0.16),
                full = range(0.8, 1), flare = range(1.4, 2), decks = count(1, 1), bridgeHigh = range(0.6, 0.9),
                fork = weighted({ { 0.12, 1 }, { 0.22, 2 } }), sponson = range(0, 0), keel = range(0.12, 0.24) },
            Twin = { width = range(0.06, 0.085), height = range(0.06, 0.1), nose = range(0.65, 0.9) },
            Dart = { width = range(0.07, 0.11), nose = range(0.6, 0.8), tip = range(0.04, 0.14),
                sweep = weighted({ { 0.95, 2 }, { 1.2, 2 }, { -0.5, 2 } }) },
            Blades = { tip = range(0.03, 0.1), sweep = weighted({ { 0.8, 2 }, { 1.2, 2 }, { -0.7, 2 } }) },
            Manta = { tip = range(0.02, 0.08), beak = range(0.25, 0.45),
                sweep = weighted({ { 0.8, 2 }, { -0.4, 2 } }) },
            Barge = { around = weighted({ { 2, 2 }, { 3, 2 } }), frames = chance(0.2), cab = range(0.36, 0.48) },
            cargo = { hold = weighted({ { "drum", 1 } }) },
        },
        -- Grown: broad bodies, wings that curl, jaws.
        organic = {
            Lance = { width = range(0.2, 0.28), height = range(0.15, 0.2), full = range(0.35, 0.55),
                flare = range(0.7, 1), decks = count(1, 1), bridgeHigh = range(0.5, 0.8), sponson = range(0, 0) },
            Dart = { droop = range(0.04, 0.09), curve = range(1.7, 2.1), sweep = range(0.6, 1) },
            Manta = { curve = range(1.8, 2.6), rise = weighted({ { 0.24, 2 }, { -0.16, 1 } }) },
            Claw = { spread = range(0.7, 1), sweep = range(0.6, 1), arms = count(3, 4) },
            Barge = { around = weighted({ { 3, 3 }, { 2, 2 }, { 4, 1 } }), frames = chance(0),
                width = range(0.18, 0.34),
                cab = range(0.28, 0.48), cabWide = range(0.7, 1.15), rows = count(1, 5),
                wings = weighted({ { 0, 2 }, { 0.24, 1 }, { 0.42, 1 } }) },
            cargo = { hold = weighted({ { "tank", 1 } }) },
        },
        -- Tall and narrow, deck over deck, a high bridge: walls that fly.
        ancient = {
            Lance = { width = range(0.1, 0.2), height = range(0.11, 0.2), bow = range(0.35, 0.85),
                full = range(0.25, 0.8), flare = range(0.55, 1.1), decks = count(2, 5), decksFrom = range(-0.65, 0),
                deckStep = range(0.08, 0.2), deckHigh = range(0.4, 0.7), bridgeAt = range(0.15, 0.7),
                bridgeHigh = range(1, 2), lean = range(0, 0), fork = range(0, 0),
                sponson = weighted({ { 0, 3 }, { 0.5, 2 } }), keel = weighted({ { 0, 1 }, { 0.16, 2 }, { 0.34, 1 } }) },
            Twin = { height = range(0.15, 0.2), nose = range(0.3, 0.5) },
            Dart = { width = range(0.1, 0.14), height = range(0.1, 0.14), tip = range(0.4, 0.6),
                sweep = weighted({ { 0.35, 2 }, { 0.65, 1 } }), fins = weighted({ { 1, 2 }, { 2, 1 } }),
                finHigh = range(0.24, 0.34) },
            Barge = { around = weighted({ { 4, 1 } }), frames = chance(0.5), cabHigh = range(0.8, 1.05) },
            cargo = { hold = weighted({ { "box", 2 }, { "drum", 1 } }) },
        },
    },
    families = {
        -- `droop`, `arch`: how its nose hangs and its back bows; `strake` along its sides, `pods` out on its wings (a
        -- share of their span).
        Dart = {
            width = range(0.09, 0.16), height = range(0.065, 0.11), nose = range(0.35, 0.65), droop = range(0, 0.06),
            arch = range(-0.02, 0.05), tail = range(0.7, 0.86),
                strake = weighted({ { 0, 1 }, { 0.06, 2 }, { 0.11, 1 } }),
            wingAt = range(0.15, 0.42), wingY = range(-0.5, 0.5), span = range(0.4, 0.85), root = range(0.45, 0.85),
            tip = range(0.08, 0.5), sweep = weighted({ { 0.65, 3 }, { 0.95, 2 }, { 0.35, 2 }, { -0.35, 1 } }),
            rise = range(-0.18, 0.2), curve = weighted({ { 1, 2 }, { 1.7, 1 } }),
            winglets = weighted({ { 0, 3 }, { 0.12, 1 }, { 0.2, 1 } }),
                canards = weighted({ { 0, 2 }, { 0.17, 1 }, { 0.26, 1 } }),
            fins = weighted({ { 0, 1 }, { 1, 1 }, { 2, 2 } }), finHigh = range(0.14, 0.28), cant = range(0.15, 0.6),
            intakes = chance(0.55), pods = weighted({ { 0, 3 }, { 0.35, 1 }, { 0.6, 1 } }),
        },
        -- `snout`: how blunt the hulls' noses are, `hang`: how far they stand over the wing (or under it), `tail`: a
        -- plane between them aft. `apart`: half the way between the hulls; the cabin on the keel at `cabinAt`,
        -- reaching `cabin` either way.
        Twin = {
            apart = range(0.22, 0.44), width = range(0.075, 0.13), height = range(0.08, 0.15),
                fore = range(-0.98, -0.55),
            nose = range(0.35, 0.8), join = range(0.2, 0.42), joinAt = range(0, 0.4), bow = range(-0.3, 0.15),
            span = weighted({ { 0, 2 }, { 0.25, 1 }, { 0.42, 1 } }), sweep = range(-0.2, 0.8), rise = range(-0.3, 0.3),
            cabinAt = range(-0.45, 0.05), cabin = range(0.28, 0.45),
                fins = weighted({ { 0, 1 }, { 0.18, 1 }, { 0.28, 1 } }),
            cant = range(-0.4, 0.4), snout = weighted({ { 0.16, 2 }, { 0.4, 1 } }), tail = chance(0.35),
            hang = weighted({ { 0, 2 }, { -0.75, 2 }, { 0.75, 1 } }),
        },
        -- `fall`, `curve`: how its chord and its sweep gather toward its tips; `beak`: how far its body stands forward;
        -- `booms`, `pods`: how far out booms run back from it and drives hang on it (0: none).
        Manta = {
            span = range(0.75, 1.05), chord = range(0.75, 1.15), tip = range(0.04, 0.3), fall = range(0.6, 1.5),
            sweep = weighted({ { 0.55, 3 }, { 0.8, 2 }, { -0.4, 1 }, { 0.2, 1 } }), curve = range(1, 2.4),
                rise = range(-0.16, 0.24),
            height = range(0.09, 0.15), hump = range(0.24, 0.42), beak = range(0.04, 0.4),
            fins = weighted({ { 0, 2 }, { 0.16, 1 }, { 0.26, 1 } }), finAt = range(0.25, 0.9), cant = range(-0.3, 0.6),
            booms = weighted({ { 0, 3 }, { 0.36, 1 }, { 0.5, 1 } }),
            pods = weighted({ { 0, 2 }, { 0.3, 1 }, { 0.62, 1 } }),
        },
        -- `full`: where it reaches its full beam; `decks` terraces over it, each `deckIn` of the last's width.
        Lance = {
            width = range(0.13, 0.24), height = range(0.08, 0.14), bow = range(0.12, 0.6), full = range(0.45, 1),
            flare = range(0.8, 1.6), decks = count(1, 3), decksFrom = range(-0.5, 0), deckIn = range(0.55, 0.75),
            deckHigh = range(0.35, 0.6), deckStep = range(0.12, 0.28), bridgeAt = range(0.3, 0.6),
                bridgeHigh = range(0.8, 1.7),
            lean = range(-0.2, 0.5), fork = weighted({ { 0, 3 }, { 0.12, 1 }, { 0.22, 1 } }),
            sponson = weighted({ { 0, 2 }, { 0.35, 1 }, { 0.55, 1 } }), sponsonAt = range(0, 0.4),
            keel = weighted({ { 0, 2 }, { 0.12, 1 }, { 0.22, 1 } }),
        },
        -- `rows` of holds along its spine, `around` it in each (1: slung under it); `head`: how its cab is shaped,
        -- `bridge`: on the cab or over the drives, `outboard`: two of its drives stand off its flanks.
        Barge = {
            width = range(0.2, 0.3), cab = range(0.28, 0.42), cabWide = range(0.6, 1), cabHigh = range(0.5, 0.8),
                rows = count(2, 5),
            around = weighted({ { 2, 2 }, { 3, 1 }, { 4, 3 } }),
                hold = weighted({ { "box", 3 }, { "drum", 1 }, { "tank", 2 } }),
            gap = chance(0.3), frames = chance(0.6), squash = range(0.85, 1),
                wings = weighted({ { 0, 3 }, { 0.2, 1 }, { 0.34, 1 } }),
            wingRise = range(-0.6, 0.6), bridge = weighted({ { "fore", 3 }, { "aft", 2 } }),
            outboard = chance(0.35),
            head = weighted({ { "snout", 2 }, { "blunt", 2 }, { "hammer", 2 }, { "wedge", 2 }, { "fork", 2 } }),
        },
        -- `arms` reaching `jaw` forward of the hull, out by `spread` on the way.
        Claw = {
            jaw = range(0.45, 0.85), width = range(0.2, 0.32), height = range(0.15, 0.24), arch = range(0, 0.07),
                arms = count(2, 4),
            spread = range(0.35, 0.95), armWide = range(0.06, 0.11),
                span = weighted({ { 0, 2 }, { 0.35, 1 }, { 0.55, 1 } }),
            sweep = range(0.2, 0.9), rise = range(-0.3, 0.4), fins = weighted({ { 0, 2 }, { 0.18, 1 }, { 0.3, 1 } }),
        },
        -- Blades out of the axis at `angles` (degrees up from level), `spikes` along their tips.
        Blades = {
            width = range(0.08, 0.13), height = range(0.08, 0.13), waist = range(0, 0.35),
            angles = weighted({ { { 0 }, 2 }, { { 28, -28 }, 2 }, { { 8, 58 }, 1 }, { { 0, 90 }, 1 },
                { { -14, 40 }, 1 },
                { { 0, 45, -45 }, 1 } }), lesser = range(0.45, 0.95), bladeAt = range(0.1, 0.4),
                    span = range(0.45, 0.9),
            root = range(0.35, 0.65), tip = range(0.05, 0.25),
                sweep = weighted({ { 0.8, 3 }, { 1.2, 1 }, { 0.3, 1 }, { -0.7, 2 } }),
            curve = range(1, 1.8), spikes = weighted({ { 0, 2 }, { 0.5, 1 }, { 0.8, 1 } }),
        },
        -- `arms` out by `reach`, a drive (`podded`) or a blade at the end of each.
        Pod = {
            width = range(0.26, 0.42), height = range(0.22, 0.36), blunt = range(2, 4),
                arms = weighted({ { 2, 3 }, { 4, 2 } }),
            reach = range(0.5, 0.75), armSweep = range(-0.2, 0.35), podded = chance(0.55), podR = range(0.09, 0.14),
            blade = range(0.3, 0.6),
        },
        -- `masses` along it, `gap` apart, the largest at `heavy`; `under`: how deep each is below its middle against
        -- above it. Its armour: from `belt` up a flank to its `shoulder` (shares of the height), in to its `roof` (of
        -- the width), its edges swept by `chevron`. `below`: decks under it too; `side`: how broad the blocks along its
        -- flanks are, `sideFrom` where on the mass they start. `bow`: a fork round a gun, a ram or jaws, `bowLong`.
        Bastion = {
            masses = weighted({ { 2, 2 }, { 3, 3 }, { 4, 1 } }), gap = range(0.05, 0.11),
            heavy = weighted({ { "aft", 3 }, { "ends", 2 }, { "middle", 1 }, { "fore", 1 } }),
            width = range(0.17, 0.27), height = range(0.12, 0.19), under = range(0.65, 1),
            below = weighted({ { 1, 2 }, { 0, 1 } }), side = weighted({ { 0, 2 }, { 0.3, 2 }, { 0.5, 1 } }),
            sideFrom = range(-0.1, 0.35),
            belt = range(0.12, 0.3), shoulder = range(0.5, 0.72), roof = range(0.45, 0.68),
            chevron = weighted({ { 0, 2 }, { 0.05, 2 }, { -0.05, 1 } }), front = range(0.55, 0.8),
            core = range(0.45, 0.62), tiers = count(1, 3), step = range(0.055, 0.085), deckHigh = range(0.2, 0.36),
            bow = weighted({ { "fork", 3 }, { "ram", 2 }, { "jaws", 2 } }), bowLong = range(0.18, 0.4),
            bowTip = range(0.3, 0.55), bore = range(0.1, 0.17), towerFore = chance(0.35), tower = range(0.22, 0.4),
            keel = weighted({ { 0, 1 }, { 0.5, 1 }, { 0.8, 1 } }),
            pod = weighted({ { 0, 2 }, { 0.32, 1 }, { 0.45, 1 } }),
        },
        -- Its walls `apart` either side of the axis, each half a `wall` thick, of `blocks` whose heights follow the
        -- `crest`; `under`: how deep they go against how high. The `prow` as long, drawn in to `prowTip` of its breadth
        -- and `prowHigh` of its height, with `ribs`; `keep` tiers at `keepAt`, `counter` below it; `transept` wings
        -- out,
        -- a tower (`pylon` of the walls' height) at the end of each.
        Rampart = {
            apart = range(0.075, 0.13), wall = range(0.03, 0.055), height = range(0.15, 0.24), blocks = count(3, 6),
            crest = weighted({ { "aft", 3 }, { "peak", 2 }, { "saddle", 1 }, { "fore", 1 } }), under = range(0.5, 1),
            buttress = range(0.85, 1.12), nave = range(0.5, 0.78), arches = count(0, 5), prow = range(0.24, 0.5),
            prowTip = range(0.14, 0.45), prowHigh = range(0.35, 0.95), prowCurve = range(0.7, 1.5), ribs = count(0, 4),
            keep = count(2, 4), keepAt = range(0.35, 0.75), keepLong = range(0.34, 0.6), keepHigh = range(0.2, 0.36),
            counter = weighted({ { 0, 1 }, { 1, 2 }, { 2, 2 } }),
            transept = weighted({ { 0, 2 }, { 0.14, 1 }, { 0.26, 2 } }), transeptAft = range(-0.05, 0.12),
            pylon = range(0.6, 1.3),
        },
        -- Blades at `angles` (degrees up from level), the others `lesser` than the first and up to `stagger` off its
        -- place, `reach` off the axis, broadest at `peak` along them; `fins` aft; a `gun` forward, its `muzzle` that
        -- far behind the blades' points (`gape` apart), its `bore` against the `core`.
        Talon = {
            angles = weighted({ { { 32, -32 }, 2 }, { { 0, 90, -90 }, 1 }, { { 90, -22 }, 2 }, { { 14, 62, -42 }, 2 },
                { { -28, 48 }, 1 }, { { 0, 48, -48 }, 2 } }),
            lesser = range(0.4, 0.95), stagger = range(0, 0.36), from = range(-1, -0.6), gape = range(0.4, 0.95),
                to = range(0.5, 0.95),
            reach = range(0.11, 0.24), width = weighted({ { 0.1, 2 }, { 0.14, 2 }, { 0.21, 2 } }),
                thick = range(0.03, 0.05), peak = range(0.45, 0.78),
            core = range(0.06, 0.09), squash = range(0.8, 1.2), gun = range(0.24, 0.45), bore = range(0.24, 0.36),
            muzzle = range(0.06, 0.24),
            rings = count(6, 12), fins = weighted({ { 0, 2 }, { 0.3, 2 }, { 0.5, 2 }, { 0.72, 2 } }),
            sweep = weighted({ { 0.6, 2 }, { 1.1, 2 }, { -0.8, 2 } }), rise = range(-0.35, 0.35), curve = range(1, 1.6),
            deckAt = range(0.05, 0.45),
        },
        -- `shells` over its back, wrapping `wrap` degrees down either side, lifting by `flare` behind, their hind edges
        -- drawn out in points; `waistAt` along it a `waist`, its hind part `second` as broad; `jaws` as long as `jaw`.
        Carapace = {
            width = weighted({ { 0.15, 2 }, { 0.22, 2 }, { 0.31, 2 } }), height = range(0.11, 0.21),
                arch = range(0, 0.16), waistAt = range(0.34, 0.7),
            waist = range(0.42, 0.85), second = range(0.6, 1.1), shells = count(4, 8), wrap = range(72, 104),
                flare = range(0.14, 0.34),
            point = range(0, 0.7), jaw = range(0.14, 0.5), jaws = weighted({ { 2, 1 }, { 3, 2 }, { 4, 2 } }),
            gape = range(0.1, 0.5), jawWide = range(0.2, 0.34), ribs = count(0, 7), belly = range(0.05, 0.3),
            fins = weighted({ { 0, 1 }, { 1, 2 }, { 2, 2 }, { 3, 1 } }), finAt = range(0.2, 0.62),
                fin = weighted({ { 0.24, 1 }, { 0.44, 2 }, { 0.7, 2 } }), finRoot = range(0.18, 0.5),
                trail = range(0.8, 1.6),
            curl = weighted({ { 0.4, 2 }, { -0.4, 2 } }), comb = weighted({ { 0, 2 }, { 3, 1 }, { 5, 1 } }),
        },
    },
    -- The parts laid on any family.
    extras = {
        hood = { from = range(-0.5, -0.2), to = range(0.3, 0.7), gap = range(0.05, 0.12), wide = range(1, 1.7) },
        halo = { at = range(-0.1, 0.35), gap = range(0.12, 0.3), wide = range(0.02, 0.035) },
        spear = { long = range(0.18, 0.4) },
        dish = { at = range(-0.1, 0.35), size = range(0.05, 0.09) },
        lamps = { at = range(-0.55, -0.4) },
    },
}
