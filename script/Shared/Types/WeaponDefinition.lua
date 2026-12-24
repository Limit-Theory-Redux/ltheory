---Constructor and validation for weapon definitions.
---Builds a normalized definition table from a spec and registers it with
---WeaponRegistry; Shared/Definitions/WeaponDefs.lua is the data source.
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

--- How far off a shot goes (radians), per shot.
---@class (exact) WeaponAccuracy
---@field spread number
---@field trackingJitter number

--- How a turret turns to its target.
---@class (exact) WeaponTracking
---@field traverseRate number radians a second
---@field aimTolerance number radians off that still counts as on target

--- How a battery of the weapon fires: all at once (Volley) or one after
--- another (Sequence), by the ship's size.
---@class (exact) WeaponFirePolicy
---@field defaultMode integer Enums.Weapon.FireMode
---@field modeBySizeClass table<string, integer>|nil

---@class (exact) WeaponAI
---@field activeByDefault boolean|nil
---@field targetRange number|nil

---@class (exact) WeaponDefinitionConstructor
---@field id integer
---@field weaponRef ProceduralContentRef|nil
---@field name string
---@field category integer
---@field range number
---@field damage number
---@field damagePerSecond number|nil
---@field beamDuration number|nil
---@field cooldown number
---@field interShotGap number
---@field capacitorCost number
---@field capacitorGroup integer|string|nil
---@field launcherFamilyId integer|string|nil
---@field turretScale number
---@field mountSizeClass string|nil
---@field supportedSizeClasses string[]|nil
---@field combatRole string|nil
---@field laserProfileId integer|nil
---@field laserProfile LaserProfileDefinition|nil
---@field accuracy WeaponAccuracy
---@field tracking WeaponTracking
---@field firePolicy WeaponFirePolicy
---@field capacityPolicy table<integer, { id: integer }>|nil
---@field ai WeaponAI
---@field effect ProjectileDefinition|BeamDefinition
---@field baseWeaponId integer|nil a generated weapon or a variant: the registry weapon it was made from
---@field ramp number|nil a beam's damage grows to this many times over `rampTime` seconds on one target
---@field rampTime number|nil
---@field anchors boolean|nil the ship's engines cut out while it fires
---@field family string|nil a generated weapon's Enums.Weapon.Family
---@field variant string|nil a generated weapon's Enums.Weapon.Variant
---@field fingerprint string|nil a generated weapon's stats, as a key

local weaponClass = Class("WeaponDefinition")
---@class (exact) WeaponDefinition: WeaponDefinitionConstructor
---@field id? integer
---@field kind? string
---@field schemaVersion? integer
---@field ref? ProceduralContentIdentity
---@field canonicalKey? string
---@field market? { canonicalKey: string, tier: integer, value: integer }
---@field new? fun(args: WeaponDefinitionConstructor): WeaponDefinition
---@overload fun(args: WeaponDefinitionConstructor): WeaponDefinition
local WeaponDefinition = weaponClass

---@param args WeaponDefinitionConstructor
---@return WeaponDefinition
function WeaponDefinition.new(args)
    assert(args.id and args.id > 0, "WeaponDefinition needs a positive id")
    assert(args.name and #args.name > 0, "WeaponDefinition needs a name: " .. tostring(args.id))
    if WeaponRegistry[args.id] then
        Log.Warn("Attempting to recreate WeaponDefinition: " .. tostring(args.id))
        return WeaponRegistry[args.id]
    end

    ---@class (exact) WeaponDefinition
    local definition = setmetatable({}, weaponClass)
    for field, value in pairs(args) do
        rawset(definition, field, value)
    end

    WeaponRegistry:new(args.id, definition)
    return definition
end

return WeaponDefinition
