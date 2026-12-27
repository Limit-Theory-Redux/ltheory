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

-- The share of its damage a gun deals to a large target (`Enums.Target.SizeClass`: large, capital), by the role of the
-- mount that fires it; all of it for a role without one. Point defence fires light rounds, made for missiles and small
-- craft, that do little to a large ship's shield and hull. A fighter's guns of the same kinds are on line mounts.
Config.weapons.damageToLarge = {
    [Enums.Weapon.MountRole.PointDefense] = 0.25,
}

-- A missile in flight as a contact (ProjectileSystem:munitionContact): its size class, its health and
-- the radius shots strike it within (metres, compressed to game units at use). A missile's guidance may
-- set its own `hitPoints` and `contactRadius`.
Config.weapons.munition = {
    sizeClass = Enums.Target.SizeClass.Munition,
    hitPoints = 1,
    radius = 10,
}

-- Volumetric death explosions, by the dying hull's size class (DestructionSystem's final blast):
-- the fireball, its seconds, brightness and light reach (metres) of the largest hull of the class
-- (3.5 hull radii: 80 m, 180 m and 450 m radius bound small, medium and large; a capital ship is up
-- to 1 km). A smaller hull's fireball is its own 3.5 radii, as much shorter and dimmer as it is
-- smaller than the class's largest.
local function metres(m)
    return require("Config.Gen.UniverseScaleConfig"):toGameUnits(m, "starSystem")
end
Config.weapons.deathExplosion = {
    small   = { size = metres(280),  duration = 2.6, lightIntensity = 5.0,  lightRadius = metres(420) },
    medium  = { size = metres(630),  duration = 3.6, lightIntensity = 8.0,  lightRadius = metres(945) },
    large   = { size = metres(1600), duration = 5.5, lightIntensity = 12.0, lightRadius = metres(2400) },
    capital = { size = metres(3500), duration = 8.0, lightIntensity = 18.0, lightRadius = metres(5250) },
}
