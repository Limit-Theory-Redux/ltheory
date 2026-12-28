local NameRandom = require("Shared.Names.NameRandom")
local OldTongue = require("Shared.Names.OldTongue")
local Tongue = require("Shared.Names.Tongue")
local Unfit = require("Shared.Names.Unfit")
local Rules = require("Config.Gen.Rulesets.Names.StandardNames")
local NameWords = require("Config.Gen.Rulesets.Names.NameWords")
local RuleEvaluator = require("Modules.CelestialObjects.Managers.UniverseManager.RuleEvaluator")

-- Design: doc/script/names.md

-- How a people tells its history: plain annals, grand, or terse (`Narrator`).
local VOICES = { "annals", "grand", "terse" }
-- Names tried before one that is too long, or taken, is let stand.
local TRIES = 24

---How a people names things: its tongue (sounds, roots and endings, `Tongue`), what its state calls
---itself, and its voice. Everything comes from the RNG it is made with, so the same seed names the same things. A
---culture split off another keeps most of its sounds, so related peoples sound related, and its voice.
---
---Making a culture or a name takes one draw of the RNG given, whatever the name needs (`NameRandom`).
---@class NameCulture
---@field tongue string|nil Its family of sounds; nil in a game saved with the older tongues (`OldTongue`)
---@field people integer|nil The same for every culture that comes of one root
---@field polity string What its state calls itself (`NameCulture.KindOfPolity`)
---@field voice string
local NameCulture = Class("NameCulture", function(self, rng, parent, isOld)
    if isOld or parent and not parent.tongue then return OldTongue.draw(self, rng, parent, VOICES) end
    local r = NameRandom.from(rng)
    if parent then
        Tongue.drift(self, r, parent)
        self.people, self.voice = parent.people, parent.voice
    else
        local kind = RuleEvaluator.evaluate(r, Rules.tongue, nil, "names.tongue")
        local family = RuleEvaluator.evaluate(r, Rules.families, nil, "names.families")
        Tongue.draw(self, r, kind, family, Rules.sounds)
        self.people, self.voice = r:getInt(1, 1000000000), r:pick(VOICES)
    end
    local state = RuleEvaluator.evaluate(r, Rules.states, nil, "names.states")
    self.polity = RuleEvaluator.evaluate(r, Rules.polities[state], nil, "names.polities")
end)

NameCulture.Voices = VOICES

-- The kind of state each polity's word names (`Enums.FactionType`'s names), with the words older games drew.
NameCulture.KindOfPolity = {}
for kind, rule in pairs(Rules.polities) do
    for _, entry in ipairs(rule.values) do NameCulture.KindOfPolity[entry.value] = kind end
end

-- Making names --------------------------------------------------------------------------------------

---A word of the tongue for a place, a realm, a given name or a family.
---@param r NameRandom
---@param role "place"|"realm"|"given"|"family"
---@return string
function NameCulture:make(r, role)
    local syllables = RuleEvaluator.evaluate(r, Rules.syllables[role], nil, "names.syllables")
    return Tongue.word(self, r, role == "realm" and self.place or self[role], syllables, Rules.letters[role])
end

---Fills a template's words: {word}, {given} and {family} in the tongue, others from `NameWords` or `own`.
---@param r NameRandom
---@param template string
---@param own table<string, string|string[]>|nil Words of the caller's own, before all others
---@param role string|nil What a {word} is for, a place by default
---@return string
function NameCulture:fill(r, template, own, role)
    return (template:gsub("{(%l+)}", function(key)
        local words = own and own[key] or NameWords[key]
        if type(words) == "string" then return words end
        if words then return r:pick(words) end
        return self:make(r, key == "word" and (role or "place") or key)
    end))
end

---A name by one of a rule's templates.
---@param r NameRandom
---@param rule Rule Templates by weight
---@param limit integer The most letters
---@param options { own: table|nil, role: string|nil, taken: (fun(name: string): boolean)|nil }|nil
---@return string|nil name Nil when every one tried was taken
function NameCulture:compose(r, rule, limit, options)
    options = options or {}
    local longer
    for _ = 1, TRIES do
        local name = self:fill(r, RuleEvaluator.evaluate(r, rule, nil, "names"), options.own, options.role)
        if not (options.taken and options.taken(name)) then
            if #name <= limit then return name end
            longer = longer or name
        end
    end
    return longer
end

---A word of about `syllables` syllables, capitalised, never a common English word.
---@param rng RNG
---@param syllables integer
---@return string
function NameCulture:word(rng, syllables)
    if not self.tongue then return OldTongue.word(self, rng, syllables) end
    return Tongue.word(self, NameRandom.from(rng), self.place, syllables, Rules.letters.place)
end

---Whether `word` is one of the common English words no generated word is (any case).
---@param word string
---@return boolean
function NameCulture.isEnglish(word) return Unfit.isEnglish(word) end

-- Realms --------------------------------------------------------------------------------------------

---A realm's name: "the Varn Compact", "the Kingdom of Orsa".
---@param rng RNG
---@param taken (fun(stem: string): boolean)|nil Whether another realm has a name of its own already
---@return string
function NameCulture:factionName(rng, taken)
    if not self.tongue then return string.format("the %s %s", self:word(rng, rng:getInt(1, 2)), self.polity) end
    local r, kind = NameRandom.from(rng), NameCulture.KindOfPolity[self.polity] or "DemocraticUnion"
    local polity = self.polity
    -- A pirate realm is a "Freehold" to the history whatever it calls itself.
    if kind == "Marauders" then polity = RuleEvaluator.evaluate(r, Rules.polities.Marauders, nil, "names.polities") end
    local options = { own = { polity = polity }, role = "realm" }
    options.taken = function(name)
        -- Not "the United Union of".
        return name:lower():find("^(%l%l%l)%l* %1") ~= nil or taken ~= nil and taken((NameCulture.parts(name)))
    end
    local name = self:compose(r, Rules.realms[kind], Rules.realmLetters, options)
    return "the " .. (name or self:make(r, "place") .. " " .. polity)
end

---The name of a realm of a kind, without its article: "Varn Combine".
---@param rng RNG
---@param kind string One of `Enums.FactionType`'s names
---@return string
function NameCulture.nameOfKind(rng, kind)
    local culture = NameCulture(rng)
    local r = NameRandom.from(rng)
    local polities = Rules.polities[kind]
    if polities then culture.polity = RuleEvaluator.evaluate(r, polities, nil, "names.polities") end
    return NameCulture.shortName(culture:factionName(rng))
end

---A faction's name without its article, for labels and lists: "Varn Compact".
---@param name string
---@return string
function NameCulture.shortName(name)
    return (name:gsub("^the ", ""))
end

---A realm's own name and what kind it calls itself: "Orsa" and "Kingdom" of the High Kingdom of Orsa.
---@param name string With or without its article
---@return string stem, string kind
function NameCulture.parts(name)
    local bare = name:gsub("^[Tt]he ", "")
    local before, stem = bare:match("^(.-) of (.+)$")
    if before then return stem, before:match("(%S+)$") end
    return (bare:gsub(" %S+$", "")), bare:match("(%S+)$")
end

---Whether a text is a realm's full name and nothing else.
---@param text string
---@return boolean
function NameCulture.isRealm(text)
    if text:find("^the %u[%a%-]+ %u%l+$") then return true end
    local _, kind = NameCulture.parts(text)
    return text:find("^the %u%l+ of %u%l+$") ~= nil and NameCulture.KindOfPolity[kind] ~= nil
        or text:find("^the %u%l+ %u%l+ of %u%l+$") ~= nil and NameCulture.KindOfPolity[kind] ~= nil
end

---The name of a realm's newspaper, always the same one: "The Varn Courier".
---@param realm string
---@param isOld boolean|nil In a history of the older tongues, where each is a Herald
---@return string
function NameCulture.paperOf(realm, isOld)
    local title = isOld and "Herald" or RuleEvaluator.evaluate(NameRandom.of("paper/" .. realm), Rules.papers, nil, "names.papers")
    return "The " .. (NameCulture.parts(realm)) .. " " .. title
end

-- People and places -----------------------------------------------------------------------------------

---A person's name: a given name and a family name.
---@param rng RNG
---@param family string|nil Their family's name (a dynasty keeps it)
---@return string given, string family
function NameCulture:personName(rng, family)
    if not self.tongue then
        return self:word(rng, rng:getInt(1, 2)), family or self:word(rng, rng:getInt(2, 3))
    end
    local r = NameRandom.from(rng)
    local given = self:make(r, "given")
    for _ = 1, TRIES do
        local own = family or self:make(r, "family")
        if family or own ~= given then return given, own end
    end
    return given, self:make(r, "place")
end

---A place's name, one word.
---@param rng RNG
---@return string
function NameCulture:placeName(rng)
    if not self.tongue then return self:word(rng, rng:getInt(2, 3)) end
    return self:make(NameRandom.from(rng), "place")
end

---A star system's name: mostly one word, now and then "New Orsa" or "Emberfall".
---@param rng RNG
---@param taken (fun(name: string): boolean)|nil
---@return string|nil
function NameCulture:systemName(rng, taken)
    return self:compose(NameRandom.from(rng), Rules.systems, Rules.systemLetters, { taken = taken })
end

---A station's name before its kind: "Orsa", "Cold Harbour".
---@param rng RNG
---@param taken (fun(name: string): boolean)|nil
---@return string|nil
function NameCulture:stationName(rng, taken)
    return self:compose(NameRandom.from(rng), Rules.stations, Rules.stationLetters, { taken = taken })
end

---A ship's own name, after its kind: "Patient Heron"; a large warship's "Relentless".
---@param rng RNG
---@param kind string Its `ShipKindDefs` id
---@param isWarship boolean
---@param taken (fun(name: string): boolean)|nil
---@return string|nil
function NameCulture:shipName(rng, kind, isWarship, taken)
    local rules = isWarship and Rules.warships or Rules.ships
    return self:compose(NameRandom.from(rng), rules[self.voice] or rules.annals,
        math.max(Rules.shipLeast, Rules.shipLetters - #kind - 1),
        { taken = taken, own = Rules.diggers[kind] and { thing = NameWords.dig } or nil })
end

return NameCulture
