---Base weapon definitions and the entry point for the definition chain.
---Ranges are authored in meters and compressed to game units once, here;
---each weapon links a laser profile and/or a beam or projectile effect,
---plus capacitor cost, cooldown, damage and mount size class. Registers into
---WeaponRegistry and pulls in LaserProfile/Projectile/Beam definitions.
---Loaded from Config/Weapons/WeaponConfig.lua during config load.
-- Types --
local WeaponDefinition = require("Shared.Types.WeaponDefinition")
local LaserProfileRegistry = require("Shared.Registries.LaserProfileRegistry")
local ProjectileRegistry = require("Shared.Registries.ProjectileRegistry")
local BeamRegistry = require("Shared.Registries.BeamRegistry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Ranges are authored in real meters and compressed to engine game units
-- once, here (gameunit = meter scaled by globalScale downstream).
local function range(meters)
    return ScaleConfig:toGameUnits(meters, "starSystem")
end

-- Effects and laser profiles --
require("Shared.Definitions.LaserProfileDefs")
require("Shared.Definitions.ProjectileDefs")
require("Shared.Definitions.BeamDefs")

---@param id integer
---@param name string
---@param profileId integer
---@return WeaponDefinitionConstructor
local function laserDefinition(id, name, profileId)
    local profile = LaserProfileRegistry:get(profileId)
    assert(profile, "missing laser profile: " .. tostring(profileId))
    return {
        id = id,
        name = name,
        category = Enums.Weapon.Category.Turret,
        range = range(68000), -- 68 km
        damage = 0,
        damagePerSecond = profile.damagePerSecond * 1.625,
        cooldown = 0.08,
        interShotGap = 0,
        capacitorCost = 0.32,
        capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
        turretScale = 0.0005,
        mountSizeClass = Enums.Weapon.MountSizeClass.M,
        combatRole = Enums.Weapon.CombatRole.Line,
        effect = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser)),
        laserProfileId = profileId,
        laserProfile = profile,
        accuracy = {
            spread = math.rad(0.12),
            trackingJitter = math.rad(0.06),
        },
        tracking = {
            traverseRate = math.rad(180),
            aimTolerance = math.rad(1.2),
        },
        firePolicy = {
            defaultMode = Enums.Weapon.FireMode.Sequence,
            modeBySizeClass = {
                small = Enums.Weapon.FireMode.Sequence,
                medium = Enums.Weapon.FireMode.Sequence,
                large = Enums.Weapon.FireMode.Volley,
                capital = Enums.Weapon.FireMode.Volley,
            },
        },
        capacityPolicy = {
            [Enums.Weapon.FireMode.Volley] = {
                id = Enums.Weapon.CapacityPolicy.Burst,
            },
            [Enums.Weapon.FireMode.Sequence] = {
                id = Enums.Weapon.CapacityPolicy.Sustain,
            },
        },
        ai = {
            activeByDefault = false,
        },
    }
end

WeaponDefinition(laserDefinition(
    Enums.Weapon.Type.Laser,
    "Laser Turret (650 nm Red)",
    Enums.Weapon.LaserProfile.Red))

WeaponDefinition(laserDefinition(
    Enums.Weapon.Type.LaserGreen,
    "Laser Turret (532 nm Green)",
    Enums.Weapon.LaserProfile.Green))

WeaponDefinition(laserDefinition(
    Enums.Weapon.Type.LaserBlue,
    "Laser Turret (450 nm Blue)",
    Enums.Weapon.LaserProfile.Blue))

WeaponDefinition(laserDefinition(
    Enums.Weapon.Type.LaserViolet,
    "Laser Turret (405 nm Violet)",
    Enums.Weapon.LaserProfile.Violet))

WeaponDefinition {
    id = Enums.Weapon.Type.Plasma,
    name = "Plasma Turret",
    category = Enums.Weapon.Category.Turret,
    range = range(60000), -- 60 km
    damage = 57.6,
    cooldown = 0.80,
    interShotGap = 0.12,
    capacitorCost = 3.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.00075,
    mountSizeClass = Enums.Weapon.MountSizeClass.M,
    combatRole = Enums.Weapon.CombatRole.Heavy,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.Plasma)),
    accuracy = {
        spread = math.rad(0.65),
        trackingJitter = math.rad(0.20),
    },

    tracking = {
        traverseRate = math.rad(120),
        aimTolerance = math.rad(2.0),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Sequence,
        modeBySizeClass = {
            small = Enums.Weapon.FireMode.Sequence,
            medium = Enums.Weapon.FireMode.Sequence,
            large = Enums.Weapon.FireMode.Volley,
            capital = Enums.Weapon.FireMode.Volley,
        },
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
        [Enums.Weapon.FireMode.Sequence] = {
            id = Enums.Weapon.CapacityPolicy.Sustain,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.LaserBolt,
    name = "Laser Bolt Turret",
    category = Enums.Weapon.Category.Turret,
    range = range(64000), -- 64 km
    damage = 14.0,
    -- Point defense / light skirmisher: rapid, steady cycling.
    cooldown = 0.20,
    interShotGap = 0.02,
    capacitorCost = 0.26,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    turretScale = 0.00045,
    mountSizeClass = Enums.Weapon.MountSizeClass.S,
    combatRole = Enums.Weapon.CombatRole.PointDefense,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.LaserBolt)),
    accuracy = {
        spread = math.rad(0.35),
        trackingJitter = math.rad(0.10),
    },
    tracking = {
        traverseRate = math.rad(170),
        aimTolerance = math.rad(1.5),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Sequence,
        modeBySizeClass = {
            small = Enums.Weapon.FireMode.Sequence,
            medium = Enums.Weapon.FireMode.Sequence,
            large = Enums.Weapon.FireMode.Volley,
            capital = Enums.Weapon.FireMode.Volley,
        },
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
        [Enums.Weapon.FireMode.Sequence] = {
            id = Enums.Weapon.CapacityPolicy.Sustain,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.CapitalBeam,
    name = "Sunspear Array",
    category = Enums.Weapon.Category.Turret,
    range = range(110000), -- 110 km
    damage = 0,
    damagePerSecond = 3500,
    beamDuration = 1.1,
    cooldown = 3.2,
    interShotGap = 0,
    capacitorCost = 105.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    turretScale = 0.00125,
    mountSizeClass = Enums.Weapon.MountSizeClass.C,
    combatRole = Enums.Weapon.CombatRole.CapitalHeavy,
    effect = assert(BeamRegistry:get(Enums.Weapon.Beam.Laser)),
    laserProfileId = Enums.Weapon.LaserProfile.Red,
    laserProfile = LaserProfileRegistry:get(Enums.Weapon.LaserProfile.Red),
    accuracy = {
        spread = math.rad(0.08),
        trackingJitter = math.rad(0.03),
    },
    tracking = {
        traverseRate = math.rad(75),
        aimTolerance = math.rad(0.8),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Volley,
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.CapitalRailgun,
    name = "Goliath Siege Driver",
    category = Enums.Weapon.Category.Turret,
    -- Capital anti-armor siege sniper: crushing long-range slug, sluggish tracking up close.
    range = range(155000), -- 155 km
    damage = 4400,
    cooldown = 4.0,
    interShotGap = 0.16,
    capacitorCost = 102.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.00125,
    mountSizeClass = Enums.Weapon.MountSizeClass.C,
    combatRole = Enums.Weapon.CombatRole.CapitalHeavy,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.RailSlug)),
    accuracy = {
        spread = math.rad(0.16),
        trackingJitter = math.rad(0.05),
    },
    tracking = {
        traverseRate = math.rad(68),
        aimTolerance = math.rad(1.0),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Volley,
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.CapitalPlasma,
    name = "Helios Broadside Battery",
    category = Enums.Weapon.Category.Turret,
    -- Capital close-quarters broadside brawler: heavy thermal volleys and superior tracking inside 40 km.
    range = range(72000), -- 72 km
    damage = 1060,
    cooldown = 2.0,
    interShotGap = 0.14,
    capacitorCost = 64.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.0012,
    mountSizeClass = Enums.Weapon.MountSizeClass.C,
    combatRole = Enums.Weapon.CombatRole.CapitalHeavy,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.Plasma)),
    accuracy = {
        spread = math.rad(0.45),
        trackingJitter = math.rad(0.14),
    },
    tracking = {
        traverseRate = math.rad(110),
        aimTolerance = math.rad(1.8),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Volley,
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.CapitalTorpedo,
    name = "Maelstrom Torpedo Bank",
    category = Enums.Weapon.Category.Turret,
    -- Capital siege ordnance bank: guided heavy warheads tailored to break dreadnoughts.
    range = range(105000), -- 105 km
    damage = 910,
    cooldown = 4.8,
    interShotGap = 0.18,
    capacitorCost = 96.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    launcherFamilyId = Enums.Weapon.LauncherFamily.Missile,
    turretScale = 0.0012,
    mountSizeClass = Enums.Weapon.MountSizeClass.C,
    combatRole = Enums.Weapon.CombatRole.CapitalHeavy,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.Plasma)),
    accuracy = {
        spread = math.rad(0.35),
        trackingJitter = math.rad(0.10),
    },
    tracking = {
        traverseRate = math.rad(85),
        aimTolerance = math.rad(2.2),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Volley,
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

---@return WeaponDefinitionConstructor
---@param id integer
---@param name string
---@param mountSizeClass string
---@param capacitorCost number
---@param damage number
---@param cooldown number
local function missileDefinition(id, name, mountSizeClass, capacitorCost, damage, cooldown)
    return {
        id = id,
        name = name,
        category = Enums.Weapon.Category.Turret,
        range = range(95000), -- 95 km
        damage = damage,
        cooldown = cooldown,
        interShotGap = 0.12,
        capacitorCost = capacitorCost,
        capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
        launcherFamilyId = Enums.Weapon.LauncherFamily.Missile,
        turretScale = 0.0009,
        mountSizeClass = mountSizeClass,
        combatRole = Enums.Weapon.CombatRole.Missile,
        effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.Plasma)),
        accuracy = {
            spread = math.rad(0.45),
            trackingJitter = math.rad(0.12),
        },
        tracking = {
            traverseRate = math.rad(100),
            aimTolerance = math.rad(2.5),
        },
        firePolicy = {
            defaultMode = Enums.Weapon.FireMode.Volley,
        },
        capacityPolicy = {
            [Enums.Weapon.FireMode.Volley] = {
                id = Enums.Weapon.CapacityPolicy.Burst,
            },
        },
        ai = {
            activeByDefault = false,
        },
    }
end

WeaponDefinition(missileDefinition(
    Enums.Weapon.Type.MissileRocket,
    "M Rocket Launcher",
    Enums.Weapon.MountSizeClass.M,
    5.6,
    73.0,
    1.75))

WeaponDefinition(missileDefinition(
    Enums.Weapon.Type.MissileTorpedo,
    "L Torpedo Launcher",
    Enums.Weapon.MountSizeClass.L,
    32.0,
    335,
    3.4))

WeaponDefinition {
    id = Enums.Weapon.Type.FlakCannon,
    name = "Flak Cannon",
    category = Enums.Weapon.Category.Turret,
    -- Anti-fighter screen: blistering tracking + 1.45x anti-swarm bonus vs S hulls,
    -- lower raw DPS vs armored M/L/C hulls.
    range = range(48000), -- 48 km
    damage = 14.0,
    cooldown = 0.28,
    interShotGap = 0.03,
    capacitorCost = 0.35,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.0005,
    mountSizeClass = Enums.Weapon.MountSizeClass.S,
    combatRole = Enums.Weapon.CombatRole.PointDefense,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.Flak)),
    accuracy = {
        spread = math.rad(0.6),
        trackingJitter = math.rad(0.15),
    },
    tracking = {
        traverseRate = math.rad(220),
        aimTolerance = math.rad(2.0),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Sequence,
        modeBySizeClass = {
            small = Enums.Weapon.FireMode.Sequence,
            medium = Enums.Weapon.FireMode.Sequence,
            large = Enums.Weapon.FireMode.Volley,
            capital = Enums.Weapon.FireMode.Volley,
        },
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
        [Enums.Weapon.FireMode.Sequence] = {
            id = Enums.Weapon.CapacityPolicy.Sustain,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.Railgun,
    name = "Assault Railgun",
    category = Enums.Weapon.Category.Turret,
    -- Anti-armor sniper: heavy hypervelocity slug at long range, slow to track close orbiters.
    range = range(135000), -- 135 km
    damage = 235,
    cooldown = 1.65,
    interShotGap = 0.10,
    capacitorCost = 18.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.0007,
    mountSizeClass = Enums.Weapon.MountSizeClass.L,
    combatRole = Enums.Weapon.CombatRole.Line,
    effect = assert(ProjectileRegistry:get(Enums.Weapon.Projectile.RailSlug)),
    accuracy = {
        spread = math.rad(0.25),
        trackingJitter = math.rad(0.08),
    },
    tracking = {
        traverseRate = math.rad(140),
        aimTolerance = math.rad(1.4),
    },
    firePolicy = {
        defaultMode = Enums.Weapon.FireMode.Sequence,
        modeBySizeClass = {
            small = Enums.Weapon.FireMode.Sequence,
            medium = Enums.Weapon.FireMode.Sequence,
            large = Enums.Weapon.FireMode.Volley,
            capital = Enums.Weapon.FireMode.Volley,
        },
    },
    capacityPolicy = {
        [Enums.Weapon.FireMode.Volley] = {
            id = Enums.Weapon.CapacityPolicy.Burst,
        },
        [Enums.Weapon.FireMode.Sequence] = {
            id = Enums.Weapon.CapacityPolicy.Sustain,
        },
    },
    ai = {
        activeByDefault = false,
    },
}

-- Improved variants: the Mk II of a weapon, won from bounty targets (their
-- wrecks drop them, Config.game.bounties) and bought with commendations.
-- The same weapon, a step better: harder hitting, quicker to cycle, a little
-- longer reaching.
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local MARK_II = {
    { base = Enums.Weapon.Type.Plasma, id = Enums.Weapon.Type.PlasmaMk2 },
    { base = Enums.Weapon.Type.LaserBolt, id = Enums.Weapon.Type.LaserBoltMk2 },
    { base = Enums.Weapon.Type.FlakCannon, id = Enums.Weapon.Type.FlakCannonMk2 },
    { base = Enums.Weapon.Type.Railgun, id = Enums.Weapon.Type.RailgunMk2 },
    { base = Enums.Weapon.Type.CapitalBeam, id = Enums.Weapon.Type.CapitalBeamMk2 },
    { base = Enums.Weapon.Type.CapitalRailgun, id = Enums.Weapon.Type.CapitalRailgunMk2 },
    { base = Enums.Weapon.Type.CapitalPlasma, id = Enums.Weapon.Type.CapitalPlasmaMk2 },
    { base = Enums.Weapon.Type.CapitalTorpedo, id = Enums.Weapon.Type.CapitalTorpedoMk2 },
}
local MK2_DAMAGE, MK2_COOLDOWN, MK2_RANGE = 1.2, 0.9, 1.1
for _, v in ipairs(MARK_II) do
    local base = WeaponRegistry:get(v.base)
    if base then
        ---@class WeaponDefinitionConstructor
        local spec = {}
        for k, value in pairs(base --[[@as table<string, TableVal>]]) do
            (spec --[[@as table<string, TableVal>]])[k] = value
        end
        spec.id = v.id
        spec.name = base.name .. " Mk II"
        spec.damage = (base.damage or 0) * MK2_DAMAGE
        if base.damagePerSecond then spec.damagePerSecond = base.damagePerSecond * MK2_DAMAGE end
        spec.cooldown = (base.cooldown or 0) * MK2_COOLDOWN
        spec.range = (base.range or 0) * MK2_RANGE
        if base.ai then
            spec.ai = { activeByDefault = base.ai.activeByDefault }
        end
        WeaponDefinition(spec)
    end
end

-- Faction gear (res/data/modules.toml `line`): each line's gun, its base
-- weapon reworked to that line's way of fighting. Multipliers on the base's
-- damage, cooldown and range.
local FACTION_GUNS = {
    { base = Enums.Weapon.Type.LaserBolt, id = Enums.Weapon.Type.BulwarkBeam, name = "Bulwark Starbolt Turret",
        damage = 1.25, cooldown = 0.85, range = 1.1 },
    { base = Enums.Weapon.Type.Railgun, id = Enums.Weapon.Type.LanceRail, name = "Lance Railgun",
        damage = 1.35, cooldown = 1.05, range = 1.35 },
    { base = Enums.Weapon.Type.Plasma, id = Enums.Weapon.Type.VanguardPulse, name = "Vanguard Ember Repeater",
        damage = 1.15, cooldown = 0.7, range = 0.95 },
    { base = Enums.Weapon.Type.FlakCannon, id = Enums.Weapon.Type.ReaverFlak, name = "Reaver Scattergun",
        damage = 1.5, cooldown = 0.9, range = 0.8 },
    { base = Enums.Weapon.Type.Railgun, id = Enums.Weapon.Type.ShadeRail, name = "Shade Needle Rail",
        damage = 1.8, cooldown = 1.35, range = 1.2 },
    { base = Enums.Weapon.Type.LaserBolt, id = Enums.Weapon.Type.CorsairBeam, name = "Corsair Burst Laser",
        damage = 0.85, cooldown = 0.55, range = 0.95 },
    { base = Enums.Weapon.Type.LaserBolt, id = Enums.Weapon.Type.SovereignLance, name = "Sovereign Lancer",
        damage = 1.3, cooldown = 0.8, range = 1.15 },
}
-- Mk II patterns (the player's hub reverse-engineers a captured gun): a
-- seventh harder, a twentieth quicker, a little further
local PATTERN_GUNS = {
    { from = Enums.Weapon.Type.BulwarkBeam, id = Enums.Weapon.Type.BulwarkBeamMk2 },
    { from = Enums.Weapon.Type.LanceRail, id = Enums.Weapon.Type.LanceRailMk2 },
    { from = Enums.Weapon.Type.VanguardPulse, id = Enums.Weapon.Type.VanguardPulseMk2 },
    { from = Enums.Weapon.Type.ReaverFlak, id = Enums.Weapon.Type.ReaverFlakMk2 },
    { from = Enums.Weapon.Type.ShadeRail, id = Enums.Weapon.Type.ShadeRailMk2 },
    { from = Enums.Weapon.Type.CorsairBeam, id = Enums.Weapon.Type.CorsairBeamMk2 },
}
for _, p in ipairs(PATTERN_GUNS) do
    for _, g in ipairs(FACTION_GUNS) do
        if g.id == p.from then
            FACTION_GUNS[#FACTION_GUNS + 1] = { base = g.base, id = p.id, name = g.name .. " Mk II",
                damage = g.damage * 1.15, cooldown = g.cooldown * 0.95, range = g.range * 1.05 }
            break
        end
    end
end
for _, v in ipairs(FACTION_GUNS) do
    local base = WeaponRegistry:get(v.base)
    if base then
        ---@class WeaponDefinitionConstructor
        local spec = {}
        for k, value in pairs(base --[[@as table<string, TableVal>]]) do
            (spec --[[@as table<string, TableVal>]])[k] = value
        end
        spec.id = v.id
        spec.name = v.name
        spec.damage = (base.damage or 0) * v.damage
        if base.damagePerSecond then spec.damagePerSecond = base.damagePerSecond * v.damage end
        spec.cooldown = (base.cooldown or 0) * v.cooldown
        spec.range = (base.range or 0) * v.range
        if base.ai then
            spec.ai = { activeByDefault = base.ai.activeByDefault }
        end
        WeaponDefinition(spec)
    end
end
