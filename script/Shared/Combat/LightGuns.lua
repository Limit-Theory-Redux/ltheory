---The guns that only take on what they can bring down in reasonable time: those on the mounts of a role with a limit
---(`Config.weapons.mostSecondsToKill`; point defence).
---Design: doc/script/weapons.md
---@class LightGuns
local LightGuns = {}

local CombatPower = require("Shared.Combat.CombatPower")
local SizeDamage = require("Shared.Combat.SizeDamage")

---What one gun can do, for `CombatPower.canKill`; nil for a gun that takes on anything.
---@param weapon table A weapon definition
---@param mountRole string|nil `Enums.Weapon.MountRole`
---@return LightGun|nil
function LightGuns.gunOf(weapon, mountRole)
    local mostS = mountRole and Config.weapons.mostSecondsToKill[mountRole]
    if not mostS then return nil end
    local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
    local rate = CombatPower.weaponRate(weapon, WeaponRegistry:getDamagePerSecond(weapon))
    local effect = weapon.effect or {}
    return { rate = rate, shieldRate = rate * (effect.shieldMultiplier or 1),
        hullRate = rate * (effect.hullMultiplier or 1), toLarge = SizeDamage.toLarge(mountRole), mostS = mostS }
end

return LightGuns
