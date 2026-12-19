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

--- Whether a hull has sockets bigger than M (the heavy and capital guns).
local function hasHeavySockets(hull)
    for _, socket in ipairs(hull and hull.sockets or {}) do
        local size = socket.mountSizeClass
        if size == MountSizeClass.L or size == MountSizeClass.C
            or socket.mountRole == MountRole.Heavy or socket.mountRole == MountRole.CapitalHeavy then
            return true
        end
    end
    return false
end

--- The weapons and the capacitor bank of those sockets: plasma on L, the
--- long-charge laser on XL (the policy's rules pick them by size and role).
local function addHeavyArmament(recipe)
    local weapons = recipe.proceduralWeapons
    for _, weapon in ipairs({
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
            key = ProceduralKey.LongChargeXL,
            args = {
                family = Weapon.Family.Laser,
                variant = Weapon.Variant.LongCharge,
                baseWeaponId = Weapon.Type.XLLongChargeLaser,
                mountSizeClass = MountSizeClass.C,
                fireMode = Weapon.FireMode.Volley,
                laserProfileId = Weapon.LaserProfile.Violet,
                duration = 1.10,
            },
        },
    }) do
        weapons[#weapons + 1] = weapon
    end
    local banks = recipe.capacitors.banks
    banks[#banks + 1] = {
        id = "plasma_heavy",
        groupId = Weapon.CapacitorGroup.Plasma,
        supportedSizeClasses = { MountSizeClass.S, MountSizeClass.M,
                                 MountSizeClass.L, MountSizeClass.C },
        maxCharge = 24.0,
        chargeRate = 6.0,
    }
end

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
}

--- What a gunship is built to: its durability, and what picks its look.
---@class GunshipStats
---@field maxHealth number
---@field maxShield? number
---@field shieldRegen? number
---@field armor? number
---@field sizeClass? string
---@field archetype? string a model archetype that overrides the hull's and the faction's
---@field role? string the NPC role (`pirateScout`, `pirate`, ...)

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
---@return table recipe
function GunshipRecipe.build(seed, faction, stats, hull)
    local laser = LASER_BY_FACTION[faction] or LASER_BY_FACTION.pirate
    local isNpcPirate = faction == "pirate" and not hull
    local isSmallPirate = isNpcPirate and stats and stats.sizeClass == "small"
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
    local burstCount = isNpcPirate and 2 or 3
    local pirateDmgMult = isNpcPirate and 0.45 or nil
    local pirateBeamCd = isNpcPirate and 1.4 or nil
    local pirateBoltCd = isNpcPirate and 1.2 or nil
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
                    variantKey = not hull and string.format("%s|%s|%s", faction, archetype,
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
                    duration = isNpcPirate and 0.22 or 0.30,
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
                {
                    when = { mountRole = MountRole.Line },
                    entry = { generatedKey = laser.key },
                },
                -- Heavy sockets: the XL long-charge laser on an XL socket,
                -- plasma on the rest; a capital socket the same
                {
                    when = { mountSizeClass = MountSizeClass.C },
                    entry = { generatedKey = ProceduralKey.LongChargeXL },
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
    if hasHeavySockets(hull) then
        addHeavyArmament(recipe)
    end
    return recipe
end

return GunshipRecipe
