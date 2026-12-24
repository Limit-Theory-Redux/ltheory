---How a civilization builds its ships (doc/script/ship-generators.md): a style names, for each ship
---kind (`ShipKindDefs`), the hull generator (`HullGenerators`) and its params; a kind the style leaves
---out gets its ship type's legacy hull. A faction builds in the style of its type (`byFactionType`);
---a ship without a faction in `independent`'s. Mount sockets (`hardpoints`, `sockets`) carry the mounts'
---pair, size and role, which the armaments' mount discovery takes (`ArmamentRecipeDefs`).

local ShipRulesets = require("Config.Gen.ShipRulesets")

local Weapon = Enums.Weapon

-- A fighter's guns: a pair of medium line mounts, on its wing tips (or its fore hull without wings).
local FIGHTER_GUNS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Line },
}
-- A frigate's mount decks, nose to tail: lasers fore, point defence and plasma amidships.
-- A bomber's launchers: a pair of medium missile mounts on its stub wings.
local BOMBER_LAUNCHERS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Missile },
}
-- A drone's guns: a pair of small mounts on its shoulders.
local DRONE_GUNS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.SM,
        mountRole = Weapon.MountRole.Line, xFactor = 0.45 },
}
-- What each kind carries on its hull (`HullParts`): engines, a canopy or a bridge, a fin, greebles.
local PARTS = {
    Fighter = { engines = 2, cockpit = true, greebles = 16, plates = 12 },
    Bomber = { engines = 3, cockpit = true, greebles = 22, plates = 16 },
    Hauler = { engines = 4, bridge = true, greebles = 48, plates = 36 },
    Miner = { engines = 2, greebles = 30, plates = 20 },
    Frigate = { engines = 4, bridge = true, fin = true, greebles = 70, plates = 50 },
    -- The big working ships: no parts of a small craft (their crew drums and drives are their own), details
    -- on their crew drums and drive blocks.
    Big = { greebles = 120, plates = 90 },
}
-- The big working ships' sizes (their radius in metres, drawn by the design's seed): medium freighters,
-- tankers and barges; heavy bulk and container ships; industry ships and constructors up to a kilometre
-- long.
local BIG_KINDS = {
    Freighter = { radiusM = { 125, 200 } },
    Tanker = { radiusM = { 125, 200 } },
    MiningBarge = { radiusM = { 125, 175 } },
    BulkFreighter = { radiusM = { 250, 400 } },
    ContainerShip = { radiusM = { 250, 400 } },
    IndustryShip = { radiusM = { 300, 500 } },
    Constructor = { radiusM = { 300, 450 } },
}
-- The big working ships' kinds, in a fixed order (the gallery's rows).
local BIG_KIND_ORDER = { "Freighter", "Tanker", "MiningBarge", "BulkFreighter", "ContainerShip", "IndustryShip",
    "Constructor" }
-- How sharp a form's big ships are: below this angle their facets are smoothed (crystal stays faceted).
local BIG_SMOOTH = { crystalline = 12 }
---A big working ship's generation in a style's form: the freighter generator with the kind's size, its
---details, its cranes, boom and drill as moving parts, and its layout rules from the ruleset (laid on in
---`generationOf`).
local function big(kind, form)
    local size = BIG_KINDS[kind]
    return { id = "freighter", params = { role = kind, form = form, radiusM = size.radiusM, parts = PARTS.Big,
        smoothAngle = BIG_SMOOTH[form], movingParts = true } }
end

---`base` with `extra`'s fields laid over it (a kind's parts with a hood, say).
local function with(base, extra)
    local merged = {}
    for k, v in pairs(base) do merged[k] = v end
    for k, v in pairs(extra) do merged[k] = v end
    return merged
end
-- Space-opera silhouettes: a shield hood floating above the hull, a ring round it, a ram spear.
local HOOD = { hood = { from = 0.2, to = 0.75, gap = 0.35, span = 65 } }
local HALO = { halo = { at = 0.62, gap = 0.6, thickness = 0.012 } }
local SPEAR = { spear = { length = 0.3 } }
-- Options a design rolls on its own (each by its chance, `HullGenerators`): with the variants, a
-- kind's designs are combinations, not one shape in slightly different sizes.
local function opt(chance, set) return { chance = chance, set = set } end
local CANARDS = { canards = { span = { 0.5, 0.8 }, chord = { 0.08, 0.12 }, at = { 0.22, 0.3 } } }
local TWIN_FINS = { tailFins = { count = 2, height = { 1.2, 1.8 }, chord = { 0.14, 0.2 }, cantDeg = { 10, 35 } } }
local ONE_FIN = { tailFins = { count = 1, height = { 1.5, 2.2 }, chord = { 0.18, 0.24 } } }
-- Wing planforms, the strongest part of a small craft's silhouette.
local DELTA = { wings = { span = { 2.0, 2.6 }, rootChord = { 0.5, 0.6 }, tipChord = { 0.02, 0.1 },
    sweepDeg = { 50, 62 }, dihedralDeg = { -4, 2 }, thickness = { 0.1, 0.14 }, at = { 0.62, 0.7 } } }
local SWEPT = { wings = { span = { 2.6, 3.2 }, rootChord = { 0.3, 0.38 }, tipChord = { 0.25, 0.4 },
    sweepDeg = { 35, 48 }, dihedralDeg = { -2, 8 }, thickness = { 0.12, 0.16 }, at = { 0.56, 0.64 } } }
local FORWARD = { wings = { span = { 2.0, 2.6 }, rootChord = { 0.3, 0.36 }, tipChord = { 0.4, 0.55 },
    sweepDeg = { -30, -18 }, dihedralDeg = { 0, 4 }, thickness = { 0.1, 0.14 }, at = { 0.62, 0.7 } } }
local STUBBY = { wings = { span = { 1.2, 1.6 }, rootChord = { 0.3, 0.4 }, tipChord = { 0.6, 0.8 },
    sweepDeg = { 5, 15 }, dihedralDeg = { -10, -4 }, thickness = { 0.16, 0.22 }, at = { 0.5, 0.6 } } }
-- A blended wing-body: the wings grown out of the body by a fractal-flame planform, smooth at the root
-- (no nacelles: the wing is where they would hang).
local BLENDED = { blended = { span = { 1.6, 2.6 }, from = { 0.3, 0.42 }, to = { 0.86, 0.95 } }, nacelles = false }
-- A bomber's: a broad lifting body, the wings reaching less far over more of the length.
local BLENDED_HEAVY = { blended = { span = { 1.0, 1.6 }, from = { 0.18, 0.3 }, to = { 0.88, 0.96 }, tip = 0.18 },
    nacelles = false }
local SPINE = { spine = { height = { 0.2, 0.3 } } }
local INTAKES = { intakes = { at = { 0.36, 0.46 } } }
-- Faceted: an eight-sided hull with crisp facets instead of a rounded one.
local FACETED = { sides = 8, bevel = 1, smoothAngle = 12 }
local JET_OPTIONS = {
    opt(0.25, DELTA), opt(0.25, SWEPT), opt(0.12, FORWARD), opt(0.12, STUBBY),
    opt(0.35, CANARDS), opt(0.35, TWIN_FINS), opt(0.2, ONE_FIN), opt(0.3, SPINE), opt(0.35, INTAKES),
    opt(0.25, { nacelles = false }), opt(0.2, FACETED), opt(0.25, BLENDED),
}
-- A grown hull's options: more or fewer appendages, a stronger curve, a ring, more carapace.
local ALIEN_OPTIONS = {
    opt(0.3, { tendrils = { pairs = { 2, 3.99 }, length = { 0.4, 0.7 }, curl = { 0.8, 1.6 } } }),
    opt(0.3, { plates = { 7, 9.99 } }), opt(0.2, { parts = HALO }), opt(0.25, { bend = { 0.7, 1.1 } }),
    opt(0.25, { bulges = { 4, 5.99 }, lobeDepth = { 0.18, 0.3 } }),
}
local CRYSTAL_OPTIONS = { opt(0.2, SWEPT), opt(0.15, FORWARD), opt(0.35, TWIN_FINS), opt(0.3, CANARDS), opt(0.3, SPINE), opt(0.2, { parts = SPEAR }) }
-- The large kinds: no wing planforms or canards (and their spears are their own).
local CRYSTAL_BIG_OPTIONS = { opt(0.35, TWIN_FINS), opt(0.3, SPINE), opt(0.25, { parts = HALO }) }
local FRIGATE_DECKS = {
    { pairId = Weapon.MountPairId.ForeOuter, zone = Weapon.MountZone.Fore, mountSizeClass = Weapon.MountSizeClass.M,
        mountRole = Weapon.MountRole.Line, at = 0.27, xFactor = 0.55 }, -- (behind the nose's curve)
    { pairId = Weapon.MountPairId.MidPd, zone = Weapon.MountZone.Mid, mountSizeClass = Weapon.MountSizeClass.SM,
        mountRole = Weapon.MountRole.PointDefense, at = 0.42, xFactor = 0.7 },
    { pairId = Weapon.MountPairId.Mid, zone = Weapon.MountZone.Mid, mountSizeClass = Weapon.MountSizeClass.L,
        mountRole = Weapon.MountRole.Heavy, at = 0.55, xFactor = 0.4 },
}

---@class HullStyle
---@field name string
---@field kinds table<string, { id: string, params: table }> Ship kind -> its hull's generation
---@field plumes table<string, HullPlume>|nil Ship kind (or `default`) -> its drives' plume

---@class HullPlume
---@field type integer An `Enums.PlumeType`
---@field length number|nil The plume's length against the standard (default 1)
---@field width number|nil Its width against the standard (default 1)
---@field color number[]|nil Its colour {r, g, b} (default: its hull material's engine colour)

---@type table<string, HullStyle>
-- A style's `material`: its hull's `Materials.ShipHull` params (res/shader/fragment/material/shiphull.glsl),
-- each `{x, y, z, w}`, sizes in metres; a kind's `material` fields override the style's.
local HullStyles = {
    -- The hulls ships had before styles: every kind its ship type's legacy generator.
    Legacy = { name = "Legacy", kinds = {} },
    -- Plain working shapes: hexagonal chamfered fighters, broad freighter slabs, cylinder-bodied miners,
    -- ribbed warships.
    Industrial = {
        name = "Industrial",
        -- Chemical rockets; its small craft burn hot afterburners.
        plumes = { default = { type = Enums.PlumeType.Chemical },
            Fighter = { type = Enums.PlumeType.Afterburner, length = 0.7, width = 1.2 },
            Bomber = { type = Enums.PlumeType.Afterburner, length = 0.8, width = 1.25 },
            Drone = { type = Enums.PlumeType.Afterburner, length = 0.9, width = 1.1 } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "industrial", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "industrial" } },
        -- Grey-blue plating with orange hazard stripes, warm cabin lights, blue-white drives.
        material = { hullColor = { 0.42, 0.46, 0.52, 0.7 }, accentColor = { 0.95, 0.45, 0.08, 0.6 },
            panel = { 5, 0.25, 0.35, 0 }, windows = { 1.8, 0.45, 2, 1 }, glowColor = { 1.0, 0.75, 0.45, 1.1 },
            engine = { 0.45, 0.7, 1.0, 3.5 }, features = { 1, 1, 0, 0.35 }, pattern = { 0, 0.25, 0, 0 },
            -- Countershaded: the upper half a darker steel.
            livery = { 1, 10, 0.9, 0 }, liveryColor = { 0.2, 0.23, 0.28, 0 } },
        kinds = {
            -- A boxy work drone: a square section, stubby blades.
            Drone = { id = "drone", params = { sides = 4, phase = math.pi / 4, length = { 2.6, 3.0 }, radius = { 0.62, 0.7 },
                bulge = 0.15, hardpoints = DRONE_GUNS, fins = { span = { 0.5, 0.7 }, chord = 0.8, sweep = 0.2 } } },
            Fighter = { id = "hard-surface", params = { parts = PARTS.Fighter, hardpoints = FIGHTER_GUNS,
                length = { 9, 11 }, width = { 0.9, 1.05 }, height = { 0.55, 0.7 }, bevel = 0.45, steps = 2,
                -- Jet-fighter designs among them: canards, twin canted fins, cheek intakes, a spine.
                variants = {
                    { },
                    { nose = { 0.3, 0.38 }, canards = { span = { 0.5, 0.8 }, chord = { 0.08, 0.12 }, at = { 0.22, 0.3 } },
                        tailFins = { count = 2, height = { 0.9, 1.3 }, chord = { 0.14, 0.2 } },
                        intakes = { at = { 0.36, 0.44 } }, nacelles = false },
                    { nose = { 0.26, 0.34 }, tailFins = { count = 1, height = { 1.1, 1.6 }, chord = { 0.18, 0.24 } },
                        spine = { height = { 0.2, 0.3 } }, intakes = { at = { 0.38, 0.46 } }, nacelles = false,
                        wings = { span = { 2.2, 2.8 }, rootChord = { 0.4, 0.5 }, tipChord = { 0.15, 0.25 },
                            sweepDeg = { 45, 58 }, dihedralDeg = { -2, 2 }, thickness = { 0.12, 0.16 }, at = { 0.6, 0.68 } } },
                },
                wings = { span = { 1.8, 2.4 }, rootChord = { 0.32, 0.4 }, tipChord = { 0.3, 0.45 },
                    sweepDeg = { 22, 35 }, dihedralDeg = { -3, 6 }, thickness = { 0.14, 0.2 }, at = { 0.58, 0.66 } },
                nacelles = { pairs = 1, radius = { 0.26, 0.32 }, length = { 0.32, 0.4 }, at = { 0.74, 0.8 },
                    out = { 1.05, 1.2 }, up = { 0, 0.15 } },
                options = JET_OPTIONS } },
            Bomber = { id = "hard-surface", params = { parts = PARTS.Bomber, hardpoints = BOMBER_LAUNCHERS,
                length = { 10, 12 }, width = { 1.25, 1.4 }, height = { 0.7, 0.85 }, bevel = 0.35, steps = 3,
                wings = { span = { 1.1, 1.5 }, rootChord = { 0.36, 0.44 }, tipChord = { 0.45, 0.6 },
                    sweepDeg = { 8, 18 }, dihedralDeg = { -6, 0 }, thickness = { 0.18, 0.24 }, at = { 0.55, 0.62 } },
                nacelles = { pairs = 1, radius = { 0.3, 0.36 }, length = { 0.38, 0.46 }, at = { 0.72, 0.78 },
                    out = { 1.2, 1.35 }, up = { -0.1, 0.1 } },
                options = { opt(0.4, TWIN_FINS), opt(0.3, SPINE), opt(0.25, { parts = HOOD }), opt(0.2, FACETED), opt(0.2, BLENDED_HEAVY),
                    opt(0.25, { nacelles = { pairs = 2, radius = { 0.22, 0.26 }, length = { 0.3, 0.36 }, at = { 0.7, 0.8 },
                        out = { 1.0, 1.3 }, up = { -0.3, 0.3 } } }) } } },
            Hauler = { id = "hard-surface", params = { parts = PARTS.Hauler, variants = { { }, { parts = with(PARTS.Hauler, HALO) } },
                length = { 12, 14 }, width = { 1.3, 1.5 },
                height = { 0.95, 1.1 }, bevel = 0.15, steps = 4, nose = { 0.1, 0.16 }, tail = { 0.08, 0.12 },
                nacelles = { pairs = 2, radius = { 0.24, 0.3 }, length = { 0.22, 0.3 }, at = { 0.86, 0.9 },
                    out = { 0.45, 0.55 }, up = { -0.5, -0.3 } },
                options = { opt(0.2, { parts = HOOD }), opt(0.15, { parts = SPEAR }), opt(0.25, ONE_FIN), opt(0.3, SPINE),
                    opt(0.25, FACETED), opt(0.3, { nacelles = { pairs = 1, radius = { 0.4, 0.5 }, length = { 0.25, 0.32 },
                        at = { 0.82, 0.88 }, out = { 0.8, 1.0 }, up = { -0.2, 0.1 } } }) } } },
            Miner = { id = "hard-surface", params = { parts = PARTS.Miner, length = { 7, 8.5 }, width = { 1.15, 1.3 },
                height = { 0.95, 1.1 }, bevel = 0.5, steps = 2, nose = { 0.12, 0.18 },
                nacelles = { pairs = 1, radius = { 0.3, 0.36 }, length = { 0.3, 0.38 }, at = { 0.75, 0.82 },
                    out = { 1.1, 1.25 }, up = { -0.2, 0.0 } },
                options = { opt(0.3, { parts = HALO }), opt(0.25, { nacelles = false }), opt(0.3, SPINE), opt(0.3, FACETED) } } },
            Frigate = { id = "hard-surface", params = { parts = PARTS.Frigate, hardpoints = FRIGATE_DECKS,
                options = { opt(0.35, TWIN_FINS), opt(0.25, { parts = HALO }), opt(0.25, { parts = HOOD }),
                    -- (Not faceted: its deck mounts sit out on the top, past a faceted hull's flat.)
                    opt(0.3, { parts = SPEAR }), opt(0.3, SPINE) },
                variants = {
                    { },
                    { parts = with(PARTS.Frigate, HOOD) },
                    { parts = with(with(PARTS.Frigate, SPEAR), HALO), tailFins = { count = 2, height = { 0.8, 1.1 }, chord = { 0.08, 0.12 } } },
                },
                length = { 14, 16 }, width = { 1.15, 1.3 }, height = { 0.75, 0.9 }, bevel = 0.3, steps = 5,
                nose = { 0.16, 0.22 }, tail = { 0.1, 0.14 },
                nacelles = { pairs = 2, radius = { 0.2, 0.26 }, length = { 0.2, 0.26 }, at = { 0.86, 0.9 },
                    out = { 0.8, 0.95 }, up = { -0.2, 0.0 } } } },
        },
    },
    -- Monumental and old: long hulls of chamfered modules, terraced decks, angular prows, swept fins
    -- with rust-red inlays, dense machinery in clusters; weathered dark grey.
    Ancient = {
        name = "Ancient",
        -- Fusion torches on its big hulls, ion drives on its small craft.
        plumes = { default = { type = Enums.PlumeType.Fusion, length = 1.6, width = 0.9, color = { 1.0, 0.7, 0.35 } },
            Fighter = { type = Enums.PlumeType.Ion, length = 1.6, width = 0.8, color = { 0.3, 0.75, 1.0 } },
            Bomber = { type = Enums.PlumeType.Ion, length = 1.5, width = 0.9, color = { 0.3, 0.75, 1.0 } },
            Drone = { type = Enums.PlumeType.Ion, length = 1.6, width = 0.7 } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "ancient", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "ancient" } },
        material = { hullColor = { 0.33, 0.34, 0.35, 0.85 }, accentColor = { 0.5, 0.2, 0.1, 0.5 },
            panel = { 3.5, 0.18, 0.35, 0 }, windows = { 2.0, 0.2, 1, 1 }, glowColor = { 0.6, 0.8, 1.0, 0.9 },
            engine = { 0.5, 0.75, 1.0, 3.5 }, features = { 1, 1, 0.3, 0.4 }, pattern = { 0, 0.35, 0, 0 },
            -- Splinter: straight-edged patches of a darker grey, a navy's.
            livery = { 2, 12, 0.9, 0 }, liveryColor = { 0.14, 0.15, 0.17, 0 } },
        kinds = {
            -- A smooth octagonal seed with swept blades.
            Drone = { id = "drone", params = { sides = 8, length = { 3.0, 3.4 }, radius = { 0.55, 0.62 }, bulge = 0.45,
                smoothAngle = 30, hardpoints = DRONE_GUNS, fins = { span = { 0.8, 1.0 }, chord = 0.7, sweep = 0.6, dihedral = -0.15 } } },
            Fighter = { id = "ancient", params = { parts = { cockpit = true }, engines = { 2, 1 }, hardpoints = FIGHTER_GUNS,
                length = { 8, 9 }, width = { 1.8, 2.2 }, height = { 0.7, 0.85 }, segments = { 2, 3.99 }, decks = 0.3,
                pods = 0, prow = { length = { 0.18, 0.24 } },
                options = { opt(0.3, { prow = { length = { 0.1, 0.14 }, scale = { 1.2, 1.4 } } }), opt(0.3, { shoulders = 0.9 }) },
                fins = { count = 2, span = { 0.13, 0.18 }, chord = { 0.13, 0.18 }, dihedral = { 10, 25 }, sweep = { 0.05, 0.1 },
                    thickness = { 0.16, 0.22 } } } },
            Bomber = { id = "ancient", params = { parts = { cockpit = true }, engines = { 3, 1 }, hardpoints = BOMBER_LAUNCHERS,
                length = { 10, 11 }, width = { 2.2, 2.6 }, height = { 0.8, 0.95 }, segments = { 3, 4.99 },
                fins = { count = 2, span = { 0.12, 0.18 }, chord = { 0.1, 0.14 } } } },
            Hauler = { id = "ancient", params = { parts = { bridge = true }, engines = { 2, 2 },
                length = { 12, 14 }, width = { 2.4, 2.8 }, height = { 1.4, 1.6 }, segments = { 4, 5.99 },
                pods = { 0.5, 0.8 }, decks = { 0.3, 0.5 }, fins = { count = 2, span = { 0.06, 0.09 } },
                options = { opt(0.3, { fins = false }), opt(0.35, { waist = 0.9 }), opt(0.3, { decks = { 0.8, 1 } }),
                    opt(0.3, { prow = { length = { 0.08, 0.11 }, scale = { 1.2, 1.4 } } }), opt(0.3, { engines = { 3, 2 } }) } } },
            Miner = { id = "ancient", params = { engines = { 2, 1 },
                length = { 8, 9.5 }, width = { 2.2, 2.6 }, height = { 1.3, 1.5 }, segments = { 3, 3.99 }, pods = { 0.6, 1 } } },
            Frigate = { id = "ancient", params = { parts = { bridge = true }, engines = { 3, 2 }, hardpoints = FRIGATE_DECKS,
                length = { 16, 19 }, width = { 3.1, 3.5 }, height = { 1.15, 1.35 }, segments = { 6, 7.99 },
                decks = { 0.6, 0.9 }, shoulders = 0.7, fins = { count = 4, span = { 0.07, 0.11 }, chord = { 0.06, 0.09 } },
                options = { opt(0.35, { fins = { count = 2, span = { 0.12, 0.18 }, chord = { 0.08, 0.12 } } }),
                    opt(0.4, { waist = 0.9 }), opt(0.3, { pods = { 0.6, 1 } }), opt(0.3, { segments = { 4, 5.99 } }),
                    opt(0.3, { prow = { length = { 0.09, 0.12 }, scale = { 1.2, 1.4 } } }), opt(0.25, { engines = { 4, 2 } }) } } },
        },
    },
    -- Grown, not built: lobed, swelling bodies on a curved spine, crescent blades, trailing tendrils,
    -- carapace plates. A species' kinds share the body plan in different proportions.
    Alien = {
        name = "Alien",
        -- Grown drives that push plasma out in pulses.
        plumes = { default = { type = Enums.PlumeType.Bio, length = 1.3, width = 1.2 },
            Fighter = { type = Enums.PlumeType.Bio, length = 1.1, width = 1.1 } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "organic", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "organic" } },
        -- A dark violet skin in small irregular scales, green bioluminescent pores and drives.
        material = { hullColor = { 0.3, 0.21, 0.4, 0.9 }, accentColor = { 0, 0, 0, 0 },
            panel = { 2.5, 0.06, 0.7, 0 }, windows = { 3.0, 0.3, 3, 2 }, glowColor = { 0.35, 1.0, 0.55, 1.1 },
            engine = { 0.3, 1.0, 0.5, 3.5 }, features = { 1, 1, 0, 0 }, pattern = { 1, 0, 0, 0 },
            -- Mottled, as a grown shell is.
            livery = { 4, 6, 0.6, 0 }, liveryColor = { 0.2, 0.3, 0.27, 0 } },
        kinds = {
            -- A swollen pod, no blades.
            Drone = { id = "drone", params = { sides = 7, aspect = 0.8, length = { 2.4, 2.8 }, radius = { 0.7, 0.8 }, bulge = 0.7,
                smoothAngle = 40, hardpoints = DRONE_GUNS, nozzle = 0.5 } },
            Fighter = { id = "organic", params = { options = ALIEN_OPTIONS, hardpoints = FIGHTER_GUNS, length = { 8, 10 }, girth = { 0.8, 1.0 },
                blades = { span = { 2.6, 3.6 }, curve = { 0.6, 1.2 } }, tendrils = { pairs = { 1, 1.99 } },
                variants = {
                    { lobes = { 3, 3.99 }, bend = { 0.2, 0.6 } },
                    { lobes = { 5, 6.99 }, bend = { -0.5, -0.1 }, blades = { span = { 2.0, 2.6 }, curve = { -0.3, 0.2 } } },
                    { lobes = { 4, 4.99 }, tendrils = { pairs = { 2, 2.99 }, length = { 0.5, 0.8 } } },
                } } },
            Bomber = { id = "organic", params = { options = ALIEN_OPTIONS, hardpoints = BOMBER_LAUNCHERS, length = { 10, 12 }, girth = { 1.2, 1.4 },
                height = { 0.9, 1.1 }, bulges = { 3, 4.99 }, blades = { span = { 1.6, 2.2 }, curve = { 0.2, 0.6 } } } },
            Hauler = { id = "organic", params = { options = ALIEN_OPTIONS, variants = { { }, { parts = HALO } }, length = { 12, 15 }, girth = { 1.4, 1.7 }, height = { 1.1, 1.4 },
                bulges = { 3, 5.99 }, plates = { 6, 9.99 }, tendrils = { pairs = { 1, 2.99 } } } },
            Miner = { id = "organic", params = { options = ALIEN_OPTIONS, length = { 7, 9 }, girth = { 1.2, 1.4 }, height = { 1.0, 1.2 },
                lobes = { 5, 6.99 }, tendrils = { pairs = { 2, 2.99 }, length = { 0.4, 0.6 }, curl = { 1.0, 1.6 } } } },
            Frigate = { id = "organic", params = { options = ALIEN_OPTIONS, hardpoints = FRIGATE_DECKS,
                variants = { { parts = HOOD }, { parts = with(HOOD, HALO) }, { } },
                length = { 15, 18 }, girth = { 1.2, 1.4 },
                height = { 0.8, 1.0 }, plates = { 7, 9.99 }, blades = { span = { 1.6, 2.4 }, curve = { 0.5, 1.0 } } } },
        },
    },
    -- Sharp and faceted: hexagonal hulls cut in crisp facets, long blade noses, deltas and
    -- forward-swept wings, canted fins, ram spears.
    Crystalline = {
        name = "Crystalline",
        -- Ion drives; its warships fire pulse drives.
        plumes = { default = { type = Enums.PlumeType.Ion, length = 1.8, width = 0.75, color = { 0.45, 0.9, 1.0 } },
            Frigate = { type = Enums.PlumeType.Pulse, length = 1.5, width = 1.0, color = { 0.85, 0.35, 1.0 } } },
        -- Its stations: the station generator in the style's form (`StationHull`), detailed like its ships.
        stations = { id = "station", params = { form = "crystalline", parts = { greebles = 60, plates = 40 } } },
        -- Its gates: the gate generator in the style's form (`GateHull`).
        gates = { id = "gate", params = { form = "crystalline" } },
        -- Pale silver in long, fine-seamed plates, cyan lines and lights, cyan drives.
        material = { hullColor = { 0.8, 0.84, 0.92, 0.8 }, accentColor = { 0.25, 0.85, 1.0, 0.4 },
            panel = { 8, 0.15, 0.2, 0 }, windows = { 1.6, 0.5, 1, 1 }, glowColor = { 0.4, 0.9, 1.0, 1.1 },
            engine = { 0.35, 0.85, 1.0, 3.5 }, features = { 1, 1, 0, 0.15 }, pattern = { 1, 0, 0, 0 },
            -- Dazzle: bands that break up its outline.
            livery = { 3, 6, 0.75, 0 }, liveryColor = { 0.16, 0.17, 0.2, 0 } },
        kinds = {
            -- A three-sided spike with long swept blades.
            Drone = { id = "drone", params = { sides = 3, phase = math.pi / 2, length = { 3.4, 3.9 }, radius = { 0.5, 0.58 },
                bulge = 0.1, hardpoints = DRONE_GUNS, fins = { span = { 1.0, 1.3 }, chord = 0.9, sweep = 1.0, dihedral = 0.2 } } },
            Fighter = { id = "hard-surface", params = { options = CRYSTAL_OPTIONS, parts = PARTS.Fighter, hardpoints = FIGHTER_GUNS,
                sides = 6, bevel = 1, smoothAngle = 12, length = { 10, 12 }, width = { 0.75, 0.9 }, height = { 0.45, 0.6 },
                nose = { 0.35, 0.45 }, tail = { 0.1, 0.16 }, steps = 3, nacelles = false,
                wings = { span = { 2.2, 3.0 }, rootChord = { 0.45, 0.55 }, tipChord = { 0.05, 0.15 },
                    sweepDeg = { 48, 60 }, dihedralDeg = { -6, -2 }, thickness = { 0.1, 0.14 }, at = { 0.6, 0.7 } },
                variants = {
                    { },
                    { tailFins = { count = 2, height = { 1.0, 1.4 }, chord = { 0.12, 0.18 }, cantDeg = { 25, 40 } } },
                    { wings = { span = { 2.0, 2.6 }, rootChord = { 0.3, 0.36 }, tipChord = { 0.4, 0.55 },
                        sweepDeg = { -30, -18 }, dihedralDeg = { 0, 4 }, thickness = { 0.1, 0.14 }, at = { 0.62, 0.7 } },
                        canards = { span = { 0.6, 0.9 }, chord = { 0.1, 0.14 }, at = { 0.3, 0.36 } } },
                } } },
            Bomber = { id = "hard-surface", params = { options = CRYSTAL_OPTIONS, parts = PARTS.Bomber, hardpoints = BOMBER_LAUNCHERS,
                sides = 6, bevel = 1, smoothAngle = 12, length = { 11, 13 }, width = { 1.1, 1.3 }, height = { 0.6, 0.75 },
                nose = { 0.3, 0.38 }, steps = 3, nacelles = false,
                wings = { span = { 1.8, 2.4 }, rootChord = { 0.55, 0.65 }, tipChord = { 0.1, 0.2 },
                    sweepDeg = { 50, 62 }, dihedralDeg = { -4, 0 }, thickness = { 0.14, 0.2 }, at = { 0.62, 0.7 } },
                tailFins = { count = 1, height = { 0.9, 1.2 }, chord = { 0.16, 0.22 } } } },
            Hauler = { id = "hard-surface", params = { options = CRYSTAL_BIG_OPTIONS, parts = PARTS.Hauler, sides = 6, bevel = 1, smoothAngle = 12,
                length = { 13, 15 }, width = { 1.4, 1.6 }, height = { 0.8, 0.95 }, nose = { 0.16, 0.22 }, steps = 5,
                nacelles = { pairs = 2, radius = { 0.22, 0.28 }, length = { 0.24, 0.3 }, at = { 0.85, 0.9 },
                    out = { 0.5, 0.6 }, up = { -0.4, -0.2 } },
                variants = { { }, { parts = with(PARTS.Hauler, SPEAR) } } } },
            Miner = { id = "hard-surface", params = { options = CRYSTAL_BIG_OPTIONS, parts = with(PARTS.Miner, HALO), sides = 8, bevel = 1, smoothAngle = 12,
                length = { 8, 9.5 }, width = { 1.2, 1.35 }, height = { 1.0, 1.15 }, nose = { 0.2, 0.26 }, steps = 3,
                nacelles = { pairs = 1, radius = { 0.28, 0.34 }, length = { 0.3, 0.38 }, at = { 0.75, 0.82 },
                    out = { 1.1, 1.25 }, up = { -0.2, 0.0 } } } },
            Frigate = { id = "hard-surface", params = { options = CRYSTAL_BIG_OPTIONS, parts = with(PARTS.Frigate, SPEAR), hardpoints = FRIGATE_DECKS,
                sides = 6, bevel = 1, smoothAngle = 12, length = { 16, 18 }, width = { 1.1, 1.25 }, height = { 0.7, 0.85 },
                nose = { 0.24, 0.3 }, tail = { 0.1, 0.14 }, steps = 6,
                tailFins = { count = 2, height = { 0.7, 1.0 }, chord = { 0.08, 0.12 }, cantDeg = { 20, 35 } },
                nacelles = { pairs = 2, radius = { 0.2, 0.24 }, length = { 0.2, 0.26 }, at = { 0.86, 0.9 },
                    out = { 0.75, 0.9 }, up = { -0.2, 0.0 } },
                variants = { { }, { parts = with(with(PARTS.Frigate, SPEAR), HOOD) } } } },
        },
    },
}

-- Every style's big working ships, built in its stations' form: Industrial octagons and truss, Crystalline
-- hex shards, Alien grown forms, Ancient terraced blocks (the ruleset's `styleLayouts` give each its build).
for _, style in pairs(HullStyles) do
    local form = style.stations and style.stations.params and style.stations.params.form
    if form then
        for _, kind in ipairs(BIG_KIND_ORDER) do style.kinds[kind] = big(kind, form) end
    end
end

-- Each style's ship hulls build their mounts' pads in its stations' form, the form its turrets are built
-- in (`TurretLooks:formOf`), whichever generator builds them (a crystalline style's ships are hard-surface).
for _, style in pairs(HullStyles) do
    local form = style.stations and style.stations.params and style.stations.params.form
    for _, kind in pairs(style.kinds or {}) do
        if form and kind.params then kind.params.mountForm = form end
    end
end

-- The style of each faction type, and of ships with no faction.
local byFactionType = {
    [Enums.FactionType.TribalUnion] = "Alien",
    [Enums.FactionType.TradingGuild] = "Industrial",
    [Enums.FactionType.Marauders] = "Crystalline",
    [Enums.FactionType.Empire] = "Ancient",
}
local independent = "Industrial"

---@class HullStyleDefs
local HullStyleDefs = { styles = HullStyles, ruleset = ShipRulesets.StandardShips, bigKinds = BIG_KINDS }

---Feature rules merged in order, each set over those before it; a set may be nil (a style or kind with no
---rules of its own), and the ones after it still apply.
local function mergedRules(...)
    local features = {}
    for i = 1, select('#', ...) do
        for k, v in pairs(select(i, ...) or {}) do features[k] = v end
    end
    return features
end

---The big working ships' kinds, in a fixed order (the gallery's rows).
HullStyleDefs.BIG_KIND_ORDER = BIG_KIND_ORDER

---Roll hull features by another ship-generation ruleset (`Config.Gen.ShipRulesets`) from now on.
---@param ruleset table
function HullStyleDefs.setRuleset(ruleset)
    HullStyleDefs.ruleset = ruleset
    for _, style in pairs(HullStyles) do style.generations, style.stationGenerations, style.gateGenerations = nil, nil, nil end
end

---The style of a faction type (nil for no faction).
---@param factionType integer|nil An `Enums.FactionType`
---@return HullStyle
function HullStyleDefs.forFactionType(factionType)
    return HullStyles[factionType and byFactionType[factionType] or independent] or HullStyles.Legacy
end

-- How many times larger than on ships a station draws its plates and its metal: at a station's size, plates
-- of true size would be a mosaic below a pixel. Its windows and decks keep their true size (the hull
-- shader's `pattern.z`): they show its scale.
local STATION_DETAIL_SCALE = 5

---What a station generator takes from a station kind (a `StationEconomyDefs` key): the radii it is spawned
---at (`SpawnerSystem:stationRadiusM`; its hangars are sized in metres) and the modules it runs, {type,
---size} (`ProductionModuleDefs` keys; its bulk houses them). Empty for a kind that is none.
---@param kindName string
---@return table {radiusM, modules}
function HullStyleDefs.stationEconomyParams(kindName)
    local economy = require("Shared.Definitions.StationEconomyDefs")[kindName]
    if not economy then return {} end
    local typeOf = {}
    for key, def in pairs(require("Shared.Definitions.ProductionModuleDefs")) do typeOf[def] = key end
    local modules = {}
    for i, m in ipairs(economy.modules or {}) do modules[i] = { type = typeOf[m.module], size = m.size } end
    return { radiusM = economy.radiusM, modules = modules }
end

---The generation of a station kind (a `StationEconomyDefs` key) in a style, or nil for the old station
---generator: the style's station generator with the kind, its material and the feature rules (the
---ruleset's, then its `stations` rules: stations are crewed and lit; then its kind's, `stationKinds`).
---@param style HullStyle
---@param kindName string
---@return table|nil {id, params, material, features}
function HullStyleDefs.stationGenerationOf(style, kindName)
    local stations = style.stations
    if not stations then return nil end
    style.stationGenerations = style.stationGenerations or {}
    local generation = style.stationGenerations[kindName]
    if not generation then
        local params = {}
        for k, v in pairs(stations.params or {}) do params[k] = v end
        params.kind = kindName
        for k, v in pairs(HullStyleDefs.stationEconomyParams(kindName)) do params[k] = v end
        local ruleset = HullStyleDefs.ruleset
        local features = mergedRules(ruleset.features, ruleset.styles and ruleset.styles[style.name],
            ruleset.stations, ruleset.stationKinds and ruleset.stationKinds[kindName])
        generation = { id = stations.id, params = params, material = style.material, features = features,
            detailScale = stations.detailScale or STATION_DETAIL_SCALE, station = true, style = style.name }
        style.stationGenerations[kindName] = generation
    end
    return generation
end

---The generation of a gate in a style, or nil for a style without gates (it takes the industrial
---style's): the style's gate generator with the gate's size class and state, its material and the
---station feature rules (a gate is crewed and lit like a station).
---@param style HullStyle
---@param size integer 1..3 (`GalaxyGate.size`)
---@param state string `GalaxyGate.state`
---@return table|nil {id, params, material, features}
function HullStyleDefs.gateGenerationOf(style, size, state)
    local gates = style.gates or HullStyles.Industrial.gates
    local key = size .. "|" .. state
    style.gateGenerations = style.gateGenerations or {}
    local generation = style.gateGenerations[key]
    if not generation then
        local params = {}
        for k, v in pairs(gates.params or {}) do params[k] = v end
        params.size, params.state = size, state
        local ruleset = HullStyleDefs.ruleset
        local features = mergedRules(ruleset.features, ruleset.styles and ruleset.styles[style.name],
            ruleset.stations)
        -- A derelict's lights are out, and it is worn.
        if state == "derelict" then
            features.litShare = { type = Enums.Gen.Rule.Fixed, value = 0 }
            features.weathering = { type = Enums.Gen.Rule.Fixed, value = 1 }
        end
        generation = { id = gates.id, params = params, material = style.material or HullStyles.Industrial.material,
            features = features, detailScale = gates.detailScale or STATION_DETAIL_SCALE, station = true }
        style.gateGenerations[key] = generation
    end
    return generation
end

---The generation of a ship kind in a style, or nil for its type's legacy hull.
---@param style HullStyle
---@param kindName string
---@return table|nil {id, params}
function HullStyleDefs.generationOf(style, kindName)
    local kind = style.kinds[kindName]
    if not kind or not style.material then return kind end
    style.generations = style.generations or {}
    local generation = style.generations[kindName]
    if not generation then
        -- The style's material with the kind's own fields over it.
        local material = {}
        for k, v in pairs(style.material) do material[k] = v end
        for k, v in pairs(kind.material or {}) do material[k] = v end
        -- The ruleset's feature rules: its defaults, the style's over them, the kind's over both.
        local ruleset = HullStyleDefs.ruleset
        local features = mergedRules(ruleset.features, ruleset.styles and ruleset.styles[style.name],
            ruleset.kinds and ruleset.kinds[kindName])
        -- Its drives' plume (`EngineExhaustSystem`): the kind's own, else the style's.
        local plumes = style.plumes or {}
        -- A big working ship's layout rules (`layouts`): the kind's, its style's (`styleLayouts`) laid over
        -- them, into its params for its generator.
        local params = kind.params
        local layout = ruleset.layouts and ruleset.layouts[kindName]
        if layout then
            local merged = {}
            for k, v in pairs(layout) do merged[k] = v end
            for k, v in pairs(ruleset.styleLayouts and ruleset.styleLayouts[style.name] or {}) do merged[k] = v end
            params = {}
            for k, v in pairs(kind.params) do params[k] = v end
            params.layout = merged
        end
        generation = { id = kind.id, params = params, material = material, features = features,
            style = style.name, plume = plumes[kindName] or plumes.default }
        style.generations[kindName] = generation
    end
    return generation
end

return HullStyleDefs
