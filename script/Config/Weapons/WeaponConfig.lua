require("Shared.Definitions.WeaponDefs")
require("Shared.Definitions.WeaponDefs")

-- Target-priority tuning for weapon AI (X4-style threat scoring).
-- Keyed by weapon combatRole; values are per-contact-sizeClass multipliers.
-- Higher = more attractive. Consumed by WeaponSystem:chooseBestTarget.
Config.weapons.targetPriorityByRole = {
    [Enums.Weapon.CombatRole.PointDefense] = {
        small = 4.0,
        medium = 2.0,
        large = 0.5,
        capital = 0.25,
    },
    [Enums.Weapon.CombatRole.Line] = {
        small = 1.0,
        medium = 1.5,
        large = 2.0,
        capital = 2.5,
    },
    [Enums.Weapon.CombatRole.Heavy] = {
        small = 0.75,
        medium = 1.5,
        large = 2.0,
        capital = 2.5,
    },
    [Enums.Weapon.CombatRole.Missile] = {
        small = 1.0,
        medium = 1.5,
        large = 2.0,
        capital = 2.0,
    },
    [Enums.Weapon.CombatRole.CapitalHeavy] = {
        small = 0.5,
        medium = 1.0,
        large = 2.0,
        capital = 3.0,
    },
}

-- Volumetric death explosions, by the destroyed contact's size class: size and light reach in
-- metres. WeaponCombatSystem spawns one where a Targetable contact dies.
local function metres(m)
    return require("Config.Gen.UniverseScaleConfig"):toGameUnits(m, "starSystem")
end
Config.weapons.deathExplosion = {
    small   = { size = metres(3000),  duration = 1.6, lightIntensity = 5.0,  lightRadius = metres(3500) },
    medium  = { size = metres(5500),  duration = 2.0, lightIntensity = 8.0,  lightRadius = metres(5500) },
    large   = { size = metres(9500),  duration = 2.4, lightIntensity = 12.0, lightRadius = metres(8000) },
    capital = { size = metres(16000), duration = 3.0, lightIntensity = 18.0, lightRadius = metres(12000) },
}
