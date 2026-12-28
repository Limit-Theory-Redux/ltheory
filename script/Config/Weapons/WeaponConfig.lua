require("Shared.Definitions.WeaponDefs")
require("Shared.Definitions.WeaponDefs")

-- Target-priority tuning for weapon AI (X4-style threat scoring).
-- Keyed by weapon combatRole; values are per-contact-sizeClass multipliers.
-- Higher = more attractive; 0 = never engaged. Consumed by WeaponSystem:chooseBestTarget.
-- A missile in flight (`munition`) is point defence's first concern and no other role's.
Config.weapons.targetPriorityByRole = {
    [Enums.Weapon.CombatRole.PointDefense] = {
        munition = 6.0,
        small = 4.0,
        medium = 2.0,
        large = 0.5,
        capital = 0.25,
    },
    [Enums.Weapon.CombatRole.Line] = {
        munition = 0,
        small = 1.0,
        medium = 1.5,
        large = 2.0,
        capital = 2.5,
    },
    [Enums.Weapon.CombatRole.Heavy] = {
        munition = 0,
        small = 0.75,
        medium = 1.5,
        large = 2.0,
        capital = 2.5,
    },
    [Enums.Weapon.CombatRole.Missile] = {
        munition = 0,
        small = 1.0,
        medium = 1.5,
        large = 2.0,
        capital = 2.0,
    },
    [Enums.Weapon.CombatRole.CapitalHeavy] = {
        munition = 0,
        small = 0.5,
        medium = 1.0,
        large = 2.0,
        capital = 3.0,
    },
}

-- How well a target's size suits a weapon's role, times its priority in `WeaponSystem:chooseBestTarget`; `other` for
-- the sizes a role doesn't name, 1 for a role without a list.
Config.weapons.sizeMatchByRole = {
    [Enums.Weapon.CombatRole.PointDefense] = { munition = 2.5, small = 2.0, medium = 1.0, other = 0.35 },
    [Enums.Weapon.CombatRole.CapitalHeavy] = { capital = 2.2, large = 1.6, other = 0.5 },
    [Enums.Weapon.CombatRole.Line] = { capital = 1.8, large = 1.6, medium = 1.2, other = 0.8 },
    [Enums.Weapon.CombatRole.Heavy] = { capital = 1.8, large = 1.6, medium = 1.2, other = 0.8 },
}

-- The share of its damage a gun deals to a large target (`Enums.Target.SizeClass`: large, capital), by the role of the
-- mount that fires it; all of it for a role without one. Point defence fires light rounds, made for missiles and small
-- craft, that do little to a large ship's shield and hull. A fighter's guns of the same kinds are on line mounts.
Config.weapons.damageToLarge = {
    [Enums.Weapon.MountRole.PointDefense] = 0.25,
}

-- Under the weapon AI, a gun on a mount of this role takes on only what it could bring down alone within so many
-- seconds, from the hull and shield it has left; no limit for a role without one. Point defence does little damage a
-- shot: on a ship it can't hurt in the time a fight lasts it would miss the missiles and small craft it is there for.
-- 300 s: each style's point defence takes on a whole frigate (265 s at most) and no whole destroyer (over 1000 s).
Config.weapons.mostSecondsToKill = {
    [Enums.Weapon.MountRole.PointDefense] = 300,
}

-- A missile in flight as a contact (ProjectileSystem:munitionContact): its size class, its health and
-- the radius shots strike it within (metres, compressed to game units at use). A missile's guidance may
-- set its own `hitPoints` and `contactRadius`.
-- And its seeker: a missile steers for where its target will be when it gets there, but looks at least
-- `leastLeadS` seconds ahead (its guidance's `leastLeadTime` instead, if set). Above 0 it passes in front of
-- a small ship fast enough to cross its own size in that time; at 0 none dodges it.
Config.weapons.munition = {
    sizeClass = Enums.Target.SizeClass.Munition,
    hitPoints = 1,
    radius = 10,
    leastLeadS = 0,
}

-- Volumetric death explosions, by the dying hull's size class (DestructionSystem's final blast):
-- the fireball, its seconds, brightness and light reach (metres) of the largest hull of the class
-- (2.6 hull radii: 80 m, 180 m and 450 m radius bound small, medium and large; a capital ship is up
-- to 1 km). A smaller hull's fireball is its own 2.6 radii, as much shorter and dimmer as it is
-- smaller than the class's largest.
local function metres(m)
    return require("Config.Gen.UniverseScaleConfig"):toGameUnits(m, "starSystem")
end
Config.weapons.deathExplosion = {
    small   = { size = metres(210),  duration = 2.6, lightIntensity = 5.0,  lightRadius = metres(315) },
    medium  = { size = metres(470),  duration = 3.6, lightIntensity = 8.0,  lightRadius = metres(705) },
    large   = { size = metres(1170), duration = 5.5, lightIntensity = 12.0, lightRadius = metres(1755) },
    capital = { size = metres(2600), duration = 8.0, lightIntensity = 18.0, lightRadius = metres(3900) },
}
