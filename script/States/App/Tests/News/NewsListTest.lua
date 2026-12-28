-- Checks how the news are collected and kept (`Shared/News/NewsList`, `PastNews`, `Archive`, `Modules/News`) without a
-- game, on a history of its own that plays on for some years: the history's new events become stories, those of
-- one war one story with chapters (`collect`); a station tells the eight that matter most, once news had
-- time to travel, and each once (`dock`); the list never holds more than its limit and keeps what goes on (`clean`);
-- a saved list reads the same after loading (`saved`); documentaries come hours apart, one unread at a time, and
-- the search for one is cut into short slices (`archive`); and what the running game reports becomes stories with the
-- names of its stations and ships (`facts`).
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr News/NewsListTest
local Application = require("States.Application")
local Entity = require("Core.ECS.Entity")
local Archive = require("Shared.News.Archive")
local History = require("Shared.History")
local NewsDefs = require("Shared.Definitions.NewsDefs")
local NewsDesk = require("Modules.News.Managers.NewsDesk")
local NewsFacts = require("Modules.News.Managers.NewsFacts")
local NewsList = require("Shared.News.NewsList")
local Recipes = require("Shared.Definitions.RecipeDefs")
local Economy = require("Modules.Economy.Components")
local SaveFile = require("SaveFile")

---@class NewsListTest: Application
local NewsListTest = Subclass("NewsListTest", Application)

local SEED, YEARS, SYSTEMS = 5, 1900, 185
local PLAYED_YEARS = 40
-- The longest a documentary's search may run between two pauses (ms); a loaded machine needs some room.
local SLICE_MS = 12

function NewsListTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        if self.failed <= 20 then Log.Warn("NewsListTest: FAILED: " .. what, ...) end
    end
    return ok
end

---Plays the history on: a year between two looks, stamped as the running game's.
function NewsListTest:collect(model)
    local LiveEntries = require("Shared.History.LiveEntries")
    NewsDesk:clear()
    NewsDesk:begin(model, 0)
    local home
    for _, system in ipairs(model.systems) do
        if system.owner and system.capital then
            home = system
            break
        end
    end
    self.home = home.id
    local before, now, chapters, followed = #model.events, 0, 0, 0
    for _ = 1, PLAYED_YEARS do
        local from = #model.events
        now = now + NewsDefs.LookS
        model:run(1, 1)
        LiveEntries.stamp(model, from, now)
        NewsDesk:look(model, now, self.home)
    end
    self.now = now
    -- The last war of each two sides: an older one is over, though they may fight again.
    local lastWar = {}
    local function sidesOf(item) return model.pairKey(item.sides[1], item.sides[2]) end
    local function warOf(item) return tonumber(item.key:match("^war:(%d+)")) or 0 end
    for _, item in ipairs(NewsDesk.list.items) do
        if item.sides then lastWar[sidesOf(item)] = math.max(lastWar[sidesOf(item)] or 0, warOf(item)) end
    end
    local keys = {}
    for _, item in ipairs(NewsDesk.list.items) do
        self:check(not keys[item.key], "the story %s is in the list twice", item.key)
        keys[item.key] = true
        self:check(item.dist <= NewsDefs.Reach, "%s came from %d jumps away", item.key, item.dist)
        self:check(not NewsDefs.Silent[item.sheet.event], "%s makes a story", item.sheet.event)
        chapters = chapters + #(item.chapters or {})
        if item.chapters and item.key:find("^war:") and item.sheet.event ~= "warDeclared" then followed = followed + 1 end
        if item.sides then
            local isOn = model:atWar(item.sides[1], item.sides[2]) and warOf(item) == lastWar[sidesOf(item)]
            self:check((item.open or false) == isOn, "%s is open: %s", item.key, tostring(item.open))
        end
    end
    self:check(#NewsDesk.list.items > 0, "no story in %d events", #model.events - before)
    self:check(chapters > 0 and followed > 0, "no war has a second chapter")
    Log.Info("NewsListTest: %d events in %d years, %d stories, %d chapters", #model.events - before, PLAYED_YEARS,
        #NewsDesk.list.items, chapters)
    -- The same look again finds nothing new.
    local count, last = #NewsDesk.list.items, NewsDesk.list.lastId
    NewsDesk:look(model, now + 1, self.home)
    self:check(#NewsDesk.list.items == count and NewsDesk.list.lastId == last, "a second look finds the same again")
end

function NewsListTest:dock(model)
    local list = NewsDesk.list
    local realm = model.factions[model.systems[self.home].owner].name
    local due = 0
    for _, item in ipairs(list.items) do
        if item.due <= self.now then due = due + 1 end
        self:check(item.due == item.at + item.dist * NewsDefs.JumpS, "%s is due at %d", item.key, item.due)
    end
    local heard, visits = 0, 0
    repeat
        local articles = list:hear(self.now, realm)
        self:check(#articles <= NewsDefs.AtDock, "a station tells %d stories", #articles)
        heard, visits = heard + #articles, visits + 1
        for _, article in ipairs(articles) do
            self:check(#article.paras > 0 and not article.head:find("[<>]"), "a story without a text: %s", article.head)
            self:check(article.side == nil or article.paper:find("^The .+ %u%l+$"), "%s takes a side", article.paper)
        end
    until #articles == 0 or visits > 20
    self:check(heard == due, "%d of %d stories were told", heard, due)
    for _, item in ipairs(list.items) do
        self:check((item.paper ~= nil) == (item.due <= self.now), "%s was told before it could be known", item.key)
    end
end

---A made-up small story.
local function story(i, at, fields)
    local out = {
        key = "test:" .. i, at = at, worth = 3, dist = i % 5,
        sheet = { event = "robbery", id = "test:" .. i, year = 1900, now = 1900, also = {}, P = { kind = "place", name = "Altair" },
            ship = "Hauler " .. i, cargo = "steel" },
    }
    for k, v in pairs(fields or {}) do out[k] = v end
    return out
end

function NewsListTest:clean()
    local list = NewsList()
    list:add(story(0, 0, { key = "going on", open = true, worth = 2, dist = 0 }), 0)
    list:add(story(0, 0, { key = "mine", mine = true, worth = 6, dist = 0 }), 0)
    list:add(story(0, 0, { key = "small", worth = 2, dist = 1 }), 0)
    for i = 1, 500 do
        list:add(story(i, i * 120), i * 120)
        self:check(#list.items <= NewsDefs.Kept, "the list holds %d", #list.items)
    end
    self:check(list:find("going on"), "a story that goes on was let go")
    self:check(list:find("mine"), "the player's own story was let go before small ones")
    self:check(not list:find("small"), "a small old story was kept")
    self:check(not list:add(story(1000, 60000, { worth = 2, dist = 6 }), 60000), "a small story from far away was taken in")
    -- All of them going on: the oldest goes.
    local open = NewsList()
    for i = 1, NewsDefs.Kept + 1 do open:add(story(i, i, { open = true, dist = 0 }), i) end
    self:check(#open.items == NewsDefs.Kept and not open:find("test:1"), "the oldest of %d open stories went", #open.items)
    -- A next chapter comes on top, unheard again.
    local item = list:find("mine")
    list:hear(60000, nil)
    list:add(story(0, 60100, { key = "mine", worth = 6, dist = 0, sheet = story(1, 0).sheet }), 60100)
    self:check(#item.chapters == 1 and not item.paper and list.items[#list.items] == item, "a story goes on as a new chapter")
    list:add(story(0, 60200, { key = "mine", worth = 6, dist = 0, sheet = item.sheet }), 60200)
    self:check(#item.chapters == 1 and item.at == 60200, "one event that grew is not another chapter")
end

function NewsListTest:saved(model)
    local list, texts = NewsDesk.list, {}
    for _, item in ipairs(list.items) do
        local article = list:article(item)
        texts[item.key] = article and article.head .. table.concat(article.paras, "|")
        self:check(not article or article.head == item.head, "%s has another headline: %s", item.key, tostring(item.head))
    end
    local data = SaveFile.encode(NewsDesk:data())
    NewsDesk:clear()
    self:check(#NewsDesk.list.items == 0 and not NewsDesk.seen, "nothing is left after a game")
    NewsDesk:load(SaveFile.decode(data))
    for _, item in ipairs(NewsDesk.list.items) do
        local article = NewsDesk.list:article(item)
        local text = article and article.head .. table.concat(article.paras, "|")
        self:check(text == texts[item.key], "%s reads differently after loading", item.key)
        texts[item.key] = nil
    end
    self:check(next(texts) == nil, "%s was not saved", tostring(next(texts)))
    self:check(NewsDesk.seen == #model.events, "the history is read again from %s", tostring(NewsDesk.seen))
    -- A game from before the news.
    NewsDesk:load(nil)
    NewsDesk:begin(model, 500)
    NewsDesk:look(model, 1100, self.home)
    self:check(#NewsDesk.list.items == 0, "an old game's past is told as news")
end

function NewsListTest:archive(model)
    local archive, had = Archive(), {}
    model.past = nil
    local worst, slices, clock = 0, 0, nil
    local function pause()
        worst, slices = math.max(worst, os.clock() - clock), slices + 1
        clock = os.clock()
    end
    local now = 0
    for i = 1, NewsDefs.Documentary.kept + 3 do
        self:check(archive:due(now), "documentary %d is due", i)
        clock = os.clock()
        local piece = archive:search(model, now, nil, i == 1 and pause or nil)
        if not self:check(piece, "there is no documentary %d", i) then break end
        local key = piece.kind .. piece.a .. ":" .. (piece.b or "")
        self:check(not had[key], "%s was told twice", key)
        had[key] = true
        now = now + NewsDefs.Documentary.everyS
        self:check(not archive:due(now), "one waits to be read, and the next one comes")
        piece.read = true
        self:check(not archive:due(now - 1), "the next one comes too soon")
    end
    self:check(#archive.pieces == NewsDefs.Documentary.kept and #archive.older == 3, "%d are kept", #archive.pieces)
    Log.Info("NewsListTest: a search of %d slices, the longest %.1f ms", slices, worst * 1000)
    self:check(worst * 1000 <= SLICE_MS, "the longest slice took %.1f ms", worst * 1000)
    local text = archive:text(model, archive.pieces[1])
    local other = Archive()
    other:load(SaveFile.decode(SaveFile.encode(archive:data())))
    local again = other:text(model, other.pieces[1])
    self:check(again.title == text.title and again.open == text.open and again.words == text.words,
        "a documentary is the same after loading")
end

---What the running game reports, told with a stand-in for the live history's link.
function NewsListTest:facts(model)
    NewsDesk:clear()
    local here, realm = self.home, model.systems[self.home].owner
    local enemy = model.factions[realm == 1 and 2 or 1].id
    local attacker = Entity.Create("Test enemy")
    local live = {
        system = here, factionOf = { [attacker.id] = enemy }, model = function() return model end,
        historyFaction = function() return realm end,
    }
    local recipe = Recipes.IronRefinery
    local production = Economy.Production({})
    production.lines = { { recipe = recipe, size = 1 } }
    local station, ship = Entity.Create("Test works", production), Entity.Create("Test hauler")
    local input = recipe.inputs[1].item.id
    local cargo = { { item = input, count = 9 } }
    local other = model.systems[here].links[1]
    local cause = { kind = "ship", cargo = cargo, name = "Test hauler", from = "Test mine", killer = enemy }
    local cases = {
        { "ShortageBegan", { station = station, item = input, fill = 0, cause = cause } },
        { "ShortageEnded", { station = station, item = input, lasted = 2400 } },
        { "ShortageBegan", { station = station, item = input, fill = 0 } },
        { "StationRaidEnded", { station = station, outcome = "robbed", units = 9, worth = 9, cargo = cargo } },
        { "RaidEnded", { ship = ship, outcome = "robbed", cargo = cargo } },
        { "ConvoyEnded", { key = "1", faction = realm, home = here, away = other, outcome = "lost", traded = false,
            lost = 3, killer = enemy, raiders = false, cargo = cargo } },
        { "FarShipLost", { name = "Test runner", system = other } },
        { "StationBuilt", { station = station, extension = false } },
        { "WarStrike", { attacker = attacker, target = station, ships = 6, wave = "raid" } },
    }
    local now, texts = 100, {}
    for _, case in ipairs(cases) do
        now = now + 1000
        local story = NewsFacts.of[case[1]](case[2], live)
        local item = story and NewsDesk:tell(model, story, now, here)
        if self:check(item, "%s makes no story", case[1]) then
            local article = NewsDesk.list:hear(now + NewsDefs.JumpS, nil)[1]
            local text = article and article.head .. " | " .. table.concat(article.paras, " ")
            self:check(text and not text:find("[<>]") and not text:find("nil"), "%s reads: %s", case[1], tostring(text))
            texts[#texts + 1] = tostring(text)
            Log.Info("NewsListTest: %s: %s", case[1], tostring(text))
        end
    end
    local good = NewsFacts.good(input)
    self:check(texts[1]:find("Test hauler", 1, true) and texts[1]:find(good, 1, true), "a shortage names its cause: %s",
        texts[1])
    local short = NewsDesk.list:find(string.format("short:%d:Test works:%d", here, input))
    self:check(short and #short.chapters == 2 and short.open, "a shortage goes on in chapters")
    self:check(NewsFacts.of.RaidEnded({ ship = ship, outcome = "escaped" }, live) == nil, "a raid that failed is no news")
    self:check(NewsFacts.of.StationBuilt({ station = station, extension = true }, live) == nil, "nor is an extension")
    -- The player is elsewhere: nobody watches the store any more.
    NewsDesk:look(model, now + 1000, other)
    self:check(short and not short.open, "a shortage nobody watches still goes on")
end

function NewsListTest:onInit()
    self.passed, self.failed = 0, 0
    local model = History.runOnGalaxy(nil, SEED, YEARS, { systems = SYSTEMS })
    for _, part in ipairs({ "collect", "dock", "saved", "clean", "archive", "facts" }) do
        local ok, err = xpcall(function() self[part](self, model) end, debug.traceback)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    Log.Info("NewsListTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return NewsListTest
