---The armaments of the armed ship kinds (`ShipKindDefs` `armament`): each makes an
---`ArmedShipBuilder` recipe for a hull seed and the hull's config: the hull's generation, where its
---mounts go, the weapons on them and the capacitor banks they fire from. A kind's doctrine in battle
---follows from its hull's size class and its weapons' roles (`CombatTacticsSystem`).

local Weapon = Enums.Weapon
local MountSizeClass, MountRole, MountZone = Weapon.MountSizeClass, Weapon.MountRole, Weapon.MountZone
local ProceduralKey = Weapon.ProceduralKey

local BURST_LASER = {
    key = ProceduralKey.BurstLaser,
    args = {
        family = Weapon.Family.Laser, variant = Weapon.Variant.ShortBurst, baseWeaponId = Weapon.Type.Laser,
        burstCount = 3, duration = 0.3,
    },
}
local FAST_PLASMA = {
    key = ProceduralKey.FastPlasma,
    args = {
        family = Weapon.Family.Plasma, variant = Weapon.Variant.FastSmall, baseWeaponId = Weapon.Type.Plasma,
        mountSizeClass = MountSizeClass.L,
    },
}
local ROCKET_M = {
    key = ProceduralKey.RocketM,
    args = {
        family = Weapon.Family.Missile, variant = Weapon.Variant.Rocket, baseWeaponId = Weapon.Type.MissileRocket,
        mountSizeClass = MountSizeClass.M, launcherFamilyId = Weapon.LauncherFamily.Missile,
    },
}
local FAST_BOLT = {
    key = ProceduralKey.FastBolt,
    args = {
        family = Weapon.Family.Laser, variant = Weapon.Variant.FastBolt, baseWeaponId = Weapon.Type.LaserBolt,
        burstCount = 3,
    },
}

---@type table<string, fun(seed: integer, config: table): table>
local ArmamentRecipes = {}

---Medium burst lasers and the laser bank they fire from: on the hardpoints of a styled hull
---(`HullStyleDefs`: its sockets name the mounts), else a mirrored pair found on the top of the fore hull.
function ArmamentRecipes.Fighter(seed, config)
    local mount = function(side)
        return {
            mountId = "fore_" .. side, pairId = Weapon.MountPairId.ForeOuter, zone = MountZone.Fore,
            side = side, surfaceBand = Weapon.MountSurfaceBand.Top, mountSizeClass = MountSizeClass.M,
            mountRole = MountRole.Line,
        }
    end
    local styled = config.generation ~= nil
    return {
        seed = seed,
        ship = { shipType = Enums.ShipType.Fighter, config = config },
        mountDiscovery = styled and {
            -- A generated hull's float vertices and bent faces: a little slack for its sockets.
            options = { minNormalDot = 0.2, requireStructuralSockets = true, mirrorTolerance = 0.003, socketTolerance = 0.003 },
        } or {
            specifications = { mount(Weapon.MountSide.Port), mount(Weapon.MountSide.Starboard) },
            options = { minNormalDot = 0.2 },
        },
        proceduralWeapons = { BURST_LASER },
        loadout = not styled and {
            { mountId = "fore_" .. Weapon.MountSide.Port, generatedKey = ProceduralKey.BurstLaser },
            { mountId = "fore_" .. Weapon.MountSide.Starboard, generatedKey = ProceduralKey.BurstLaser },
        } or nil,
        loadoutPolicy = styled and {
            mirrorPairs = true,
            rules = { { when = { mountRole = MountRole.Line }, entry = { generatedKey = ProceduralKey.BurstLaser } } },
        } or nil,
        defaultWeapon = { generatedKey = ProceduralKey.BurstLaser },
        requireLoadoutForAllMounts = false,
        -- The energy its lasers fire from: without a bank, no shot is ever paid for.
        capacitors = {
            banks = {
                {
                    id = "laser", groupId = Weapon.CapacitorGroup.Laser,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M },
                    maxCharge = 30.0, chargeRate = 20.0,
                },
            },
        },
    }
end

---A pair of medium rocket launchers and the plasma bank they fire from: on the hardpoints of a styled
---hull, else a mirrored pair found on the top of the fore hull.
function ArmamentRecipes.Bomber(seed, config)
    local styled = config.generation ~= nil
    local mount = function(side)
        return {
            mountId = "fore_" .. side, pairId = Weapon.MountPairId.ForeOuter, zone = MountZone.Fore,
            side = side, surfaceBand = Weapon.MountSurfaceBand.Top, mountSizeClass = MountSizeClass.M,
            mountRole = MountRole.Missile,
        }
    end
    return {
        seed = seed,
        ship = { shipType = Enums.ShipType.Fighter, config = config },
        mountDiscovery = styled and {
            options = { minNormalDot = 0.2, requireStructuralSockets = true, mirrorTolerance = 0.003, socketTolerance = 0.003 },
        } or {
            specifications = { mount(Weapon.MountSide.Port), mount(Weapon.MountSide.Starboard) },
            options = { minNormalDot = 0.2 },
        },
        proceduralWeapons = { ROCKET_M },
        loadoutPolicy = {
            mirrorPairs = true,
            rules = { { when = { mountRole = MountRole.Missile }, entry = { generatedKey = ProceduralKey.RocketM } } },
        },
        defaultWeapon = { generatedKey = ProceduralKey.RocketM },
        requireLoadoutForAllMounts = false,
        capacitors = {
            banks = {
                {
                    id = "plasma", groupId = Weapon.CapacitorGroup.Plasma,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M, MountSizeClass.L },
                    maxCharge = 24.0, chargeRate = 6.0,
                },
            },
        },
    }
end

---A warship with three mount pairs on its top deck: burst lasers fore, plasma cannons amidships,
---point-defence bolts between them; a laser bank and a plasma bank. Its hull is its style's (whose
---sockets must give those pairs) or a layered capital hull.
function ArmamentRecipes.Frigate(seed, config)
    local generationConfig = {}
    for key, value in pairs(config) do generationConfig[key] = value end
    -- A style's hull keeps its own generation (with its mount decks); else the layered capital hull.
    generationConfig.generation = config.generation or {
        id = Enums.ShipGeneration.LayeredCapital,
        mountDecks = {
            sockets = {
                { pairId = Weapon.MountPairId.ForeOuter, zone = MountZone.Fore, surfaceBand = Weapon.MountSurfaceBand.Top,
                    mountSizeClass = MountSizeClass.M, mountRole = MountRole.Line, z = 0.95, xFactor = 0.78 },
                { pairId = Weapon.MountPairId.MidPd, zone = MountZone.Mid, surfaceBand = Weapon.MountSurfaceBand.Top,
                    mountSizeClass = MountSizeClass.SM, mountRole = MountRole.PointDefense, z = 0.00, xFactor = 0.78 },
                { pairId = Weapon.MountPairId.Mid, zone = MountZone.Mid, surfaceBand = Weapon.MountSurfaceBand.Top,
                    mountSizeClass = MountSizeClass.L, mountRole = MountRole.Heavy, z = -0.05, xFactor = 0.52 },
            },
        },
    }
    return {
        seed = seed,
        ship = { shipType = Enums.ShipType.Capital, config = generationConfig },
        mountDiscovery = {
            options = { minNormalDot = 0.35, mirrorTolerance = config.generation and 0.003 or 0.0001,
                socketTolerance = config.generation and 0.003 or nil, requireStructuralSockets = true },
        },
        mountPlacement = { clearanceMultiplier = 0.04, minimumClearanceFraction = 0.02 },
        proceduralWeapons = { BURST_LASER, FAST_PLASMA, FAST_BOLT },
        loadoutPolicy = {
            mirrorPairs = true,
            rules = {
                { when = { mountRole = MountRole.PointDefense }, entry = { generatedKey = ProceduralKey.FastBolt } },
                { when = { mountRole = MountRole.Heavy }, entry = { generatedKey = ProceduralKey.FastPlasma } },
                { when = { mountRole = MountRole.Line }, entry = { generatedKey = ProceduralKey.BurstLaser } },
            },
        },
        defaultWeapon = { generatedKey = ProceduralKey.BurstLaser },
        requireLoadoutForAllMounts = false,
        tracking = { tier = 3 },
        control = { active = true },
        capacitors = {
            banks = {
                {
                    id = "laser", groupId = Weapon.CapacitorGroup.Laser,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M },
                    maxCharge = 30.0, chargeRate = 20.0,
                },
                {
                    id = "plasma", groupId = Weapon.CapacitorGroup.Plasma,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M, MountSizeClass.L },
                    maxCharge = 24.0, chargeRate = 6.0,
                },
            },
            policies = {
                [Weapon.FireMode.Volley] = { id = Weapon.CapacityPolicy.Burst },
                [Weapon.FireMode.Sequence] = { id = Weapon.CapacityPolicy.Sustain },
            },
        },
    }
end

return ArmamentRecipes
