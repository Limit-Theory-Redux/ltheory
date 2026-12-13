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
    description = "A battleship: heavy bays fore and aft, and armour to stand in a fight.",
    item = Items.Constructs.HydraHull,
    moduleSlots = 7,
    scale = 0.034,
    stats = { maxHealth = 4200, maxShield = 1100, shieldRegen = 22 },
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
    description = "A capital ship: a spinal-mount bay, a station's worth of shields, room for a jump drive.",
    item = Items.Constructs.LeviathanHull,
    moduleSlots = 8,
    scale = 0.05,
    stats = { maxHealth = 9500, maxShield = 2600, shieldRegen = 40 },
    capacitor = { maxCharge = 170.0, chargeRate = 80.0 },
    sockets = {
        {
            pairId = Pair.ForeHeavy, zone = Zone.Fore, surfaceBand = Band.Top,
            mountSizeClass = Size.XL, mountRole = Role.Heavy, z = 0.95, xFactor = 0.42,
        },
        {
            pairId = Pair.MidHeavy, zone = Zone.Mid, surfaceBand = Band.Top,
            mountSizeClass = Size.L, mountRole = Role.Heavy, z = -0.6, xFactor = 0.55,
        },
    },
})

Hulls:add({
    id = 7,
    name = "Prospector",
    class = "M",
    role = "Mining Barge",
    description = "Industrial extraction rig: oversized ore hold and boosted beam/scoop throughput.",
    item = Items.Constructs.ProspectorHull,
    moduleSlots = 5,
    cargoCapacity = 280,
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
    name = "Galleon",
    class = "L",
    role = "Bulk Freighter",
    description = "Deep-space cargo hauler: massive 520 t hold and fast warp spool, light self-defense.",
    item = Items.Constructs.GalleonHull,
    moduleSlots = 6,
    cargoCapacity = 520,
    bonuses = { warpSpool = 0.80 },
    scale = 0.032,
    stats = { maxHealth = 2600, maxShield = 520, shieldRegen = 12 },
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
    name = "Spectre",
    class = "S",
    role = "Recon & Salvage",
    description = "Long-range survey and salvage corvette: extended sensor sweep and rapid warp spool.",
    item = Items.Constructs.SpectreHull,
    moduleSlots = 5,
    cargoCapacity = 140,
    bonuses = { scanRange = 1.45, miningRate = 1.25, warpSpool = 0.82 },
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
    name = "Bastion",
    class = "L",
    role = "Command Carrier",
    description = "Heavy shield command cruiser: deep capacitor bank, long-range sensors, and broadside bays.",
    item = Items.Constructs.BastionHull,
    moduleSlots = 7,
    cargoCapacity = 220,
    bonuses = { scanRange = 1.25 },
    scale = 0.036,
    stats = { maxHealth = 4600, maxShield = 1850, shieldRegen = 34 },
    capacitor = { maxCharge = 135.0, chargeRate = 64.0 },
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

return Hulls

-- The next free hull id: 11
