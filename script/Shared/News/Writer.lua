local Causes = require("Shared.News.Causes")
local Desks = require("Shared.News.Desks")
local NameCulture = require("Shared.History.NameCulture")
local Phrases = require("Shared.News.Phrases")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The text program")

---Writes one article from a sheet of facts: chooses the angle, the headline and the first sentence, puts the parts
---in order, turns clauses into sentences and names everyone in full once and shortly after. An article is saved as
---its sheet and its picks (small numbers), and written again from them: the same text every time.
---@class NewsWriter
---@field sheet NewsSheet
---@field paper NewsPaper
---@field memory table When each wording was last used, shared by all articles
---@field saved integer[]|nil The picks of an article written before
---@field picks integer[] The wordings chosen, in the order they were asked for
---@field side "A"|"B"|nil The side of the story the paper belongs to
---@field angle string
---@field x table The words the angle set
---@field said table<string|integer, boolean> Who was named already
local Writer = {}
Writer.__index = Writer

---@class NewsPaper
---@field name string
---@field realm string|nil The realm whose paper it is; nil: it belongs to nobody

---@class NewsArticle
---@field paper string
---@field side "A"|"B"|nil
---@field angle string
---@field worth number
---@field head string
---@field paras string[] The first is the lead
---@field picks table

-- An angle told lately is worth this much less at first, and one point more with every article since.
local ANGLE_TIRED = 3
-- The longest headline.
local HEAD_LENGTH = 72
-- Two clauses about the same realm or person are joined when neither is longer than this.
local JOIN_FIRST, JOIN_SECOND = 90, 80

local ORDERS = {
    "details quote background other next",
    "quote details other background next",
    "details background quote other next",
}

local TITLES = {
    Kingdom = "monarch", Empire = "ruler", Corporation = "chief", TradingGuild = "chief", Marauders = "chief",
}

---@param realm string
---@return string
local function titleIn(realm) return TITLES[NameCulture.KindOfPolity[Words.kind(realm)]] or "leader" end

---A number that follows from its arguments alone.
local function hash(...)
    local h = 5381
    for _, v in ipairs({ ... }) do
        v = tostring(v)
        for i = 1, #v do h = (h * 33 + v:byte(i)) % 2147483647 end
    end
    return h
end

---One of a slot's wordings: the one used longest ago, or the saved one. A wording may be a table: `[1]` its text,
---and it is open only when `when` is true or the angle set the word `key`.
---@param slot string
---@param list (string|table)[]
---@return string|nil text nil when none is open
function Writer:pick(slot, list)
    self.asked = self.asked + 1
    local saved = self.saved and self.saved[self.asked]
    local chosen, best, open = nil, nil, 0
    for i, wording in ipairs(list) do
        local usable = true
        if type(wording) == "table" then
            usable = wording.when
            if wording.key then usable = self.x[wording.key] end
        end
        if usable then
            open = open + 1
            if saved == i then
                chosen, best = i, -1
            elseif not chosen or best >= 0 then
                -- Among wordings used equally long ago the article's own draw decides.
                local used = self.memory[slot .. i] or 0
                local draw = hash(self.sheet.id, self.paper.name, slot, open) % 1000
                local rank = used * 1000 + draw
                if not best or rank < best then chosen, best = i, rank end
            end
        end
    end
    self.picks[self.asked] = chosen or 0
    if not chosen then return nil end
    if not self.saved then
        self.memory.n = (self.memory.n or 0) + 1
        self.memory[slot .. chosen] = self.memory.n
    end
    local wording = list[chosen]
    return type(wording) == "table" and wording[1] or wording
end

---A realm's name: in full at first, then short.
---@param name string
---@param own boolean Its possessive
---@param bare boolean The way a headline says it, without the article
---@return string
function Writer:realm(name, own, bare)
    local out
    if bare then
        out = Words.bare(name)
    elseif not self.said[name] then
        out = name
        self.said[name] = true
    else
        out = self.clash[Words.kind(name)] and Words.stem(name) or ("the " .. Words.kind(name))
    end
    return own and Words.poss(out) or out
end

---@param person NewsPerson
---@return string
local function fullName(person)
    return (person.role == "admiral" and "Admiral " or "") .. person.given .. " " .. person.family
end

---A person's name: in full at first, then the family name, unless two of them share it.
---@param person NewsPerson
---@param aged boolean Their age with it, the first time it is asked for
---@param own boolean Its possessive
---@return string
function Writer:person(person, aged, own)
    local out
    if not self.said[person.id] then
        self.said[person.id] = true
        out = fullName(person)
    else
        local many = (self.families[person.family] or 0) > 1
        if many and self.newest == person.id then
            out = "the new " .. titleIn(person.realm)
            return own and Words.poss(out) or out
        end
        out = many and (person.given .. " " .. person.family) or person.family
    end
    if aged and not self.aged[person.id] then
        self.aged[person.id] = true
        out = out .. ", " .. person.age .. ","
    end
    return own and Words.poss(out) or out
end

---What stands in one pair of braces.
---@param slot string
---@param x table
---@return string
function Writer:slot(slot, x)
    local lean = slot:match("^~(.+)")
    if lean then return Phrases[lean][self.side or "N"] end
    local key = slot:match("^:(.+)")
    if key then
        local value = x[key]
        if value == nil then value = self.x[key] end
        if value == nil then value = self.sheet[key] end
        if type(value) == "number" then return Words.num(value) end
        value = tostring(value)
        return value:find("{", 1, true) and self:fill(value, x) or value
    end
    local who, tail = slot:match("^(%a+)(.*)$")
    local value = x[who] or type(self.x[who]) == "table" and self.x[who] or self.sheet[who]
    if type(value) == "string" then value = { kind = "realm", name = value } end
    if not value then return "<" .. slot .. ">" end
    if value.kind == "realm" then
        if tail == "=title" then return titleIn(value.name) end
        return self:realm(value.name, tail:sub(-2) == "'s", tail:sub(1, 1) == "-")
    elseif value.kind == "person" then
        if tail == "-" then
            return (self.families[value.family] or 0) > 1 and (value.given .. " " .. value.family) or value.family
        elseif tail == "+" then
            self.said[value.id] = true
            return fullName(value)
        end
        return self:person(value, tail:find(",") ~= nil, tail:find("'s") ~= nil)
    end
    return tail == "'s" and Words.poss(value.name) or value.name
end

---Fills a text from left to right. {A} a realm, {A's} its possessive, {A-} its name in a headline, {A=title} what
---its leader is called; {K} a person, {K,} with their age, {K-} the family name; {P} a place; {:key} a word or a
---number of the clause, the angle or the sheet; {~word} a word that leans the paper's way.
---@param text string
---@param x table|nil The clause's own words
---@return string
function Writer:fill(text, x)
    x = x or {}
    text = text:gsub("{([^}]+)}", function(slot) return self:slot(slot, x) end)
    -- "the Compact's ruler, X, 78, said": a comma before a full stop goes.
    text = text:gsub(",([%.;:,])", "%1"):gsub(",$", ""):gsub("  +", " ")
    return (text:gsub("([%.%?] )(%l)", function(stop, letter) return stop .. letter:upper() end))
end

---The realm a sentence opens with, as it stands there ("The Compact", or "Ardent"); nil when it opens otherwise.
---@param sentence string
---@return string|nil
function Writer:opensWith(sentence)
    local name = sentence:match("^(The %u%l+) %l")
    -- "The Kingdom of Orsa" is a full name.
    if name then return not sentence:find("^The %u%l+ of %u") and name or nil end
    name = sentence:match("^(%u%l+) %l")
    return name and self.stems[name] and name or nil
end

---Turns clauses into a paragraph. A clause is `{ who = "{A}", does = "…" }` or `{ "A whole sentence." }`, with its
---words in `x`. Two short ones in a row about the same realm or person become one sentence, and a realm that opened
---the sentence before is "It".
---@param clauses table[]
---@return string
function Writer:sentences(clauses)
    local out, i = {}, 1
    while clauses[i] do
        local clause, after = clauses[i], clauses[i + 1]
        if clause[1] then
            out[#out + 1] = Words.cap(self:fill(clause[1], clause.x))
        else
            local line = self:fill(clause.who .. " " .. clause.does, clause.x)
            if after and after.who == clause.who and (clause.x or {}).X == (after.x or {}).X
                and #line < JOIN_FIRST and #after.does < JOIN_SECOND then
                line = line .. " and " .. self:fill(after.does, after.x)
                i = i + 1
            end
            out[#out + 1] = Words.cap(line) .. "."
        end
        i = i + 1
    end
    for k = #out, 2, -1 do
        local before, name = self:opensWith(out[k - 1]), self:opensWith(out[k])
        if name and name == before and not out[k]:find(",? while ") then out[k] = "It" .. out[k]:sub(#name + 1) end
    end
    return table.concat(out, " ")
end

---Notes every realm and person of a sheet, and which of them share a word: two Syndicates, two people of one family.
---@param facts table
---@param depth integer
---@param known table<string|integer, boolean>
function Writer:meet(facts, depth, known)
    local function realm(name)
        if known[name] then return end
        known[name] = true
        self.stems[Words.stem(name)] = true
        local kind = Words.kind(name)
        if self.kinds[kind] then self.clash[kind] = true end
        self.kinds[kind] = true
    end
    for _, value in pairs(facts) do
        if type(value) == "table" then
            if value.kind == "realm" and value.name then
                realm(value.name)
            elseif value.kind == "person" and not known[value.id] then
                known[value.id] = true
                self.families[value.family] = (self.families[value.family] or 0) + 1
            end
            if depth > 0 then self:meet(value, depth - 1, known) end
        elseif type(value) == "string" and NameCulture.isRealm(value) then
            realm(value)
        end
    end
end

---Of the angles that are true, the one worth the most; an angle told lately is worth a little less.
---@param desk NewsDesk
---@return NewsAngle|nil angle, number worth, table words
function Writer:chooseAngle(desk)
    local sheet, memory = self.sheet, self.memory
    local best, worth, words
    for _, angle in ipairs(desk.angles) do
        local x = angle.when(sheet, self)
        if x then
            local value = angle.worth
            local last = memory["angle" .. sheet.event .. angle.name]
            if self.saved then
                if self.saved.angle == angle.name then value = 1000 end
            elseif last then
                value = value - math.max(0, ANGLE_TIRED - (memory.articles or 0) + last)
            end
            if not best or value > worth then best, worth, words = angle, value, type(x) == "table" and x or {} end
        end
    end
    return best, worth, words
end

---What a story is worth beside its angle: a small realm's new leader is news at home only, and so is one who
---follows a short reign.
---@param angle string
---@return number
function Writer:reach(angle)
    local sheet = self.sheet
    if self.side then return 1 end
    local size = math.max(sheet.A and sheet.A.systems or 0, sheet.B and sheet.B.systems or 0)
    local factor = 1
    if (sheet.event == "succession" or sheet.event == "coup") and size <= 2 then factor = 0.4 end
    if sheet.event == "succession" and angle ~= "murder" and (sheet.reign or 0) < 25 then factor = factor * 0.6 end
    return factor
end

---The headline: a paper of one side may have its own. One that is too long is not used, unless all are.
---@param desk NewsDesk
---@param angle NewsAngle
---@return string
function Writer:headline(desk, angle)
    local own = self.side and desk.own and (not desk.own.only or desk.own.only[angle.name]) and desk.own[self.side]
    local heads, shortest, least = {}, nil, nil
    for i, head in ipairs(own and own.head or angle.head) do
        local text, key = head, nil
        if type(head) == "table" then text, key = head[1], head.key end
        local length = #self:fill(text)
        local usable = not key or self.x[key]
        heads[i] = { text, when = usable and length <= HEAD_LENGTH }
        if usable and (not least or length < least) then shortest, least = text, length end
    end
    local head = self:pick("head" .. self.sheet.event .. (own and self.side or angle.name), heads) or shortest
    return Words.cap(self:fill(head))
end

---@param sheet NewsSheet
---@param paper NewsPaper
---@return "A"|"B"|nil
local function sideOf(sheet, paper)
    if not paper.realm then return nil end
    if sheet.A and sheet.A.name == paper.realm then return "A" end
    if sheet.B and sheet.B.name == paper.realm then return "B" end
    return nil
end

---The person who has just taken over: the text may call them "the new ruler" when the family name is not enough.
---@param sheet NewsSheet
---@return integer|nil
local function newcomer(sheet)
    if sheet.event == "succession" and sheet.K then return sheet.K.id end
    if sheet.event ~= "assassination" then return nil end
    local id
    for _, other in ipairs(sheet.also or {}) do
        if other.kind == "succession" and other.who then id = other.who.id end
    end
    return id
end

---Clauses one by one.
---@param clauses table[]
---@return table[][]
local function voices(clauses)
    local out = {}
    for i, clause in ipairs(clauses) do out[i] = { clause } end
    return out
end

---Writes the article of a sheet for a paper.
---@param sheet NewsSheet
---@param paper NewsPaper
---@param memory table Shared by all articles; the writer keeps in it when each wording was last used
---@param saved table|nil The picks of the article written before: the same text again
---@return NewsArticle|nil article nil when there is no desk for the event, or nothing true to say
function Writer.write(sheet, paper, memory, saved)
    local desk = Desks[sheet.event]
    if not desk then return nil end
    local self = setmetatable({
        sheet = sheet, paper = paper, memory = memory, saved = saved, picks = {}, asked = 0, said = {}, aged = {},
        kinds = {}, clash = {}, stems = {}, families = {}, x = {}, side = sideOf(sheet, paper),
        newest = newcomer(sheet),
    }, Writer)
    self:meet(sheet, 3, {})
    local angle, worth, words = self:chooseAngle(desk)
    if not angle then return nil end
    self.x, self.angle = words, angle.name
    if not saved then
        memory.articles = (memory.articles or 0) + 1
        memory["angle" .. sheet.event .. angle.name] = memory.articles
    end
    local article = {
        paper = paper.name, side = self.side, angle = angle.name, worth = worth * self:reach(angle.name),
        head = self:headline(desk, angle), paras = {},
    }
    -- The headline doesn't count as naming someone.
    self.said, self.aged = {}, {}
    local leads = self.side and angle["lead" .. self.side] or angle.lead
    article.paras[1] = Words.cap(self:fill(self:pick("lead" .. sheet.event .. angle.name, leads)))
    for part in self:pick("order", ORDERS):gmatch("%a+") do
        local clauses = desk[part] and desk[part](sheet, self)
        local cause = part == "details" and Causes.clause(sheet, self)
        if cause then
            clauses = clauses or {}
            table.insert(clauses, 1, cause)
        end
        -- Each voice has a paragraph of its own.
        for _, group in ipairs(clauses and (part == "quote" and voices(clauses) or { clauses }) or {}) do
            local text = self:sentences(group)
            if #text > 0 then article.paras[#article.paras + 1] = text end
        end
    end
    self.picks.angle = angle.name
    article.picks = self.picks
    return article
end

return Writer
