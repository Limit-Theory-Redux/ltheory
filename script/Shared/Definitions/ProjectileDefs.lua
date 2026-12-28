---Projectile definitions: flight speeds (m/s) and light reaches (m) authored in
---real units and compressed to game units once, here, plus lifetime/scale and impact-effect presets keyed
---by damage delivery style (consumed when a shot lands). Registers into
---ProjectileRegistry (loaded via WeaponDefs).
-- Types --
local ProjectileDefinition = require("Shared.Types.ProjectileDefinition")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Speeds are authored in real m/s and compressed to engine game units once,
-- here (gameunit = meter scaled by globalScale downstream).
local function speed(metersPerSecond)
    return ScaleConfig:toGameUnits(metersPerSecond, "starSystem")
end

-- Lengths (a light's reach, an impact's size) are authored in metres, the same way.
local function metres(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

-- Impact effect presets, keyed by damage delivery style. Consumed by the
-- impact-effect system when a projectile or beam strikes a target.
--   hullImpact: visual on an unshielded hull surface
--   shieldImpact: visual on an active shield bubble (cooler, wider, shorter)
local function energyHullImpact(color)
    return {
        kind = "energy",
        color = color,
        intensity = 6.0,
        radius = metres(55),
        duration = 0.45,
    }
end

local function kineticHullImpact(color)
    return {
        kind = "kinetic",
        color = color,
        intensity = 8.0,
        radius = metres(40),
        duration = 0.28,
    }
end

local function shieldImpact()
    return {
        kind = "shield",
        -- Cyan-white arc: reads as energy dispersing over a barrier.
        color = Color(0.55, 1.4, 2.2, 1.0),
        intensity = 9.0,
        radius = metres(90),
        duration = 0.55,
    }
end

ProjectileDefinition {
    id = Enums.Weapon.Projectile.Plasma,
    name = "Plasma Bolt",
    speed = speed(20000.0), -- 20 km/s
    lifetime = 4.0,
    scale = metres(50),
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Plasma,
        bodyColor = Color(0.3, 0.8, 2.0, 1.0),
        lightColor = Color(0.3, 0.9, 3.0, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.20,
        dissipationDuration = 0.35,
        firingLight = {
            color = Color(0.02, 0.18, 1.0, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.06,
            muzzleOffset = 0.12,
            duration = 0.12,
            fadeOutDuration = 0.12,
        },
        grows = true,
        headSize = 0.022,
        tailWidth = 0.011,
        tailLength = 0.30,
        impact = {
            hull = energyHullImpact(Color(1.6, 0.9, 2.4, 1.0)),
            shield = shieldImpact(),
        },
    },
}

ProjectileDefinition {
    id = Enums.Weapon.Projectile.LaserBolt,
    name = "Laser Bolt",
    speed = speed(30000.0), -- 30 km/s
    lifetime = 3.0,
    scale = metres(27.5),
    archetype = "laser-bolt",
    shaderKey = "laserbolt",
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Bolt,
        bodyColor = Color(1.75, 0.16, 0.035, 1.0),
        lightColor = Color(2.0, 0.24, 0.05, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.16,
        dissipationDuration = 0.22,
        firingLight = {
            color = Color(1.0, 0.08, 0.015, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.05,
            muzzleOffset = 0.10,
            duration = 0.09,
            fadeOutDuration = 0.10,
        },
        headSize = 0.0275,
        tailWidth = 0.01125,
        tailLength = 0.085,
        impact = {
            hull = energyHullImpact(Color(2.2, 0.5, 0.12, 1.0)),
            shield = shieldImpact(),
        },
    },
}

ProjectileDefinition {
    id = Enums.Weapon.Projectile.Flak,
    name = "Flak Round",
    speed = speed(16000.0), -- 16 km/s: fast enough to catch fighters
    lifetime = 3.0,
    scale = metres(18),
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Tracer,
        bodyColor = Color(2.4, 1.6, 0.5, 1.0),
        lightColor = Color(3.0, 2.0, 0.7, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.14,
        dissipationDuration = 0.18,
        firingLight = {
            color = Color(1.0, 0.7, 0.25, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.05,
            muzzleOffset = 0.08,
            duration = 0.07,
            fadeOutDuration = 0.08,
        },
        headSize = 0.02,
        tailWidth = 0.009,
        tailLength = 0.06,
        impact = {
            hull = kineticHullImpact(Color(2.4, 1.6, 0.5, 1.0)),
            shield = shieldImpact(),
        },
    },
}

ProjectileDefinition {
    id = Enums.Weapon.Projectile.RailSlug,
    name = "Rail Slug",
    speed = speed(45000.0), -- 45 km/s hypervelocity slug
    lifetime = 3.0,
    scale = metres(40),
    archetype = "laser-bolt",
    shaderKey = "laserbolt",
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Slug,
        bodyColor = Color(1.6, 1.9, 2.4, 1.0),
        lightColor = Color(1.9, 2.2, 2.8, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.18,
        dissipationDuration = 0.15,
        firingLight = {
            color = Color(0.8, 0.9, 1.0, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.06,
            muzzleOffset = 0.10,
            duration = 0.08,
            fadeOutDuration = 0.09,
        },
        headSize = 0.035,
        tailWidth = 0.014,
        tailLength = 0.11,
        impact = {
            hull = kineticHullImpact(Color(1.8, 2.2, 2.9, 1.0)),
            shield = shieldImpact(),
        },
    },
}

-- An impact preset with its own look (`ImpactEffectEntity` kinds).
local function impactOf(kind, color, intensity, radiusM, duration)
    return { kind = kind, color = color, intensity = intensity, radius = metres(radiusM), duration = duration }
end

-- An autocannon's shell: a cheap kinetic round, amber tracer.
ProjectileDefinition {
    id = Enums.Weapon.Projectile.CannonShell,
    name = "Cannon Shell",
    speed = speed(12000.0), -- 12 km/s
    lifetime = 2.6,
    scale = metres(15),
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Tracer,
        bodyColor = Color(2.6, 1.3, 0.35, 1.0),
        lightColor = Color(2.6, 1.4, 0.4, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.08,
        dissipationDuration = 0.12,
        muzzleFlash = { color = Color(2.8, 1.5, 0.45, 1.0), length = 5, duration = 0.06 },
        firingLight = {
            color = Color(1.0, 0.6, 0.2, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.04,
            muzzleOffset = 0.0,
            duration = 0.05,
            fadeOutDuration = 0.06,
        },
        headSize = 0.016,
        tailWidth = 0.007,
        tailLength = 0.05,
        impact = {
            hull = impactOf("kinetic", Color(2.6, 1.5, 0.5, 1.0), 6.0, 30, 0.25),
            shield = shieldImpact(),
        },
    },
}

-- An ion bolt: a crackling orb that tears shields down and barely scratches a hull.
ProjectileDefinition {
    id = Enums.Weapon.Projectile.IonBolt,
    name = "Ion Bolt",
    speed = speed(14000.0), -- 14 km/s
    lifetime = 3.2,
    scale = metres(40),
    shieldMultiplier = 3.0,
    hullMultiplier = 0.35,
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Ion,
        bodyColor = Color(0.55, 1.2, 2.8, 1.0),
        lightColor = Color(0.5, 1.1, 2.6, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.08,
        dissipationDuration = 0.3,
        muzzleFlash = { color = Color(0.7, 1.4, 3.0, 1.0), length = 3, duration = 0.12 },
        firingLight = {
            color = Color(0.3, 0.6, 1.0, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.06,
            muzzleOffset = 0.0,
            duration = 0.12,
            fadeOutDuration = 0.12,
        },
        grows = true,
        headSize = 0.020,
        tailWidth = 0.011,
        tailLength = 0.2,
        impact = {
            hull = impactOf("ion", Color(0.6, 1.3, 2.8, 1.0), 7.0, 60, 0.55),
            shield = impactOf("ion", Color(0.7, 1.5, 3.0, 1.0), 10.0, 110, 0.7),
        },
    },
}

-- A swarm missile: small, agile and guided, fired in salvoes; a thin smoke trail.
ProjectileDefinition {
    id = Enums.Weapon.Projectile.SwarmMissile,
    name = "Swarm Missile",
    speed = speed(6000.0), -- 6 km/s off the rail
    lifetime = 6.0,
    scale = metres(25),
    archetype = "missile",
    shaderKey = "missile",
    guidance = {
        kind = "missile",
        thrust = 2.6,
        maximumAcceleration = 2.6,
        maximumTurnRate = math.rad(90),
        maximumSpeed = speed(16000.0),
        fuelLifetime = 6.0,
        proximityRadius = 0.008,
    },
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Missile,
        bodyColor = Color(2.6, 1.6, 0.6, 1.0),
        smokeColor = Color(1.6, 0.8, 0.3, 1.0),
        lightColor = Color(2.4, 1.3, 0.5, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.12,
        dissipationDuration = 0.15,
        muzzleFlash = { color = Color(2.0, 1.4, 0.8, 1.0), length = 3, duration = 0.1 },
        firingLight = {
            color = Color(1.0, 0.7, 0.3, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.05,
            muzzleOffset = 0.0,
            duration = 0.1,
            fadeOutDuration = 0.1,
        },
        headSize = 0.009,
        tailWidth = 0.004,
        tailLength = 0.1,
        impact = {
            hull = impactOf("blast", Color(2.8, 1.5, 0.5, 1.0), 9.0, 70, 0.6),
            shield = shieldImpact(),
        },
    },
}

-- A disruptor's wave: a spinning ring of field that unsettles shields and hulls alike.
ProjectileDefinition {
    id = Enums.Weapon.Projectile.DisruptorWave,
    name = "Disruptor Wave",
    speed = speed(11000.0), -- 11 km/s
    lifetime = 3.4,
    scale = metres(60),
    shieldMultiplier = 1.4,
    visual = {
        kind = Enums.Weapon.Visual.Pulse,
        style = Enums.Weapon.ProjectileStyle.Wave,
        bodyColor = Color(1.9, 0.45, 2.6, 1.0),
        lightColor = Color(1.6, 0.4, 2.4, 1.0),
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.25,
        dissipationDuration = 0.35,
        muzzleFlash = { color = Color(2.0, 0.6, 2.8, 1.0), length = 2.5, duration = 0.14 },
        firingLight = {
            color = Color(0.7, 0.2, 1.0, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.07,
            muzzleOffset = 0.0,
            duration = 0.14,
            fadeOutDuration = 0.14,
        },
        grows = true,
        headSize = 0.027,
        tailWidth = 0.017,
        tailLength = 0.25,
        impact = {
            hull = impactOf("energy", Color(2.0, 0.6, 2.8, 1.0), 8.0, 90, 0.6),
            shield = impactOf("shield", Color(1.6, 0.7, 2.8, 1.0), 10.0, 110, 0.6),
        },
    },
}
