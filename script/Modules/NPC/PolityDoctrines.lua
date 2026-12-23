local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
local Copy = require("Shared.Copy")

--- Authored polity lore archetypes (res/data/polity_doctrines.toml).
--- Loads and validates realm, pirate clan, and merchants' guild doctrines,
--- expands origin templates, and formats voiced border-war dispatches.
---@class (exact) PolityDoctrines
---@field defaultModifiers fun(): PolityModifiers
---@field all fun(): PolityDoctrinesConfig
---@field format fun(template: string, vars: table<string, string>): string
---@field buildLore fun(archetype: PolityArchetype, rng: RNG, vars: table<string, string>): PolityLore
---@field dispatch fun(lore: PolityLore|nil, event: "capture"|"loss"|"raid"|"truce", index: integer, vars: table<string, string>): string|nil
local PolityDoctrines = {}

---@class (exact) PolityNewsTemplates
---@field capture string[]
---@field loss string[]
---@field raid string[]
---@field truce string[]

---@class (exact) PolityModifiers
---@field regenMult number
---@field raidMult number
---@field patrolMult number
---@field defenseMult number
---@field supportMult number
---@field strikeChanceMult number
---@field strikeHitMult number
---@field strikeFocusMult number
---@field targetDelta number
---@field guildProtection number

---@class (exact) PolityArchetype
---@field id string
---@field title string
---@field voiceTag string
---@field mottoes string[]
---@field ethos string
---@field origin string
---@field news PolityNewsTemplates
---@field modifiers PolityModifiers
---@field contractWeights table<string, number>

---@class (exact) PolityDoctrinesConfig
---@field realms PolityArchetype[]
---@field clans PolityArchetype[]
---@field guilds PolityArchetype[]
---@field byId table<string, PolityArchetype>

---@class (exact) PolityLore
---@field id string
---@field title string
---@field voiceTag string
---@field motto string
---@field ethos string
---@field origin string
---@field news PolityNewsTemplates
---@field modifiers PolityModifiers
---@field contractWeights table<string, number>

local MIN_COUNTS = {
    realms = 6,
    clans = 6,
    guilds = 3,
}

local MODIFIER_BOUNDS = {
    regenMult        = { default = 1.0, min = 0.75, max = 1.30 },
    raidMult         = { default = 1.0, min = 0.75, max = 1.30 },
    patrolMult       = { default = 1.0, min = 0.75, max = 1.30 },
    defenseMult      = { default = 1.0, min = 0.75, max = 1.30 },
    supportMult      = { default = 1.0, min = 0.75, max = 1.30 },
    strikeChanceMult = { default = 1.0, min = 0.75, max = 1.30 },
    strikeHitMult    = { default = 1.0, min = 0.75, max = 1.30 },
    strikeFocusMult  = { default = 1.0, min = 0.75, max = 1.30 },
    targetDelta      = { default = 0.0, min = -0.08, max = 0.08 },
    guildProtection  = { default = 1.0, min = 0.75, max = 1.30 },
}

local CONTRACT_WEIGHT_BOUNDS = { min = 0.50, max = 2.00 }

---@type PolityModifiers
local DEFAULT_MODIFIERS = {
    regenMult = 1.0,
    raidMult = 1.0,
    patrolMult = 1.0,
    defenseMult = 1.0,
    supportMult = 1.0,
    strikeChanceMult = 1.0,
    strikeHitMult = 1.0,
    strikeFocusMult = 1.0,
    targetDelta = 0.0,
    guildProtection = 1.0,
}

---@type PolityDoctrinesConfig|nil
local cfgCache = nil

---@param v number
---@param lo number
---@param hi number
---@return number
local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

---@param f Fields
---@param key string
---@param label string
---@return string[]
local function expectStringList(f, key, label)
    local list = f:optStrList(key)
    assert(list ~= nil and #list > 0, label .. " must be a non-empty list of strings")
    for i, v in ipairs(list) do
        assert(type(v) == "string" and v ~= "", string.format("%s[%d] must be a non-empty string", label, i))
    end
    return list
end

---@param out PolityModifiers
---@param key string
---@param val number
local function setModifier(out, key, val)
    if key == "regenMult" then out.regenMult = val
    elseif key == "raidMult" then out.raidMult = val
    elseif key == "patrolMult" then out.patrolMult = val
    elseif key == "defenseMult" then out.defenseMult = val
    elseif key == "supportMult" then out.supportMult = val
    elseif key == "strikeChanceMult" then out.strikeChanceMult = val
    elseif key == "strikeHitMult" then out.strikeHitMult = val
    elseif key == "strikeFocusMult" then out.strikeFocusMult = val
    elseif key == "targetDelta" then out.targetDelta = val
    elseif key == "guildProtection" then out.guildProtection = val
    end
end

---@param raw table<string, number>|nil
---@param where string
---@return PolityModifiers
local function validateModifiers(raw, where)
    ---@type PolityModifiers
    local out = {
        regenMult = DEFAULT_MODIFIERS.regenMult,
        raidMult = DEFAULT_MODIFIERS.raidMult,
        patrolMult = DEFAULT_MODIFIERS.patrolMult,
        defenseMult = DEFAULT_MODIFIERS.defenseMult,
        supportMult = DEFAULT_MODIFIERS.supportMult,
        strikeChanceMult = DEFAULT_MODIFIERS.strikeChanceMult,
        strikeHitMult = DEFAULT_MODIFIERS.strikeHitMult,
        strikeFocusMult = DEFAULT_MODIFIERS.strikeFocusMult,
        targetDelta = DEFAULT_MODIFIERS.targetDelta,
        guildProtection = DEFAULT_MODIFIERS.guildProtection,
    }
    if raw == nil then return out end
    assert(type(raw) == "table", where .. ".modifiers must be a table")
    for k, v in pairs(raw) do
        local bound = MODIFIER_BOUNDS[k]
        assert(bound ~= nil, string.format("%s.modifiers: unknown modifier '%s'", where, tostring(k)))
        assert(type(v) == "number", string.format("%s.modifiers.%s must be a number", where, tostring(k)))
        setModifier(out, k, clamp(v, bound.min, bound.max))
    end
    return out
end

---@param raw table<string, number>|nil
---@param where string
---@return table<string, number>
local function validateContractWeights(raw, where)
    local out = {} ---@type table<string, number>
    if raw == nil then return out end
    assert(type(raw) == "table", where .. ".contractWeights must be a table")
    for k, v in pairs(raw) do
        assert(type(k) == "string" and k ~= "", where .. ".contractWeights keys must be non-empty strings")
        assert(type(v) == "number" and v > 0, string.format("%s.contractWeights.%s must be a positive number", where, k))
        out[k] = clamp(v, CONTRACT_WEIGHT_BOUNDS.min, CONTRACT_WEIGHT_BOUNDS.max)
    end
    return out
end

---@param root Fields
---@param group string
---@param byId table<string, PolityArchetype>
---@return PolityArchetype[]
local function validateGroup(root, group, byId)
    local entries = root:optSubList(group, group)
    assert(entries ~= nil, string.format("polity_doctrines.toml: missing [[%s]] entries", group))
    local minCount = MIN_COUNTS[group] or 1
    assert(#entries >= minCount, string.format("polity_doctrines.toml: [[%s]] needs at least %d entries (got %d)",
        group, minCount, #entries))
    local out = {} ---@type PolityArchetype[]
    for i, entry in ipairs(entries) do
        local where = string.format("polity_doctrines.toml: %s[%d]", group, i)
        local id = entry:optStr("id")
        assert(id ~= nil, where .. ".id must be a non-empty string")
        assert(not byId[id], string.format("%s: duplicate archetype id '%s'", where, id))
        local title = entry:optStr("title")
        assert(title ~= nil, where .. ".title must be a non-empty string")
        local ethos = entry:optStr("ethos")
        assert(ethos ~= nil, where .. ".ethos must be a non-empty string")
        local origin = entry:optStr("origin")
        assert(origin ~= nil, where .. ".origin must be a non-empty string")
        local voiceTag = entry:optStr("voiceTag")
        local mottoes = expectStringList(entry, "mottoes", where .. ".mottoes")
        local news = entry:optSub("news")
        assert(news ~= nil, where .. ".news must be a table")
        local capture = expectStringList(news, "capture", where .. ".news.capture")
        local loss = expectStringList(news, "loss", where .. ".news.loss")
        local raid = expectStringList(news, "raid", where .. ".news.raid")
        local truce = expectStringList(news, "truce", where .. ".news.truce")
        local modifiers = validateModifiers(entry:optNumMap("modifiers"), where)
        local contractWeights = validateContractWeights(entry:optNumMap("contractWeights"), where)
        ---@type PolityArchetype
        local arch = {
            id = id,
            title = title,
            voiceTag = voiceTag or id,
            mottoes = mottoes,
            ethos = ethos,
            origin = origin,
            news = {
                capture = capture,
                loss = loss,
                raid = raid,
                truce = truce,
            },
            modifiers = modifiers,
            contractWeights = contractWeights,
        }
        byId[arch.id] = arch
        out[#out + 1] = arch
    end
    return out
end

--- Neutral default doctrine modifiers (used when a polity has no lore, e.g. player polity).
---@return PolityModifiers
function PolityDoctrines.defaultModifiers()
    return DEFAULT_MODIFIERS
end

--- Load and validate `res/data/polity_doctrines.toml` (cached).
---@return PolityDoctrinesConfig
function PolityDoctrines.all()
    if cfgCache then return cfgCache end
    local raw = Fields.of(Toml.load("polity_doctrines.toml"), "polity_doctrines.toml")
    local byId = {} ---@type table<string, PolityArchetype>
    local realms = validateGroup(raw, "realms", byId)
    local clans = validateGroup(raw, "clans", byId)
    local guilds = validateGroup(raw, "guilds", byId)
    cfgCache = {
        realms = realms,
        clans = clans,
        guilds = guilds,
        byId = byId,
    }
    return cfgCache
end

--- Expand `{key}` placeholders in a lore or news template, normalizing
--- leading articles at token boundaries.
---@param template string
---@param vars table<string, string>
---@return string
function PolityDoctrines.format(template, vars)
    return Copy.formatTokens(template, vars, "")
end

--- Build a deterministic `PolityLore` record for a polity or guild.
---@param archetype PolityArchetype
---@param rng RNG
---@param vars table<string, string>
---@return PolityLore
function PolityDoctrines.buildLore(archetype, rng, vars)
    local motto = archetype.mottoes[rng:getInt(1, #archetype.mottoes)]
    return {
        id = archetype.id,
        title = archetype.title,
        voiceTag = archetype.voiceTag,
        motto = motto,
        ethos = archetype.ethos,
        origin = PolityDoctrines.format(archetype.origin, vars),
        news = archetype.news,
        modifiers = archetype.modifiers,
        contractWeights = archetype.contractWeights,
    }
end

--- Format a voiced border-war dispatch line for `event` ("capture"|"loss"|"raid"|"truce").
--- Picks deterministically via `index` so the border-war RNG stream is untouched.
---@param lore PolityLore|nil
---@param event "capture"|"loss"|"raid"|"truce"
---@param index integer
---@param vars table<string, string>
---@return string|nil
function PolityDoctrines.dispatch(lore, event, index, vars)
    local list = lore and lore.news and lore.news[event]
    if not list or #list == 0 then return nil end
    local idx = (math.abs(math.floor(index or 0)) % #list) + 1
    return PolityDoctrines.format(list[idx], vars)
end

return PolityDoctrines
