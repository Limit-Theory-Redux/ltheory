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

---@class CapacitorCandidate
---@field bankId string|nil

---@class CapacitorDemand
---@field sizeOrder integer|nil

---@param ownerKey string|nil
---@return string|nil
local function normalizeReservationOwner(ownerKey)
    if ownerKey == nil then
        return nil
    end
    local normalized = type(ownerKey) == "string" and ownerKey or tostring(ownerKey)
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
    local normalizedRequest = type(requestId) == "string" and requestId or tostring(requestId)
    return tostring(#normalizedOwner)
        .. ":" .. normalizedOwner
        .. ":" .. tostring(#normalizedRequest)
        .. ":" .. normalizedRequest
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

-- JIT note: top-level comparators avoid per-call FNEW closure allocation and trace aborts.
---@param left string
---@param right string
---@return boolean
local function byReservationId(left, right)
    return tostring(left) < tostring(right)
end

---@param left CapacitorCandidate
---@param right CapacitorCandidate
---@return boolean
local function byCandidatePreference(left, right)
    if left.exact ~= right.exact then
        return left.exact < right.exact
    end
    if left.group ~= right.group then
        return left.group < right.group
    end
    if left.flexibility ~= right.flexibility then
        return left.flexibility < right.flexibility
    end
    local leftId = left.bankId or tostring(left.bank.id)
    local rightId = right.bankId or tostring(right.bank.id)
    if leftId ~= rightId then
        return leftId < rightId
    end
    return left.declarationIndex < right.declarationIndex
end

---@param left CapacitorDemand
---@param right CapacitorDemand
---@return boolean
local function byDemandPriority(left, right)
    local leftCount = #left.candidates
    local rightCount = #right.candidates
    if leftCount ~= rightCount then
        return leftCount < rightCount
    end
    local leftSize = left.sizeOrder
        or (left.sizeClass and (WeaponMountSizing:order(left.sizeClass) or 0) or 0)
    local rightSize = right.sizeOrder
        or (right.sizeClass and (WeaponMountSizing:order(right.sizeClass) or 0) or 0)
    if leftSize ~= rightSize then
        return leftSize > rightSize
    end
    return left.order < right.order
end

---@param ledger table<string, CapacitorReservation>
---@return string[]
local function sortedReservationIds(ledger)
    ---@type string[]
    local ids = {}
    for id in pairs(ledger or {}) do
        ids[#ids + 1] = id
    end
    if #ids > 1 then
        table.sort(ids, byReservationId)
    end
    return ids
end

-- Module-level scratch tables reused across non-reentrant capacitor calls and
-- cleared with numeric loops before returning to avoid per-tick/per-shot GC churn.
---@type table<string, number>
local scratchReservedByBank = {}
---@type string[]
local scratchReservedIds = {}

---@type table<string, number>
local scratchAllocatedByBank = {}
---@type string[]
local scratchAllocatedIds = {}

---@type table<string, CapacitorBank>
local scratchBankById = {}
---@type string[]
local scratchBankIds = {}

---@type table<string, number>
local scratchRequiredByBank = {}
---@type string[]
local scratchRequiredIds = {}

---@param ledger table<string, CapacitorReservation>|nil
---@return integer reservedCount
local function populateReservedByBank(ledger)
    if not ledger or next(ledger) == nil then
        return 0
    end
    local count = 0
    for _, reservation in pairs(ledger) do
        local allocations = reservation.allocations
        if allocations then
            for i = 1, #allocations do
                local allocation = allocations[i]
                local rawBankId = allocation.bankId
                local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
                local prev = scratchReservedByBank[bankId]
                if prev == nil then
                    count = count + 1
                    scratchReservedIds[count] = bankId
                    scratchReservedByBank[bankId] = allocation.amount
                else
                    scratchReservedByBank[bankId] = prev + allocation.amount
                end
            end
        end
    end
    return count
end

---@param count integer
local function clearReservedScratch(count)
    for i = 1, count do
        local bankId = scratchReservedIds[i]
        rawset(scratchReservedByBank, bankId, nil)
        rawset(scratchReservedIds, i, nil)
    end
end

---@param count integer
local function clearAllocatedScratch(count)
    for i = 1, count do
        local bankId = scratchAllocatedIds[i]
        rawset(scratchAllocatedByBank, bankId, nil)
        rawset(scratchAllocatedIds, i, nil)
    end
end

---@param bankCount integer
---@param requiredCount integer
local function clearCommitScratch(bankCount, requiredCount)
    for i = 1, bankCount do
        local bankId = scratchBankIds[i]
        rawset(scratchBankById, bankId, nil)
        rawset(scratchBankIds, i, nil)
    end
    for i = 1, requiredCount do
        local bankId = scratchRequiredIds[i]
        rawset(scratchRequiredByBank, bankId, nil)
        rawset(scratchRequiredIds, i, nil)
    end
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
    local rawBankId = bank.id
    local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
    return {
        bank = bank,
        bankId = bankId,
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
    for i = 1, #banks do
        local bank = banks[i]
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
    local bankCount = #banks
    local reservedCount = populateReservedByBank(capacitor.scopes)
    local available = 0
    for i = 1, bankCount do
        local bank = banks[i]
        local reserved = 0
        if reservedCount > 0 then
            local rawBankId = bank.id
            local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
            reserved = scratchReservedByBank[bankId] or 0
        end
        available = available + math.max(0, (bank.charge or 0) - reserved)
    end
    if available + ROOT_EPSILON < cost then
        if reservedCount > 0 then
            clearReservedScratch(reservedCount)
        end
        return false
    end
    ---@type number
    local remaining = cost
    for i = 1, bankCount do
        local bank = banks[i]
        local reserved = 0
        if reservedCount > 0 then
            local rawBankId = bank.id
            local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
            reserved = scratchReservedByBank[bankId] or 0
        end
        local free = math.max(0, (bank.charge or 0) - reserved)
        ---@type number
        local used = free < remaining and free or remaining
        bank.charge = bank.charge - used
        remaining = remaining - used
        if remaining <= ROOT_EPSILON then
            break
        end
    end
    if reservedCount > 0 then
        clearReservedScratch(reservedCount)
    end
    return true
end

---@param capacitor WeaponCapacitorComponent
function WeaponSystem:refreshCapacitorReservations(capacitor)
    if not capacitor then
        return
    end
    local ledger = capacitor.scopes
    if not ledger or next(ledger) == nil then
        return
    end
    local requestIds = sortedReservationIds(ledger)
    for i = 1, #requestIds do
        local storageKey = requestIds[i]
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
            local sizeClass = weapon.mountSizeClass
            local sizeOrder = sizeClass and (WeaponMountSizing:order(sizeClass) or 0) or 0
            demands[#demands + 1] = {
                mountId = mountId,
                amount = amount,
                order = order,
                sizeClass = sizeClass,
                sizeOrder = sizeOrder,
                weapon = weapon,
                candidates = {},
                remaining = amount,
            }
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

    local bankCount = #banks
    local demandCount = #demands
    for i = 1, demandCount do
        local demand = demands[i]
        local candidates = demand.candidates
        for declarationIndex = 1, bankCount do
            local bank = banks[declarationIndex]
            if bankSupportsWeapon(bank, demand.weapon) then
                candidates[#candidates + 1] = bankPreference(bank, demand.weapon, declarationIndex)
            end
        end
        if #candidates > 1 then
            table.sort(candidates, byCandidatePreference)
        end
    end

    if demandCount > 1 then
        table.sort(demands, byDemandPriority)
    end

    local reservedCount = populateReservedByBank(ledger)
    local allocations = {} ---@type CapacitorAllocation[]
    local allocatedCount = 0
    local allocated = 0
    for i = 1, demandCount do
        local demand = demands[i]
        local remaining = demand.amount
        local candidates = demand.candidates
        for c = 1, #candidates do
            local candidate = candidates[c]
            local bank = candidate.bank
            local bankId = candidate.bankId or tostring(bank.id)
            local reserved = reservedCount > 0 and (scratchReservedByBank[bankId] or 0) or 0
            local free = math.max(0, (bank.charge or 0)
                - reserved
                - (scratchAllocatedByBank[bankId] or 0))
            if free > ROOT_EPSILON then
                ---@type number
                local amount = free < remaining and free or remaining
                allocations[#allocations + 1] = {
                    mountId = demand.mountId,
                    bankId = bankId,
                    amount = amount,
                }
                local prevAllocated = scratchAllocatedByBank[bankId]
                if prevAllocated == nil then
                    allocatedCount = allocatedCount + 1
                    scratchAllocatedIds[allocatedCount] = bankId
                    scratchAllocatedByBank[bankId] = amount
                else
                    scratchAllocatedByBank[bankId] = prevAllocated + amount
                end
                allocated = allocated + amount
                remaining = remaining - amount
                if remaining <= ROOT_EPSILON then
                    break
                end
            end
        end
        demand.remaining = remaining
    end
    if reservedCount > 0 then
        clearReservedScratch(reservedCount)
    end
    if allocatedCount > 0 then
        clearAllocatedScratch(allocatedCount)
    end

    local ready = true
    for i = 1, demandCount do
        if demands[i].remaining > ROOT_EPSILON then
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
    local normalizedOwner = normalizeReservationOwner(ownerKey)
    local storageKey = reservationStorageKey(requestId, normalizedOwner)
    if not storageKey then
        return false
    end
    local ledger = capacitor.scopes
    local reservation = ledger[storageKey]
    if not reservation
        or reservation.ownerKey ~= normalizedOwner
        or not reservation.ready
    then
        return false
    end
    local banks = capacitor:getBanks()
    local bankCount = #banks
    for i = 1, bankCount do
        local bank = banks[i]
        local rawBankId = bank.id
        local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
        scratchBankById[bankId] = bank
        scratchBankIds[i] = bankId
    end
    local allocations = reservation.allocations
    local requiredCount = 0
    if allocations then
        local allocationCount = #allocations
        for i = 1, allocationCount do
            local allocation = allocations[i]
            local rawBankId = allocation.bankId
            local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
            local bank = scratchBankById[bankId]
            if not bank then
                clearCommitScratch(bankCount, requiredCount)
                return false
            end
            local prev = scratchRequiredByBank[bankId]
            if prev == nil then
                requiredCount = requiredCount + 1
                scratchRequiredIds[requiredCount] = bankId
                scratchRequiredByBank[bankId] = allocation.amount
            else
                scratchRequiredByBank[bankId] = prev + allocation.amount
            end
        end
        for i = 1, requiredCount do
            local bankId = scratchRequiredIds[i]
            local bank = scratchBankById[bankId]
            local amount = scratchRequiredByBank[bankId]
            if (bank.charge or 0) + ROOT_EPSILON < amount then
                clearCommitScratch(bankCount, requiredCount)
                return false
            end
        end
        for i = 1, allocationCount do
            local allocation = allocations[i]
            local rawBankId = allocation.bankId
            local bankId = type(rawBankId) == "string" and rawBankId or tostring(rawBankId)
            local bank = scratchBankById[bankId]
            bank.charge = math.max(0, bank.charge - allocation.amount)
        end
    end
    clearCommitScratch(bankCount, requiredCount)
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
