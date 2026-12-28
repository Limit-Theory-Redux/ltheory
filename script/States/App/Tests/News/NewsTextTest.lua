-- Checks the text program of the news (`Shared/News`) without a game, on a history of its own: every event that has a
-- desk is written for three papers (nobody's, and one of each side). No text has a gap, names somebody or a year its
-- facts don't hold, tells of its war what came later, or has two voices in one paragraph, and each comes back the
-- same from its saved picks (`past`); the desks of the running game are fed one story of each kind (`live`), and
-- agreements with every reason for one (`accords`). Documentaries of all four kinds are written in several turns with
-- the same checks, and the choice of the next one doesn't repeat a subject (`documentaries`).
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr News/NewsTextTest
local Application = require("States.Application")
local History = require("Shared.History")
local Desks = require("Shared.News.Desks")
local Documentary = require("Shared.News.Documentary")
local Find = require("Shared.News.Documentary.Find")
local Live = require("Shared.News.Desks.Live")
local NameCulture = require("Shared.History.NameCulture")
local Sheets = require("Shared.News.Sheets")
local Words = require("Shared.News.Words")
local Writer = require("Shared.News.Writer")

---@class NewsTextTest: Application
local NewsTextTest = Subclass("NewsTextTest", Application)

local SEED, YEARS, SYSTEMS = 3, 2000, 185
-- Every how many events one is written, and the longest a headline gets when all of its wordings are long.
local STEP, HEAD_LENGTH = 9, 100

function NewsTextTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        if self.failed <= 20 then Log.Warn("NewsTextTest: FAILED: " .. what, ...) end
    end
    return ok
end

---What is wrong with the shape of a text; nil when nothing is.
---@param text string
---@return string|nil
function NewsTextTest.flaw(text)
    if text:find("[<>{}]") then return "a gap" end
    if text:find("nil") or text:find("table:") then return "a value that is no word" end
    if text:find("  ") or text:find(" [%.,]") or text:find("%.%.") or text:find(",%.") then return "bad stops" end
    if text:find("^%l") or text:find("[%.%?] %l") then return "a sentence without a capital" end
    if text:gsub("the year 0", ""):find(" 0 ") or text:find("a fleet of no ") then return "a nought" end
    if text:find("%d%.%d") then return "a broken number" end
    for _, thing in ipairs({ "system", "ship", "station", "war", "year", "warship" }) do
        if text:find("%f[%a][Oo]ne " .. thing .. "s%f[%A]") then return "a wrong plural" end
    end
    return nil
end

---Every word of the names in a sheet, and every number that can be a year in it.
local function known(facts, words, years)
    for _, value in pairs(facts) do
        if type(value) == "table" then
            known(value, words, years)
        elseif type(value) == "string" then
            for word in value:gmatch("[%a%d]+") do words[word] = true end
        elseif type(value) == "number" and value == value then
            years[math.floor(value)] = true
        end
    end
end

---A name in the text that the sheet doesn't have; nil when all are there. The first word of a sentence may be any.
---@param text string
---@param words table<string, boolean>
---@return string|nil
local function strangeName(text, words)
    text = text:gsub("“(.-)”", "“”") -- quotes are our own words
    text = text:gsub("^%u%a*", ""):gsub("([%.%?:] )%u%a*", "%1"):gsub("([%.%?] “)%u%a*", "%1")
    for word in text:gmatch("%f[%a]%u%a+") do
        if not words[word] and word ~= "Admiral" then return word end
    end
    return nil
end

---Writes a sheet for a paper, checks it, and writes it again from its picks.
---@param sheet NewsSheet
---@param paper NewsPaper
function NewsTextTest:write(sheet, paper)
    local article = Writer.write(sheet, paper, self.memory)
    if not article then return end
    self.written = self.written + 1
    local text = table.concat(article.paras, " ")
    local flaw = self.flaw(article.head) or self.flaw(text)
    self:check(not flaw, "%s %s: %s in: %s | %s", tostring(sheet.id), sheet.event, tostring(flaw), article.head, text)
    self:check(#article.head <= HEAD_LENGTH, "a headline of %d letters: %s", #article.head, article.head)
    for _, para in ipairs(article.paras) do
        self:check(select(2, para:gsub("“", "")) <= 1, "two voices in one paragraph: %s", para)
    end
    if sheet.event == "warDeclared" then
        self:check(#sheet.war.took == 0 and sheet.war.lostA + sheet.war.lostB == 0 and not text:find("so far"),
            "a war just declared has losses already: %s", text)
    elseif sheet.event == "extinction" then
        self:check(#article.paras >= 3, "little is said of a realm that is gone: %s", text)
    end
    for _, other in ipairs(sheet.war and sheet.war.took or {}) do
        self:check(other.year <= sheet.year, "%s tells what came later: %s", tostring(sheet.id), text)
    end
    local words, years = {}, {}
    known(sheet, words, years)
    local strange = strangeName(text, words)
    self:check(not strange, "%s %s names %s, which is not in its facts: %s", tostring(sheet.id), sheet.event,
        tostring(strange), text)
    for year in text:gmatch("in (%d%d%d%d)%f[%D]") do
        self:check(years[tonumber(year)], "%s %s: the year %s is not in its facts: %s", tostring(sheet.id),
            sheet.event, year, text)
    end
    local again = Writer.write(sheet, paper, {}, article.picks)
    self:check(again and again.head == article.head and table.concat(again.paras, " ") == text,
        "%s %s is another text the second time", tostring(sheet.id), sheet.event)
end

---The papers a story is written for.
local function papers(sheet)
    local out = { { name = "Long Lane Wire" } }
    for _, side in ipairs({ "A", "B" }) do
        local realm = sheet[side]
        if realm then out[#out + 1] = { name = NameCulture.paperOf(realm.name), realm = realm.name } end
    end
    return out
end

---The history's own events.
function NewsTextTest:past(model)
    local home = 1
    for _, system in ipairs(model.systems) do
        if system.owner and system.capital then
            home = system.id
            break
        end
    end
    local jumps, seen = Sheets.jumps(model, home), {}
    for i = 1, #model.events, STEP do
        local e = model.events[i]
        if Desks[e.kind] then
            local others = {}
            for k = math.max(1, i - 6), math.min(#model.events, i + 6) do others[#others + 1] = model.events[k] end
            local sheet = Sheets.event(model, e, others, e.year, jumps)
            for _, paper in ipairs(papers(sheet)) do self:write(sheet, paper) end
            seen[e.kind] = true
        end
    end
    for _, kind in ipairs({ "warDeclared", "conquest", "seizure", "treaty", "succession", "schism", "plague" }) do
        self:check(seen[kind], "the history has no %s to write about", kind)
    end
end

---The stories of the running game, one of each kind and cause.
function NewsTextTest:live(model)
    local a, b, place
    for _, system in ipairs(model.systems) do
        if system.owner and not a then a, place = system.owner, system.id end
        if system.owner and system.owner ~= a then b = b or system.owner end
    end
    local station = "Refinery 1"
    local stories = {
        { event = "strike", a = a, b = b, station = station, ships = 8 },
        { event = "strike", a = a, b = b, station = station, ships = 1 },
        { event = "shortage", a = a, station = station, good = "steel", uses = "hull plates" },
        { event = "shortage", a = a, station = station, good = "steel", cause = "raid", raiders = true },
        { event = "shortage", a = a, b = b, station = station, good = "steel", cause = "convoy" },
        { event = "shortage", a = a, station = station, good = "steel", cause = "ship", raiders = true,
            lost = "Hauler 12", from = "Smelter 4", uses = "hull plates" },
        { event = "shortage", station = station, good = "steel", cause = "station", lost = "Smelter 2" },
        { event = "shortageOver", a = a, station = station, good = "steel", lasted = "about 40 minutes" },
        { event = "convoy", a = a, b = b, outcome = "lost", start = "Altair", to = "Vega", cargo = "steel", ships = 3 },
        { event = "convoy", a = a, raiders = true, outcome = "broken", start = "Altair", to = "Vega", ships = 1 },
        { event = "shipLost", ship = "Hauler 8" },
        { event = "robbery", a = a, station = station, cargo = "steel and food" },
        { event = "robbery", ship = "Hauler 3", cargo = "steel" },
        { event = "built", a = a, station = station },
    }
    local seen = {}
    for i, facts in ipairs(stories) do
        facts.id, facts.place = "live" .. i, place
        for _ = 1, 4 do
            local sheet = Sheets.live(model, facts, model.year)
            for _, paper in ipairs(papers(sheet)) do self:write(sheet, paper) end
        end
        seen[facts.event] = true
    end
    local entries = {
        { kind = "battle", actors = { a, b }, magnitude = 31, lost = { 12, 19 } },
        { kind = "battle", actors = { a, b }, magnitude = 3, lost = { 0, 3 }, times = 4 },
        { kind = "battle", actors = { a, b }, magnitude = 1, lost = { 1, 0 } },
        { kind = "stationLost", actors = { a, b }, magnitude = 1 },
        { kind = "stationLost", actors = { a }, magnitude = 2 },
        { kind = "deed", actors = { a }, magnitude = 4, who = "Tamsin Orrel" },
        { kind = "deed", actors = { a }, magnitude = 1, outcome = "station" },
        { kind = "deed", actors = {}, magnitude = 1, outcome = "built", who = "Tamsin Orrel" },
        { kind = "deed", actors = { b }, magnitude = 1, outcome = "lost", who = "Tamsin Orrel" },
        { kind = "deed", actors = {}, magnitude = 9, outcome = "raiders", who = "Tamsin Orrel" },
        { kind = "deed", actors = { a, b }, magnitude = 12, outcome = "fight" },
        { kind = "goodDeed", actors = { a }, magnitude = 1, outcome = "saved", who = "Tamsin Orrel", site = station },
        { kind = "goodDeed", actors = { a }, magnitude = 1, outcome = "relief", site = station, good = "steel" },
        { kind = "goodDeed", actors = {}, magnitude = 1, outcome = "trail", who = "Tamsin Orrel",
            site = "The Lost Fleet" },
    }
    for i, e in ipairs(entries) do
        e.id, e.place, e.year, e.figures = "entry" .. i, place, model.year, {}
        for _ = 1, 4 do
            local sheet = Sheets.event(model, e, nil, model.year)
            for _, paper in ipairs(papers(sheet)) do self:write(sheet, paper) end
        end
        seen[e.kind] = true
    end
    for kind in pairs(Live) do self:check(seen[kind], "the test has no story for the desk %s", kind) end
end

---All words of a documentary.
---@param piece NewsPiece
---@return string
local function wordsOf(piece)
    local out = { piece.title .. ".", piece.open }
    for _, chapter in ipairs(piece.chapters) do
        out[#out + 1] = chapter.title .. "."
        for _, para in ipairs(chapter.paras) do out[#out + 1] = para end
    end
    return table.concat(out, " ")
end

---The longer pieces about the past.
function NewsTextTest:documentaries(model)
    local upTo, seen = #model.events, {}
    for _, subject in ipairs(Find.all(model, upTo, 4)) do
        seen[subject.kind] = true
        for turn = 0, 2 do
            local piece = Documentary.write(model, subject, upTo, turn)
            local text = wordsOf(piece)
            local flaw = self.flaw(text)
            self:check(not flaw, "the documentary %s has %s: %s", piece.title, tostring(flaw), text)
            self:check(piece.words >= 200, "the documentary %s has %d words", piece.title, piece.words)
            self:check(wordsOf(Documentary.write(model, subject, upTo, turn)) == text,
                "the documentary %s is another text the second time", piece.title)
        end
    end
    for _, kind in ipairs({ "feud", "place", "realm", "life" }) do
        self:check(seen[kind], "the history has no %s for a documentary", kind)
    end
    local told, turns, had = {}, {}, {}
    for i = 1, 6 do
        local subject = Documentary.next(model, upTo, told, turns)
        if not self:check(subject, "there is no documentary number %d", i) then break end
        local key = subject.kind .. " " .. subject.a .. " " .. tostring(subject.b)
        self:check(not had[key], "the documentary %s is told twice", key)
        had[key] = true
        told[#told + 1] = subject
        turns[subject.kind] = (turns[subject.kind] or 0) + 1
    end
end

---What realms agree on, with each reason there is for it, and how it ends.
function NewsTextTest:accords(model)
    local ids = {}
    for _, faction in ipairs(model.factions) do if faction.alive then ids[#ids + 1] = faction.id end end
    local a, b, c = ids[1], ids[2], ids[3]
    local entries = { { "truce broken" }, { "trade broken" }, { "trade ended" }, { "trade refused" },
        { "truce refused" } }
    for _, why in ipairs({ { "need", 1 }, { "goods", 2 }, { "helped", 3 }, { "ties" }, { "near" }, { "kept" },
        { "foe", c }, { "paid", 250000 }, { "tired" }, { "beaten" }, { "weaker" } }) do
        entries[#entries + 1] = { "truce", why[1], why[2] }
        entries[#entries + 1] = { "trade", why[1], why[2] }
    end
    for _, entry in ipairs(entries) do
        local id = model:record(model.Kind.Accord, { actors = { a, b }, outcome = entry[1], why = entry[2],
            whyOf = entry[3] })
        local sheet = Sheets.event(model, model.events[id], nil, model.year)
        for _ = 1, 3 do
            for _, paper in ipairs(papers(sheet)) do self:write(sheet, paper) end
        end
    end
end

function NewsTextTest:onInit()
    self.passed, self.failed, self.written, self.memory = 0, 0, 0, {}
    local model = History.runOnGalaxy(nil, SEED, YEARS, { systems = SYSTEMS })
    for _, part in ipairs({ "past", "live", "documentaries", "accords" }) do
        local ok, err = pcall(self[part], self, model)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("NewsTextTest: %d articles, %d passed, %d failed", self.written, self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return NewsTextTest
