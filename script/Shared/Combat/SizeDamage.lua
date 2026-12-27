---How much of its damage a gun deals to a target of a size, by the mount that fires it
---(`Config.weapons.damageToLarge`).
---Design: doc/script/weapons.md
---@class SizeDamage
local SizeDamage = {}

local LARGE = require("Shared.Combat.CombatPower").LARGE

---The share of its damage a gun deals to a large target.
---@param mountRole string|nil `Enums.Weapon.MountRole`
---@return number
function SizeDamage.toLarge(mountRole)
    return mountRole and Config.weapons.damageToLarge[mountRole] or 1
end

---The share of its damage a gun deals to what it hit.
---@param mountRole string|nil `Enums.Weapon.MountRole`
---@param target Entity
---@return number
function SizeDamage.shareOn(mountRole, target)
    local share = SizeDamage.toLarge(mountRole)
    if share == 1 then return 1 end
    local targetable = target:get(require("Modules.Constructs.Components").Targetable)
    return targetable and LARGE[targetable:getSizeClass()] and share or 1
end

return SizeDamage
