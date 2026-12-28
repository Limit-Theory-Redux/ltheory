local Character = require("Shared.History.Character")
local Goods = require("Shared.History.Civ.MarketProcess").Goods
local Standing = require("Shared.Diplomacy.Standing")

-- Design: doc/script/diplomacy.md

---What diplomacy says to the player: its reasons, comparisons and answers in words. A reason is the asked one's
---("they") about the asking one ("you", or a realm by its name).
---@class DiploTold
local Told = {}

---@param name string
---@return string
local function bare(name) return (name:gsub("^the ", "")) end
Told.bare = bare

---A party's name in a sentence: "the Hapha Union", "you".
---@param model CivModel
---@param id integer|nil
---@return string
function Told.name(model, id)
    if id == nil then return "someone" end
    if id == Standing.playerId(model) then return "you" end
    local party = Standing.party(model, id)
    return party and party.name or "someone"
end

local function cap(s) return (s:gsub("^%l", string.upper)) end
Told.cap = cap

---@param good integer|nil
---@return string
function Told.good(good) return good and Goods[good] and Goods[good].name or "goods" end

---A number with its thousands apart.
---@param n number
---@return string
function Told.number(n)
    local s = tostring(math.floor(n + 0.5))
    return (s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- How many times as strong, in words.
local function times(n)
    if n >= 9.5 then return "far stronger than" end
    if n >= 1.75 then
        local words = { [2] = "twice", [3] = "three times", [4] = "four times", [5] = "five times" }
        local whole = math.floor(n + 0.5)
        return (words[whole] or whole .. " times") .. " as strong as"
    end
    return n >= 1.15 and "stronger than" or "as strong as"
end

---@type table<string, fun(who: string, r: DiploReason, you: boolean, model: CivModel): string>
local LINES = {
    atWar = function(who) return "They are at war with " .. who end,
    liege = function(who) return "They are sworn to " .. who end,
    sworn = function(who, _, you) return cap(who) .. (you and " are" or " is") .. " sworn to them" end,
    sameLiege = function() return "You both serve the same lord" end,
    goodDeeds = function(who, _, you) return cap(who) .. (you and " have" or " has") .. " helped them" end,
    badDeeds = function(who, _, you) return cap(who) .. (you and " have" or " has") .. " done them harm" end,
    borderTrouble = function(who) return "There is trouble on the border with " .. who end,
    oldWar = function(who, r)
        return string.format("Their war with %s ended %s", who, r.n < 1 and "a short time ago"
            or r.n < 1.5 and "a year ago" or string.format("%d years ago", math.floor(r.n + 0.5)))
    end,
    rivals = function(who, _, you)
        return you and "Their leader and you are rivals" or "Their leader hates the one of " .. who
    end,
    need = function(who, r, you)
        return string.format("Short of %s, and %s %s it", Told.good(r.good), who, you and "make" or "makes")
    end,
    trade = function(who) return "They live off their trade with " .. who end,
    sameEnemy = function(who, r, you, model)
        return string.format("%s %s against %s", cap(who), you and "fight" or "fights", Told.name(model, r.who))
    end,
    tradesWithEnemy = function(who, r, you, model)
        return string.format("%s %s with %s", cap(who), you and "trade" or "trades", Told.name(model, r.who))
    end,
}
Told.LINES = LINES

---A reason in words.
---@param model CivModel
---@param reason DiploReason
---@param you integer Whom it is about
---@return string
function Told.reason(model, reason, you)
    if reason.text then return reason.text end
    local line = LINES[reason.key]
    return line and line(Told.name(model, you), reason, you == Standing.playerId(model), model) or reason.key
end

---How much a reason counts, one to three marks.
---@param reason DiploReason
---@return integer
function Told.marks(reason)
    local w = math.abs(reason.w)
    return (reason.block or w >= 0.35) and 3 or w >= 0.15 and 2 or 1
end

---@type table<string, string>
Told.MOOD = { war = "AT WAR", truce = "TRUCE", sworn = "YOUR LIEGE", liege = "SWORN TO YOU", friendly = "FRIENDLY",
    neutral = "NEUTRAL", cold = "COLD" }

---A party of strength `theirs` next to one of `yours`, in words: "four times as strong".
---@param theirs number
---@param yours number
---@return string words, integer way 1 when they are more, -1 when less, 0 alike
function Told.nextTo(theirs, yours)
    if theirs < 0.5 and yours < 0.5 then return "about the same", 0 end
    local more = theirs >= yours
    local ratio = (more and theirs or yours) / math.max(more and yours or theirs, 0.5)
    if ratio < 1.25 then return "about the same", 0 end
    local much = ratio >= 9.5 and "far" or ratio >= 5 and "much"
    if much then return much .. (more and " larger" or " smaller"), more and 1 or -1 end
    local words = { [2] = "twice", [3] = "three times", [4] = "four times", [5] = "five times" }
    if ratio < 1.75 then return more and "larger" or "smaller", more and 1 or -1 end
    local whole = words[math.floor(ratio + 0.5)]
    if more then return whole .. " as many", 1 end
    local part = { [2] = "half", [3] = "a third", [4] = "a quarter", [5] = "a fifth" }
    return part[math.floor(ratio + 0.5)] .. " as many", -1
end

Told.times = times

local WORD = { aggressive = "bold", cautious = "careful", cruel = "ruthless", just = "fair", brilliant = "disciplined" }

---A leader's character in words: "careful, fair"; empty for one of no mark.
---@param values table<string, number>
---@return string
function Told.character(values)
    local words = Character.words(values)
    for i, word in ipairs(words) do words[i] = WORD[word] or word end
    return table.concat(words, ", ", 1, math.min(2, #words))
end

---A span of play: "6 h", "40 min".
---@param seconds number
---@return string
function Told.left(seconds)
    if seconds >= 5400 then return string.format("%d h", math.floor(seconds / 3600 + 0.5)) end
    return string.format("%d min", math.max(1, math.floor(seconds / 60 + 0.5)))
end

return Told
