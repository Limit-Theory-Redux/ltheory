-- Design: doc/script/careers.md

---A person's character, in the two ways it is kept: the history's words ("aggressive", "just") and the live game's
---values from 0 to 1 (`TraitDefs`: aggression, caution, discipline, fairness). The same person reads alike in both.
---@class Character
local Character = {}

-- What each word says of the values; a value no word speaks of is `MIDDLE`.
local MIDDLE = 0.5
---@type table<string, table<string, number>>
local WORDS = {
    aggressive = { aggression = 0.85, caution = 0.3 },
    cautious = { caution = 0.85, aggression = 0.3 },
    ambitious = { aggression = 0.65 },
    brilliant = { discipline = 0.85 },
    cruel = { fairness = 0.1, aggression = 0.7 },
    just = { fairness = 0.9, aggression = 0.4 },
    pious = { discipline = 0.75, fairness = 0.65 },
}
local ORDER = { "aggressive", "cautious", "cruel", "just", "brilliant" }
local VALUES = { "aggression", "caution", "discipline", "fairness" }

---The values of a character told in words: the mean of what its words say.
---@param words string[]|nil
---@return table<string, number>
function Character.values(words)
    local out = {}
    for _, id in ipairs(VALUES) do
        local sum, n = 0, 0
        for _, word in ipairs(words or {}) do
            local value = WORDS[word] and WORDS[word][id]
            if value then sum, n = sum + value, n + 1 end
        end
        out[id] = n > 0 and sum / n or MIDDLE
    end
    return out
end

-- The value a word stands for first, and how far past the middle it must be to be said.
local SAYS = { aggressive = "aggression", cautious = "caution", cruel = "fairness", just = "fairness",
    brilliant = "discipline" }
local CLEAR = 0.2

---The words for a character of values, the clearest first, at most three.
---@param values table<string, number>
---@return string[]
function Character.words(values)
    local found = {}
    for i, word in ipairs(ORDER) do
        local id = SAYS[word]
        local lean = (values[id] or MIDDLE) - MIDDLE
        if word == "cruel" then lean = -lean end
        if lean >= CLEAR then found[#found + 1] = { word = word, lean = lean, i = i } end
    end
    table.sort(found, function(a, b)
        if a.lean ~= b.lean then return a.lean > b.lean end
        return a.i < b.i
    end)
    local words = {}
    for i = 1, math.min(3, #found) do words[i] = found[i].word end
    return words
end

---How bold a character is, -1 (careful) to 1.
---@param values table<string, number>
---@return number
function Character.boldness(values)
    return math.max(-1, math.min(1, (values.aggression or MIDDLE) - (values.caution or MIDDLE)))
end

return Character
