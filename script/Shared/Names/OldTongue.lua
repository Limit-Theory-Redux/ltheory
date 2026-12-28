local Unfit = require("Shared.Names.Unfit")

-- Design: doc/script/names.md ("Older games")

local ONSETS = { "b", "br", "c", "ch", "d", "dr", "f", "g", "gr", "h", "j", "k", "kh", "l", "m", "n", "p", "ph",
    "qu", "r", "s", "sh", "st", "t", "th", "tr", "v", "vr", "w", "x", "y", "z", "zh" }
local NUCLEI = { "a", "e", "i", "o", "u", "ae", "ai", "au", "ei", "ia", "io", "ou", "y" }
local CODAS = { "", "", "", "n", "r", "s", "l", "th", "x", "k", "m", "nd", "rn", "st", "sh" }
local POLITIES = { "Compact", "Dominion", "Concord", "Hegemony", "League", "Republic", "Throne", "Union",
    "Directorate", "Assembly", "Covenant", "Ascendancy", "Commonwealth", "Syndicate", "Mandate" }

---The tongues of the peoples in games saved with them: any sound beside any other. They name what such a game still
---makes just as it was named before.
local OldTongue = {}

---Picks `count` distinct entries of `list` with the RNG.
local function pick(rng, list, count)
    local chosen, used = {}, {}
    while #chosen < math.min(count, #list) do
        local i = rng:getInt(1, #list)
        if not used[i] then used[i], chosen[#chosen + 1] = true, list[i] end
    end
    return chosen
end

---@param into table
---@param rng RNG
---@param parent table|nil
---@param voices string[]
function OldTongue.draw(into, rng, parent, voices)
    if parent then
        into.onsets = { table.unpack(parent.onsets) }
        into.nuclei = { table.unpack(parent.nuclei) }
        into.codas = { table.unpack(parent.codas) }
        into.onsets[rng:getInt(1, #into.onsets)] = ONSETS[rng:getInt(1, #ONSETS)]
        into.codas[rng:getInt(1, #into.codas)] = CODAS[rng:getInt(1, #CODAS)]
        into.polity = POLITIES[rng:getInt(1, #POLITIES)]
        into.voice = parent.voice
    else
        into.onsets = pick(rng, ONSETS, 7)
        into.nuclei = pick(rng, NUCLEI, 4)
        into.codas = pick(rng, CODAS, 4)
        into.polity = POLITIES[rng:getInt(1, #POLITIES)]
        into.voice = voices[rng:getInt(1, #voices)]
    end
end

local function sounds(t, rng, syllables)
    local parts = {}
    for i = 1, syllables do
        parts[#parts + 1] = t.onsets[rng:getInt(1, #t.onsets)] .. t.nuclei[rng:getInt(1, #t.nuclei)]
        if i == syllables then parts[#parts + 1] = t.codas[rng:getInt(1, #t.codas)] end
    end
    return (table.concat(parts):gsub("(%a)%1%1+", "%1%1"))
end

---@param t table
---@param rng RNG
---@param syllables integer
---@return string
function OldTongue.word(t, rng, syllables)
    local word, tries = sounds(t, rng, syllables), 0
    -- An English word is drawn again from an RNG of its own, so the given one gives every later name as it did.
    while Unfit.isEnglish(word) and tries < 16 do
        tries = tries + 1
        word = sounds(t, RNG.Create(Hash.FNVStr64(word .. "#" .. tries)), syllables)
    end
    return word:sub(1, 1):upper() .. word:sub(2)
end

return OldTongue
