---Deduplicated store for procedurally generated content records.
---Records are keyed by ProceduralContentIdentity.canonicalKey, so a generator
---run twice for the same identity returns the first record; snapshot() and
---restoreSnapshot() support replaying catalog state (tests, saves).
--- A registered record: whatever the generator made, with its identity.
---@class (exact) ProceduralCatalogRecord
---@field ref ProceduralContentIdentity
---@field canonicalKey string
---@field kind? string|integer
---@field schemaVersion? integer
---@field name? string
---@field stats? table<string, number>
---@field fingerprint? string

---@class (exact) ProceduralCatalog
---@field _records table<string, ProceduralCatalogRecord> by canonical key: each a generator's own record, with `ref` and `canonicalKey` set
---@field _weapons table<string, WeaponDefinition> by canonical key: weapon records registered via registerWeapon or restored from weapon snapshots
---@field _order string[] the keys, in the order they were registered
local ProceduralCatalog = {
    _records = {},
    _weapons = {},
    _order = {},
}

---@generic T
---@param value T
---@return T
local function copyTable(value)
    if rawtype(value) ~= "table" then
        return value
    end
    local result = {}
    for key, entry in pairs(value) do
        rawset(result, key, copyTable(entry))
    end
    return result
end

---@generic T
---@param identity ProceduralContentIdentity
---@param record T
---@return T
function ProceduralCatalog:register(identity, record)
    assert(type(identity) == "table" and type(identity.canonicalKey) == "string")
    assert(type(record) == "table", "procedural catalog record must be a table")
    local key = identity.canonicalKey
    assert(self._records[key] == nil,
        "duplicate procedural content key: " .. key)
    record.ref = identity
    record.canonicalKey = key
    rawset(self._records, key, record)
    if identity.domain == "weapon" or rawget(record, "kind") == "procedural-weapon" then
        rawset(self._weapons, key, record)
    end
    table.insert(self._order, key)
    return record
end

---@param identity ProceduralContentIdentity
---@param weapon WeaponDefinition
---@return WeaponDefinition
function ProceduralCatalog:registerWeapon(identity, weapon)
    local registered = self:register(identity, weapon)
    self._weapons[identity.canonicalKey] = registered
    return registered
end

---@param ref ProceduralContentRef|string
---@return WeaponDefinition|ProceduralCatalogRecord|nil
function ProceduralCatalog:resolve(ref)
    local key = type(ref) == "table" and ref.canonicalKey or ref
    if type(key) ~= "string" then
        return nil
    end
    return self._records[key]
end

---@param ref ProceduralContentRef|string
---@return WeaponDefinition|nil
function ProceduralCatalog:resolveWeapon(ref)
    local key = type(ref) == "table" and ref.canonicalKey or ref
    if type(key) ~= "string" then
        return nil
    end
    return self._weapons[key]
end

---@param ref ProceduralContentRef|string
---@return boolean
function ProceduralCatalog:has(ref)
    return self:resolve(ref) ~= nil
end

---@return string[]
function ProceduralCatalog:getKeys()
    ---@type string[]
    local keys = {}
    for index, key in ipairs(self._order) do
        keys[index] = key
    end
    return keys
end

---@param record WeaponDefinition|ProceduralCatalogRecord
---@return WeaponDefinition|ProceduralCatalogRecord
function ProceduralCatalog:snapshot(record)
    assert(record and record.ref and record.canonicalKey)
    return copyTable(record)
end

---@param snapshot WeaponDefinition|ProceduralCatalogRecord
---@return WeaponDefinition|ProceduralCatalogRecord
function ProceduralCatalog:restoreSnapshot(snapshot)
    assert(snapshot)
    local ref = snapshot.ref
    local key = snapshot.canonicalKey
    assert(ref and key)
    local existing = self:resolve(key)
    if existing then
        return existing
    end
    return self:register(copyTable(ref), copyTable(snapshot))
end

return ProceduralCatalog
