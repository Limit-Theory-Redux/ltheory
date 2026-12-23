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
---@field _order string[] the keys, in the order they were registered
local ProceduralCatalog = {
    _records = {},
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

---@generic T: table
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
    self._records[key] = record --[[@as ProceduralCatalogRecord]]
    table.insert(self._order, key)
    return record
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

---@param record ProceduralCatalogRecord
---@return ProceduralCatalogRecord
function ProceduralCatalog:snapshot(record)
    assert(record and record.ref and record.canonicalKey)
    return copyTable(record)
end

---@param snapshot ProceduralCatalogRecord
---@return ProceduralCatalogRecord
function ProceduralCatalog:restoreSnapshot(snapshot)
    assert(snapshot and snapshot.ref and snapshot.canonicalKey)
    local existing = self:resolve(snapshot.canonicalKey)
    if existing then
        return existing --[[@as ProceduralCatalogRecord]]
    end
    return self:register(copyTable(snapshot.ref), copyTable(snapshot))
end

return ProceduralCatalog
