local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

--- Loads `res/data/weapons.toml` once on first use, mapping each weapon type
--- to its 5-class tactical profile (optimal/falloff range bands, tracking,
--- shield/armor multipliers, guided/anti-swarm flags).
---@class (exact) WeaponClassData
---@field forWeaponId fun(weaponId: integer|string|nil): WeaponClassProfile|nil
---@field forWeapon fun(weapon: WeaponDefinition|nil): WeaponClassProfile|nil
---@field class fun(classKey: string): WeaponClassProfile|nil
local WeaponClassData = {}

--- A weapon class's tactical profile (weapons.toml [classes])
---@class (exact) WeaponClassProfile
---@field key string
---@field label string
---@field sizeClass string
---@field description string
---@field optimalM number optimal range, metres
---@field falloffM number falloff, metres
---@field optimal number optimal range, game units
---@field falloff number falloff, game units
---@field tracking number
---@field shieldMult number
---@field armorMult number
---@field guided boolean
---@field antiSwarm boolean
---@field sigMin number
---@field sigMax number
---@field guidedVelRef number

---@class (exact) WeaponClassTable
---@field classes table<string, WeaponClassProfile>
---@field byTypeId table<integer, WeaponClassProfile> by Enums.Weapon.Type
---@field map table<string, string> weapon type name -> class key

---@type WeaponClassTable|nil
local cache = nil

---@param meters number
---@return number
local function toGU(meters)
    return ScaleConfig:toGameUnits(meters, "starSystem")
end

---@return WeaponClassTable
local function load()
    if cache then return cache end
    local raw = Fields.of(Toml.load("weapons.toml"), "weapons.toml")
    local classes = {} ---@type table<string, WeaponClassProfile>
    for key, c in pairs(raw:optSubMap("classes") or {}) do
        local optimalM = c:optNum("optimal_m") or 15000
        local falloffM = c:optNum("falloff_m") or 10000
        classes[key] = {
            key          = key,
            label        = c:optStr("label") or key:upper(),
            sizeClass    = c:optStr("size_class") or "M",
            description  = c:optRawStr("description") or "",
            optimalM     = optimalM,
            falloffM     = falloffM,
            optimal      = toGU(optimalM),
            falloff      = toGU(falloffM),
            tracking     = c:optNum("tracking") or 1.0,
            shieldMult   = c:optNum("shield_mult") or 1.0,
            armorMult    = c:optNum("armor_mult") or 1.0,
            guided       = c:optBool("guided") == true,
            antiSwarm    = c:optBool("anti_swarm") == true,
            sigMin       = c:optNum("sig_min") or 0.65,
            sigMax       = c:optNum("sig_max") or 1.18,
            guidedVelRef = c:optNum("guided_vel_ref") or 1.25,
        }
    end
    local byTypeId = {} ---@type table<integer, WeaponClassProfile>
    local weaponMap = raw:optStrMap("weapon_map") or {}
    local enumTypes = Enums and Enums.Weapon and Enums.Weapon.Type or nil
    if enumTypes then
        for typeName, classKey in pairs(weaponMap) do
            local id = enumTypes[typeName]
            if id ~= nil and classes[classKey] then
                byTypeId[id] = classes[classKey]
            end
        end
    end
    cache = { classes = classes, byTypeId = byTypeId, map = weaponMap }
    return cache
end

---@param weaponId integer|string|nil a weapon type (Enums.Weapon.Type) or its name
---@return WeaponClassProfile|nil
function WeaponClassData.forWeaponId(weaponId)
    if weaponId == nil then return nil end
    local d = load()
    if d.byTypeId[weaponId] then return d.byTypeId[weaponId] end
    if type(weaponId) == "string" and d.map[weaponId] then
        return d.classes[d.map[weaponId]]
    end
    return nil
end

---@param weapon WeaponDefinition|nil
---@return WeaponClassProfile|nil
function WeaponClassData.forWeapon(weapon)
    if not weapon then return nil end
    return WeaponClassData.forWeaponId(weapon.id)
end

---@param classKey string
---@return WeaponClassProfile|nil
function WeaponClassData.class(classKey)
    return load().classes[classKey]
end

return WeaponClassData
