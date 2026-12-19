-- Types --
require("Shared.Definitions.ItemDefs")
local Items = require("Shared.Registries.Items")
local Hulls = require("Shared.Registries.Hulls")

-- The hulls the player can fly. Each one is a `Constructs` item: a shipyard
-- sells it, a drydock can build it, and swapping to it is a trade of one hull
-- for another, so the ship you fly is a thing you own.
--
-- A hull decides three things: the weapon mounts it has (how many, where, and
-- what size class each takes), how many module slots it carries, and the
-- stats it starts from. Everything else about a ship -- what is in those
-- mounts and slots -- is the fit (res/data/modules.toml).
--
-- `sockets` is the socket list the armed-ship builder generates mounts from
-- (Modules/NPC/Managers/GunshipRecipe.lua passes it through). Each entry is a
-- mirrored pair, so two mounts, and a hull has one or two pairs: weapons are
-- 2-4 of a ship's slots, the rest are modules. `z` is how far forward of the
-- hull's middle, in hull units (a hull is 4.4-5.8 long), and `xFactor` how
-- far out to the side, of half the beam; the mount's pad is seated on the
-- hull there, moving inboard until the hull is under it
-- (CapitalHullGenerator).
--
-- `class` is the hull's size class, as EVE has them: S (frigates), M
-- (cruisers), L (battleships), C (capitals). A module fits a hull of its own
-- class or bigger (res/data/modules.toml `class`); a C module, such as the
-- jump drive, only a capital.
--
-- Ids are permanent: a saved game records which hull is being flown.

local Weapon = Enums.Weapon
local Size = Weapon.MountSizeClass
local Pair = Weapon.MountPairId
local Zone = Weapon.MountZone
local Band = Weapon.MountSurfaceBand
local Role = Weapon.MountRole

Hulls:add({
    id = 1,
    name = "Imp",
    class = "S",
    role = "Light Interceptor",
    description = "A single-seat frame: quick, cheap, and thin everywhere.",
    item = Items.Constructs.ImpHull,
    moduleSlots = 3,
    scale = 0.011,
    stats = { maxHealth = 420, maxShield = 80, shieldRegen = 4 },
    capacitor = { maxCharge = 22.0, chargeRate = 16.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.55, xFactor = 0.42,
        },
    },
})

Hulls:add({
    id = 2,
    name = "Harpy",
    class = "S",
    role = "Escort Gunship",
    description = "The gunship: a pair of guns, a pair of point defence, and room to carry something.",
    item = Items.Constructs.HarpyHull,
    moduleSlots = 4,
    scale = 0.014,
    stats = { maxHealth = 700, maxShield = 160, shieldRegen = 6 },
    capacitor = { maxCharge = 30.0, chargeRate = 20.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.75, xFactor = 0.5,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.45, xFactor = 0.55,
        },
    },
})

Hulls:add({
    id = 3,
    name = "Griffin",
    class = "M",
    role = "Tactical Destroyer",
    description = "Heavier, slower, and the first hull that takes a bay weapon.",
    item = Items.Constructs.GriffinHull,
    moduleSlots = 5,
    scale = 0.019,
    stats = { maxHealth = 1200, maxShield = 300, shieldRegen = 9 },
    capacitor = { maxCharge = 48.0, chargeRate = 28.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = 0.8, xFactor = 0.45,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.55, xFactor = 0.6,
        },
    },
})

Hulls:add({
    id = 4,
    name = "Manticore",
    class = "M",
    role = "Assault Cruiser",
    description = "A warship's frame: a pair of bays, a pair of guns, and the turning of a barge.",
    item = Items.Constructs.ManticoreHull,
    moduleSlots = 6,
    scale = 0.026,
    stats = { maxHealth = 2200, maxShield = 600, shieldRegen = 14 },
    capacitor = { maxCharge = 70.0, chargeRate = 38.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = 0.9, xFactor = 0.45,
        },
        {
            pairId = Pair.MidOuter, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = -0.45, xFactor = 0.6,
        },
    },
})

Hulls:add({
    id = 5,
    name = "Hydra",
    class = "L",
    role = "Line Battleship",
    description = "A battleship: heavy bays fore and aft, and armour to stand in a fight.",
    item = Items.Constructs.HydraHull,
    moduleSlots = 7,
    scale = 0.034,
    stats = { maxHealth = 22000, maxShield = 8500, shieldRegen = 65, armor = 18 },
    capacitor = { maxCharge = 105.0, chargeRate = 52.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = 0.95, xFactor = 0.45,
        },
        {
            pairId = Pair.MidHeavy, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = -0.5, xFactor = 0.55,
        },
    },
})
Hulls:add({
    id = 6,
    name = "Leviathan",
    class = "C",
    role = "Capital Dreadnought",
    description = "A capital ship: a spinal-mount bay, a station's worth of shields, room for a jump drive.",
    item = Items.Constructs.LeviathanHull,
    moduleSlots = 8,
    scale = 0.05,
    stats = { maxHealth = 62000, maxShield = 30000, shieldRegen = 170, armor = 25 },
    capacitor = { maxCharge = 170.0, chargeRate = 80.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.C, mountRole = Role.Heavy, z = 0.95, xFactor = 0.42,
        },
        {
            pairId = Pair.MidHeavy, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = -0.6, xFactor = 0.55,
        },
    },
})

Hulls:add({
    id = 7,
    name = "Scarab",
    class = "M",
    role = "Mining Barge",
    description = "Twin-prong industrial extraction rig: oversized ore hold and boosted beam throughput.",
    item = Items.Constructs.ScarabHull,
    moduleSlots = 5,
    auxiliarySlots = 2,
    cargoCapacity = 3800,
    bonuses = { miningRate = 1.35, scanRange = 1.20 },
    scale = 0.022,
    stats = { maxHealth = 1350, maxShield = 280, shieldRegen = 8 },
    capacitor = { maxCharge = 54.0, chargeRate = 32.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.72, xFactor = 0.52,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.45, xFactor = 0.58,
        },
    },
})

Hulls:add({
    id = 8,
    name = "Behemoth",
    class = "L",
    role = "Bulk Freighter",
    description = "Modular spine deep-space hauler: massive 6,400 t hold and fast warp spool.",
    item = Items.Constructs.BehemothHull,
    moduleSlots = 6,
    auxiliarySlots = 3,
    cargoCapacity = 6400,
    bonuses = { warpSpool = 1.25 },
    scale = 0.032,
    stats = { maxHealth = 7200, maxShield = 2200, shieldRegen = 28, armor = 8 },
    capacitor = { maxCharge = 60.0, chargeRate = 34.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.78, xFactor = 0.50,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.52, xFactor = 0.60,
        },
    },
})

Hulls:add({
    id = 9,
    name = "Sphinx",
    class = "S",
    role = "Recon & Salvage",
    description = "Ring-drive deep-space survey and salvage corvette: extended sensor sweep and rapid warp.",
    item = Items.Constructs.SphinxHull,
    moduleSlots = 5,
    auxiliarySlots = 2,
    cargoCapacity = 2200,
    bonuses = { scanRange = 1.45, miningRate = 1.25, warpSpool = 1.22 },
    scale = 0.015,
    stats = { maxHealth = 780, maxShield = 240, shieldRegen = 10 },
    capacitor = { maxCharge = 42.0, chargeRate = 26.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.70, xFactor = 0.48,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.42, xFactor = 0.54,
        },
    },
})

Hulls:add({
    id = 10,
    name = "Titan",
    class = "C",
    role = "Command Carrier",
    description = "Flat-top dual-runway command carrier: massive shield bank, broadside bays, and jump drive.",
    item = Items.Constructs.TitanHull,
    moduleSlots = 8,
    auxiliarySlots = 3,
    keystoneSlots = 1,
    cargoCapacity = 4200,
    bonuses = { scanRange = 1.25 },
    scale = 0.046,
    stats = { maxHealth = 32000, maxShield = 20000, shieldRegen = 150, armor = 18 },
    capacitor = { maxCharge = 160.0, chargeRate = 76.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = 0.90, xFactor = 0.46,
        },
        {
            pairId = Pair.MidOuter, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = -0.48, xFactor = 0.58,
        },
    },
})

Hulls:add({
    id = 11,
    name = "Phoenix",
    class = "M",
    role = "Gas & Solar Harvester",
    description = "Forward-swept nebula ramscoop harvester with pressurized cryo tanks and solar sails.",
    item = Items.Constructs.PhoenixHull,
    moduleSlots = 5,
    auxiliarySlots = 2,
    cargoCapacity = 3600,
    bonuses = { miningRate = 1.45, scanRange = 1.15 },
    scale = 0.021,
    stats = { maxHealth = 1280, maxShield = 420, shieldRegen = 14 },
    capacitor = { maxCharge = 72.0, chargeRate = 46.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.68, xFactor = 0.48,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.46, xFactor = 0.56,
        },
    },
})

Hulls:add({
    id = 12,
    name = "Wraith",
    class = "S",
    role = "Stealth Smuggler",
    description = "Razor-flat delta blockade runner: rapid warp spool, hidden hold, and agile stealth frame.",
    item = Items.Constructs.WraithHull,
    moduleSlots = 5,
    auxiliarySlots = 2,
    cargoCapacity = 2800,
    bonuses = { warpSpool = 1.45, scanRange = 1.15 },
    scale = 0.015,
    stats = { maxHealth = 680, maxShield = 260, shieldRegen = 11 },
    capacitor = { maxCharge = 52.0, chargeRate = 34.0 },
    sockets = {
        {
            pairId = Pair.ForeOuter, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = 0.65, xFactor = 0.44,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.40, xFactor = 0.52,
        },
    },
})

Hulls:add({
    id = 13,
    name = "Basilisk",
    class = "M",
    role = "Railgun Destroyer",
    description = "Twin-boom long-range sniper hull: heavy spinal bays, deep capacitor, and long sensors.",
    item = Items.Constructs.BasiliskHull,
    moduleSlots = 6,
    auxiliarySlots = 2,
    cargoCapacity = 1800,
    bonuses = { scanRange = 1.30 },
    scale = 0.025,
    stats = { maxHealth = 1850, maxShield = 560, shieldRegen = 15 },
    capacitor = { maxCharge = 92.0, chargeRate = 48.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = 0.92, xFactor = 0.36,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.50, xFactor = 0.54,
        },
    },
})

Hulls:add({
    id = 14,
    name = "Minotaur",
    class = "M",
    role = "Armored Brawler",
    description = "Twin-hull armored catamaran gunboat built to absorb heavy fire and shatter escorts.",
    item = Items.Constructs.MinotaurHull,
    moduleSlots = 6,
    cargoCapacity = 2100,
    scale = 0.026,
    stats = { maxHealth = 2950, maxShield = 920, shieldRegen = 20 },
    capacitor = { maxCharge = 76.0, chargeRate = 42.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = 0.80, xFactor = 0.58,
        },
        {
            pairId = Pair.MidOuter, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.M, mountRole = Role.Line, z = -0.35, xFactor = 0.62,
        },
    },
})

Hulls:add({
    id = 15,
    name = "Bakunawa",
    class = "L",
    role = "Moon Extractor",
    description = "A stationary moon-mining platform: an anchoring frame around one spinal Lunar Lance and a deep ore hold. Slow, costly and the only hull that can cut a moon.",
    item = Items.Constructs.BakunawaHull,
    moduleSlots = 5,
    auxiliarySlots = 2,
    cargoCapacity = 4200,
    bonuses = { miningRate = 1.15 },
    lanceFrame = true,
    scale = 0.036,
    stats = { maxHealth = 9000, maxShield = 3200, shieldRegen = 34, armor = 10 },
    capacitor = { maxCharge = 90.0, chargeRate = 40.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.C, mountRole = Role.Heavy, z = 0.96, xFactor = 0.34,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.40, xFactor = 0.62,
        },
    },
})

Hulls:add({
    id = 16,
    name = "Jormungandr",
    class = "C",
    role = "Planet Extractor",
    description = "A world-serpent of a platform, the Bakunawa's far bigger kin: twin anchoring rings, a reactor spine and a hold like a freighter's, built around one Planetary Lance. The only hull that can cut a planet.",
    item = Items.Constructs.JormungandrHull,
    moduleSlots = 6,
    auxiliarySlots = 3,
    keystoneSlots = 1,
    cargoCapacity = 9000,
    bonuses = { miningRate = 1.25 },
    lanceFrame = true,
    planetFrame = true,
    scale = 0.046,
    stats = { maxHealth = 26000, maxShield = 11000, shieldRegen = 85, armor = 16 },
    capacitor = { maxCharge = 140.0, chargeRate = 60.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.C, mountRole = Role.Heavy, z = 0.97, xFactor = 0.30,
        },
        {
            pairId = Pair.MidPd, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.S, mountRole = Role.PointDefense, z = -0.30, xFactor = 0.62,
        },
    },
})

return Hulls

-- The next free hull id: 17
