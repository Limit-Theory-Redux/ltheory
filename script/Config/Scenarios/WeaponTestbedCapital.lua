-- The Weapon Testbed's capital: hull, mount sockets, procedural weapons, capacitor banks and
-- loadout policy (an ArmedShipBuilder recipe).
local Weapon = Enums.Weapon
local MountSurfaceBand = Weapon.MountSurfaceBand
local MountZone = Weapon.MountZone
local MountRole = Weapon.MountRole
local MountSizeClass = Weapon.MountSizeClass
local ProceduralKey = Weapon.ProceduralKey

return {
    seed = 500,
    defaultWeapon = {
        generatedKey = ProceduralKey.BurstLaser,
    },
    ship = {
        shipType = Enums.ShipType.Capital,
        config = {
            generation = {
                id = Enums.ShipGeneration.LayeredCapital,
                mountDecks = {
                    sockets = {
                        {
                            pairId = Weapon.MountPairId.ForeOuter,
                            zone = MountZone.Fore,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.M,
                            mountRole = MountRole.Line,
                            z = 0.95,
                            xFactor = 0.78,
                        },
                        {
                            pairId = Weapon.MountPairId.ForeHeavy,
                            zone = MountZone.Fore,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.L,
                            mountRole = MountRole.Heavy,
                            z = 0.80,
                            xFactor = 0.40,
                        },
                        {
                            pairId = Weapon.MountPairId.ForeInner,
                            zone = MountZone.Fore,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = 0.68,
                            xFactor = 0.52,
                        },
                        {
                            pairId = Weapon.MountPairId.ForePdBottom,
                            zone = MountZone.Fore,
                            surfaceBand = MountSurfaceBand.Bottom,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = 0.68,
                            xFactor = 0.52,
                        },
                        {
                            pairId = Weapon.MountPairId.ForePdOuter,
                            zone = MountZone.Fore,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = 0.52,
                            xFactor = 0.28,
                        },
                        {
                            pairId = Weapon.MountPairId.MidPd,
                            zone = MountZone.Mid,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = 0.00,
                            xFactor = 0.78,
                        },
                        {
                            pairId = Weapon.MountPairId.MidPdBottom,
                            zone = MountZone.Mid,
                            surfaceBand = MountSurfaceBand.Bottom,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = 0.00,
                            xFactor = 0.78,
                        },
                        {
                            pairId = Weapon.MountPairId.Mid,
                            zone = MountZone.Mid,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.L,
                            mountRole = MountRole.Heavy,
                            z = -0.05,
                            xFactor = 0.52,
                        },
                        {
                            pairId = Weapon.MountPairId.MidOuter,
                            zone = MountZone.Mid,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.M,
                            mountRole = MountRole.Line,
                            z = 0.10,
                            xFactor = 0.88,
                        },
                        {
                            pairId = Weapon.MountPairId.FlakBattery,
                            zone = MountZone.Mid,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = 0.35,
                            xFactor = 0.60,
                        },
                        {
                            pairId = Weapon.MountPairId.RailgunBattery,
                            zone = MountZone.Fore,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.M,
                            mountRole = MountRole.Line,
                            z = 0.60,
                            xFactor = 0.62,
                        },
                        {
                            pairId = Weapon.MountPairId.AftInner,
                            zone = MountZone.Aft,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.L,
                            mountRole = MountRole.Missile,
                            z = -0.58,
                            xFactor = 0.52,
                        },
                        {
                            pairId = Weapon.MountPairId.MidHeavy,
                            zone = MountZone.Mid,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.M,
                            mountRole = MountRole.Missile,
                            z = -0.05,
                            xFactor = 0.88,
                        },
                        {
                            pairId = Weapon.MountPairId.AftPd,
                            zone = MountZone.Aft,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = -0.82,
                            xFactor = 0.78,
                        },
                        {
                            pairId = Weapon.MountPairId.AftPdBottom,
                            zone = MountZone.Aft,
                            surfaceBand = MountSurfaceBand.Bottom,
                            mountSizeClass = MountSizeClass.SM,
                            mountRole = MountRole.PointDefense,
                            z = -0.82,
                            xFactor = 0.78,
                        },
                        {
                            pairId = Weapon.MountPairId.AftOuter,
                            zone = MountZone.Aft,
                            surfaceBand = MountSurfaceBand.Top,
                            mountSizeClass = MountSizeClass.XL,
                            mountRole = MountRole.CapitalHeavy,
                            z = -1.05,
                            xFactor = 0.62,
                        },
                    },
                },
            },
            isKinematic = true,
        },
    },
    mountDiscovery = {
        options = {
            minNormalDot = 0.35,
            mirrorTolerance = 0.0001,
            requireStructuralSockets = true,
        },
    },
    proceduralWeapons = {
        {
            key = ProceduralKey.BurstLaser,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.ShortBurst,
                baseWeaponId = Weapon.Type.Laser,
                burstCount = 3,
                -- Hold the beam visibly instead of a 0.06-0.11s flash.
                duration = 0.30,
            },
        },
        {
            key = ProceduralKey.BurstLaserGreen,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.ShortBurst,
                baseWeaponId = Weapon.Type.LaserGreen,
                burstCount = 3,
                duration = 0.30,
            },
        },
        {
            key = ProceduralKey.BurstLaserBlue,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.ShortBurst,
                baseWeaponId = Weapon.Type.LaserBlue,
                burstCount = 3,
                duration = 0.30,
            },
        },
        {
            key = ProceduralKey.BurstLaserViolet,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.ShortBurst,
                baseWeaponId = Weapon.Type.LaserViolet,
                burstCount = 3,
                duration = 0.30,
            },
        },
        {
            key = ProceduralKey.FastPlasma,
            args = {
                family = Weapon.Family.Plasma,
                variant = Weapon.Variant.FastSmall,
                baseWeaponId = Weapon.Type.Plasma,
                mountSizeClass = MountSizeClass.L,
            },
        },
        {
            key = ProceduralKey.Missile,
            args = {
                family = Weapon.Family.Missile,
                variant = Weapon.Variant.Guided,
                baseWeaponId = Weapon.Type.Plasma,
            },
        },
        {
            key = ProceduralKey.RocketM,
            args = {
                family = Weapon.Family.Missile,
                variant = Weapon.Variant.Rocket,
                baseWeaponId = Weapon.Type.MissileRocket,
                mountSizeClass = MountSizeClass.M,
                launcherFamilyId = Weapon.LauncherFamily.Missile,
            },
        },
        {
            key = ProceduralKey.TorpedoL,
            args = {
                family = Weapon.Family.Missile,
                variant = Weapon.Variant.Torpedo,
                baseWeaponId = Weapon.Type.MissileTorpedo,
                mountSizeClass = MountSizeClass.L,
                launcherFamilyId = Weapon.LauncherFamily.Missile,
            },
        },
        {
            key = ProceduralKey.LongChargeXL,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.LongCharge,
                baseWeaponId = Weapon.Type.XLLongChargeLaser,
                mountSizeClass = MountSizeClass.XL,
                fireMode = Weapon.FireMode.Volley,
                -- Violet profile: the XL pair carries the fourth laser color.
                laserProfileId = Weapon.LaserProfile.Violet,
                duration = 1.10,
            },
        },
        {
            key = ProceduralKey.FastBolt,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.FastBolt,
                baseWeaponId = Weapon.Type.LaserBolt,
                burstCount = 3,
            },
        },
        {
            key = ProceduralKey.Flak,
            args = {
                family = Weapon.Family.Plasma,
                variant = Weapon.Variant.FastSmall,
                baseWeaponId = Weapon.Type.FlakCannon,
            },
        },
        {
            key = ProceduralKey.Railgun,
            args = {
                family = Weapon.Family.Plasma,
                variant = Weapon.Variant.FastSmall,
                baseWeaponId = Weapon.Type.Railgun,
                mountSizeClass = MountSizeClass.M,
            },
        },
    },
    tracking = {
        tier = 4,
    },
    trackingComponent = {},
    control = {
        active = true,
    },
    capacitors = {
        banks = {
            {
                id = "laser_small_medium",
                groupId = Weapon.CapacitorGroup.Laser,
                supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M },
                maxCharge = 30.0,
                chargeRate = 20.0,
            },
            {
                id = "laser_xl",
                groupId = Weapon.CapacitorGroup.Laser,
                supportedSizeClasses = { MountSizeClass.XL },
                maxCharge = 10.0,
                chargeRate = 2.5,
            },
            {
                id = "plasma_small_medium_large",
                groupId = Weapon.CapacitorGroup.Plasma,
                supportedSizeClasses = {
                    MountSizeClass.SM, MountSizeClass.M, MountSizeClass.L },
                maxCharge = 24.0,
                chargeRate = 6.0,
            },
        },
        policies = {
            [Weapon.FireMode.Volley] = { id = Weapon.CapacityPolicy.Burst },
            [Weapon.FireMode.Sequence] = { id = Weapon.CapacityPolicy.Sustain },
        },
    },
    targeting = {},
    loadoutPolicy = {
        mirrorPairs = true,
        allowAsymmetricOverrides = true,
        quotas = {
            [MountRole.PointDefense] = {
                minimumPairs = 4,
                generatedKey = ProceduralKey.FastBolt,
            },
        },
        rules = {
            -- Flak battery: dedicated anti-fighter screen (before generic PD).
            {
                when = {
                    mountRole = MountRole.PointDefense,
                    mountId = Weapon.MountId.FlakBatteryPort,
                },
                entry = { generatedKey = ProceduralKey.Flak },
            },
            {
                when = {
                    mountRole = MountRole.PointDefense,
                    mountId = Weapon.MountId.FlakBatteryStarboard,
                },
                entry = { generatedKey = ProceduralKey.Flak },
            },
            -- Railgun battery: Line-role medium-hull hunters.
            {
                when = {
                    mountRole = MountRole.Line,
                    mountId = Weapon.MountId.RailgunBatteryPort,
                },
                entry = { generatedKey = ProceduralKey.Railgun },
            },
            {
                when = {
                    mountRole = MountRole.Line,
                    mountId = Weapon.MountId.RailgunBatteryStarboard,
                },
                entry = { generatedKey = ProceduralKey.Railgun },
            },
            {
                when = { mountRole = MountRole.PointDefense },
                entry = { generatedKey = ProceduralKey.FastBolt },
            },
            {
                when = {
                    mountRole = MountRole.Missile,
                    mountSizeClass = MountSizeClass.M,
                },
                entry = { generatedKey = ProceduralKey.RocketM },
            },
            {
                when = {
                    mountRole = MountRole.Missile,
                    mountSizeClass = MountSizeClass.L,
                },
                entry = { generatedKey = ProceduralKey.TorpedoL },
            },
            {
                when = { mountRole = MountRole.CapitalHeavy },
                entry = { generatedKey = ProceduralKey.LongChargeXL },
            },
            {
                when = { mountRole = MountRole.Heavy },
                entry = { generatedKey = ProceduralKey.FastPlasma },
            },
            -- Line mounts: red burst lasers on the fore pair, one color
            -- variant per side on the outboard mid pair.
            {
                when = {
                    mountRole = MountRole.Line,
                    mountId = Weapon.MountId.ForeOuterPort,
                },
                entry = { generatedKey = ProceduralKey.BurstLaser },
            },
            {
                when = {
                    mountRole = MountRole.Line,
                    mountId = Weapon.MountId.ForeOuterStarboard,
                },
                entry = { generatedKey = ProceduralKey.BurstLaser },
            },
            {
                when = {
                    mountRole = MountRole.Line,
                    mountId = Weapon.MountId.MidOuterPort,
                },
                entry = { generatedKey = ProceduralKey.BurstLaserGreen },
            },
            {
                when = {
                    mountRole = MountRole.Line,
                    mountId = Weapon.MountId.MidOuterStarboard,
                },
                entry = { generatedKey = ProceduralKey.BurstLaserBlue },
            },
        },
    },
}
