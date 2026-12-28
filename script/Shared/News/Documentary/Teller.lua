local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("Documentaries")

---Tells one documentary: picks the wording of each spot, fills in its names and numbers, and keeps track of which
---names have been said. Which wording a spot gets follows from the piece's turn alone (how many of its kind were
---told before): the next piece of the kind says it another way, and a save keeps one small number.
---@class NewsTeller
---@field model CivModel
---@field turn integer
---@field wordings table<string, table>
---@field hero integer|nil The person the piece is about: their family name is always enough
---@field last boolean Whether the last chapter is being told: the only one that reads the galaxy of today
---@field named { early: table, late: table } The realms and people named, before the last chapter and in it
---@field clash { early: table, late: table } The names that more than one of them share
local Teller = {}
Teller.__index = Teller

---@param model CivModel
---@param turn integer
---@param wordings table<string, table>
---@param clash { early: table, late: table }|nil
---@return NewsTeller
function Teller.new(model, turn, wordings, clash)
    return setmetatable({
        model = model,
        turn = turn,
        wordings = wordings,
        said = {},
        last = false,
        named = { early = {}, late = {} },
        clash = clash or { early = {}, late = {} },
    }, Teller)
end

local function hash(...)
    local h = 5381
    for _, v in ipairs({ ... }) do
        v = tostring(v)
        for i = 1, #v do h = (h * 33 + v:byte(i)) % 2147483647 end
    end
    return h
end

local function gcd(a, b)
    while b > 0 do a, b = b, a % b end
    return a
end

---A wording as text. One that is only true sometimes is a table: `when` names the fact it needs, its first text
---is told with it, the second without.
---@param wording string|{ when: string, [1]: string, [2]: string }
---@param facts table
---@return string
local function settle(wording, facts)
    if type(wording) == "string" then return wording end
    return facts[wording.when] and wording[1] or wording[2]
end

---The wording of a spot. All of a spot's wordings are told once before one comes again, in an order that changes
---from round to round.
---@param slot string
---@param facts table
---@return string
function Teller:pick(slot, facts)
    local list = self.wordings[slot]
    local n = #list
    local round, at = math.floor(self.turn / n), self.turn % n
    local step = 1 + hash(slot, round) % math.max(1, n - 1)
    while n > 1 and gcd(step, n) > 1 do step = step % (n - 1) + 1 end
    return settle(list[(at * step + hash(slot)) % n + 1], facts)
end

---A title or a chapter's heading. A wording that needs a name the piece doesn't have is never used.
---@param slot string
---@param names table
---@return string
function Teller:head(slot, names)
    local fit = {}
    for _, wording in ipairs(self.wordings[slot]) do
        local text, whole = settle(wording, names), true
        for key in text:gmatch("{(%a+)}") do whole = whole and names[key] ~= nil end
        if whole then fit[#fit + 1] = text end
    end
    local step = (#fit > 2 and #fit % 2 == 1) and 2 or 1
    local text = fit[(self.turn * step + hash(slot)) % #fit + 1]
    return Words.cap((text:gsub("{(%a+)}", function(key) return tostring(names[key]) end)))
end

---Notes that `id` was named with a word others may share, and tells whether another in this piece does.
---@param word string
---@param id integer
---@return boolean
function Teller:shared(word, id)
    local named = self.last and self.named.late or self.named.early
    named[word] = named[word] or {}
    named[word][id] = true
    return self.clash.early[word] or self.last and self.clash.late[word] or false
end

---A realm's name: in full the first time, then short ("the Throne", or "Ardent" when there are two Thrones).
---@param id integer
---@param full boolean
---@return string
function Teller:realm(id, full)
    local name = self.model.factions[id].name
    local kind = Words.kind(name)
    local shared = self:shared("realm " .. kind, id)
    if full or not self.said["realm" .. id] then
        self.said["realm" .. id] = true
        return name
    end
    return shared and Words.stem(name) or "the " .. kind
end

---A person's name: in full the first time, then the family name, unless two people in the piece share it.
---@param id integer
---@param full boolean
---@return string
function Teller:person(id, full)
    local person = self.model.figures[id]
    local shared = self:shared("family " .. person.family, id)
    if full or not self.said["person" .. id] or shared and id ~= self.hero then
        self.said["person" .. id] = true
        return person.given .. " " .. person.family
    end
    return person.family
end

---A year below 100 reads as a number of things without the word before it.
local function year(value, before)
    if type(value) ~= "number" or value >= 100 then return tostring(value) end
    return (before == "year " and "" or "the year ") .. value
end

local function numberFirst(before, n, after)
    n = tonumber(n)
    if n > 99 then return nil end
    return before .. Words.cap(Words.words(n)) .. after
end

---Fills a text: {R:A} a realm, {P:K} a person, {S:X} a system, each with 's for the possessive and + for the full
---name; {y} a year; any other {key} a word or a number.
---@param text string
---@param facts table
---@return string
function Teller:fill(text, facts)
    text = text:gsub("(){([^}]+)}", function(at, slot)
        local kind, key = slot:match("^(%u):(.+)$")
        local own, full = false, false
        if key and key:sub(-2) == "'s" then key, own = key:sub(1, -3), true end
        if key and key:sub(-1) == "+" then key, full = key:sub(1, -2), true end
        local value = facts[key or slot]
        if value == nil then return "<" .. slot .. ">" end
        local out
        if kind == "R" then
            out = self:realm(value, full)
        elseif kind == "P" then
            out = self:person(value, full)
        elseif kind == "S" then
            out = self.model.systems[value].name
        elseif slot:match("^y%w?$") then
            out = year(value, text:sub(at - 5, at - 1))
        else
            out = type(value) == "number" and Words.num(value) or tostring(value)
        end
        return own and Words.poss(out) or out
    end)
    -- A number that opens a sentence is written out.
    text = text:gsub("^()(%d+)( )", function(_, n, after) return numberFirst("", n, after) end)
    text = text:gsub("([%.%?] )(%d+)( )", numberFirst)
    text = text:gsub("were the year (%d+) to the year (%d+)", "were the years %1 to %2")
    text = text:gsub("were the year (%d+) to (%d+)", "were the years %1 to %2")
    return (Words.cap(text):gsub("([%.%?] )(%l)", function(stop, letter) return stop .. letter:upper() end))
end

---A paragraph being built.
---@class NewsParagraph
---@field teller NewsTeller
---@field facts table What all its sentences may use
---@field lines string[]
local Paragraph = {}
Paragraph.__index = Paragraph

---@param facts table
---@return NewsParagraph
function Teller:para(facts)
    return setmetatable({ teller = self, facts = facts, lines = {} }, Paragraph)
end

---Adds the sentence of a spot when `when` holds.
---@param when any
---@param slot string
---@param more table|nil Facts of this sentence alone, before the paragraph's
---@return NewsParagraph self
function Paragraph:add(when, slot, more)
    if when then
        local facts = setmetatable(more or {}, { __index = self.facts })
        self.lines[#self.lines + 1] = self.teller:fill(self.teller:pick(slot, facts), facts)
    end
    return self
end

---@return string
function Paragraph:text() return table.concat(self.lines, " ") end

---The opening of every third piece of a kind: in the middle of the story, when it has such a moment.
---@param facts table
---@param when any
---@param slot string
---@param more table|nil
---@return NewsParagraph|nil
function Teller:cold(facts, when, slot, more)
    if self.turn % 3 ~= 1 or not when then return nil end
    return self:para(facts):add(true, slot, more)
end

---@class NewsChapter
---@field title string
---@field paras string[]

---Adds a chapter to a piece, unless none of its paragraphs has anything to say.
---@param chapters NewsChapter[]
---@param title string
---@param paras NewsParagraph[]
---@return NewsChapter|nil
function Teller.chapter(chapters, title, paras)
    local texts = {}
    for _, para in ipairs(paras) do
        if #para.lines > 0 then texts[#texts + 1] = para:text() end
    end
    if #texts == 0 then return nil end
    local chapter = { title = title, paras = texts }
    chapters[#chapters + 1] = chapter
    return chapter
end

return Teller
