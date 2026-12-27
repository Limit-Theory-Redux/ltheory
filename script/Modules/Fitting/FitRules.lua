---What fits where, from the slot rules (`FittingData`): a module fits a slot whose type takes its module
---type and whose size is its own or larger, with no penalty for a smaller module; a weapon fits a mount
---whose type takes its family, by the same size rule. And the rules that give a hull its slots: its size
---class from its length, its internal slots by its blueprint, and their size.
---Design: doc/script/fitting.md

local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")

local FitRules = {}

---A size's rank: sm 1, m 2, l 3, xl 4.
---@param size string
---@return integer
function FitRules.sizeRank(size)
    return WeaponMountSizing:order(size)
end

---Does a slot of `slotType` take `what` (a module type or a weapon family)?
---@param data FittingTables
---@param slotType string
---@param what string
---@return boolean
function FitRules.takes(data, slotType, what)
    local entry = data.slotTypes[slotType]
    return entry ~= nil and entry.takes[what] == true
end

---Does `module` fit `slot`? With why not when it doesn't.
---@param data FittingTables
---@param slot HullSlot
---@param module ShipModule
---@return boolean
---@return string|nil why
function FitRules.fits(data, slot, module)
    if not FitRules.takes(data, slot.type, module.type) then
        return false, string.format("%s slots take no %s", slot.type, module.type)
    end
    if FitRules.sizeRank(module.size) > FitRules.sizeRank(slot.size) then
        return false, string.format("%s modules are too big for %s slots", module.size, slot.size)
    end
    return true, nil
end

---A weapon definition's family (`Enums.Weapon.Family`): its own, a launcher's missile, else by the
---capacitor group it fires from.
---@param weapon table A `WeaponDefinition` or a procedural weapon
---@return string|nil
function FitRules.weaponFamily(weapon)
    if weapon.family then return weapon.family end
    if weapon.launcherFamilyId == Enums.Weapon.LauncherFamily.Missile then return Enums.Weapon.Family.Missile end
    if weapon.capacitorGroup == Enums.Weapon.CapacitorGroup.Laser then return Enums.Weapon.Family.Laser end
    if weapon.capacitorGroup == Enums.Weapon.CapacitorGroup.Plasma then return Enums.Weapon.Family.Plasma end
    return nil
end

---Does `weapon` fit the mount `slot`? With why not when it doesn't.
---@param data FittingTables
---@param slot HullSlot
---@param weapon table
---@return boolean
---@return string|nil why
function FitRules.fitsWeapon(data, slot, weapon)
    local family = FitRules.weaponFamily(weapon)
    if not family or not FitRules.takes(data, slot.type, family) then
        return false, string.format("%s mounts take no %s weapons", slot.type, tostring(family))
    end
    if not WeaponMountSizing:fits(slot.size, weapon.mountSizeClass) then
        return false, string.format("%s weapons are too big for %s mounts", tostring(weapon.mountSizeClass), slot.size)
    end
    return true, nil
end

---A hull's size class from its length: 0 about `baseLengthM` long and below, one more for each
---doubling.
---@param data FittingTables
---@param lengthM number
---@return integer
function FitRules.sizeClassOf(data, lengthM)
    if not lengthM or lengthM <= 0 then return 0 end
    local doublings = math.log(lengthM / data.baseLengthM) / math.log(2)
    return math.max(0, math.floor(doublings + 0.5))
end

---The types of a hull's internal slots, in order: the reserved ones of its kind, then its blueprint's;
---a hull without a blueprint in the data has as many as its size class gives, of its kind's further
---types in turn.
---@param data FittingTables
---@param sizeClass integer
---@param hullKind string ship or station
---@param blueprint string|nil A ship kind's name, or `Player`
---@return string[]
function FitRules.internalSlotTypes(data, sizeClass, hullKind, blueprint)
    local reserved = assert(data.reserved[hullKind], "FitRules: no hull kind " .. tostring(hullKind))
    local types = {}
    for i, slotType in ipairs(reserved) do types[i] = slotType end
    local own = blueprint and data.byBlueprint[blueprint]
    if own then
        for _, slotType in ipairs(own) do types[#types + 1] = slotType end
        return types
    end
    local further = data.further[hullKind]
    local count = math.max(data.least, #reserved + data.perSizeClass * sizeClass)
    for i = 1, count - #reserved do types[#types + 1] = further[(i - 1) % #further + 1] end
    return types
end

---The free one of `slots` that `module` fits and that takes the fewest other things: a slot of its own
---type before one that takes several, the first of them in the list. Nil when there is none.
---@param data FittingTables
---@param slots HullSlot[]
---@param module ShipModule|ModuleDesign
---@param isFree fun(slot: HullSlot): boolean
---@return HullSlot|nil
function FitRules.slotFor(data, slots, module, isFree)
    local best, breadth = nil, math.huge
    for _, slot in ipairs(slots) do
        local takes = data.slotTypes[slot.type].breadth
        if takes < breadth and isFree(slot) and FitRules.fits(data, slot, module) then best, breadth = slot, takes end
    end
    return best
end

---The size of a hull's engine and internal slots.
---@param data FittingTables
---@param sizeClass integer
---@return string
function FitRules.slotSize(data, sizeClass)
    local sizes = data.slotSizes
    return sizes[math.min(sizeClass + 1, #sizes)]
end

---A weapon mount's slot type, by its role.
---@param data FittingTables
---@param role string|nil
---@return string
function FitRules.mountType(data, role)
    return (role and data.mountTypes[role]) or data.mountTypes.default
end

return FitRules
