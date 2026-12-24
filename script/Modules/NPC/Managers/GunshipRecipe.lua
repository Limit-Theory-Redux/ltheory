--- The armed ships of the travel game: a small layered hull with one or two
--- weapon socket pairs, for ArmedShipBuilder. It is the Weapon Testbed's
--- capital recipe cut down (the only armed hull the game builds so far):
--- the same hull generator, socket fields, mount discovery options,
--- weapon generators and capacitor bank, with fewer and smaller mounts.
---
---     local recipe = GunshipRecipe.build(seed, "pirate", { maxHealth = 400 })
---     local construction = ArmedShipBuilder:build(recipe, { constructManager = ..., shipConfig = {...} })
local Weapon = Enums.Weapon
local MountSurfaceBand = Weapon.MountSurfaceBand
local MountZone = Weapon.MountZone
local MountRole = Weapon.MountRole
local MountSizeClass = Weapon.MountSizeClass
local ProceduralKey = Weapon.ProceduralKey

local GunshipRecipe = {}

-- Each faction's laser colour: you see whose shots are whose
local LASER_BY_FACTION = {
    player   = { key = ProceduralKey.BurstLaserGreen, base = Weapon.Type.LaserGreen },
    security = { key = ProceduralKey.BurstLaserBlue,  base = Weapon.Type.LaserBlue },
    pirate   = { key = ProceduralKey.BurstLaser,      base = Weapon.Type.Laser },
}

---@class (exact) WeaponSocketSpec
---@field pairId? string
---@field zone? integer
---@field surfaceBand? integer
---@field mountSizeClass? integer
---@field mountRole? integer
---@field z? number
---@field xFactor? number
---@field yOffset? number
---@field footprintRadius? number
---@field forwardClearance? number
---@field clearanceHeight? number
---@field allowedSizeClasses? string[]
---@field centerline? boolean
---@field side? string

--- Whether a socket list has heavy or capital weapon sockets (M/L/C heavy bays).
---@param sockets WeaponSocketSpec[]|nil
---@return boolean
local function hasHeavySockets(sockets)
    for _, socket in ipairs(sockets or {}) do
        local size = socket.mountSizeClass
        if size == MountSizeClass.L or size == MountSizeClass.C
            or socket.mountRole == MountRole.Heavy or socket.mountRole == MountRole.CapitalHeavy then
            return true
        end
    end
    return false
end

--- The weapons and the capacitor bank of those sockets: M-class plasma on heavy
--- sockets (fits M and L mounts alike), and the long-charge laser on C mounts.
---@param recipe ArmedShipRecipe
---@param heavyDmgMult number|nil
---@param hull HullDefinition|nil
local function addHeavyArmament(recipe, heavyDmgMult, hull)
    local weapons = recipe.proceduralWeapons
    for _, weapon in ipairs({
        {
            key = ProceduralKey.FastPlasma,
            args = {
                family = Weapon.Family.Plasma,
                variant = Weapon.Variant.FastSmall,
                baseWeaponId = Weapon.Type.Plasma,
                mountSizeClass = MountSizeClass.M,
                damageMultiplier = heavyDmgMult,
            },
        },
        {
            key = ProceduralKey.CapitalBeam,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.LongCharge,
                baseWeaponId = Weapon.Type.CapitalBeam,
                mountSizeClass = MountSizeClass.C,
                fireMode = Weapon.FireMode.Volley,
                laserProfileId = Weapon.LaserProfile.Violet,
                duration = 1.10,
                damageMultiplier = heavyDmgMult,
            },
        },
    }) do
        weapons[#weapons + 1] = weapon
    end
    local capMax = hull and hull.capacitor and math.max(24.0, hull.capacitor.maxCharge * 0.5) or 24.0
    local capRate = hull and hull.capacitor and math.max(6.0, hull.capacitor.chargeRate * 0.4) or 6.0
    ---@type { id: string, groupId: integer, supportedSizeClasses: string[], maxCharge: number, chargeRate: number }[]
    local banks = recipe.capacitors.banks
    banks[#banks + 1] = {
        id = "plasma_heavy",
        groupId = Weapon.CapacitorGroup.Plasma,
        supportedSizeClasses = { MountSizeClass.S, MountSizeClass.M,
                                 MountSizeClass.L, MountSizeClass.C },
        maxCharge = capMax,
        chargeRate = capRate,
    }
end

-- Tier-scaled pirate weapon offense profiles (1 = starter/ambient pirate,
-- 6 = capital dreadnought). Tier 1 preserves the base starter-friendly nerf.
local PIRATE_OFFENSE_PROFILES = {
    [1] = { dmg = 0.45, beamCd = 1.4,  boltCd = 1.2,  duration = 0.22, burstCount = 2, heavyDmg = 0.45 },
    [2] = { dmg = 0.60, beamCd = 1.15, boltCd = 1.0,  duration = 0.24, burstCount = 2, heavyDmg = 0.55 },
    [3] = { dmg = 0.72, beamCd = 0.95, boltCd = 0.85, duration = 0.26, burstCount = 3, heavyDmg = 0.65 },
    [4] = { dmg = 0.88, beamCd = 0.80, boltCd = 0.75, duration = 0.28, burstCount = 3, heavyDmg = 0.85 },
    [5] = { dmg = 1.00, beamCd = nil,  boltCd = nil,  duration = 0.30, burstCount = 3, heavyDmg = 1.00 },
    [6] = { dmg = 1.15, beamCd = nil,  boltCd = nil,  duration = 0.30, burstCount = 3, heavyDmg = 1.15 },
}

local HULL_ARCHETYPE_BY_ID = {
    [1]  = "solo",
    [2]  = "small",
    [3]  = "compact",
    [4]  = "medium",
    [5]  = "large",
    [6]  = "capital",
    [7]  = "scarab",
    [8]  = "behemoth",
    [9]  = "sphinx",
    [10] = "titan",
    [11] = "phoenix",
    [12] = "wraith",
    [13] = "basilisk",
    [14] = "minotaur",
    [15] = "bakunawa",
    [16] = "jormungandr",
    [17] = "wisp",
    [18] = "banshee",
    [19] = "gargoyle",
    [20] = "gorgon",
    [21] = "selkie",
    [22] = "chimera",
    [23] = "roc",
    [24] = "cyclops",
    [25] = "nidhogg",
}

--- What a gunship is built to: its durability, and what picks its look.
---@class (exact) GunshipStats
---@field maxHealth number
---@field maxShield? number
---@field shieldRegen? number
---@field armor? number
---@field sizeClass? string
---@field archetype? string a model archetype that overrides the hull's and the faction's
---@field role? string the NPC role (`pirateScout`, `pirate`, ...)
---@field offenseTier? integer pirate weapon offense scaling tier (1..6)

---@param faction string
---@param stats GunshipStats|nil
---@param hull HullDefinition|nil
---@return string
local function resolveArchetype(faction, stats, hull)
    if stats and stats.archetype then
        return stats.archetype
    end
    if hull and hull.id and HULL_ARCHETYPE_BY_ID[hull.id] then
        return HULL_ARCHETYPE_BY_ID[hull.id]
    end
    local role = stats and stats.role or nil
    if role == "pirateScout" then return "pirateScout" end
    if role == "pirate" then return "pirate" end
    if role == "security" then return "security" end
    if role == "drone" then return "drone" end
    if role == "mercenary" or role == "hiredMercenary" then return "mercenary" end
    if faction == "pirate" then
        return (stats and stats.sizeClass == "small") and "pirateScout" or "pirate"
    elseif faction == "security" then
        return "security"
    end
    return "small"
end

--- An ArmedShipBuilder recipe for a gunship of `faction`.
---
--- With a `hull` (`Shared/Definitions/HullDefs.lua`) the recipe takes that
--- hull's weapon sockets and capacitor instead of the built-in gunship ones,
--- which is how the player flies something other than the starting ship. The
--- NPCs pass none and get the gunship as before.
---@param seed GameSeed
---@param faction string
---@param stats GunshipStats
---@param hull HullDefinition|nil
---@return ArmedShipRecipe recipe
function GunshipRecipe.build(seed, faction, stats, hull)
    local laser = LASER_BY_FACTION[faction] or LASER_BY_FACTION.pirate
    local isNpc = (not hull) or (stats ~= nil and stats.role ~= nil)
    local isNpcPirate = faction == "pirate" and isNpc
    local isSmallPirate = isNpcPirate and stats and stats.sizeClass == "small"
    local offenseTier = isNpcPirate and math.max(1, math.min(#PIRATE_OFFENSE_PROFILES,
        math.floor(stats and stats.offenseTier or 1))) or nil
    local offense = offenseTier and PIRATE_OFFENSE_PROFILES[offenseTier] or nil
    local archetype = resolveArchetype(faction, stats, hull)
    -- Mounts: a pair of guns forward, and on all but the light pirate a pair
    -- of point defence amidships (`z` forward of the middle, in hull units;
    -- HullDefs explains the fields)
    local guns = {
        pairId = Weapon.MountPairId.ForeOuter,
        zone = MountZone.Fore,
        surfaceBand = MountSurfaceBand.Top,
        mountSizeClass = MountSizeClass.M,
        mountRole = MountRole.Line,
        -- Well forward: the pirate hulls' bows reach far ahead of their middle
        z = 1.1,
        xFactor = 0.5,
    }
    local pointDefence = {
        pairId = Weapon.MountPairId.MidPd,
        zone = MountZone.Mid,
        surfaceBand = MountSurfaceBand.Top,
        mountSizeClass = MountSizeClass.S,
        mountRole = MountRole.PointDefense,
        z = -0.45,
        xFactor = 0.55,
    }
    local defaultSockets = isSmallPirate and { guns } or { guns, pointDefence }
    local sockets = hull and hull.sockets or defaultSockets
    local hasPointDefence = false
    for _, socket in ipairs(sockets) do
        if socket.mountRole == MountRole.PointDefense then hasPointDefence = true end
    end
    local capMax = hull and hull.capacitor.maxCharge or (isSmallPirate and 8.0 or (isNpcPirate and 12.0 or 30.0))
    local capRate = hull and hull.capacitor.chargeRate or (isSmallPirate and 2.5 or (isNpcPirate and 3.5 or 20.0))
    local burstCount = offense and offense.burstCount or 3
    local pirateDmgMult = offense and offense.dmg or nil
    local pirateBeamCd = offense and offense.beamCd or nil
    local pirateBoltCd = offense and offense.boltCd or nil
    local beamDuration = offense and offense.duration or 0.30
    local heavyDmgMult = offense and offense.heavyDmg or nil
    local recipe = {
        seed = seed,
        defaultWeapon = { generatedKey = laser.key },
        ship = {
            shipType = Enums.ShipType.Capital,
            stats = {
                maxHealth = stats.maxHealth,
                engine = {},
                defense = {
                    maxHealth = stats.maxHealth,
                    maxShield = stats.maxShield or 0,
                    armor = stats.armor or 0,
                    shieldRegen = stats.shieldRegen or 0,
                },
            },
            config = {
                generation = {
                    id = Enums.ShipGeneration.LayeredCapital,
                    archetype = archetype,
                    faction = faction,
                    -- The NPCs' hulls: a few cached variants (ShipGenerator)
                    variantKey = isNpc and string.format("%s|%s|%s", faction, archetype,
                        tostring(stats and stats.sizeClass)) or nil,
                    mountDecks = {
                        sockets = sockets,
                    },
                },
            },
        },
        mountDiscovery = {
            options = {
                minNormalDot = 0.35,
                mirrorTolerance = 0.0001,
                requireStructuralSockets = true,
            },
        },
        mountPlacement = {
            clearanceMultiplier = 0.04,
            minimumClearanceFraction = 0.02,
        },
        proceduralWeapons = {
            {
                key = laser.key,
                args = {
                    family = Weapon.Family.Laser,
                    variant = Weapon.Variant.ShortBurst,
                    baseWeaponId = laser.base,
                    burstCount = burstCount,
                    duration = beamDuration,
                    cooldown = pirateBeamCd,
                    damageMultiplier = pirateDmgMult,
                },
            },
            {
                key = ProceduralKey.FastBolt,
                args = {
                    family = Weapon.Family.Laser,
                    variant = Weapon.Variant.FastBolt,
                    baseWeaponId = Weapon.Type.LaserBolt,
                    burstCount = burstCount,
                    cooldown = pirateBoltCd,
                    damageMultiplier = pirateDmgMult,
                },
            },
        },
        tracking = { tier = 2 },
        trackingComponent = {},
        control = { active = true },
        capacitors = {
            banks = {
                {
                    id = "laser_small_medium",
                    groupId = Weapon.CapacitorGroup.Laser,
                    -- A bay weapon draws from the same bank on these hulls
                    supportedSizeClasses = { MountSizeClass.S, MountSizeClass.M,
                                             MountSizeClass.L, MountSizeClass.C },
                    maxCharge = capMax,
                    chargeRate = capRate,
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
            -- Point defence where the hull has a pair for it
            quotas = hasPointDefence and {
                [MountRole.PointDefense] = {
                    minimumPairs = 1,
                    generatedKey = ProceduralKey.FastBolt,
                },
            } or {},
            rules = {
                {
                    when = { mountRole = MountRole.PointDefense },
                    entry = { generatedKey = ProceduralKey.FastBolt },
                },
                -- The beam is an M gun: a small socket takes the S one, the bolt
                {
                    when = { mountSizeClass = MountSizeClass.S },
                    entry = { generatedKey = ProceduralKey.FastBolt },
                },
                {
                    when = { mountRole = MountRole.Line },
                    entry = { generatedKey = laser.key },
                },
                -- Heavy sockets: the capital beam on a C socket,
                -- plasma on the rest; a capital socket the same
                {
                    when = { mountSizeClass = MountSizeClass.C },
                    entry = { generatedKey = ProceduralKey.CapitalBeam },
                },
                {
                    when = { mountRole = MountRole.Heavy },
                    entry = { generatedKey = ProceduralKey.FastPlasma },
                },
                {
                    when = { mountRole = MountRole.CapitalHeavy },
                    entry = { generatedKey = ProceduralKey.FastPlasma },
                },
                {
                    when = { mountRole = MountRole.Missile },
                    entry = { generatedKey = laser.key },
                },
            },
        },
    }
    if hasHeavySockets(sockets) then
        addHeavyArmament(recipe, heavyDmgMult, hull)
    end
    return recipe
end

return GunshipRecipe
