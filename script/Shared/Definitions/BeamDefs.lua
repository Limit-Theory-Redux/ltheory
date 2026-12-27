---Beam definitions: tick interval, sway and visual data for beam effects.
---Registers into BeamRegistry and binds the red laser profile, so it loads
---after LaserProfileDefs (pulled in by WeaponDefs).
-- Types --
local BeamDefinition = require("Shared.Types.BeamDefinition")
local LaserProfileRegistry = require("Shared.Registries.LaserProfileRegistry")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

-- Light reaches are authored in metres and compressed to game units once, here.
local function metres(m)
    return ScaleConfig:toGameUnits(m, "starSystem")
end

local redProfile = LaserProfileRegistry:get(Enums.Weapon.LaserProfile.Red)
assert(redProfile, "red laser profile must be registered before the base beam")

BeamDefinition {
    id = Enums.Weapon.Beam.Laser,
    name = "Laser Beam",
    tickInterval = 0.08,
    sway = {
        -- Angular offsets are applied in the beam's target-relative basis.
        amplitude = math.rad(0.08),
        frequency = 0.8,
        secondaryFrequency = 0.53,
        secondaryAmplitude = 0.45,
    },
    visual = redProfile.presentation,
    -- Beam impact flash at the surface point, tinted by the laser profile.
    impact = {
        hull = {
            color = Color(2.2, 0.4, 0.3, 1.0),
            intensity = 5.0,
            radius = metres(45), -- the hull round the hit, not the sky
            duration = 0.20,
        },
        shield = {
            color = Color(0.55, 1.4, 2.2, 1.0),
            intensity = 7.0,
            radius = metres(80),
            duration = 0.26,
        },
    },
}

-- A particle beam: a stream of charged particles wound in a helix, teal-white; it bites hulls.
BeamDefinition {
    id = Enums.Weapon.Beam.Particle,
    name = "Particle Beam",
    tickInterval = 0.1,
    duration = 0.9, -- seconds a shot streams
    sway = {
        amplitude = math.rad(0.05),
        frequency = 0.6,
        secondaryFrequency = 0.41,
        secondaryAmplitude = 0.4,
    },
    visual = {
        kind = Enums.Weapon.Visual.Beam,
        style = Enums.Weapon.BeamStyle.Particle,
        bodyColor = Color(0.35, 2.2, 1.7, 1.0),
        lightColor = Color(0.4, 2.6, 2.0, 1.0),
        beamWidth = metres(6), -- from a gun of `GunSize`'s reference
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.22,
        firingLight = {
            color = Color(0.2, 1.0, 0.8, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.07,
            muzzleOffset = 0.0,
            duration = 0.2,
            fadeOutDuration = 0.15,
        },
    },
    impact = {
        hull = { kind = "energy", color = Color(0.6, 2.4, 1.9, 1.0), intensity = 6.0, radius = metres(60), duration = 0.3 },
        shield = { kind = "shield", color = Color(0.55, 1.4, 2.2, 1.0), intensity = 7.0, radius = metres(90), duration = 0.3 },
    },
}

-- An arc projector: forked lightning jumping to a close target, electric violet-white; it
-- strips shields fast.
BeamDefinition {
    id = Enums.Weapon.Beam.Arc,
    name = "Arc",
    tickInterval = 0.06,
    duration = 0.35, -- seconds a strike lasts
    sway = {
        amplitude = math.rad(0.2),
        frequency = 2.0,
        secondaryFrequency = 1.3,
        secondaryAmplitude = 0.6,
    },
    visual = {
        kind = Enums.Weapon.Visual.Beam,
        style = Enums.Weapon.BeamStyle.Arc,
        bodyColor = Color(1.1, 0.9, 2.8, 1.0),
        lightColor = Color(1.2, 1.0, 3.0, 1.0),
        beamWidth = metres(15), -- from a gun of `GunSize`'s reference
        lightRadius = metres(60), -- the hulls it passes, not the system
        lightIntensity = 0.3,
        firingLight = {
            color = Color(0.5, 0.4, 1.0, 1.0),
            radius = metres(35), -- the muzzle and the hull round it
            intensity = 0.08,
            muzzleOffset = 0.0,
            duration = 0.15,
            fadeOutDuration = 0.1,
        },
    },
    impact = {
        hull = { kind = "ion", color = Color(1.2, 1.0, 3.0, 1.0), intensity = 8.0, radius = metres(60), duration = 0.25 },
        shield = { kind = "ion", color = Color(0.9, 1.2, 3.0, 1.0), intensity = 9.0, radius = metres(100), duration = 0.3 },
    },
}
