local Toml = require("Shared.Data.Toml")

--- Authored polity lore archetypes (res/data/polity_doctrines.toml).
--- Loads and validates realm, pirate clan, and merchants' guild doctrines,
--- expands origin templates, and formats voiced border-war dispatches.
---@class PolityDoctrines
local PolityDoctrines = {}

---@class PolityNewsTemplates
---@field capture string[]
---@field loss string[]
---@field raid string[]

---@class PolityArchetype
---@field id string
---@field title string
---@field mottoes string[]
---@field ethos string
---@field origin string
---@field news PolityNewsTemplates

---@class PolityDoctrinesConfig
---@field realms PolityArchetype[]
---@field clans PolityArchetype[]
---@field guilds PolityArchetype[]
---@field byId table<string, PolityArchetype>

---@class PolityLore
---@field id string
---@field title string
---@field motto string
---@field ethos string
---@field origin string
---@field news PolityNewsTemplates

local MIN_COUNTS = {
    realms = 6,
    clans = 6,
    guilds = 3,
}

---@type PolityDoctrinesConfig|nil
local cfgCache = nil

---@param list any
---@param label string
---@return string[]
local function expectStringList(list, label)
    assert(type(list) == "table" and #list > 0, label .. " must be a non-empty list of strings")
    for i, v in ipairs(list) do
        assert(type(v) == "string" and v ~= "", string.format("%s[%d] must be a non-empty string", label, i))
    end
    return list
end

---@param raw any
---@param group string
---@param byId table<string, PolityArchetype>
---@return PolityArchetype[]
local function validateGroup(raw, group, byId)
    assert(type(raw) == "table", string.format("polity_doctrines.toml: missing [[%s]] entries", group))
    local minCount = MIN_COUNTS[group] or 1
    assert(#raw >= minCount, string.format("polity_doctrines.toml: [[%s]] needs at least %d entries (got %d)",
        group, minCount, #raw))
    local out = {} ---@type PolityArchetype[]
    for i, entry in ipairs(raw) do
        local where = string.format("polity_doctrines.toml: %s[%d]", group, i)
        assert(type(entry) == "table", where .. " must be a table")
        assert(type(entry.id) == "string" and entry.id ~= "", where .. ".id must be a non-empty string")
        assert(not byId[entry.id], string.format("%s: duplicate archetype id '%s'", where, entry.id))
        assert(type(entry.title) == "string" and entry.title ~= "", where .. ".title must be a non-empty string")
        assert(type(entry.ethos) == "string" and entry.ethos ~= "", where .. ".ethos must be a non-empty string")
        assert(type(entry.origin) == "string" and entry.origin ~= "", where .. ".origin must be a non-empty string")
        local mottoes = expectStringList(entry.mottoes, where .. ".mottoes")
        assert(type(entry.news) == "table", where .. ".news must be a table")
        local capture = expectStringList(entry.news.capture, where .. ".news.capture")
        local loss = expectStringList(entry.news.loss, where .. ".news.loss")
        local raid = expectStringList(entry.news.raid, where .. ".news.raid")
        ---@type PolityArchetype
        local arch = {
            id = entry.id,
            title = entry.title,
            mottoes = mottoes,
            ethos = entry.ethos,
            origin = entry.origin,
            news = {
                capture = capture,
                loss = loss,
                raid = raid,
            },
        }
        byId[arch.id] = arch
        out[#out + 1] = arch
    end
    return out
end

--- Load and validate `res/data/polity_doctrines.toml` (cached).
---@return PolityDoctrinesConfig
function PolityDoctrines.all()
    if cfgCache then return cfgCache end
    local raw = Toml.load("polity_doctrines.toml")
    local byId = {} ---@type table<string, PolityArchetype>
    local realms = validateGroup(raw.realms, "realms", byId)
    local clans = validateGroup(raw.clans, "clans", byId)
    local guilds = validateGroup(raw.guilds, "guilds", byId)
    cfgCache = {
        realms = realms,
        clans = clans,
        guilds = guilds,
        byId = byId,
    }
    return cfgCache
end

--- Expand `{key}` placeholders in a lore or news template.
---@param template string
---@param vars table<string, string>
---@return string
function PolityDoctrines.format(template, vars)
    return (template:gsub("{(%w+)}", function(key)
        return vars[key] or ""
    end))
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
        motto = motto,
        ethos = archetype.ethos,
        origin = PolityDoctrines.format(archetype.origin, vars),
        news = archetype.news,
    }
end

--- Format a voiced border-war dispatch line for `event` ("capture"|"loss"|"raid").
--- Picks deterministically via `index` so the border-war RNG stream is untouched.
---@param lore PolityLore|nil
---@param event "capture"|"loss"|"raid"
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
