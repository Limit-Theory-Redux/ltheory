---Weapon firing: fire planning, capacitor budgets, aim and shot spawning.
---
---Consumes the targets and aim solutions produced by AIWeaponSystem and
---WeaponTrackingSystem, then decides what fires when: fire modes and burst
---sequences, capacitor reservation/commit per shot, line-of-sight and range
---gates, turret slew limits, and target choice (battery focus vs per-mount).
---Shots are handed to the host state through its spawnProjectile/spawnBeam
---callbacks, which must run ProjectileSystem/BeamSystem afterwards (tick
---order is owned by the host state; see AIWeaponSystem.lua).
---@class (exact) WeaponSystem
---@field _accuracyRng RNG|nil
---@overload fun(): WeaponSystem
local WeaponSystem = Class("WeaponSystem", function() end)

local ffi = require("ffi")
local WeaponRegistry = require("Shared.Registries.WeaponRegistry")
local WeaponResolver = require("Shared.Content.WeaponResolver")
local PointLightEffectEntity = require("Modules.Constructs.Entities.PointLightEffectEntity")
local PhysicsComponents = require("Modules.Physics.Components")
local RaycastHelper = require("Shared.Helpers.RaycastHelper")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")
local NULL_RIGID_BODY = ffi.cast("RigidBody*", nil)
local ROOT_EPSILON = 0.000001

---@param value number
---@param minimum number
---@param maximum number
---@return number
local function clamp(value, minimum, maximum)
    return math.max(minimum, math.min(maximum, value))
end

---@param turret TurretComponent|{ weaponId?: integer, weaponRef?: ProceduralContentRef }|nil
---@return WeaponDefinition|nil
function WeaponSystem:tryResolveWeapon(turret)
    if not turret then return nil end
    local weaponId = turret.weaponId
    local weaponRef = turret.weaponRef
    local hasWeaponId = weaponId ~= nil
    local hasWeaponRef = weaponRef ~= nil
    if hasWeaponId == hasWeaponRef then return nil end
    if hasWeaponId then
        if type(weaponId) ~= "number" then return nil end
        return WeaponRegistry:resolveIdentity(weaponId, nil)
    end
    if type(weaponRef) ~= "table"
        or type(weaponRef.canonicalKey) ~= "string"
        or #weaponRef.canonicalKey == 0 then
        return nil
    end
    return WeaponRegistry:resolveIdentity(nil, weaponRef)
end

---@param turret TurretComponent|{ weaponId?: integer, weaponRef?: ProceduralContentRef }
---@return WeaponDefinition
function WeaponSystem:resolveWeapon(turret)
    assert(turret, "weapon resolution requires a turret")
    local weaponId = turret.weaponId
    local weaponRef = turret.weaponRef
    local hasWeaponId = weaponId ~= nil
    local hasWeaponRef = weaponRef ~= nil
    assert(hasWeaponId ~= hasWeaponRef,
        "weapon identity must contain exactly one weaponId or weaponRef")
    if hasWeaponId then
        assert(type(weaponId) == "number",
            "weaponId identity must use a numeric Enums.Weapon.Type value")
        local weapon = WeaponRegistry:resolveIdentity(weaponId, nil)
        if not weapon then
            error("unregistered weapon: " .. tostring(weaponId), 0)
        end
        return weapon
    end
    assert(type(weaponRef) == "table"
        and type(weaponRef.canonicalKey) == "string"
        and #weaponRef.canonicalKey > 0,
        "weaponRef identity requires a canonical procedural key")
    local weapon = WeaponRegistry:resolveIdentity(nil, weaponRef)
    if not weapon then
        error("unregistered procedural weapon: "
            .. tostring(weaponRef.canonicalKey), 0)
    end
    return weapon
end

---@param angle number radians
---@return number the same angle in [-pi, pi]
local function wrapAngle(angle)
    while angle > math.pi do
        angle = angle - 2 * math.pi
    end
    while angle < -math.pi do
        angle = angle + 2 * math.pi
    end
    return angle
end

---@param current number radians
---@param target number radians
---@param maximumDelta number radians
---@return number
local function stepAngle(current, target, maximumDelta)
    local delta = wrapAngle(target - current)
    if math.abs(delta) <= maximumDelta then
        return target
    end
    return current + (delta > 0 and maximumDelta or -maximumDelta)
end


--- What the WeaponSystem/ sub-files share.
---@class (exact) WeaponSystemDeps
---@field ffi ffilib
---@field WeaponRegistry WeaponRegistry
---@field WeaponResolver WeaponResolver
---@field PointLightEffectEntity fun(seed: GameSeed, config: PointLightEffectConfig|nil): Entity
---@field PhysicsComponents { Density: DensityComponent, Mass: MassComponent, RigidBody: RigidBodyComponent, Transform: TransformComponent }
---@field RaycastHelper RaycastHelper
---@field WeaponMountSizing WeaponMountSizing
---@field NULL_RIGID_BODY ffi.cdata*
---@field ROOT_EPSILON number
---@field clamp fun(value: number, minimum: number, maximum: number): number
---@field wrapAngle fun(angle: number): number
---@field stepAngle fun(current: number, target: number, maximumDelta: number): number
local Deps = {
    ffi = ffi,
    WeaponRegistry = WeaponRegistry,
    WeaponResolver = WeaponResolver,
    PointLightEffectEntity = PointLightEffectEntity,
    PhysicsComponents = PhysicsComponents,
    RaycastHelper = RaycastHelper,
    WeaponMountSizing = WeaponMountSizing,
    NULL_RIGID_BODY = NULL_RIGID_BODY,
    ROOT_EPSILON = ROOT_EPSILON,
    clamp = clamp,
    wrapAngle = wrapAngle,
    stepAngle = stepAngle,
}

for _, modName in ipairs({ "Ballistics", "Capacitor", "Targeting", "Firing" }) do
    require("Modules.Constructs.Systems.WeaponSystem." .. modName)(WeaponSystem, Deps)
end

---@param direction Vec3f
---@return number yaw, number pitch
function WeaponSystem:directionToAngles(direction)
    assert(direction)

    local horizontal = math.sqrt(direction.x * direction.x + direction.z * direction.z)
    if horizontal < ROOT_EPSILON and math.abs(direction.y) < ROOT_EPSILON then
        return 0, 0
    end

    return math.atan2(-direction.x, -direction.z), math.atan2(direction.y, horizontal)
end

return WeaponSystem()
