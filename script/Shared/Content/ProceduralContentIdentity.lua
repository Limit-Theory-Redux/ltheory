---Identity of one piece of procedural content.
---canonicalKey = domain + generator id/version + universe/content seeds +
---ordinal. The key both deduplicates catalog lookups and seeds the
---generator's RNG stream (RNG.FromStr(canonicalKey)), which is what makes
---generation reproducible.
---@class (exact) ProceduralContentIdentity: ProceduralContentRef
---@field domain string
---@field generatorId string
---@field generatorVersion integer
---@field universeSeed GameSeed
---@field contentSeed GameSeed
---@field ordinal integer
---@field canonicalKey string

---@class (exact) ProceduralContentIdentityModule
---@field new fun(args: ProceduralContentIdentityArgs): ProceduralContentIdentity
---@field copy fun(ref: ProceduralContentIdentity): ProceduralContentIdentity
local ProceduralContentIdentity = {}

--- What names a piece of procedural content: its canonical key (a full
--- identity is one; so is a weapon's `weaponRef`).
---@class (exact) ProceduralContentRef
---@field kind? string|integer Enums.Weapon.IdentityKind, on a weapon's ref
---@field canonicalKey string

---@param value string
---@param label string
---@return string
local function requireNonEmptyString(value, label)
    assert(type(value) == "string" and #value > 0, label .. " must be a non-empty string")
    return value
end

---@class (exact) ProceduralContentIdentityArgs
---@field domain string
---@field generatorId string
---@field generatorVersion integer
---@field universeSeed GameSeed
---@field contentSeed GameSeed
---@field ordinal? integer default 0
---@field canonicalKey? string default: built from the rest

---@param args ProceduralContentIdentityArgs
---@return ProceduralContentIdentity
function ProceduralContentIdentity.new(args)
    assert(type(args) == "table")
    local domain = requireNonEmptyString(args.domain, "content identity domain")
    local generatorId = requireNonEmptyString(args.generatorId, "content identity generatorId")
    local generatorVersion = args.generatorVersion
    assert(type(generatorVersion) == "number" and generatorVersion >= 1
        and generatorVersion % 1 == 0,
        "content identity generatorVersion must be a positive integer")
    assert(args.universeSeed ~= nil, "content identity requires universeSeed")
    assert(args.contentSeed ~= nil, "content identity requires contentSeed")
    local ordinal = args.ordinal or 0
    assert(type(ordinal) == "number" and ordinal >= 0 and ordinal % 1 == 0,
        "content identity ordinal must be a non-negative integer")

    local canonicalKey = args.canonicalKey or table.concat({
        domain,
        generatorId,
        tostring(generatorVersion),
        tostring(args.universeSeed),
        tostring(args.contentSeed),
        tostring(ordinal),
    }, ":")
    requireNonEmptyString(canonicalKey, "content identity canonicalKey")

    return {
        domain = domain,
        generatorId = generatorId,
        generatorVersion = generatorVersion,
        universeSeed = args.universeSeed,
        contentSeed = args.contentSeed,
        ordinal = ordinal,
        canonicalKey = canonicalKey,
    }
end

---@param ref ProceduralContentIdentity
---@return ProceduralContentIdentity
function ProceduralContentIdentity.copy(ref)
    assert(type(ref) == "table" and ref.canonicalKey)
    return ProceduralContentIdentity.new({
        domain = ref.domain,
        generatorId = ref.generatorId,
        generatorVersion = ref.generatorVersion,
        universeSeed = ref.universeSeed,
        contentSeed = ref.contentSeed,
        ordinal = ref.ordinal,
        canonicalKey = ref.canonicalKey,
    })
end

return ProceduralContentIdentity
