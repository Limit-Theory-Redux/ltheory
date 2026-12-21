-- WeaponSystem submodule: Capacitor
-- Attached onto WeaponSystem by Modules/Constructs/Systems/WeaponSystem.lua.

---@param WeaponSystemClass WeaponSystem
---@param D WeaponSystemDeps
return function(WeaponSystemClass, D)
    -- Declared here so the methods below extend the class
    ---@class WeaponSystem
    local WeaponSystem = WeaponSystemClass
    local WeaponMountSizing = D.WeaponMountSizing
    local ROOT_EPSILON = D.ROOT_EPSILON
    local clamp = D.clamp

---@param ownerKey string|nil
---@return string|nil
local function normalizeReservationOwner(ownerKey)
    if ownerKey == nil then
        return nil
    end
    local normalized = tostring(ownerKey)
    if #normalized == 0 then
        return nil
    end
    return normalized
end

---@param requestId string|nil
---@param ownerKey string|nil
---@return string|nil
local function reservationStorageKey(requestId, ownerKey)
    local normalizedOwner = normalizeReservationOwner(ownerKey)
    if requestId == nil or normalizedOwner == nil then
        return nil
    end
    local normalizedRequest = tostring(requestId)
    return table.concat({
        tostring(#normalizedOwner), normalizedOwner,
        tostring(#normalizedRequest), normalizedRequest,
    }, ":")
end

---@param capacitor WeaponCapacitorComponent
---@param storageKey string
---@param reservation CapacitorReservation
local function setReservation(capacitor, storageKey, reservation)
    capacitor.scopes[storageKey] = reservation
    capacitor:setReservation(assert(reservation.requestId), reservation)
end

---@param capacitor WeaponCapacitorComponent
---@param storageKey string
---@return CapacitorReservation|nil the reservation removed
local function removeReservation(capacitor, storageKey)
    local ledger = capacitor.scopes
    local reservation = ledger[storageKey]
    ledger[storageKey] = nil
    local requestId = reservation and reservation.requestId
    if requestId then
        local visible = capacitor:getReservation(requestId)
        if visible == reservation
            or (visible and visible.storageKey == storageKey)
        then
            capacitor:removeReservation(requestId)
        end
    end
    return reservation
end

-- JIT note: the comparator is made once; a closure made per call is FNEW, which LuaJIT can't compile.
---@param left string
---@param right string
---@return boolean
local function byReservationId(left, right)
    return tostring(left) < tostring(right)
end

---@param ledger table<string, CapacitorReservation>
---@return string[]
local function sortedReservationIds(ledger)
    local ids = {}
    for id in pairs(ledger or {}) do
        table.insert(ids, id)
    end
    table.sort(ids, byReservationId)
    return ids
end

---@param ledger table<string, CapacitorReservation>
---@param bankId string
---@return number
local function reservedAmount(ledger, bankId)
    local amount = 0
    for _, requestId in ipairs(sortedReservationIds(ledger)) do
        local reservation = ledger[requestId]
        for _, allocation in ipairs(reservation.allocations or {}) do
            if tostring(allocation.bankId) == tostring(bankId) then
                amount = amount + allocation.amount
            end
        end
    end
    return amount
end

---@param bank CapacitorBank
---@param weapon WeaponDefinition
---@return boolean
local function bankSupportsWeapon(bank, weapon)
    local supported = bank.supportedSizeClasses
    if not supported or #supported == 0 or weapon.mountSizeClass == nil then
        return true
    end
    local sizeClass = WeaponMountSizing:normalize(weapon.mountSizeClass)
    for _, supportedSizeClass in ipairs(supported) do
        if WeaponMountSizing:normalize(supportedSizeClass) == sizeClass then
            return true
        end
    end
    return false
end

---@param bank CapacitorBank
---@param weapon WeaponDefinition
---@param declarationIndex integer
---@return CapacitorCandidate
local function bankPreference(bank, weapon, declarationIndex)
    local sizeClass = weapon.mountSizeClass and WeaponMountSizing:normalize(weapon.mountSizeClass)
    local supported = bank.supportedSizeClasses
    local exact = 1
    if sizeClass and supported and #supported == 1
        and WeaponMountSizing:normalize(supported[1]) == sizeClass
    then
        exact = 0
    end
    local group = 1
    if weapon.capacitorGroup ~= nil and bank.groupId == weapon.capacitorGroup then
        group = 0
    end
    local flexibility = supported and #supported or math.huge
    return {
        bank = bank,
        exact = exact,
        group = group,
        flexibility = flexibility,
        declarationIndex = declarationIndex,
    }
end

---@param mode integer
---@param weapon WeaponDefinition
---@param capacitor WeaponCapacitorComponent|nil
local function validateCapacityPolicy(mode, weapon, capacitor)
    local policy = weapon.capacityPolicy and weapon.capacityPolicy[mode]
    if capacitor then
        policy = capacitor:getPolicy(mode) or policy
    end
    local policies = Enums.Weapon.CapacityPolicy
    if mode == Enums.Weapon.FireMode.Volley then
        assert(not policy or policy.id == policies.Burst,
            "volley weapon must use burst capacity policy")
    elseif mode == Enums.Weapon.FireMode.Sequence then
        assert(not policy or policy.id == policies.Sustain,
            "sequence weapon must use sustain capacity policy")
    end
end

---@param capacitor WeaponCapacitorComponent|nil
---@param requestId string|nil
---@param ownerKey string|nil
---@return boolean
local function releaseReservation(capacitor, requestId, ownerKey)
    if not capacitor or not requestId then
        return false
    end
    local storageKey = reservationStorageKey(requestId, ownerKey)
    if not storageKey then
        return false
    end
    return removeReservation(capacitor, storageKey) ~= nil
end

---@param capacitor WeaponCapacitorComponent
---@param dt number
function WeaponSystem:rechargeCapacitors(capacitor, dt)
    assert(capacitor and dt >= 0)
    local banks = capacitor:getBanks()
    for _, bank in ipairs(banks) do
        bank.charge = clamp(
            (bank.charge or 0) + (bank.chargeRate or 0) * dt,
            0,
            bank.maxCharge or 0)
    end
    self:refreshCapacitorReservations(capacitor)
end

---@param capacitor WeaponCapacitorComponent
---@param cost number
---@return boolean
function WeaponSystem:dischargeCapacitors(capacitor, cost)
    assert(capacitor and cost >= 0)
    if cost == 0 then
        return true
    end
    local banks = capacitor:getBanks()
    local ledger = capacitor.scopes
    local available = 0
    for _, bank in ipairs(banks) do
        available = available + math.max(0,
            (bank.charge or 0) - reservedAmount(ledger, bank.id))
    end
    if available + ROOT_EPSILON < cost then
        return false
    end
    ---@type number
    local remaining = cost
    for _, bank in ipairs(banks) do
        local free = math.max(0,
            (bank.charge or 0) - reservedAmount(ledger, bank.id))
        ---@type number
        local used = free < remaining and free or remaining
        bank.charge = bank.charge - used
        remaining = remaining - used
        if remaining <= ROOT_EPSILON then
            break
        end
    end
    return true
end

---@param capacitor WeaponCapacitorComponent
function WeaponSystem:refreshCapacitorReservations(capacitor)
    if not capacitor then
        return
    end
    local ledger = capacitor.scopes
    local requestIds = sortedReservationIds(ledger)
    for _, storageKey in ipairs(requestIds) do
        local reservation = ledger[storageKey]
        if reservation and reservation.mode and reservation.weaponByMount then
            self:reserveFirePlan(
                reservation.mode,
                {
                    shots = reservation.shots or {},
                    nextIndex = reservation.nextIndex,
                },
                reservation.weaponByMount,
                capacitor,
                reservation.requestId,
                reservation.ownerKey)
        end
    end
end

---@param mode integer
---@param plan WeaponFirePlan
---@param weaponByMount table<string, WeaponDefinition>
---@param capacitor WeaponCapacitorComponent|nil
---@param requestId string|nil
---@param ownerKey string|nil
---@return CapacitorReservation
function WeaponSystem:reserveFirePlan(mode, plan, weaponByMount, capacitor, requestId, ownerKey)
    assert(mode and plan and weaponByMount)
    local demands = {} ---@type CapacitorDemand[]
    local selectedShots = {} ---@type string[]
    local selectedWeapons = {} ---@type table<string, WeaponDefinition>
    local required = 0
    for order, mountId in ipairs(plan.shots or {}) do
        if mode == Enums.Weapon.FireMode.Sequence and order > 1 then
            break
        end
        table.insert(selectedShots, mountId)
        local weapon = weaponByMount[mountId]
        assert(weapon, "missing weapon for capacitor plan mount: " .. tostring(mountId))
        selectedWeapons[mountId] = weapon
        validateCapacityPolicy(mode, weapon, capacitor)
        local amount = math.max(0, weapon.capacitorCost or 0)
        if amount > ROOT_EPSILON then
            table.insert(demands, {
                mountId = mountId,
                amount = amount,
                order = order,
                sizeClass = weapon.mountSizeClass,
                weapon = weapon,
                candidates = {},
                remaining = amount,
            })
            required = required + amount
        end
    end

    if not capacitor then
        return {
            ready = true,
            required = required,
            allocated = required,
            reservationId = nil,
            demands = demands,
            shots = selectedShots,
        }
    end
    requestId = tostring(requestId or capacitor:nextReservationId("weapon"))
    local normalizedOwnerKey = normalizeReservationOwner(ownerKey)
    if #demands == 0 then
        local storageKey = reservationStorageKey(requestId, normalizedOwnerKey)
        if storageKey then
            removeReservation(capacitor, storageKey)
        end
        return {
            ready = true,
            required = required,
            allocated = required,
            reservationId = nil,
            demands = demands,
            shots = selectedShots,
        }
    end
    assert(normalizedOwnerKey,
        "capacitor reservations require a non-empty owner key")
    local storageKey = assert(reservationStorageKey(requestId, normalizedOwnerKey))

    local banks = capacitor:getBanks()
    local ledger = capacitor.scopes
    removeReservation(capacitor, storageKey)

    for _, demand in ipairs(demands) do
        for declarationIndex, bank in ipairs(banks) do
            if bankSupportsWeapon(bank, demand.weapon) then
                table.insert(demand.candidates,
                    bankPreference(bank, demand.weapon, declarationIndex))
            end
        end
        table.sort(demand.candidates, function(left, right)
            if left.exact ~= right.exact then
                return left.exact < right.exact
            end
            if left.group ~= right.group then
                return left.group < right.group
            end
            if left.flexibility ~= right.flexibility then
                return left.flexibility < right.flexibility
            end
            if tostring(left.bank.id) ~= tostring(right.bank.id) then
                return tostring(left.bank.id) < tostring(right.bank.id)
            end
            return left.declarationIndex < right.declarationIndex
        end)
    end

    table.sort(demands, function(left, right)
        if #left.candidates ~= #right.candidates then
            return #left.candidates < #right.candidates
        end
        local leftSize = left.sizeClass and (WeaponMountSizing:order(left.sizeClass) or 0) or 0
        local rightSize = right.sizeClass and (WeaponMountSizing:order(right.sizeClass) or 0) or 0
        if leftSize ~= rightSize then
            return leftSize > rightSize
        end
        return left.order < right.order
    end)

    local allocations = {} ---@type CapacitorAllocation[]
    local allocatedByBank = {} ---@type table<string, number>
    local allocated = 0
    for _, demand in ipairs(demands) do
        local remaining = demand.amount
        for _, candidate in ipairs(demand.candidates) do
            local bank = candidate.bank
            local bankId = tostring(bank.id)
            local free = math.max(0, (bank.charge or 0)
                - reservedAmount(ledger, bankId)
                - (allocatedByBank[bankId] or 0))
            if free > ROOT_EPSILON then
                ---@type number
                local amount = math.min(free, remaining)
                table.insert(allocations, {
                    mountId = demand.mountId,
                    bankId = bankId,
                    amount = amount,
                })
                allocatedByBank[bankId] = (allocatedByBank[bankId] or 0) + amount
                allocated = allocated + amount
                remaining = remaining - amount
                if remaining <= ROOT_EPSILON then
                    break
                end
            end
        end
        demand.remaining = remaining
    end

    local ready = true
    for _, demand in ipairs(demands) do
        if demand.remaining > ROOT_EPSILON then
            ready = false
            break
        end
    end
    ---@type CapacitorReservation
    local reservation = {
        requestId = requestId,
        ownerKey = normalizedOwnerKey,
        storageKey = storageKey,
        mode = mode,
        nextIndex = plan.nextIndex,
        shots = selectedShots,
        weaponByMount = selectedWeapons,
        demands = demands,
        allocations = allocations,
        required = required,
        allocated = allocated,
        ready = ready,
    }
    setReservation(capacitor, storageKey, reservation)
    return reservation
end

---@param capacitor WeaponCapacitorComponent
---@param requestId string
---@param ownerKey string
---@return boolean
function WeaponSystem:commitFireReservation(capacitor, requestId, ownerKey)
    if not capacitor or not requestId then
        return true
    end
    local storageKey = reservationStorageKey(requestId, ownerKey)
    if not storageKey then
        return false
    end
    local ledger = capacitor.scopes
    local reservation = ledger[storageKey]
    if not reservation
        or reservation.ownerKey ~= normalizeReservationOwner(ownerKey)
        or not reservation.ready
    then
        return false
    end
    local banks = capacitor:getBanks()
    ---@type table<string, CapacitorBank>
    local bankById = {}
    for _, bank in ipairs(banks) do
        bankById[tostring(bank.id)] = bank
    end
    ---@type table<string, number>
    local requiredByBank = {}
    for _, allocation in ipairs(reservation.allocations or {}) do
        local bankId = tostring(allocation.bankId)
        local bank = bankById[bankId]
        if not bank then
            return false
        end
        requiredByBank[bankId] = (requiredByBank[bankId] or 0) + allocation.amount
    end
    for bankId, amount in pairs(requiredByBank) do
        local bank = bankById[bankId]
        if (bank.charge or 0) + ROOT_EPSILON < amount then
            return false
        end
    end
    for _, allocation in ipairs(reservation.allocations or {}) do
        local bank = bankById[tostring(allocation.bankId)]
        bank.charge = math.max(0, bank.charge - allocation.amount)
    end
    removeReservation(capacitor, storageKey)
    return true
end

---@param capacitor WeaponCapacitorComponent
---@param requestId string
---@param ownerKey string
---@return boolean
function WeaponSystem:releaseFireReservation(capacitor, requestId, ownerKey)
    return releaseReservation(capacitor, requestId, ownerKey)
end

---@param state WeaponBattery
---@return string
function WeaponSystem:getStateCapacitorRequestId(state)
    if not state.weaponCapacitorRequestId then
        local ownerKey = state.capacitorOwnerKey or state.name or "weapon-state"
        state.weaponCapacitorRequestId = "weapon:" .. tostring(ownerKey)
    end
    return state.weaponCapacitorRequestId
end

---@param state WeaponBattery|nil
function WeaponSystem:releaseStateCapacitorReservation(state)
    local requestId = state and state.weaponCapacitorRequestId
    if state and state.weaponCapacitor and requestId then
        self:releaseFireReservation(
            state.weaponCapacitor,
            requestId,
            state.capacitorOwnerKey or requestId)
    end
end

---@param state WeaponBattery
---@param mode integer
---@param plan WeaponFirePlan|nil
---@param weaponByMount table<string, WeaponDefinition>
---@return boolean
function WeaponSystem:fundStateFirePlan(state, mode, plan, weaponByMount)
    if not plan or #(plan.shots or {}) == 0 then
        self:releaseStateCapacitorReservation(state)
        return false
    end
    if not state.weaponCapacitor then
        return true
    end
    local requestId = self:getStateCapacitorRequestId(state)
    local reservation = self:reserveFirePlan(
        mode,
        plan,
        weaponByMount,
        state.weaponCapacitor,
        requestId,
        state.capacitorOwnerKey or requestId)
    if not reservation.ready then
        return false
    end
    return self:commitFireReservation(
        state.weaponCapacitor,
        requestId,
        state.capacitorOwnerKey or requestId)
end

---@param mode integer
---@param plan WeaponFirePlan
---@param weaponByMount table<string, WeaponDefinition>
---@param capacitor WeaponCapacitorComponent|nil
---@return WeaponFirePlan
function WeaponSystem:gateFirePlan(mode, plan, weaponByMount, capacitor)
    assert(mode and plan and weaponByMount)
    if not capacitor then
        return plan
    end
    local requestId = capacitor:nextReservationId("gate")
    local reservation = self:reserveFirePlan(
        mode, plan, weaponByMount, capacitor, requestId, "gateFirePlan")
    if not reservation.ready then
        self:releaseFireReservation(capacitor, requestId, "gateFirePlan")
        local denied = {}
        for _, mountId in ipairs(plan.shots or {}) do
            table.insert(denied, mountId)
        end
        return {
            shots = {},
            nextIndex = plan.startIndex or plan.nextIndex,
            denied = denied,
        }
    end
    assert(self:commitFireReservation(capacitor, requestId, "gateFirePlan"),
        "ready capacitor reservation failed to commit")
    return {
        shots = reservation.shots or plan.shots,
        nextIndex = plan.nextIndex,
        denied = {},
    }
end
end
