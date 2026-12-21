---Shared DPS-weighted preferred combat orbit range policy.
---Used by both live NPC attack doctrine (`Modules.NPC.Actions.Attack`) and the
---headless combat simulator (`tools/weapon-duel-sim.lua`) so both compute
---identical preferred orbit distances for the same fitted loadout.
local WeaponClassData = require("Shared.Data.WeaponClassData")

---@class LoadoutRangePolicy
local LoadoutRangePolicy = {}

local MIN_ORBIT_RANGE_GU = 0.8
local OPTIMAL_ORBIT_FRACTION = 0.80
local MAX_RANGE_ORBIT_FRACTION = 0.90
local FALLOFF_BAND_LIMIT = 0.50
local PRIMARY_DPS_SHARE = 0.40
local SECONDARY_BATTERY_DPS_SHARE = 0.20
local BRAWLER_INNER_RANGE_GU = 4.6
local BRAWLER_WEIGHTED_OPT_GU = 5.8
local STANDOFF_WEIGHTED_OPT_GU = 8.0
local MIXED_BAND_RATIO = 0.78

---@type { Loadout: LoadoutComponent }|nil
local cachedConstructComponents = nil

---Compute a single weapon definition's effective combat reach (in GU), taking
---the greater of `weapon.range` and its `WeaponClassData` optimal + 1.35 * falloff.
---@param weapon WeaponDefinition|nil
---@return number
function LoadoutRangePolicy.effectiveWeaponRange(weapon)
    if not weapon then return 0 end
    local profile = WeaponClassData.forWeapon(weapon)
    local classReach = profile and (profile.optimal + profile.falloff * 1.35) or 0
    return math.max(weapon.range or 0, classReach)
end

---Compute the maximum effective weapon range (in GU) across all fitted mounts
---on a battery. Reuses `battery.longestRange` when already computed; otherwise
---scans `battery.turrets` and `battery.weapon` with zero table allocations.
---@param battery WeaponBattery|nil
---@return number
function LoadoutRangePolicy.batteryMaxRange(battery)
    if not battery then return 0 end
    if battery.longestRange and battery.longestRange > 0 then
        return battery.longestRange
    end

    local maxRange = LoadoutRangePolicy.effectiveWeaponRange(battery.weapon)
    local turrets = battery.turrets
    if turrets then
        local mountCount = battery.mountCount or #turrets
        local getResolved = battery.getResolvedWeapon
        local weaponSystem = nil
        for i = 1, mountCount do
            local mount = turrets[i]
            if mount and mount.component then
                ---@type WeaponDefinition|nil
                local weapon = nil
                if getResolved then
                    weapon = getResolved(battery, i)
                else
                    if not weaponSystem then
                        weaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
                    end
                    local ok, resolved = pcall(weaponSystem.resolveWeapon, weaponSystem, mount.component)
                    if ok then weapon = resolved end
                end
                local r = LoadoutRangePolicy.effectiveWeaponRange(weapon)
                if r > maxRange then maxRange = r end
            end
        end
    end
    return maxRange
end

---Read the ship's `Loadout` `weaponRange` stat multiplier (default 1.0).
---Zero-allocation and safe for mock/headless batteries without an ECS ship.
---@param battery WeaponBattery|nil
---@return number
function LoadoutRangePolicy.batteryRangeScale(battery)
    local ship = battery and battery.ship
    if not ship or type(ship.get) ~= "function" then
        return 1.0
    end
    if ship.isValid and not ship:isValid() then
        return 1.0
    end
    if not cachedConstructComponents then
        cachedConstructComponents = require("Modules.Constructs.Components")
    end
    local loadout = ship:get(cachedConstructComponents.Loadout)
    if not loadout or type(loadout.getStat) ~= "function" then
        return 1.0
    end
    local scale = loadout:getStat("weaponRange", 1.0)
    return (scale and scale > 0) and scale or 1.0
end

---Compute a weapon definition's raw DPS for range-weighting.
---@param weapon WeaponDefinition|nil
---@return number
function LoadoutRangePolicy.weaponRawDps(weapon)
    if not weapon then return 0 end
    if (weapon.damage or 0) <= 0 and (weapon.damagePerSecond or 0) > 0 then
        local cycleTime = math.max(0.05, weapon.cooldown or 0.08)
        local beamDuration = weapon.beamDuration
            or (weapon.effect and weapon.effect.duration)
            or cycleTime
        return (weapon.damagePerSecond * beamDuration) / cycleTime
    end
    local cycleTime = math.max(0.05, weapon.cooldown or 1.0)
    return (weapon.damage or 0) / cycleTime
end

---Collect all fitted weapon definitions on a WeaponBattery.
---Evaluates every turret mount on the battery rather than only the default
---`battery.weapon`, falling back to `construction.loadout` or `battery.weapon`
---when turret components are unavailable.
---@param battery WeaponBattery|nil
---@return WeaponDefinition[]
function LoadoutRangePolicy.collectBatteryWeapons(battery)
    ---@type WeaponDefinition[]
    local weapons = {}
    if not battery then return weapons end

    if battery.turrets and #battery.turrets > 0 then
        local WeaponSystem = require("Modules.Constructs.Systems.WeaponSystem")
        for _, mount in ipairs(battery.turrets) do
            if mount.component then
                local ok, spec = pcall(WeaponSystem.resolveWeapon, WeaponSystem, mount.component)
                if ok and spec then
                    weapons[#weapons + 1] = spec
                end
            end
        end
    end

    if #weapons == 0 and battery.construction and battery.construction.loadout then
        for _, entry in ipairs(battery.construction.loadout) do
            if entry.weapon then
                weapons[#weapons + 1] = entry.weapon
            end
        end
    end

    if #weapons == 0 and battery.weapon then
        weapons[#weapons + 1] = battery.weapon
    end

    return weapons
end

---Compute the DPS-weighted preferred combat orbit range (in GU) and weighted
---optimal range (in GU) across all fitted weapon definitions.
---Returns `nil, 0` when no weapons are provided so callers can apply hull defaults.
---@param weapons WeaponDefinition[]|nil
---@param rangeScale number|nil optional weaponRange stat multiplier (default 1.0)
---@return number|nil prefRangeGU, number weightedOptGU, number|nil innerRangeGU
function LoadoutRangePolicy.preferredOrbitRange(weapons, rangeScale)
    if not weapons or #weapons == 0 then
        return nil, 0
    end

    local scale = (rangeScale and rangeScale > 0) and rangeScale or 1.0
    local hasMainWeapon = false
    for _, weapon in ipairs(weapons) do
        if weapon then
            local profile = WeaponClassData.forWeapon(weapon)
            if not (profile and profile.antiSwarm) then
                hasMainWeapon = true
                break
            end
        end
    end

    local sumWeight = 0
    local sumPref = 0
    local sumOpt = 0
    ---@type table<string|integer, number>
    local groupWeight = {}
    ---@type { groupKey: string|integer, bandLimitGU: number, innerLimitGU: number }[]
    local entries = {}

    for _, weapon in ipairs(weapons) do
        if weapon then
            local profile = WeaponClassData.forWeapon(weapon)
            if not (hasMainWeapon and profile and profile.antiSwarm) then
                local rawOptimal = (profile and profile.optimal) or ((weapon.range or 4.0) * 0.75)
                local optimalGU = rawOptimal * scale
                local falloffGU = ((profile and profile.falloff) or math.max(0.5, rawOptimal * 0.40)) * scale
                local maxRangeGU = (weapon.range and weapon.range > 0)
                    and (weapon.range * scale)
                    or (optimalGU + falloffGU * 1.5)
                local mountPref = math.max(
                    MIN_ORBIT_RANGE_GU,
                    math.min(optimalGU * OPTIMAL_ORBIT_FRACTION, maxRangeGU * MAX_RANGE_ORBIT_FRACTION)
                )

                local weight = LoadoutRangePolicy.weaponRawDps(weapon)
                if weight <= 0 then weight = 1.0 end

                local groupKey = weapon.id or (profile and profile.key) or weapon.name or "weapon"
                groupWeight[groupKey] = (groupWeight[groupKey] or 0) + weight

                sumWeight = sumWeight + weight
                sumPref = sumPref + mountPref * weight
                sumOpt = sumOpt + optimalGU * weight
                local bandLimitGU = math.min(
                    maxRangeGU * MAX_RANGE_ORBIT_FRACTION,
                    optimalGU + falloffGU * FALLOFF_BAND_LIMIT
                )
                entries[#entries + 1] = {
                    groupKey = groupKey,
                    bandLimitGU = bandLimitGU,
                    innerLimitGU = mountPref,
                }
            end
        end
    end

    if sumWeight <= 0 then
        return nil, 0
    end

    local minMountRange = math.huge
    local minInnerRange = math.huge
    for _, entry in ipairs(entries) do
        local share = (groupWeight[entry.groupKey] or 0) / sumWeight
        if share >= PRIMARY_DPS_SHARE and entry.bandLimitGU < minMountRange then
            minMountRange = entry.bandLimitGU
        end
        if share >= SECONDARY_BATTERY_DPS_SHARE and entry.innerLimitGU < minInnerRange then
            minInnerRange = entry.innerLimitGU
        end
    end

    local weightedPref = sumPref / sumWeight
    local weightedOpt = sumOpt / sumWeight
    if minMountRange < math.huge then
        weightedPref = math.min(weightedPref, minMountRange)
    end
    weightedPref = math.max(MIN_ORBIT_RANGE_GU, weightedPref)

    local innerPref = weightedPref
    if minInnerRange < math.huge then
        innerPref = math.min(innerPref, minInnerRange)
    end
    innerPref = math.max(MIN_ORBIT_RANGE_GU, innerPref)

    return weightedPref, weightedOpt, innerPref
end

---Compute both the opening standoff range and inner full-battery engagement
---range (in GU), weighted optimal range, and shared brawler/standoff doctrine
---flags for `weapons`. Used by both `Modules.NPC.Actions.Attack` and
---`tools/weapon-duel-sim.lua`.
---@param weapons WeaponDefinition[]|nil
---@param rangeScale number|nil optional weaponRange stat multiplier (default 1.0)
---@return number|nil openingRangeGU, number|nil innerRangeGU, number weightedOptGU, boolean isBrawler, boolean isStandoff
function LoadoutRangePolicy.engagementBands(weapons, rangeScale)
    local openingRange, weightedOpt, innerRange = LoadoutRangePolicy.preferredOrbitRange(weapons, rangeScale)
    if not openingRange then
        return nil, nil, 0, false, false
    end
    local inner = innerRange or openingRange
    local scale = (rangeScale and rangeScale > 0) and rangeScale or 1.0
    local isMixedClose = inner < openingRange * MIXED_BAND_RATIO
    local isBrawler = (inner <= BRAWLER_INNER_RANGE_GU and (weightedOpt <= BRAWLER_WEIGHTED_OPT_GU or isMixedClose))
        or scale <= 0.85
    local isStandoff = (not isBrawler) and (weightedOpt >= STANDOFF_WEIGHTED_OPT_GU)
    if isStandoff then
        inner = openingRange
    end
    return openingRange, inner, weightedOpt, isBrawler, isStandoff
end

return LoadoutRangePolicy
