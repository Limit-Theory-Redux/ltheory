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
---@field variants fun(): WeaponVariant[]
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

--- A gun made from another (weapons.toml [variants]): what it starts as, and
--- what differs. Multiples of the base weapon's figures, except the seconds.
---@class (exact) WeaponVariant
---@field id integer Enums.Weapon.Type
---@field baseId integer Enums.Weapon.Type
---@field name string
---@field damage number
---@field cooldown number
---@field capacitor number
---@field range number
---@field beam number|nil seconds lit
---@field wait number|nil seconds from one shot to the next
---@field ramp number|nil how many times the damage it grows to on one target
---@field rampTime number|nil the seconds that takes
---@field anchors boolean the engines cut out while it fires

---@class (exact) WeaponClassTable
---@field variants WeaponVariant[] in order of id
---@field classes table<string, WeaponClassProfile>
---@field byTypeId table<integer, WeaponClassProfile> by Enums.Weapon.Type
---@field map table<string, string> weapon type name -> class key

local VARIANT_FIELDS = { "name", "base", "class", "damage", "cooldown", "capacitor", "range", "tracking", "shield",
    "armor", "sig_min", "sig_max", "beam", "wait", "ramp", "ramp_time", "anchors" }

---@type WeaponClassTable|nil
local cache = nil

---@param meters number
---@return number
local function toGU(meters)
    return ScaleConfig:toGameUnits(meters, "starSystem")
end

--- A class's profile with a variant's differences on it.
---@param class WeaponClassProfile
---@param v Fields the variant's entry
---@return WeaponClassProfile
local function variantProfile(class, v)
    local reach = v:optNum("range", 0) or 1
    return {
        key          = class.key,
        label        = class.label,
        sizeClass    = class.sizeClass,
        description  = class.description,
        optimalM     = class.optimalM * reach,
        falloffM     = class.falloffM * reach,
        optimal      = class.optimal * reach,
        falloff      = class.falloff * reach,
        tracking     = class.tracking * (v:optNum("tracking", 0) or 1),
        shieldMult   = class.shieldMult * (v:optNum("shield", 0) or 1),
        armorMult    = class.armorMult * (v:optNum("armor", 0) or 1),
        guided       = class.guided,
        antiSwarm    = class.antiSwarm,
        sigMin       = class.sigMin * (v:optNum("sig_min", 0) or 1),
        sigMax       = class.sigMax * (v:optNum("sig_max", 0) or 1),
        guidedVelRef = class.guidedVelRef,
    }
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
    ---@type table<string, integer>|nil
    local enumTypes = Enums and Enums.Weapon and Enums.Weapon.Type or nil
    if enumTypes then
        for typeName, classKey in pairs(weaponMap) do
            local id = enumTypes[typeName]
            if id ~= nil and classes[classKey] then
                byTypeId[id] = classes[classKey]
            end
        end
    end
    local variants = {} ---@type WeaponVariant[]
    if enumTypes then
        for typeName, v in pairs(raw:optSubMap("variants", VARIANT_FIELDS) or {}) do
            local id = enumTypes[typeName]
            if id == nil then v:fail("'%s' is no weapon in Enums.Weapon.Type", typeName) end
            assert(id)
            local class = assert(classes[v:oneOf("class", classes)])
            byTypeId[id] = variantProfile(class, v)
            local baseId = enumTypes[v:oneOf("base", enumTypes)]
            assert(baseId)
            variants[#variants + 1] = {
                id        = id,
                baseId    = baseId,
                name      = v:str("name"),
                damage    = v:optNum("damage", 0) or 1,
                cooldown  = v:optNum("cooldown", 0) or 1,
                capacitor = v:optNum("capacitor", 0) or 1,
                range     = v:optNum("range", 0) or 1,
                beam      = v:optNum("beam", 0),
                wait      = v:optNum("wait", 0),
                ramp      = v:optNum("ramp", 1),
                rampTime  = v:optNum("ramp_time", 0),
                anchors   = v:optBool("anchors") == true,
            }
        end
        table.sort(variants, function(a, b) return a.id < b.id end)
    end
    cache = { classes = classes, byTypeId = byTypeId, map = weaponMap, variants = variants }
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

--- The guns made from another gun, for WeaponDefs to build.
---@return WeaponVariant[]
function WeaponClassData.variants()
    return load().variants
end

return WeaponClassData
