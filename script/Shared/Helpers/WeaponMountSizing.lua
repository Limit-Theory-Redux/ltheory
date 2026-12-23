---Mount and weapon size-class rules.
---Normalizes aliases (small -> s, ...), orders the classes (s < m < l < c)
---and decides whether a weapon's size class physically fits a mount.
---@class (exact) WeaponMountSizing
local WeaponMountSizing = {}

local ORDER = {
    s = 1,
    m = 2,
    l = 3,
    c = 4,
}

local ALIASES = {
    small = "s",
    medium = "m",
    large = "l",
    capital = "c",
}

---@param value string|number|boolean|nil
---@return string|nil
local function normalize(value)
    if value == nil then
        return nil
    end
    local normalized = string.lower(tostring(value))
    normalized = ALIASES[normalized] or normalized
    assert(ORDER[normalized], "unknown weapon mount size class: " .. tostring(value))
    return normalized
end

---@param value string|number|boolean|nil
---@return string|nil
function WeaponMountSizing:normalize(value)
    return normalize(value)
end

---@param value string|number|boolean|nil
---@return boolean
function WeaponMountSizing:isValid(value)
    if value == nil then
        return false
    end
    local normalized = string.lower(tostring(value))
    normalized = ALIASES[normalized] or normalized
    return ORDER[normalized] ~= nil
end

---A mount capacity can install weapons up to its declared size.
---@param mountSizeClass string|nil
---@param weaponSizeClass string|nil
---@return boolean
function WeaponMountSizing:fits(mountSizeClass, weaponSizeClass)
    if mountSizeClass == nil or weaponSizeClass == nil then
        return true
    end
    local mountSize = normalize(mountSizeClass)
    local weaponSize = normalize(weaponSizeClass)
    return ORDER[weaponSize] <= ORDER[mountSize]
end

---@param value string|number|boolean|nil
---@return integer|nil
function WeaponMountSizing:order(value)
    local normalized = normalize(value)
    return normalized and ORDER[normalized] or nil
end

return WeaponMountSizing
