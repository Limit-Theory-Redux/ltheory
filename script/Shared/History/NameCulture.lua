-- Design: doc/script/history.md

local ONSETS = { "b", "br", "c", "ch", "d", "dr", "f", "g", "gr", "h", "j", "k", "kh", "l", "m", "n", "p", "ph",
    "qu", "r", "s", "sh", "st", "t", "th", "tr", "v", "vr", "w", "x", "y", "z", "zh" }
local NUCLEI = { "a", "e", "i", "o", "u", "ae", "ai", "au", "ei", "ia", "io", "ou", "y" }
local CODAS = { "", "", "", "n", "r", "s", "l", "th", "x", "k", "m", "nd", "rn", "st", "sh" }
local POLITIES = { "Compact", "Dominion", "Concord", "Hegemony", "League", "Republic", "Throne", "Union",
    "Directorate", "Assembly", "Covenant", "Ascendancy", "Commonwealth", "Syndicate", "Mandate" }

-- How a people tells its history: plain annals, grand, or terse (`Narrator`).
local VOICES = { "annals", "grand", "terse" }

---Picks `count` distinct entries of `list` with the RNG.
local function pick(rng, list, count)
    local chosen, used = {}, {}
    while #chosen < math.min(count, #list) do
        local i = rng:getInt(1, #list)
        if not used[i] then used[i], chosen[#chosen + 1] = true, list[i] end
    end
    return chosen
end

---A people's way of naming: a few onsets, vowels and endings drawn from all there are, so each
---culture's names sound alike and unlike another's, and its polity's word. Everything comes from the
---RNG it is made with: the same seed names the same things. A culture split off another keeps most of
---its sounds, so related peoples sound related, and its voice (how it tells its history).
---@class NameCulture
local NameCulture = Class("NameCulture", function(self, rng, parent)
    if parent then
        self.onsets = { table.unpack(parent.onsets) }
        self.nuclei = { table.unpack(parent.nuclei) }
        self.codas = { table.unpack(parent.codas) }
        -- A drift: a sound or two changes.
        self.onsets[rng:getInt(1, #self.onsets)] = ONSETS[rng:getInt(1, #ONSETS)]
        self.codas[rng:getInt(1, #self.codas)] = CODAS[rng:getInt(1, #CODAS)]
        self.polity = POLITIES[rng:getInt(1, #POLITIES)]
        self.voice = parent.voice
    else
        self.onsets = pick(rng, ONSETS, 7)
        self.nuclei = pick(rng, NUCLEI, 4)
        self.codas = pick(rng, CODAS, 4)
        self.polity = POLITIES[rng:getInt(1, #POLITIES)]
        self.voice = VOICES[rng:getInt(1, #VOICES)]
    end
end)

NameCulture.Voices = VOICES

---A word of `syllables` syllables, capitalised.
---@param rng RNG
---@param syllables integer
---@return string
function NameCulture:word(rng, syllables)
    local parts = {}
    for i = 1, syllables do
        parts[#parts + 1] = self.onsets[rng:getInt(1, #self.onsets)] .. self.nuclei[rng:getInt(1, #self.nuclei)]
        if i == syllables then parts[#parts + 1] = self.codas[rng:getInt(1, #self.codas)] end
    end
    -- A letter three times running reads as a typo: two at most.
    local word = table.concat(parts):gsub("(%a)%1%1+", "%1%1")
    return word:sub(1, 1):upper() .. word:sub(2)
end

---A faction's name: "the Varn Compact".
---@param rng RNG
---@return string
function NameCulture:factionName(rng)
    return string.format("the %s %s", self:word(rng, rng:getInt(1, 2)), self.polity)
end

---A person's name: a given name and a family name.
---@param rng RNG
---@param family string|nil Their family's name (a dynasty keeps it)
---@return string given, string family
function NameCulture:personName(rng, family)
    return self:word(rng, rng:getInt(1, 2)), family or self:word(rng, rng:getInt(2, 3))
end

---A place's name.
---@param rng RNG
---@return string
function NameCulture:placeName(rng)
    return self:word(rng, rng:getInt(2, 3))
end

return NameCulture
