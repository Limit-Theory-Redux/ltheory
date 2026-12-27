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
local RAILGUN_M = {
    key = ProceduralKey.Railgun,
    args = {
        family = Weapon.Family.Plasma, variant = Weapon.Variant.FastSmall, baseWeaponId = Weapon.Type.Railgun,
        mountSizeClass = MountSizeClass.M,
    },
}
local FAST_BOLT = {
    key = ProceduralKey.FastBolt,
    args = {
        family = Weapon.Family.Laser, variant = Weapon.Variant.FastBolt, baseWeaponId = Weapon.Type.LaserBolt,
        burstCount = 3,
    },
}

-- A torpedo launcher (large mounts).
local TORPEDO_L = {
    key = ProceduralKey.TorpedoL,
    args = {
        family = Weapon.Family.Missile, variant = Weapon.Variant.Torpedo, baseWeaponId = Weapon.Type.MissileTorpedo,
        mountSizeClass = MountSizeClass.L, launcherFamilyId = Weapon.LauncherFamily.Missile,
    },
}
-- Registry weapons, fitted as they are.
local AUTOCANNON = { weaponId = Weapon.Type.Autocannon }
local ION_CANNON = { weaponId = Weapon.Type.IonCannon }
local PARTICLE_BEAM = { weaponId = Weapon.Type.ParticleBeam }
local ARC_PROJECTOR = { weaponId = Weapon.Type.ArcProjector }
local SWARM = { weaponId = Weapon.Type.SwarmLauncher }
local DISRUPTOR = { weaponId = Weapon.Type.Disruptor }
local FLAK = { weaponId = Weapon.Type.FlakCannon }

---@type table<string, fun(seed: integer, config: table): table>
local ArmamentRecipes = {}

-- Each hull style's weapons (`HullStyleDefs`; a hull without a style takes `Industrial`'s), so a
-- civilization fights with its own: a fighter's guns rolled per design from `fighter` (shares sum to
-- 1), a bomber's launchers, a drone's small guns, a frigate's point defence, heavy and line mounts.
local DOCTRINES = {
    -- Working weapons: lasers, kinetic slugs and shells, rockets.
    Industrial = {
        fighter = { { weapon = BURST_LASER, share = 0.35 }, { weapon = RAILGUN_M, share = 0.25 },
            { weapon = AUTOCANNON, share = 0.25 }, { weapon = FAST_BOLT, share = 0.15 } },
        bomber = ROCKET_M,
        drone = AUTOCANNON,
        frigate = { pointDefense = AUTOCANNON, heavy = FAST_PLASMA, line = BURST_LASER },
    },
    -- An old empire's energy weapons: lasers, bolts, ion cannon, particle beams and torpedoes.
    Ancient = {
        fighter = { { weapon = BURST_LASER, share = 0.4 }, { weapon = FAST_BOLT, share = 0.3 },
            { weapon = ION_CANNON, share = 0.3 } },
        bomber = SWARM,
        drone = FAST_BOLT,
        frigate = { pointDefense = FAST_BOLT, heavy = PARTICLE_BEAM, line = BURST_LASER },
    },
    -- Grown ships: ion orbs, lightning and disruptor waves.
    Alien = {
        fighter = { { weapon = ION_CANNON, share = 0.4 }, { weapon = ARC_PROJECTOR, share = 0.3 },
            { weapon = FAST_BOLT, share = 0.3 } },
        bomber = SWARM,
        drone = ARC_PROJECTOR,
        frigate = { pointDefense = ARC_PROJECTOR, heavy = DISRUPTOR, line = ION_CANNON },
    },
    -- Raiders: whatever hits hardest, kinetic first.
    Crystalline = {
        fighter = { { weapon = FAST_BOLT, share = 0.3 }, { weapon = RAILGUN_M, share = 0.3 },
            { weapon = AUTOCANNON, share = 0.2 }, { weapon = ION_CANNON, share = 0.2 } },
        bomber = ROCKET_M,
        drone = FLAK,
        frigate = { pointDefense = FLAK, heavy = TORPEDO_L, line = RAILGUN_M },
    },
}

---Arms every style's fighters with one weapon from now on (a registry weapon's `Enums.Weapon.Type`), to
---show or measure it on its own; nil gives the styles their own guns back.
---@param weaponId integer|nil
function ArmamentRecipes.armFightersWith(weaponId)
    for _, doctrine in pairs(DOCTRINES) do
        doctrine.ownFighter = doctrine.ownFighter or doctrine.fighter
        doctrine.fighter = weaponId and { { weapon = { weaponId = weaponId }, share = 1 } } or doctrine.ownFighter
    end
end

---Fits every style's frigates' heavy mounts with one weapon from now on (as `armFightersWith`).
---@param weaponId integer|nil
function ArmamentRecipes.armHeaviesWith(weaponId)
    for _, doctrine in pairs(DOCTRINES) do
        doctrine.ownHeavy = doctrine.ownHeavy or doctrine.frigate.heavy
        doctrine.frigate.heavy = weaponId and { weaponId = weaponId } or doctrine.ownHeavy
    end
end

---The doctrine of a hull's config: its style's, else the industrial one.
---@param config table
local function doctrineOf(config)
    local style = config.generation and config.generation.style
    return DOCTRINES[style] or DOCTRINES.Industrial
end

---A loadout entry for a weapon option: a procedural one's key, else a registry weapon's id.
local function entryOf(option)
    if option.key then return { generatedKey = option.key } end
    return { weaponId = option.weaponId }
end

---The procedural recipes among weapon options (each once), for `proceduralWeapons`.
local function proceduralOf(options)
    local list, seen = {}, {}
    for _, option in ipairs(options) do
        if option.key and not seen[option.key] then
            seen[option.key] = true
            list[#list + 1] = option
        end
    end
    return list
end

---How mount discovery takes the sockets of a hull a generator built (`HullGenerators`). Its pairs mirror about the
---hull's own plane, x = 0: a part on one side alone moves its box's middle off it. Its sockets carry their sides and
---zones, so they are not judged again by its box, which wide wings stretch. Its vertices are floats and its faces
---bent, so they get a little slack.
---@param minNormalDot number
---@return table
local function builtHull(minNormalDot)
    return { mirrorX = 0, enforceZoneSide = false, minNormalDot = minNormalDot, requireStructuralSockets = true,
        mirrorTolerance = 0.003, socketTolerance = 0.003 }
end

---Medium guns (by its style's doctrine, rolled from the design's seed: every ship of a design gets the
---same) and the banks they fire from: on the hardpoints of a styled hull (`HullStyleDefs`: its sockets
---name the mounts), else a mirrored pair found on the top of the fore hull.
---@param seed integer The design's
---@param config table
function ArmamentRecipes.Fighter(seed, config)
    local roll = RNG.Create(seed + 0x6a7e):getUniform()
    local guns = doctrineOf(config).fighter
    local gun = guns[1].weapon
    for _, option in ipairs(guns) do
        if roll < option.share then gun = option.weapon break end
        roll = roll - option.share
    end
    local entry = entryOf(gun)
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
            options = builtHull(0.2),
        } or {
            specifications = { mount(Weapon.MountSide.Port), mount(Weapon.MountSide.Starboard) },
            options = { minNormalDot = 0.2 },
        },
        proceduralWeapons = proceduralOf({ gun }),
        loadout = not styled and {
            { mountId = "fore_" .. Weapon.MountSide.Port, generatedKey = entry.generatedKey, weaponId = entry.weaponId },
            { mountId = "fore_" .. Weapon.MountSide.Starboard, generatedKey = entry.generatedKey, weaponId = entry.weaponId },
        } or nil,
        loadoutPolicy = styled and {
            mirrorPairs = true,
            rules = { { when = { mountRole = MountRole.Line }, entry = entry } },
        } or nil,
        defaultWeapon = entry,
        requireLoadoutForAllMounts = false,
        -- The energy its guns fire from (lasers from the laser bank, a railgun from the plasma bank):
        -- without a bank, no shot is ever paid for.
        capacitors = {
            banks = {
                {
                    id = "laser", groupId = Weapon.CapacitorGroup.Laser,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M },
                    maxCharge = 30.0, chargeRate = 20.0,
                },
                {
                    id = "plasma", groupId = Weapon.CapacitorGroup.Plasma,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M },
                    maxCharge = 60.0, chargeRate = 30.0,
                },
            },
        },
    }
end

---A pair of medium launchers (rockets or swarm missiles, by its style's doctrine) and the plasma bank they fire from: on the hardpoints of a styled
---hull, else a mirrored pair found on the top of the fore hull.
function ArmamentRecipes.Bomber(seed, config)
    local styled = config.generation ~= nil
    local launcher = doctrineOf(config).bomber
    local entry = entryOf(launcher)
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
            options = builtHull(0.2),
        } or {
            specifications = { mount(Weapon.MountSide.Port), mount(Weapon.MountSide.Starboard) },
            options = { minNormalDot = 0.2 },
        },
        proceduralWeapons = proceduralOf({ launcher }),
        loadoutPolicy = {
            mirrorPairs = true,
            rules = { { when = { mountRole = MountRole.Missile }, entry = entry } },
        },
        defaultWeapon = entry,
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
    local decks = doctrineOf(config).frigate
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
            options = config.generation and builtHull(0.35)
                or { minNormalDot = 0.35, mirrorTolerance = 0.0001, requireStructuralSockets = true },
        },
        proceduralWeapons = proceduralOf({ decks.pointDefense, decks.heavy, decks.line }),
        loadoutPolicy = {
            mirrorPairs = true,
            rules = {
                { when = { mountRole = MountRole.PointDefense }, entry = entryOf(decks.pointDefense) },
                { when = { mountRole = MountRole.Heavy }, entry = entryOf(decks.heavy) },
                { when = { mountRole = MountRole.Line }, entry = entryOf(decks.line) },
            },
        },
        defaultWeapon = entryOf(decks.line),
        requireLoadoutForAllMounts = false,
        tracking = { tier = 3 },
        control = { active = true },
        capacitors = {
            banks = {
                {
                    id = "laser", groupId = Weapon.CapacitorGroup.Laser,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M, MountSizeClass.L },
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

-- A capital ship's turrets, as many times larger than a frigate's of their class as it is larger than one (of
-- `CAPITAL_TURRET_M` metres radius); and how much more it fires from its banks, for each metre of its radius, or
-- for its guns where that is more: a pair's share of a frigate's banks by its role, the heavier the more (a frigate has
-- a pair of each).
local CAPITAL_TURRET_M, CAPITAL_BANKS_PER_M = 90, 1 / 300
local BANKS_OF_PAIR = { [MountRole.Heavy] = 1 / 2, [MountRole.Line] = 1 / 3, [MountRole.PointDefense] = 1 / 6 }

---A corvette, or a warship larger than a frigate: a frigate's weapons, each on several mount pairs, in turrets its own
---size on the places its hull has for them (`ShipShape.guns`), with banks to fire them all from. A place its hull's
---shape takes the view of stays empty.
function ArmamentRecipes.Capital(seed, config)
    local recipe = ArmamentRecipes.Frigate(seed, config)
    local radiusM = (config.scale or 0) / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem")
    recipe.turretScale = math.max(1, radiusM / CAPITAL_TURRET_M)
    if config.generation then
        local options = recipe.mountDiscovery.options
        options.skipUnfit = true
        -- Its pads are far smaller against its hull than a frigate's.
        options.minimumFootprintRadius, options.minimumForwardClearance = 0.006, 0.012
    end
    local forGuns, params = 0, config.generation and config.generation.params
    for _, pair in ipairs(params and params.hardpoints or {}) do
        forGuns = forGuns + (BANKS_OF_PAIR[pair.mountRole] or 0)
    end
    local deeper = math.max(1, radiusM * CAPITAL_BANKS_PER_M, forGuns)
    for _, bank in ipairs(recipe.capacitors.banks) do
        bank.maxCharge, bank.chargeRate = bank.maxCharge * deeper, bank.chargeRate * deeper
    end
    return recipe
end

-- A station's turrets, as many times larger than a ship's of their class as a station of
-- `STATION_TURRET_M` metres radius per time (within those bounds): a ship's few metres of turret are
-- lost on a hull kilometres across.
local STATION_TURRET_M, STATION_TURRET_MIN, STATION_TURRET_MAX = 150, 4, 25
-- The least hardpoint pad and clear way ahead of it discovery takes, in hull radii (its
-- `minimumFootprintRadius` and `minimumForwardClearance` defaults).
local STATION_FOOTPRINT, STATION_CLEARANCE = 0.025, 0.05

---A station's defences, its style's warship weapons (`DOCTRINES` `frigate`) on its hull's hardpoints
---(`StationHull`): line guns on the hub deck's rim, point defence above and below them, heavy
---mounts on its end decks; the turrets scaled up with the station, and deep banks to fire from.
---@param seed integer The station's
---@param config table Its hull's (`scale` its radius in game units, `generation` its style's); `turretRadius`
---(game units), when given, the radius of the station its turrets and their least pads are sized for, in
---place of its hull's
function ArmamentRecipes.Station(seed, config)
    local decks = doctrineOf(config).frigate
    local radiusM = (config.turretRadius or config.scale or 0)
        / require("Config.Gen.UniverseScaleConfig"):toGameUnits(1, "starSystem")
    local share = config.turretRadius and config.scale and config.scale > 0 and config.turretRadius / config.scale
    return {
        seed = seed,
        mountDiscovery = {
            -- Its hardpoints stand where its hull put them: its mirror is its spire, and a ship's zones
            -- and sides (fore, aft, port, starboard of a hull's middle) say nothing of a station.
            -- A pair the hull walls in is none (`HullRays.walledIn`): seeing less than a third of its
            -- view out 0.4 of its hull's radius, or its hull within 0.1 straight off it, from 0.04
            -- off its deck at the least.
            options = { mirrorX = 0, enforceZoneSide = false, minNormalDot = 0.35, requireStructuralSockets = true,
                skipUnfit = true, mirrorTolerance = 0.003, socketTolerance = 0.003,
                minimumFootprintRadius = share and STATION_FOOTPRINT * share,
                minimumForwardClearance = share and STATION_CLEARANCE * share,
                walledIn = { reach = 0.4, least = 1 / 3, over = 0.1, lift = 0.04 } },
        },
        turretScale = math.max(STATION_TURRET_MIN, math.min(STATION_TURRET_MAX, radiusM / STATION_TURRET_M)),
        proceduralWeapons = proceduralOf({ decks.pointDefense, decks.heavy, decks.line }),
        loadoutPolicy = {
            mirrorPairs = true,
            rules = {
                { when = { mountRole = MountRole.PointDefense }, entry = entryOf(decks.pointDefense) },
                { when = { mountRole = MountRole.Heavy }, entry = entryOf(decks.heavy) },
                { when = { mountRole = MountRole.Line }, entry = entryOf(decks.line) },
            },
        },
        defaultWeapon = entryOf(decks.line),
        requireLoadoutForAllMounts = false,
        tracking = { tier = 3 },
        control = { active = true },
        capacitors = {
            banks = {
                {
                    id = "laser", groupId = Weapon.CapacitorGroup.Laser,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M, MountSizeClass.L },
                    maxCharge = 90.0, chargeRate = 45.0,
                },
                {
                    id = "plasma", groupId = Weapon.CapacitorGroup.Plasma,
                    supportedSizeClasses = { MountSizeClass.SM, MountSizeClass.M, MountSizeClass.L },
                    maxCharge = 72.0, chargeRate = 18.0,
                },
            },
            policies = {
                [Weapon.FireMode.Volley] = { id = Weapon.CapacityPolicy.Burst },
                [Weapon.FireMode.Sequence] = { id = Weapon.CapacityPolicy.Sustain },
            },
        },
    }
end

---A drone's pair of small guns (its style's doctrine) on its shoulder sockets (`DroneHull`), and the
---banks they fire from: small ones, so a drone fights in bursts.
function ArmamentRecipes.Drone(seed, config)
    local gun = doctrineOf(config).drone
    local entry = entryOf(gun)
    return {
        seed = seed,
        ship = { shipType = Enums.ShipType.Fighter, config = config },
        mountDiscovery = {
            options = builtHull(0.2),
        },
        proceduralWeapons = proceduralOf({ gun }),
        loadoutPolicy = {
            mirrorPairs = true,
            rules = { { when = { mountRole = MountRole.Line }, entry = entry } },
        },
        defaultWeapon = entry,
        requireLoadoutForAllMounts = false,
        capacitors = {
            banks = {
                {
                    id = "laser", groupId = Weapon.CapacitorGroup.Laser,
                    supportedSizeClasses = { MountSizeClass.SM },
                    maxCharge = 12.0, chargeRate = 8.0,
                },
                {
                    id = "plasma", groupId = Weapon.CapacitorGroup.Plasma,
                    supportedSizeClasses = { MountSizeClass.SM },
                    maxCharge = 16.0, chargeRate = 8.0,
                },
            },
        },
    }
end

return ArmamentRecipes
