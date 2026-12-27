---Which way a ship's guns bear: a hull's own masses stand in the way of some of its guns, one way more than another
---(`WeaponSystem:lineOfFireBlock`), so a ship that circles its target holds it where more of them can fire.
---Design: doc/script/battle-ai.md
---@class GunBearing
local GunBearing = {}

local CombatPower = require("Shared.Combat.CombatPower")
local HullRays = require("Shared.Helpers.HullRays")

-- The heights above and below the ship's level a target is looked for at, as slopes.
local SLOPES = { -0.12, 0, 0.12 }
-- How far out a line of fire is tested, in the hull's own size (its radius is about 1).
local REACH = 3
-- More guns have to bear abeam than ahead by this much for a ship to show its side.
local WORTH_IT = 1.1

---The damage a second a battery's guns deal to a target far off to one side or ahead when every shot hits: of
---those that take on a target of any size (its light guns apart), what their arcs and their own hull let through.
---@param battery WeaponBattery
---@param right number The way to the target in the ship's axes, a unit vector
---@param ahead number
---@return number
function GunBearing.rateToward(battery, right, ahead)
    local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
    local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
    local shape = battery.hullMesh and HullRays.of(battery.hullMesh)
    local size = battery.shipBody:getScale()
    local total = 0
    for _, mount in ipairs(battery.turrets) do
        if not battery.lightGuns[mount.mountId] then
            local turret, at = mount.component, mount.bodyLocalPosition or mount.localPosition
            local up = turret:getLocalRotation():mulV(Vec3f(0, 1, 0))
            local skip = WeaponSystem:mountClearance(mount.body) / size
            local clear = 0
            for _, slope in ipairs(SLOPES) do
                local k = 1 / math.sqrt(1 + slope * slope)
                local x, y, z = right * k, slope * k, -ahead * k
                local pitch = math.asin(math.max(-1, math.min(1, x * up.x + y * up.y + z * up.z)))
                local met = shape and shape:castLocalRay(Vec3f(at.x + x * skip, at.y + y * skip, at.z + z * skip),
                    Vec3f(x * REACH, y * REACH, z * REACH), 1) or -1
                if met < 0 and pitch >= turret.pitchMin and pitch <= turret.pitchMax then
                    clear = clear + 1 / #SLOPES
                end
            end
            local weapon = WeaponSystem:resolveWeapon(turret)
            total = total + clear * CombatPower.weaponRate(weapon, WeaponRegistry:getDamagePerSecond(weapon))
        end
    end
    return total
end

---Whether a battery's ship fights better with its side to the target than with its nose.
---@param battery WeaponBattery
---@param side integer The side the target is on as it circles: 1 starboard, -1 port
---@return boolean
function GunBearing.showsSide(battery, side)
    return GunBearing.rateToward(battery, side, 0) > GunBearing.rateToward(battery, 0, 1) * WORTH_IT
end

return GunBearing
