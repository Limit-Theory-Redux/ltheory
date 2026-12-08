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

local function laserDefinition(id, name, profileId)
    local profile = LaserProfileRegistry:get(profileId)
    assert(profile, "missing laser profile: " .. tostring(profileId))
    return {
        id = id,
        name = name,
        category = Enums.Weapon.Category.Turret,
        range = range(36000), -- 36 km
        damage = 0,
        damagePerSecond = profile.damagePerSecond,
        cooldown = 0.08,
        interShotGap = 0,
        capacitorCost = 0.18,
        capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
        turretScale = 0.0005,
        mountSizeClass = Enums.Weapon.MountSizeClass.M,
        combatRole = Enums.Weapon.CombatRole.Line,
        effect = BeamRegistry:get(Enums.Weapon.Beam.Laser),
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
            targetRange = range(36000),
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
    range = range(30000), -- 30 km
    damage = 28,
    cooldown = 0.90,
    interShotGap = 0.12,
    capacitorCost = 1.0,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.00075,
    mountSizeClass = Enums.Weapon.MountSizeClass.L,
    combatRole = Enums.Weapon.CombatRole.Heavy,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.Plasma),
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
        targetRange = range(30000),
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.LaserBolt,
    name = "Laser Bolt Turret",
    category = Enums.Weapon.Category.Turret,
    range = range(35000), -- 35 km
    damage = 9,
    -- Point defense: rapid, near-continuous cycling.
    cooldown = 0.12,
    interShotGap = 0.02,
    capacitorCost = 0.22,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    turretScale = 0.00045,
    mountSizeClass = Enums.Weapon.MountSizeClass.SM,
    combatRole = Enums.Weapon.CombatRole.PointDefense,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.LaserBolt),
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
        targetRange = range(35000),
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.XLLongChargeLaser,
    name = "XL Long-Charge Laser",
    category = Enums.Weapon.Category.Turret,
    range = range(60000), -- 60 km
    damage = 0,
    damagePerSecond = 240,
    cooldown = 2.8,
    interShotGap = 0,
    capacitorCost = 3.5,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    turretScale = 0.00125,
    mountSizeClass = Enums.Weapon.MountSizeClass.XL,
    combatRole = Enums.Weapon.CombatRole.CapitalHeavy,
    effect = BeamRegistry:get(Enums.Weapon.Beam.Laser),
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
        targetRange = range(60000),
    },
}

local function missileDefinition(id, name, mountSizeClass, capacitorCost, damage, cooldown)
    return {
        id = id,
        name = name,
        category = Enums.Weapon.Category.Turret,
        range = range(45000), -- 45 km
        damage = damage,
        cooldown = cooldown,
        interShotGap = 0.12,
        capacitorCost = capacitorCost,
        capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
        launcherFamilyId = Enums.Weapon.LauncherFamily.Missile,
        turretScale = 0.0009,
        mountSizeClass = mountSizeClass,
        combatRole = Enums.Weapon.CombatRole.Missile,
        effect = ProjectileRegistry:get(Enums.Weapon.Projectile.Plasma),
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
            targetRange = range(45000),
        },
    }
end

WeaponDefinition(missileDefinition(
    Enums.Weapon.Type.MissileRocket,
    "M Rocket Launcher",
    Enums.Weapon.MountSizeClass.M,
    1.4,
    42,
    1.8))

WeaponDefinition(missileDefinition(
    Enums.Weapon.Type.MissileTorpedo,
    "L Torpedo Launcher",
    Enums.Weapon.MountSizeClass.L,
    2.8,
    88,
    3.4))

WeaponDefinition {
    id = Enums.Weapon.Type.FlakCannon,
    name = "Flak Cannon",
    category = Enums.Weapon.Category.Turret,
    -- Anti-fighter screen: fast cycling + high per-shot damage so the
    -- fighter's small health pool evaporates on contact.
    range = range(28000), -- 28 km
    damage = 14,
    cooldown = 0.20,
    interShotGap = 0.03,
    capacitorCost = 0.30,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.0005,
    mountSizeClass = Enums.Weapon.MountSizeClass.SM,
    combatRole = Enums.Weapon.CombatRole.PointDefense,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.Flak),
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
        targetRange = range(28000),
    },
}

WeaponDefinition {
    id = Enums.Weapon.Type.Railgun,
    name = "Assault Railgun",
    category = Enums.Weapon.Category.Turret,
    -- Anti-medium/hull: heavy hypervelocity slug, moderate cycle.
    range = range(40000), -- 40 km
    damage = 55,
    cooldown = 1.6,
    interShotGap = 0.10,
    capacitorCost = 2.2,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.0007,
    mountSizeClass = Enums.Weapon.MountSizeClass.M,
    combatRole = Enums.Weapon.CombatRole.Line,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.RailSlug),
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
        targetRange = range(40000),
    },
}

-- The fire and capacity policies most turrets share: sequenced fire on small and medium hulls,
-- volleys on large ones.
local function standardPolicies()
    return {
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
            [Enums.Weapon.FireMode.Volley] = { id = Enums.Weapon.CapacityPolicy.Burst },
            [Enums.Weapon.FireMode.Sequence] = { id = Enums.Weapon.CapacityPolicy.Sustain },
        },
    }
end

---A turret from its own fields over the standard policies; `rangeM` in metres sets its range and
---its AI's reach, `spreadDeg`/`jitterDeg`/`traverseDeg`/`toleranceDeg` its accuracy and tracking.
local function turret(spec)
    local definition = standardPolicies()
    for k, v in pairs(spec) do definition[k] = v end
    definition.category = Enums.Weapon.Category.Turret
    definition.range = range(spec.rangeM)
    definition.accuracy = { spread = math.rad(spec.spreadDeg), trackingJitter = math.rad(spec.jitterDeg) }
    definition.tracking = { traverseRate = math.rad(spec.traverseDeg), aimTolerance = math.rad(spec.toleranceDeg) }
    definition.ai = { activeByDefault = false, targetRange = range(spec.rangeM) }
    definition.rangeM, definition.spreadDeg, definition.jitterDeg = nil, nil, nil
    definition.traverseDeg, definition.toleranceDeg = nil, nil
    return definition
end

-- An autocannon: cheap, fast-cycling kinetic shells; a little damage often, at short range.
WeaponDefinition(turret {
    id = Enums.Weapon.Type.Autocannon,
    name = "Autocannon",
    rangeM = 22000,
    damage = 6,
    cooldown = 0.09,
    interShotGap = 0.03,
    capacitorCost = 0.12,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.00045,
    mountSizeClass = Enums.Weapon.MountSizeClass.SM,
    combatRole = Enums.Weapon.CombatRole.PointDefense,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.CannonShell),
    spreadDeg = 0.8, jitterDeg = 0.2, traverseDeg = 230, toleranceDeg = 2.5,
})

-- An ion cannon: slow crackling orbs that strip shields (the hull takes little).
WeaponDefinition(turret {
    id = Enums.Weapon.Type.IonCannon,
    name = "Ion Cannon",
    rangeM = 28000,
    damage = 24,
    cooldown = 0.8,
    interShotGap = 0.15,
    capacitorCost = 0.9,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.0006,
    mountSizeClass = Enums.Weapon.MountSizeClass.M,
    combatRole = Enums.Weapon.CombatRole.Line,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.IonBolt),
    spreadDeg = 0.5, jitterDeg = 0.15, traverseDeg = 140, toleranceDeg = 2.0,
})

-- A particle beam: a sustained helical stream; heavy hull damage at long range.
WeaponDefinition(turret {
    id = Enums.Weapon.Type.ParticleBeam,
    name = "Particle Beam",
    rangeM = 40000,
    damage = 0,
    damagePerSecond = 60,
    cooldown = 1.6,
    interShotGap = 0,
    capacitorCost = 1.6,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    turretScale = 0.0008,
    mountSizeClass = Enums.Weapon.MountSizeClass.L,
    combatRole = Enums.Weapon.CombatRole.Heavy,
    effect = BeamRegistry:get(Enums.Weapon.Beam.Particle),
    spreadDeg = 0.1, jitterDeg = 0.04, traverseDeg = 90, toleranceDeg = 1.0,
})

-- An arc projector: lightning that jumps to a close target; short reach, fast cycling.
WeaponDefinition(turret {
    id = Enums.Weapon.Type.ArcProjector,
    name = "Arc Projector",
    rangeM = 9000,
    damage = 0,
    damagePerSecond = 70,
    cooldown = 0.5,
    interShotGap = 0,
    capacitorCost = 0.5,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Laser,
    turretScale = 0.0005,
    mountSizeClass = Enums.Weapon.MountSizeClass.SM,
    combatRole = Enums.Weapon.CombatRole.PointDefense,
    effect = BeamRegistry:get(Enums.Weapon.Beam.Arc),
    spreadDeg = 0.3, jitterDeg = 0.1, traverseDeg = 260, toleranceDeg = 3.0,
})

-- A swarm launcher: salvoes of small guided missiles.
WeaponDefinition(turret {
    id = Enums.Weapon.Type.SwarmLauncher,
    name = "Swarm Launcher",
    rangeM = 38000,
    damage = 14,
    cooldown = 2.4,
    interShotGap = 0.07,
    capacitorCost = 1.2,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    launcherFamilyId = Enums.Weapon.LauncherFamily.Missile,
    turretScale = 0.0007,
    mountSizeClass = Enums.Weapon.MountSizeClass.M,
    combatRole = Enums.Weapon.CombatRole.Missile,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.SwarmMissile),
    spreadDeg = 3.0, jitterDeg = 0.5, traverseDeg = 120, toleranceDeg = 8.0,
    firePolicy = { defaultMode = Enums.Weapon.FireMode.Volley },
    capacityPolicy = { [Enums.Weapon.FireMode.Volley] = { id = Enums.Weapon.CapacityPolicy.Burst } },
})

-- A disruptor: spinning rings of field, slow and heavy, good against shields.
WeaponDefinition(turret {
    id = Enums.Weapon.Type.Disruptor,
    name = "Disruptor",
    rangeM = 30000,
    damage = 40,
    cooldown = 1.4,
    interShotGap = 0.2,
    capacitorCost = 1.5,
    capacitorGroup = Enums.Weapon.CapacitorGroup.Plasma,
    turretScale = 0.00075,
    mountSizeClass = Enums.Weapon.MountSizeClass.L,
    combatRole = Enums.Weapon.CombatRole.Heavy,
    effect = ProjectileRegistry:get(Enums.Weapon.Projectile.DisruptorWave),
    spreadDeg = 0.4, jitterDeg = 0.12, traverseDeg = 100, toleranceDeg = 2.0,
})
