---Weapon identity normalization and lookup.
---Accepts exactly one of weaponId (numeric enum) or weaponRef (procedural
---canonical key) and resolves it through WeaponRegistry: the single entry
---point used whenever a mount carries only an identity.
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")

---@class WeaponResolver
local WeaponResolver = {}

local function hasValue(value)
    return value ~= nil
end

---Fails unless `identity` holds exactly one of a numeric `weaponId` and a procedural `weaponRef`. (`rawtype` is
---the built-in `type`: a component, which may be an identity, goes by its class's name with the other.)
---@param identity table
local function check(identity)
    assert(rawtype(identity) == "table", "weapon identity must be a table")
    local hasWeaponId = hasValue(identity.weaponId)
    local hasWeaponRef = hasValue(identity.weaponRef)
    assert(hasWeaponId ~= hasWeaponRef,
        "weapon identity must contain exactly one weaponId or weaponRef")
    if hasWeaponId then
        assert(type(identity.weaponId) == "number",
            "weaponId identity must use a numeric Enums.Weapon.Type value")
        return
    end
    assert(type(identity.weaponRef) == "table"
        and type(identity.weaponRef.canonicalKey) == "string"
        and #identity.weaponRef.canonicalKey > 0,
        "weaponRef identity requires a canonical procedural key")
end

---@param identity table
---@return table {weaponId?: integer, weaponRef?: table}
function WeaponResolver:normalize(identity)
    check(identity)
    if hasValue(identity.weaponId) then return { weaponId = identity.weaponId } end
    return { weaponRef = identity.weaponRef }
end

---The weapon an identity names: a table with a `weaponId` or a `weaponRef`, which may be a turret's component
---itself.
---@param identity table
---@return table|nil
function WeaponResolver:resolve(identity)
    check(identity)
    return (WeaponRegistry:resolveIdentity(identity.weaponId, identity.weaponRef))
end

return WeaponResolver
