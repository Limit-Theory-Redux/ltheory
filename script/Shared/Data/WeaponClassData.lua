local Toml = require("Shared.Data.Toml")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

--- Loads `res/data/weapons.toml` once on first use, mapping each weapon type
--- to its 5-class tactical profile (optimal/falloff range bands, tracking,
--- shield/armor multipliers, guided/anti-swarm flags).
---@class WeaponClassData
local WeaponClassData = {}

--- A weapon class's tactical profile (weapons.toml [classes])
---@class WeaponClassProfile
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

---@class WeaponClassTable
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
    local raw = Toml.load("weapons.toml")
    local classes = {} ---@type table<string, WeaponClassProfile>
    for key, c in pairs((raw.classes or {}) --[[@as table<string, { label?: string, size_class?: string, description?: string, optimal_m?: number, falloff_m?: number, tracking?: number, shield_mult?: number, armor_mult?: number, guided?: boolean, anti_swarm?: boolean, sig_min?: number, sig_max?: number, guided_vel_ref?: number }>]]) do
        classes[key] = {
            key        = key,
            label      = c.label or key:upper(),
            sizeClass  = c.size_class or "M",
            description = c.description or "",
            optimalM   = c.optimal_m or 15000,
            falloffM   = c.falloff_m or 10000,
            optimal    = toGU(c.optimal_m or 15000),
            falloff    = toGU(c.falloff_m or 10000),
            tracking   = c.tracking or 1.0,
            shieldMult = c.shield_mult or 1.0,
            armorMult  = c.armor_mult or 1.0,
            guided     = c.guided == true,
            antiSwarm  = c.anti_swarm == true,
            sigMin     = c.sig_min or 0.65,
            sigMax     = c.sig_max or 1.18,
            guidedVelRef = c.guided_vel_ref or 1.25,
        }
    end
    local byTypeId = {} ---@type table<integer, WeaponClassProfile>
    local enumTypes = (Enums and Enums.Weapon and Enums.Weapon.Type or {}) --[[@as table<string, integer>]]
    for typeName, classKey in pairs((raw.weapon_map or {}) --[[@as table<string, string>]]) do
        local id = enumTypes[typeName]
        if id ~= nil and classes[classKey] then
            byTypeId[id] = classes[classKey]
        end
    end
    cache = { classes = classes, byTypeId = byTypeId, map = (raw.weapon_map --[[@as table<string, string>|nil]]) or {} }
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
