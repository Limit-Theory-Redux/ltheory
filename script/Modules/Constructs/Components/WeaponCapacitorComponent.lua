local Component = require("Core.ECS.Component")
local WeaponMountSizing = require("Shared.Helpers.WeaponMountSizing")

---@param value string|string[]|nil
---@return string[]|nil
local function normalizeSupportedSizes(value)
    if value == nil then
        return nil
    end
    if type(value) == "string" then
        value = { value }
    end
    assert(type(value) == "table", "capacitor supportedSizeClasses must be a table or size string")
    ---@type string[]
    local result = {}
    ---@type table<string, boolean>
    local seen = {}
    for _, sizeClass in ipairs(value) do
        local normalized = assert(WeaponMountSizing:normalize(sizeClass))
        assert(not seen[normalized], "duplicate capacitor supported size class: " .. normalized)
        seen[normalized] = true
        table.insert(result, normalized)
    end
    assert(#result > 0, "capacitor supportedSizeClasses cannot be empty")
    return result
end

--- One bank of a ship's capacitor: charge its weapons draw on.
---@class (exact) CapacitorBank
---@field id string
---@field groupId integer|nil Enums.Weapon.CapacitorGroup: the weapons it prefers
---@field supportedSizeClasses string[]|nil the mount sizes it feeds (nil: any)
---@field charge number
---@field maxCharge number
---@field chargeRate number a second
---@field declarationIndex integer

--- A volley or sequence's shots, by mount id, in firing order.
---@class (exact) WeaponFirePlan
---@field shots string[]
---@field nextIndex integer|nil where a sequence goes on from
---@field startIndex integer|nil
---@field denied string[]|nil the shots the capacitor could not fund

---@class (exact) CapacitorAllocation
---@field mountId string
---@field bankId string
---@field amount number

---@class (exact) CapacitorCandidate
---@field bank CapacitorBank
---@field bankId string|nil
---@field exact integer 0: the bank feeds just this size
---@field group integer 0: the bank is of the weapon's group
---@field flexibility number how many sizes it feeds
---@field declarationIndex integer

---@class (exact) CapacitorDemand
---@field mountId string
---@field amount number
---@field order integer
---@field sizeClass string|nil
---@field sizeOrder integer|nil
---@field weapon WeaponDefinition
---@field candidates CapacitorCandidate[]
---@field remaining number

--- Charge set aside for a fire plan until it is fired or released.
---@class (exact) CapacitorReservation
---@field requestId string|nil
---@field ownerKey string|nil
---@field storageKey string|nil
---@field mode integer|nil
---@field nextIndex integer|nil
---@field shots string[]
---@field weaponByMount table<string, WeaponDefinition>|nil
---@field demands CapacitorDemand[]
---@field allocations CapacitorAllocation[]|nil
---@field required number
---@field allocated number
---@field ready boolean

---@alias WeaponCapacitorBankSpec { id?: string|number, groupId?: integer, supportedSizeClasses?: string|string[], charge?: number, maxCharge?: number, chargeRate?: number }
---@alias WeaponCapacitorConfig WeaponCapacitorBankSpec[]|{ banks?: WeaponCapacitorBankSpec[], policies?: table<integer, { id: integer }> }

---@param self WeaponCapacitorComponent
---@param config? WeaponCapacitorConfig
local function initWeaponCapacitorComponent(self, config)
    self:setComponentName("WeaponCapacitor")
    config = config or {}
    ---@type { id?: string|number, groupId?: integer, supportedSizeClasses?: string|string[], charge?: number, maxCharge?: number, chargeRate?: number }[]
    local bankSpecs = config.banks or config
    self.banks = {}
    self.banksById = {}
    self.banksByGroup = {}
    self.reservations = {}
    self.scopes = {}
    self.reservationSerial = 0

    for index, spec in ipairs(bankSpecs or {}) do
        assert(type(spec) == "table", "capacitor bank definition must be a table")
        if spec.id ~= nil then
            assert(type(spec.id) == "string" or type(spec.id) == "number",
                "capacitor bank id must be a string or number when provided")
        end
        local id = tostring(spec.id or ("bank_" .. tostring(index)))
        assert(id ~= "", "capacitor bank id cannot be empty")
        assert(not self.banksById[id], "duplicate capacitor bank id: " .. id)

        local maxCharge = math.max(0, spec.maxCharge or 0)
        local charge = spec.charge
        if charge == nil then
            charge = maxCharge
        end
        ---@type CapacitorBank
        local bank = {
            id = id,
            groupId = spec.groupId,
            supportedSizeClasses = normalizeSupportedSizes(spec.supportedSizeClasses),
            charge = math.max(0, math.min(maxCharge, charge)),
            maxCharge = maxCharge,
            chargeRate = math.max(0, spec.chargeRate or 0),
            declarationIndex = index,
        }
        local groupId = bank.groupId
        if groupId ~= nil then
            assert(type(groupId) == "number" and groupId > 0,
                "capacitor bank groupId must be a positive integer enum")
            assert(math.floor(groupId) == groupId,
                "capacitor bank groupId must be a positive integer enum")
            self.banksByGroup[groupId] = self.banksByGroup[groupId] or {}
            table.insert(self.banksByGroup[groupId], bank)
        end
        self.banksById[id] = bank
        table.insert(self.banks, bank)
    end
    self.policies = config.policies or {}
end

---@class (exact) WeaponCapacitorComponent: Component
---@field banks CapacitorBank[]
---@field banksById table<string, CapacitorBank>
---@field banksByGroup table<integer, CapacitorBank[]>
---@field reservations table<string, CapacitorReservation> by request id
---@field scopes table<string, CapacitorReservation> by owner and request (WeaponSystem's ledger)
---@field reservationSerial integer
---@field policies table<integer, { id: integer }> by fire mode
---@overload fun(config?: WeaponCapacitorConfig): WeaponCapacitorComponent
local WeaponCapacitorComponent = Subclass("WeaponCapacitorComponent", Component, initWeaponCapacitorComponent)

---@param groupId integer|nil
---@return CapacitorBank[]
function WeaponCapacitorComponent:getBanks(groupId)
    if groupId ~= nil then
        return self.banksByGroup[groupId] or {}
    end
    return self.banks
end

---@param id string|integer
---@return CapacitorBank|nil
function WeaponCapacitorComponent:getBank(id)
    return self.banksById[tostring(id)]
end

---@return table<string, CapacitorReservation>
function WeaponCapacitorComponent:getReservations()
    return self.reservations
end

---@param id string
---@return CapacitorReservation|nil
function WeaponCapacitorComponent:getReservation(id)
    return self.reservations[id]
end

---@param id string
---@param reservation CapacitorReservation
function WeaponCapacitorComponent:setReservation(id, reservation)
    assert(id ~= nil and reservation ~= nil)
    self.reservations[id] = reservation
end

---@param id string
---@return CapacitorReservation|nil
function WeaponCapacitorComponent:removeReservation(id)
    local reservation = self.reservations[id]
    self.reservations[id] = nil
    return reservation
end

---@param prefix string|nil
---@return string
function WeaponCapacitorComponent:nextReservationId(prefix)
    self.reservationSerial = self.reservationSerial + 1
    return (prefix or "capacitor") .. ":" .. tostring(self.reservationSerial)
end

---@return table<integer, { id: integer }>
function WeaponCapacitorComponent:getPolicies()
    return self.policies
end

---@param mode integer
---@return { id: integer }|nil
function WeaponCapacitorComponent:getPolicy(mode)
    return self.policies[mode]
end

return WeaponCapacitorComponent
