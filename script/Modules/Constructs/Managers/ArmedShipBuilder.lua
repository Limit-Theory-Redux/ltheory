---Builds an armed ship from a recipe: the hull (ConstructManager:createShip),
---the procedural content the recipe names (tracking module, generated
---weapons), then the armament (ShipArmamentManager: discover mounts, plan the
---loadout, install turrets, weapon control, capacitor, tracking, targeting).
---
---The result is a construction record that a WeaponBattery runs (see
---Modules/Constructs/Systems/WeaponBattery.lua). The ship itself is a normal
---ConstructManager handle (`construction.shipHandle`): whoever builds it owns
---it and destroys it (a scenario hands it to `game:addSceneConstruct`).
---
---Recipe fields (all optional unless noted):
---  seed               (required) hull, mount and content seed
---  ship               { shipType (required), config, stats } for createShip;
---                     config.generation picks the hull generator
---  mountDiscovery     { specifications, options } for HullMountDiscovery
---  mountPlacement     { clearanceMultiplier, minimumClearanceFraction }
---  proceduralWeapons  { { key, args }, ... } WeaponGenerator recipes; a
---                     loadout entry refers to one with `generatedKey = key`
---  tracking           TrackingModuleGenerator args (false: no module)
---  trackingComponent, control, capacitors, targeting
---                     component options, passed to installLoadout
---  loadout            explicit loadout per mount
---  loadoutPolicy      LoadoutGenerator policy (mirror pairs, quotas, rules)
---  defaultWeapon      weapon entry the battery falls back on (range, role)
---  requireLoadoutForAllMounts  default true
local ConstructManager = require("Modules.Constructs.Managers.ConstructManager")
local ShipArmamentManager = require("Modules.Constructs.Managers.ShipArmamentManager")
local TrackingModuleGenerator = require("Shared.Content.TrackingModuleGenerator")
local WeaponGenerator = require("Shared.Content.WeaponGenerator")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

---@class ArmedShipConstruction
---@field seed GameSeed
---@field streams { master: RNG, content: RNG, target: RNG } RNG streams from the seed
---@field shipHandle ConstructHandle ConstructManager handle of the ship
---@field ship Entity
---@field shipBody RigidBody
---@field shipRadius number
---@field shipData ShipDataComponent
---@field discoveredMounts DiscoveredHullMount[]
---@field discovery { fallbackUsed: boolean }
---@field mounts DiscoveredHullMount[]
---@field mountIds string[]
---@field loadout ResolvedLoadoutEntry[]
---@field loadoutByMount table<string, ResolvedLoadoutEntry>
---@field turrets WeaponMount[]
---@field turretsById table<string, WeaponMount>
---@field generatedWeapons table<string, WeaponDefinition>
---@field trackingModule { ref: ProceduralContentRef, stats?: table<string, number> }|nil
---@field control WeaponControlComponent
---@field capacitor WeaponCapacitorComponent|nil
---@field weaponTrackingComponent WeaponTrackingComponent|nil
---@field targeting TargetingComponent|nil
---@field defaultWeapon WeaponDefinition|nil
---@field defaultIdentity WeaponIdentity|nil
---@field beamMountCount integer
---@field projectileMountCount integer

---@class ArmedShipBuilder
---@overload fun(): ArmedShipBuilder
local ArmedShipBuilder = Class("ArmedShipBuilder", function() end)

---@generic T
---@param source T
---@return T
local function copyTable(source)
    if rawtype(source) ~= "table" then
        return source
    end
    ---@type table<string|integer|LuaTableValue, TableValue>
    local result = {}
    for key, value in pairs(source --[[@as table<string|integer|LuaTableValue, TableValue>]]) do
        result[key] = copyTable(value)
    end
    return result
end

---@param seed GameSeed
---@return ArmedShipSeedStreams
local function createSeedStreams(seed)
    local master = RNG.Create(seed)
    assert(master, "armed ship construction could not create its master RNG")
    local target = RNG.Create(master:get64())
    assert(target, "armed ship construction could not create its target RNG")
    return {
        master = master,
        content = master,
        target = target,
    }
end

---@class ArmedShipSeedStreams
---@field master RNG
---@field content RNG
---@field target RNG

---@class ProceduralWeaponGeneratorArgs
---@field universeSeed? GameSeed
---@field contentSeed? GameSeed
---@field family string|integer
---@field variant string|integer
---@field baseWeaponId string|integer
---@field generatorVersion? integer
---@field ordinal? integer
---@field name? string
---@field tier? integer
---@field mountSizeClass? string
---@field combatRole? string|integer
---@field launcherFamilyId? string|integer
---@field capacitorCost? number
---@field capacitorGroup? string|integer
---@field fireMode? string|integer
---@field cooldown? number
---@field damagePerSecond? number
---@field damageMultiplier? number
---@field duration? number
---@field laserProfileId? string|integer
---@field speedMultiplier? number
---@field scaleMultiplier? number
---@field burstCount? integer
---@field burstInterval? number

---@class TrackingModuleGeneratorArgs
---@field universeSeed? GameSeed
---@field contentSeed? GameSeed
---@field generatorId? string
---@field generatorVersion? integer
---@field ordinal? integer
---@field tier? integer
---@field manufacturerBias? number

---@class TrackingModuleRecord
---@field ref ProceduralContentRef
---@field stats? table<string, number>

---@class CapacitorBankConfig
---@field id? string
---@field groupId? string|integer
---@field supportedSizeClasses? string[]
---@field maxCharge? number
---@field chargeRate? number

---@class ArmedShipCapacitorsConfig
---@field banks? CapacitorBankConfig[]

---@class ProceduralWeaponRecipeEntry
---@field key string
---@field args ProceduralWeaponGeneratorArgs

---@class ArmedShipRecipe
---@field seed GameSeed
---@field ship? { shipType: ShipType, config?: ShipGenConfig, stats?: ShipStats }
---@field mountDiscovery? { specifications?: HullMountSpec[], options?: HullMountDiscoveryOptions }
---@field mountPlacement? { clearanceMultiplier?: number, minimumClearanceFraction?: number }
---@field proceduralWeapons? ProceduralWeaponRecipeEntry[]
---@field tracking? TrackingModuleGeneratorArgs|false
---@field trackingComponent? table<string, unknown>|false
---@field control? table<string, unknown>
---@field capacitors? ArmedShipCapacitorsConfig|false
---@field targeting? table<string, unknown>|false
---@field loadout? LoadoutEntry[]
---@field loadoutPolicy? LoadoutPolicy
---@field defaultWeapon? LoadoutEntry
---@field requireLoadoutForAllMounts? boolean

---@param recipe ArmedShipRecipe
---@param seed GameSeed
---@param streams ArmedShipSeedStreams
---@return { trackingModule: TrackingModuleRecord|nil, generatedWeapons: table<string, WeaponDefinition> }
local function generateContent(recipe, seed, streams)
    local contentRng = streams.content
    ---@type TrackingModuleRecord|nil
    local trackingModule
    if recipe.tracking ~= false then
        ---@type TrackingModuleGeneratorArgs
        local trackingArgs = copyTable(recipe.tracking or {})
        trackingArgs.universeSeed = trackingArgs.universeSeed or seed
        trackingArgs.contentSeed = trackingArgs.contentSeed or contentRng:get64()
        trackingModule = TrackingModuleGenerator:generate(trackingArgs) --[[@as TrackingModuleRecord]]
    end

    ---@type table<string, WeaponDefinition>
    local generatedWeapons = {}
    for index, entry in ipairs(recipe.proceduralWeapons or {}) do
        assert(type(entry.key) == "string" and #entry.key > 0,
            "procedural weapon recipe " .. tostring(index) .. " requires a key")
        assert(not generatedWeapons[entry.key],
            "procedural weapon recipe duplicates key " .. entry.key)
        ---@type ProceduralWeaponGeneratorArgs
        local generatorArgs = copyTable(entry.args)
        generatorArgs.universeSeed = generatorArgs.universeSeed or seed
        generatorArgs.contentSeed = generatorArgs.contentSeed or contentRng:get64()
        generatedWeapons[entry.key] = WeaponGenerator:generate(generatorArgs)
    end

    return {
        trackingModule = trackingModule,
        generatedWeapons = generatedWeapons,
    }
end

---The registered weapon a loadout entry names: a procedural weapon of the
---recipe (`generatedKey`) or a registry weapon (`weaponId` / `weaponRef`).
---@param entry LoadoutEntry
---@param generatedWeapons table<string, WeaponDefinition>|nil
---@return WeaponDefinition weapon, WeaponIdentity identity
function ArmedShipBuilder:resolveWeaponEntry(entry, generatedWeapons)
    assert(type(entry) == "table", "weapon identity must be a table")
    local weaponId = entry.weaponId
    local weaponRef = entry.weaponRef
    if entry.generatedKey then
        ---@type WeaponDefinition|nil
        local generated = nil
        if generatedWeapons then
            generated = generatedWeapons[entry.generatedKey --[[@as string]]]
        end
        assert(generated,
            "loadout references an unknown procedural weapon key: " .. tostring(entry.generatedKey))
        weaponId = nil
        weaponRef = generated.weaponRef
    end
    local weapon = WeaponRegistry:resolveIdentity(weaponId, weaponRef)
    assert(weapon, "loadout has no registered weapon identity")
    return weapon, {
        weaponId = weaponId,
        weaponRef = weaponRef,
    }
end

---Build the ship and its armament. Errors (bad recipe, a loadout that does not
---fit the hull) are raised after the half-built ship is destroyed again.
---@param recipe ArmedShipRecipe see the file header
---@param options { constructManager: ConstructManager|nil, armamentManager: ShipArmamentManager|nil, shipConfig: ShipGenConfig|nil }|nil
---shipConfig fields override recipe.ship.config (position, scale, rotation, isKinematic...)
---@return ArmedShipConstruction
function ArmedShipBuilder:build(recipe, options)
    assert(type(recipe) == "table", "armed ship construction requires a recipe")
    assert(recipe.seed ~= nil, "armed ship construction requires recipe.seed")
    options = options or {}
    local seed = recipe.seed
    local constructManager = options.constructManager or ConstructManager()
    local armamentManager = options.armamentManager or ShipArmamentManager()
    local streams = createSeedStreams(seed)
    local content = generateContent(recipe, seed, streams)
    ---@type ConstructHandle|nil
    local shipHandle

    local succeeded, result = xpcall(function()
        local shipSpec = copyTable(recipe.ship or {})
        shipSpec.config = shipSpec.config or {}
        if options.shipConfig then
            local dst = shipSpec.config --[[@as table<string, TableValue>]]
            for key, value in pairs(options.shipConfig --[[@as table<string, TableValue>]]) do
                dst[key] = value
            end
        end
        shipHandle = constructManager:createShip({
            seed = seed,
            shipType = shipSpec.shipType,
            config = shipSpec.config,
            stats = shipSpec.stats,
        })

        local discoveryConfig = recipe.mountDiscovery or {}
        local discoveredMounts, discovery = armamentManager:discoverMounts(
            shipHandle,
            {
                seed = seed,
                specifications = discoveryConfig.specifications,
                options = copyTable(discoveryConfig.options or {}),
            })
        local loadoutPlan = armamentManager:planLoadout(discoveredMounts, {
            explicitLoadout = recipe.loadout,
            policy = recipe.loadoutPolicy,
            resolver = function(entry)
                return self:resolveWeaponEntry(entry, content.generatedWeapons)
            end,
            requireAll = recipe.requireLoadoutForAllMounts ~= false,
        })
        ---@type WeaponDefinition|nil
        local defaultWeapon
        if recipe.defaultWeapon then
            defaultWeapon = self:resolveWeaponEntry(recipe.defaultWeapon, content.generatedWeapons)
        end
        local armament = armamentManager:installLoadout(
            shipHandle,
            discoveredMounts,
            loadoutPlan,
            {
                trackingModule = content.trackingModule,
                mountPlacement = recipe.mountPlacement,
                control = recipe.control,
                capacitors = recipe.capacitors,
                trackingComponent = recipe.trackingComponent,
                targeting = recipe.targeting,
                defaultWeapon = defaultWeapon,
            })
        if shipHandle.root and not shipHandle.root.turretHandles then
            shipHandle.root.turretHandles = armament.turrets
        end
        return {
            seed = seed,
            streams = streams,
            shipHandle = shipHandle,
            ship = shipHandle.root,
            shipBody = shipHandle.rigidBody,
            shipRadius = shipHandle.bodyComponent:getRadius(),
            shipData = shipHandle.shipData,
            discoveredMounts = discoveredMounts,
            discovery = discovery,
            mounts = armament.mounts,
            mountIds = armament.mountIds,
            loadout = armament.loadout,
            loadoutByMount = armament.loadoutByMount,
            turrets = armament.turrets,
            turretsById = armament.turretsById,
            generatedWeapons = content.generatedWeapons,
            trackingModule = content.trackingModule,
            control = armament.control,
            capacitor = armament.capacitor,
            weaponTrackingComponent = armament.weaponTrackingComponent,
            targeting = armament.targeting,
            defaultWeapon = armament.defaultWeapon,
            defaultIdentity = armament.defaultIdentity,
            beamMountCount = armament.beamMountCount,
            projectileMountCount = armament.projectileMountCount,
        }
    end, debug.traceback)
    if not succeeded then
        if shipHandle then
            constructManager:destroy(shipHandle)
        end
        error(result, 0)
    end
    return result
end

return ArmedShipBuilder()
