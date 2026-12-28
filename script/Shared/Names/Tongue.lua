local Invent = require("Shared.Names.Invent")
local Tempers = require("Config.Gen.Rulesets.Names.Tempers")
local Tongues = require("Config.Gen.Rulesets.Names.Tongues")
local Rules = require("Config.Gen.Rulesets.Names.StandardNames")
local Unfit = require("Shared.Names.Unfit")

-- Design: doc/script/names.md

-- Words tried before one with a fault is taken.
local TRIES = 40
-- The lists of sounds a people has, in the order they are drawn.
local LISTS = { "onsets", "nuclei", "mids", "codas", "place", "given", "family" }

---A people's tongue: the sounds it has, the roots its words come back to, and the words made of them.
---
---A word is a root ("vrakh"), now and then a syllable more, and an ending that says what is named ("ul" a place, "ar"
---a family). The roots are a small stock made once, so names of one people share their parts and sound like one
---tongue, not like dice. Of several words made the best sounding are the likelier: each fault costs points
---(`StandardNames.faults`), and a word's chance falls off with its points.
local Tongue = {}

---`count` distinct entries of `list`, the common ones sooner.
---@param r NameRandom
---@param list string[]
---@param count integer
---@return string[]
local function some(r, list, count)
    local left, out = { table.unpack(list) }, {}
    while #out < count and #left > 0 do
        out[#out + 1] = table.remove(left, math.floor(r:getUniform() ^ 1.3 * #left) + 1)
    end
    return out
end

---Sound for sound what a word is made of: its vowels alone, as harmony sees them.
---@param word string
---@return boolean mixed Whether it has vowels of the front and of the back
local function isMixed(word)
    local hasFront, hasBack = false, false
    for vowel in word:gmatch("[aeiouy]+") do
        hasFront = hasFront or Tempers.front[vowel] == true
        hasBack = hasBack or Tempers.back[vowel] == true
    end
    return hasFront and hasBack
end

---What is wrong with a word, in points.
---@param t table
---@param word string
---@return number
local function faults(t, word)
    local weights = Rules.faults
    local points = weights.long * math.max(0, #word - 7)
    if t.isHarmonic and isMixed(word) then points = points + weights.harmony end
    local clusters = 0
    for run in word:gmatch("[^aeiouy]+") do
        if #run >= 3 or #run == 2 and not run:find("h$") then clusters = clusters + 1 end
    end
    points = points + weights.cluster * math.max(0, clusters - 1)
    local _, breaths = word:gsub("h", "")
    points = points + weights.thick * math.max(0, breaths - 1)
    -- A sound soon said again: "Kikor", "Mamun".
    if word:find("([^aeiouy])[aeiouy]+%1") then points = points + weights.echo end
    if word:find("([aeiouy])[^aeiouy]+%1[^aeiouy]+%1") then points = points + weights.echo end
    if word:find("[aeiou][aeiou].*[aeiou][aeiou]") then points = points + weights.vowels end
    return points
end

---@param t table
---@param r NameRandom
---@return string
local function newRoot(t, r)
    return r:common(t.onsets) .. r:common(t.nuclei) .. r:common(t.mids)
end

---@param t table
---@param r NameRandom
---@return string
local function goodRoot(t, r)
    local root
    for _ = 1, 12 do
        root = newRoot(t, r)
        if #root >= 3 and #root <= 6 and not Unfit.isHard(root .. "a") and not Unfit.isRude(root) then break end
    end
    return root
end

---@param into table
---@param r NameRandom
local function giveRoots(into, r)
    into.roots = {}
    for i = 1, Rules.roots.count do into.roots[i] = goodRoot(into, r) end
end

---Gives `into` a tongue: one of Earth's families, an invented one, or one of invented sounds with a family's endings.
---@param into table
---@param r NameRandom
---@param kind "earth"|"invented"|"mixed"
---@param family string
---@param counts table<string, integer>
function Tongue.draw(into, r, kind, family, counts)
    into.tongue = kind == "invented" and "Invented" or family
    if kind == "earth" then
        for _, key in ipairs(LISTS) do into[key] = some(r, Tongues[family][key], counts[key]) end
        into.closed = Tongues[family].closed
    else
        for key, value in pairs(Invent.sounds(r)) do into[key] = value end
        if kind == "mixed" then
            for _, key in ipairs({ "place", "given", "family" }) do
                into[key] = some(r, Tongues[family][key], counts[key])
            end
        end
    end
    giveRoots(into, r)
end

---Gives `into` its parent's tongue with an onset and a middle changed, some new roots, and one new ending. Its vowels
---and its temper stay.
---@param into table
---@param r NameRandom
---@param parent table
function Tongue.drift(into, r, parent)
    into.tongue, into.temper = parent.tongue, parent.temper
    into.closed, into.isHarmonic = parent.closed, parent.isHarmonic
    for _, key in ipairs(LISTS) do into[key] = { table.unpack(parent[key]) } end
    local from = parent.temper and Invent.sounds(r, parent.temper) or Tongues[parent.tongue]
    for _, key in ipairs({ "onsets", "mids", "place" }) do
        local list, sound, known = into[key], r:pick(from[key]), false
        for _, other in ipairs(list) do known = known or other == sound end
        if not known then list[r:getInt(1, #list)] = sound end
    end
    into.roots = { table.unpack(parent.roots) }
    for _ = 1, Rules.roots.drift do into.roots[r:getInt(1, #into.roots)] = goodRoot(into, r) end
end

---@param t table
---@param r NameRandom
---@param ends string[]
---@param syllables integer
---@return string
local function sounds(t, r, ends, syllables)
    local word = r:getUniform() < Rules.roots.used and r:pick(t.roots) or newRoot(t, r)
    for _ = 3, syllables do word = word .. r:common(t.nuclei) .. r:common(t.mids) end
    if syllables < 2 then word = word:gsub("[^aeiouy]+$", "") end
    if syllables < 2 then
        -- One syllable alone: a root's beginning, closed.
        return word .. r:common(t.codas)
    end
    if r:getUniform() < t.closed then return word .. r:common(t.nuclei) .. r:common(t.codas) end
    return word .. r:common(ends)
end

---A word of a people's tongue, capitalised.
---@param t table What has the sounds
---@param r NameRandom
---@param ends string[] The endings it may take
---@param syllables integer
---@param letters integer[] The fewest and the most letters
---@return string
function Tongue.word(t, r, ends, syllables, letters)
    local words, chances, total, last = {}, {}, 0, ""
    for try = 1, TRIES do
        local word = sounds(t, r, ends, try > TRIES / 2 and 2 or syllables)
        last = word
        if #word >= letters[1] and #word <= letters[2] and not Unfit.isEnglish(word) and not Unfit.isKnown(word)
            and not Unfit.isHard(word) and not Unfit.isRude(word) then
            local chance = math.exp(-faults(t, word))
            words[#words + 1], chances[#chances + 1], total = word, chance, total + chance
            if #words == Rules.choices then break end
        end
    end
    local word, left = words[1] or last, r:getUniform() * total
    for i, chance in ipairs(chances) do
        left = left - chance
        if left <= 0 then
            word = words[i]
            break
        end
    end
    return word:sub(1, 1):upper() .. word:sub(2)
end

return Tongue
