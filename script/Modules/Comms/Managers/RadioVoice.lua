local Economy          = require("Modules.Economy.Components")
local Factions         = require("Modules.Factions.Components")
local FactionManager   = require("Modules.Factions.Managers.FactionManager")
local People           = require("Modules.People.Components")
local PeopleManager    = require("Modules.People.Managers.PeopleManager")
local NameComponent    = require("Modules.Core.Components.NameComponent")
local RadioLines       = require("Config.Gen.Radio.RadioLines")
local RuleEvaluator    = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")
local Items            = require("Shared.Registries.Items")
local TraitDefs        = require("Shared.Definitions.TraitDefs")

---How a radio call is worded: a line of its kind (`RadioLines`) in the way the captain speaks and their
---faction does.
---@class RadioVoice
local RadioVoice = {}

-- The way of speaking each trait gives, and how far over the most people's a captain's trait is for it.
local MANNERS = {
    { trait = "aggression", manner = "brash" },
    { trait = "caution", manner = "nervous" },
    { trait = "discipline", manner = "formal" },
}
local MARKED = 0.12

-- An entry that fits who speaks comes up more often than one that fits all.
local OWN_WEIGHT = 3

---What a ship or station is called over the radio; nil for one that nothing has named.
---@param entity Entity|nil
---@return string|nil
function RadioVoice.nameOf(entity)
    local name = entity and entity:get(NameComponent)
    return name and name:getOwnName() or nil
end

---How the commander of a ship or station speaks: after the trait furthest over most people's; "plain"
---without one that stands out, and without a commander.
---@param sender Entity
---@return "brash"|"nervous"|"formal"|"plain"
function RadioVoice.manner(sender)
    local commander = PeopleManager:commanderOf(sender)
    local person = commander and commander:get(People.Person)
    local best, most = "plain", MARKED
    for _, m in ipairs(MANNERS) do
        local value = person and person:getTrait(m.trait)
        local over = value and value - TraitDefs.traits[m.trait].mean or 0
        if over > most then best, most = m.manner, over end
    end
    return best
end

---What a line can name: whom it is to or about, and what the sender's job brings or fetches there.
---@param sender Entity
---@param other Entity|nil
---@return table<string, string>
local function fieldsOf(sender, other)
    local fields = { other = RadioVoice.nameOf(other) }
    local agent = PeopleManager:commandOf(sender, Economy.EconomyAgent)
    local job = agent and not agent.command and agent.job
    if job and job.itemId and other then
        local item = Items:displayName(job.itemId)
        if job.stage == "sell" and job.destination == other.id then fields.cargo = item end
        if job.stage == "buy" and job.source == other.id then fields.pickup = item end
    end
    return fields
end

---@param text string
---@param fields table<string, string>
---@return boolean
local function filled(text, fields)
    for name in text:gmatch("{(%w+)}") do
        if not fields[name] then return false end
    end
    return true
end

---The entries of a part the sender can say, those said lately (`recent`) left out; with none left, the one said
---longest ago.
---@return { value: string, weight: number }[]
local function choices(part, manner, factionType, fields, recent)
    local fresh, oldest = {}, nil
    for _, entry in ipairs(part) do
        local spec = type(entry) == "table" and entry or { entry }
        local ofFaction = spec.faction == nil
        for _, kind in ipairs(spec.faction or {}) do ofFaction = ofFaction or kind == factionType end
        if ofFaction and (not spec.manner or spec.manner == manner) and filled(spec[1], fields)
            and not (spec.nameless and fields.other) then
            local own = spec.manner or spec.faction
            local choice = { value = spec[1], weight = spec.weight or (own and OWN_WEIGHT or 1) }
            local said = recent[spec[1]]
            if not said then
                fresh[#fresh + 1] = choice
            elseif not oldest or said < recent[oldest.value] then
                oldest = choice
            end
        end
    end
    return #fresh > 0 and fresh or { oldest }
end

---The words of a call, and the entries they were made from.
---@param kind string A `RadioLines` kind
---@param sender Entity
---@param other Entity|nil Whom it is to or about
---@param rng RNG
---@param recent table<string, integer> Entries said lately, by their text, and the call each was last said in
---@param names table<string, string>|nil More that a line can name, by field
---@return string text, string[] used
function RadioVoice.line(kind, sender, other, rng, recent, names)
    local manner, fields = RadioVoice.manner(sender), fieldsOf(sender, other)
    for field, name in pairs(names or {}) do fields[field] = name end
    local faction = FactionManager:factionOf(sender)
    local factionType = faction and faction:get(Factions.Faction):getType() or nil
    local used = {}
    for i, part in ipairs(RadioLines[kind].parts) do
        used[i] = RuleEvaluator.evaluateWeighted(rng, choices(part, manner, factionType, fields, recent))
    end
    local text = table.concat(used, " "):gsub("{(%w+)}", fields)
    -- A part that follows a full sentence starts one.
    text = text:gsub("^%l", string.upper):gsub("([%.!%?] )(%l)", function(stop, first) return stop .. first:upper() end)
    return text, used
end

return RadioVoice
