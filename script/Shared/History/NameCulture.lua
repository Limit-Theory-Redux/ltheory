-- Design: doc/script/history.md

local ONSETS = { "b", "br", "c", "ch", "d", "dr", "f", "g", "gr", "h", "j", "k", "kh", "l", "m", "n", "p", "ph",
    "qu", "r", "s", "sh", "st", "t", "th", "tr", "v", "vr", "w", "x", "y", "z", "zh" }
local NUCLEI = { "a", "e", "i", "o", "u", "ae", "ai", "au", "ei", "ia", "io", "ou", "y" }
local CODAS = { "", "", "", "n", "r", "s", "l", "th", "x", "k", "m", "nd", "rn", "st", "sh" }
local POLITIES = { "Compact", "Dominion", "Concord", "Hegemony", "League", "Republic", "Throne", "Union",
    "Directorate", "Assembly", "Covenant", "Ascendancy", "Commonwealth", "Syndicate", "Mandate" }

-- Common English words up to five letters: a generated word that is one reads as English, not as a
-- name ("the With Dominion"), so `word` draws another. Longer generated words seldom make one.
local ENGLISH = {}
for w in ([[
    a about above after again age ago air all also am among an and any are arm army as ask at ate
    away back bad bank bat bath be bear bed been beer bee best big bird black blood blue boat body
    bone book born both boy bread bring brown burn but buy by call came can car case cash cat cause
    cave child city clean close coin cold come cool cost could court cow crown cruel cut dance dark
    dawn day days dead dear death debt deep den did die dirt dirty do does dog done door doom down
    draw drew drink drive dry dumb dusk dust each ear early earth eat egg eight end even ever eye
    eyes face fact fall far farm fast fat fate fear feel feet fell felt few field fight fill find
    fine fire first fish five fly fog fond fool foot for form found four fox free from full fun
    game gate gave get girl give glad go god gods goes gold gone good got gray great green grew grey
    grow gum gun had hair half hand happy hard has hate have he head heart held help her here hers
    hi hid hide high hill him his hit hold hole holy home hope horn horse hot hour house how i ice
    idea if ill in into iron is it its joy just keep kept kill kind king knew knife know lady laid
    land last late law lay lead leaf learn least leave led left leg less let lie life light like
    line lip lips live long look lord lose loss lost lot loud love low luck mad made main make man
    many may me mean meat meet men mend might milk mind mine mist moon more most mouth move much mud
    must my name near need nest never new next nice night nine no noon nor nose not now of off oil
    old on once one only onto open or our ours out over own page pain paid part pass past path pay
    peace pink place play point poor port pull pure push put queen quit quite rain ran rage rat raw
    read real red rest rich ride right rise road rock rode roof room root rose rule run rust sad
    safe said salt same sand sang sat save saw say sea see seed seem seen sell send sent set seven
    shall shape she ship shop short shot show shut sick side sin sing sit six size sky sleep slow
    small snow so soft sold some son song soon sort soul sound sour speak spoke stand star stars
    start state stay still stone stood stop such sun sure sweet sword tail take talk tea teach tell
    ten test than that the their them then there these they thick thin thing think this those thou
    three throw thus tie till time to told too took top town tree trio true truth try turn two type
    under until up upon us use vain very voice wait wake walk wall want war warm warn was water way
    we web week well wend went were wet what when where which white who whole whom whose why wide
    will win wind wine wing wise wish with wolf woman won wood word work world worst would write
    wrong wrote yard year yes yet yo you young your yours zero
    cock cum cunt dick fuck nazi piss porn rape shit slut tit tits whore
]]):gmatch("%a+") do ENGLISH[w] = true end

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

-- The kind of state each polity's word names (`Enums.FactionType`'s names).
NameCulture.KindOfPolity = {
    Compact = "DemocraticUnion", Concord = "DemocraticUnion", League = "DemocraticUnion", Republic = "DemocraticUnion",
    Union = "DemocraticUnion", Assembly = "DemocraticUnion", Commonwealth = "DemocraticUnion", Covenant = "TribalUnion",
    Dominion = "Empire", Hegemony = "Empire", Ascendancy = "Empire", Mandate = "Empire", Throne = "Kingdom",
    Directorate = "Corporation", Syndicate = "TradingGuild",
    -- A pirate realm (`CivOrderProcess`), never drawn: marauders.
    Freehold = "Marauders",
}

---The culture's sounds for a word of `syllables` syllables, lower case.
---@param rng RNG
---@param syllables integer
---@return string
function NameCulture:sounds(rng, syllables)
    local parts = {}
    for i = 1, syllables do
        parts[#parts + 1] = self.onsets[rng:getInt(1, #self.onsets)] .. self.nuclei[rng:getInt(1, #self.nuclei)]
        if i == syllables then parts[#parts + 1] = self.codas[rng:getInt(1, #self.codas)] end
    end
    -- A letter three times running reads as a typo: two at most.
    return (table.concat(parts):gsub("(%a)%1%1+", "%1%1"))
end

---A word of `syllables` syllables, capitalised, never a common English word.
---@param rng RNG
---@param syllables integer
---@return string
function NameCulture:word(rng, syllables)
    local word = self:sounds(rng, syllables)
    -- A common English word is drawn again from an RNG of its own (seeded by the word and the try),
    -- so the given RNG gives every later name as it would have.
    local tries = 0
    while ENGLISH[word] and tries < 16 do
        tries = tries + 1
        word = self:sounds(RNG.Create(Hash.FNVStr64(word .. "#" .. tries)), syllables)
    end
    return word:sub(1, 1):upper() .. word:sub(2)
end

---Whether `word` is one of the common English words no generated word is (any case).
---@param word string
---@return boolean
function NameCulture.isEnglish(word)
    return ENGLISH[word:lower()] == true
end

---A faction's name: "the Varn Compact".
---@param rng RNG
---@return string
function NameCulture:factionName(rng)
    return string.format("the %s %s", self:word(rng, rng:getInt(1, 2)), self.polity)
end

---A faction's name without its article, for labels and lists: "Varn Compact".
---@param name string
---@return string
function NameCulture.shortName(name)
    return (name:gsub("^the ", ""))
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
