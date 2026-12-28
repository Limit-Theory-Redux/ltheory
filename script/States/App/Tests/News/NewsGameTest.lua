-- Plays the news in the running game (`Modules/News`, doc/script/news.md): starts the Galaxy scenario with its history,
-- runs the history's clock fast and checks that:
-- - what the history writes becomes stories, never more than the list keeps (`years`);
-- - docking tells them in the NEWS feed, each once (`dock`, `feed`);
-- - a documentary comes on a quiet day (`quiet`);
-- - a full list stays at its limit, and what the news add to a save is logged (`full`);
-- - the game saves and loads with its news, each article and the documentary the same words, and the next docking
--   tells only what was not heard (`loaded`);
-- - a save without news loads and starts without any (`without`).
--
--   LTHEORY_NEWS_SHOTS  a folder: the feed after docking and after the load, and one report and one documentary in full
--                       (on a plain page of this test's own: the game has no screen to read them yet)
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr News/NewsGameTest
local Registry            = require("Core.ECS.Registry")
local Scenarios           = require("Config.Scenarios")
local Game                = require("States.App.LTheoryRedux")
local GameSave            = require("States.GameSave")
local SaveGame            = require("Core.Save.SaveGame")
local SaveFile            = require("SaveFile")
local QueryKinds          = require("Shared.Query.QueryKinds")
local NewsDefs            = require("Shared.Definitions.NewsDefs")
local Documentary         = require("Shared.News.Documentary")
local Docking             = require("Modules.Docking.Components")
local News                = require("Modules.News")
local PhysicsComponents   = require("Modules.Physics.Components")
local PlayerDockingSystem = require("Modules.Player.Systems.PlayerDockingSystem")
local PlayerManager       = require("Modules.Player.Managers.PlayerManager")
local Reputation          = require("Modules.Factions.Managers.Reputation")
local LiveHistory         = require("Modules.Strategy.Systems.LiveHistorySystem")
local DockedScreen        = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen")
local Style               = require("UI.HmGui.Views.Gameplay.Docked.Style")
local FrameScheduler      = require("Shared.Tools.FrameScheduler")
local SimPacing           = require("States.App.Tests.Support.SimPacing")

---@class NewsGameTest: LimitTheoryRedux
local NewsGameTest = Subclass("NewsGameTest", Game)

local scenario = {}
for key, value in pairs(Scenarios.find("Galaxy")) do scenario[key] = value end
-- A galaxy and a history of its own, whatever the player's settings say: with enough behind it for a documentary
-- (a small galaxy, or one of a few hundred years, may have none to tell).
scenario.galaxySettings = {
    size = "Normal", connection = "Normal", clustering = "Normal", stableWormholes = "Normal", dimensions = 2,
}
scenario.historyYears = 1000
scenario.historySettleDifficulty = 1
scenario.economyDensity = 1
scenario.knowledge = "everything"
NewsGameTest.autostartScenario = scenario
NewsGameTest.autostartSeed = 149

local SHOTS = os.getenv("LTHEORY_NEWS_SHOTS")
local TIME_SCALE = 3
local SETTLE_FRAMES = 240
-- The history's clock while the test lets years go by, and how many.
local TICK_S, YEAR_S, YEARS = 2, 8, 12
-- Seconds (of the wall clock) a phase may take, and the years, which take as long as they take.
local PHASE_S, YEARS_S = 90, 150
-- Milliseconds of a frame the news may take once the years are over: the searches after them aren't played beside.
local SEARCH_BUDGET_MS = 8
-- Frames a screen has been up when its picture is taken.
local SHOT_FRAMES = 45
-- The history's latest events that fill the list.
local FILL_EVENTS = 3000
local SLOT, SLOT_WITHOUT = "test-news", "test-news-without"
-- The reading page's design height, and the width of a column.
local PAGE_H, COLUMN_W = 1080, 760

local list = function() return News.Desk.list end
local archive = function() return News.Desk.archive end

function NewsGameTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
        Log.Info("NewsGameTest: ok - " .. what, ...)
    else
        self.failed = self.failed + 1
        Log.Warn("NewsGameTest: FAILED: " .. what, ...)
    end
    return ok
end

function NewsGameTest:finish()
    if self.phase == "done" then return end
    self.phase = "done"
    for _, slot in ipairs({ SLOT, SLOT_WITHOUT }) do os.remove(GameSave.path(slot)) end
    Log.Info("NewsGameTest: %d checks passed, %d failed", self.passed, self.failed)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

-- The pictures -------------------------------------------------------------------------------------------

---A page with one text on it, in two columns when it is long.
---@param page { kind: string, title: string, blocks: { text: string, head: boolean|nil }[], columns: integer }
local function drawPage(page)
    local C, F = Style.Color, Style.Font
    Gui:beginStackContainer()
    Gui:setScale(Window:height() / PAGE_H)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setBackgroundColor(C.Void)
    Gui:beginVerticalContainer()
    Gui:setPadding(60, 40)
    Gui:setSpacing(14)
    Style.text("Test page, not the game's screen: " .. page.kind, 13, C.Ink3, F.Regular)
    Style.text(page.title, 28, C.Ink, F.Medium)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(60)
    local perColumn, at = 0, 1
    for _, block in ipairs(page.blocks) do perColumn = perColumn + #block.text / page.columns end
    for column = 1, page.columns do
        Gui:beginVerticalContainer()
        Gui:setSpacing(12)
        local length = 0
        while page.blocks[at] and (column == page.columns or length < perColumn) do
            local block = page.blocks[at]
            Style.wrapped(block.text, block.head and 19 or 17, block.head and C.Cyan or C.Ink,
                block.head and F.Medium or F.Regular, COLUMN_W)
            length, at = length + #block.text, at + 1
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()
    Gui:endContainer()
end

---Takes the picture `name` once what shows has been up for a moment, then goes to `phase`.
---@param name string
---@param phase string
---@param page table|nil Shown over the docked screens
function NewsGameTest:picture(name, phase, page)
    if not SHOTS then return self:go(phase) end
    self.shotName, self.shotNext, self.shotFrames, self.page = name, phase, 0, page
    self:go("picture")
end

function NewsGameTest:on_picture()
    self.shotFrames = self.shotFrames + 1
    if self.shotFrames == SHOT_FRAMES then
        self.shot = string.format("%s/%s.png", SHOTS, self.shotName)
    elseif self.shotFrames > SHOT_FRAMES and not self.shot then
        self.page = nil
        self:go(self.shotNext)
    end
end

function NewsGameTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("NewsGameTest: saved %s", path)
end

---Clicks NEWS in the docked screens' top strip, in the next frame drawn.
local function clickNews()
    local button = Style.button
    Style.button = function(title, ...)
        local clicked = button(title, ...)
        if not title:find("^NEWS") then return clicked end
        Style.button = button
        return true
    end
end

-- Helpers ------------------------------------------------------------------------------------------------

---Lets play time go by, so the next look comes now.
---@param seconds number
function NewsGameTest:pass(seconds) self.playTime = self.playTime + seconds end

---What the news are at, for a phase that ran out of time.
function NewsGameTest:standing()
    local now, unheard = self.playTime, 0
    for _, item in ipairs(list().items) do
        if item.worth >= NewsDefs.Big and not item.heardAt then unheard = unheard + 1 end
    end
    return string.format("%d frames, %d documentaries, next search in %.0f s, busy %s, %d big ones unheard, task %s",
        self.frames, #archive().pieces, archive().nextAt - now, tostring(list():busy(now)), unheard,
        News.System.task and "under way" or "none")
end

---Whether the news have nothing under way and looked at everything that is due.
function NewsGameTest:looked()
    return News.System.indexed ~= nil and not News.System.task and not LiveHistory:yearUnderWay()
        and self.playTime - News.Desk.lookedAt < NewsDefs.LookS
end

---What the news hold, as text: every article heard, what waits, and the documentaries but for their last chapter,
---which reads the galaxy of today.
---@return string[]
local function contents()
    local model, out = LiveHistory:model(), {}
    for _, item in ipairs(list().items) do
        local article = list():article(item)
        out[#out + 1] = string.format("%s %s %s %d", item.key, tostring(item.heardAt), article
            and article.head .. " " .. table.concat(article.paras, " ") or "", item.chapters and #item.chapters or 0)
    end
    for _, piece in ipairs(archive().pieces) do
        local text = archive():text(model, piece)
        out[#out + 1] = text.title .. " " .. text.open
        for i = 1, #text.chapters - 1 do
            out[#out + 1] = text.chapters[i].title .. " " .. table.concat(text.chapters[i].paras, " ")
        end
    end
    return out
end

local function heard()
    local n = 0
    for _, item in ipairs(list().items) do
        if item.heardAt then n = n + 1 end
    end
    return n
end

local function count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- Phases -------------------------------------------------------------------------------------------------

function NewsGameTest:onInit()
    self.passed, self.failed, self.frames, self.most, self.reports = 0, 0, 0, 0, 0
    self.autosaveOff = true
    self.pacing = SimPacing(TIME_SCALE)
    self.pacing:start()
    -- What the running game itself reports.
    local tell = News.Desk.tell
    News.Desk.tell = function(desk, model, story, ...)
        local item = tell(desk, model, story, ...)
        self.reports = self.reports + 1
        Log.Info("NewsGameTest: the game reports %s (%s)%s", story.facts.event, story.key, item and "" or ", left out")
        return item
    end
    local draw = DockedScreen.draw
    DockedScreen.draw = function()
        if self.page then return drawPage(self.page) end
        draw()
    end
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
    self.autosaveOff = true
    self:go("settle")
end

function NewsGameTest:onSim(data)
    self.pacing:fit(data:deltaTime())
    Game.onSim(self, data)
end

function NewsGameTest:go(phase)
    Log.Info("NewsGameTest: phase %s", phase)
    self.phase, self.since, self.frames, self.tried = phase, TimeStamp.Now(), 0, nil
end

function NewsGameTest:onInput(data)
    Game.onInput(self, data)
    self.pacing:apply()
    if self.phase == "done" or self.historyTimelapse then return end
    if self.loadJob or not PlayerManager:getShip() then
        self.since = TimeStamp.Now()
        return
    end
    self.frames = self.frames + 1
    self.most = math.max(self.most, #list().items)
    local limit = self.phase == "years" and YEARS_S or PHASE_S
    if self.since:getElapsed() > limit then
        self:check(false, "phase %s ends in time (%s)", self.phase, self:standing())
        return self:finish()
    end
    local ok, err = xpcall(function() self["on_" .. self.phase](self) end, debug.traceback)
    if not ok then
        self:check(false, "phase %s runs: %s", tostring(self.phase), tostring(err))
        self:finish()
    end
end

function NewsGameTest:on_settle()
    if self.frames < SETTLE_FRAMES or not News.System.indexed then return end
    local model = LiveHistory:model()
    self:check(News.System.indexed == model and News.Desk.seen <= #model.events, "the news read the game's history")
    local old = 0
    for _, item in ipairs(list().items) do
        local event = model.events[item.sheet.id]
        if event and not event.played then old = old + 1 end
    end
    self:check(old == 0, "what happened before the game is no news (%d)", old)
    self:check(Documentary.next(model, #model.events, {}, {}) ~= nil, "the history has a documentary to tell")
    self.clock = LiveHistory.config
    local fast = {}
    for key, value in pairs(self.clock) do fast[key] = value end
    fast.tickS, fast.yearS = TICK_S, YEAR_S
    LiveHistory.config = fast
    self.year0, self.year, self.events0 = model.year, model.year, #model.events
    self:go("years")
end

function NewsGameTest:on_years()
    local model = LiveHistory:model()
    if not self:looked() then return end
    if model.year > self.year then
        self.year = model.year
        self:pass(NewsDefs.LookS)
    elseif model.year >= self.year0 + YEARS or self.since:getElapsed() > YEARS_S * 0.9 then
        LiveHistory.config = self.clock
        Log.Info("NewsGameTest: %d years, %d events, %d stories", model.year - self.year0, #model.events - self.events0,
            #list().items)
        self:check(#list().items > 0, "the years make news")
        -- The farthest have come here.
        self:pass(NewsDefs.Reach * NewsDefs.JumpS)
        self.docks = {}
        FrameScheduler.budgetMs = SEARCH_BUDGET_MS
        self:go("dock")
    end
end

---The nearest station the player may dock at that was not tried, one of a realm of the history.
---@return Entity|nil
function NewsGameTest:nextStation()
    local here, best, nearest = QueryKinds.positionOf(PlayerManager:getShip()), nil, math.huge
    for station, ports in Registry:view(Docking.DockingPorts) do
        if #ports:getPorts() > 0 and LiveHistory:historyFaction(station) > 0 and not self.docks[station.id]
            and not Reputation:refusal(station) then
            local gap = here:distance(QueryKinds.positionOf(station))
            if gap < nearest then best, nearest = station, gap end
        end
    end
    return best
end

---Docks the way the player does, at the next station when one takes too long.
---@param phase string Where to go once docked
function NewsGameTest:dockThen(phase)
    if PlayerDockingSystem:isDocked() and self.asked then
        self.asked, self.station = nil, PlayerDockingSystem:station()
        return self:go(phase)
    end
    if not self.tried then
        local station = self:nextStation()
        if not station then
            self:check(false, "a station to dock at")
            return self:finish()
        end
        self.tried, self.docks[station.id] = station, true
        local ship, at = PlayerManager:getShip(), QueryKinds.positionOf(station)
        local radius = station:get(PhysicsComponents.RigidBody):getRigidBody():getBoundingRadius()
        local body = ship:get(PhysicsComponents.RigidBody):getRigidBody()
        body:setPos(Position(at.x + radius * 3, at.y, at.z))
        body:setVelocity(Vec3f(0, 0, 0), Vec3f(0, 0, 0))
    elseif not self.asked and PlayerDockingSystem.inReach then
        self.asked = PlayerDockingSystem:dock()
    elseif self.since:getElapsed() > PHASE_S * 0.5 and count(self.docks) < 3 then
        Log.Info("NewsGameTest: no port in time, on to the next station")
        PlayerDockingSystem:undock()
        self.asked = nil
        self:go(self.phase)
    end
end

function NewsGameTest:on_dock()
    self.before = self.before or heard()
    self:dockThen("feed")
end

function NewsGameTest:on_feed()
    if self.frames == 5 then
        local told = heard()
        self:check(told > 0 and told <= NewsDefs.AtDock, "docking tells the news, at most %d (%d of %d)", NewsDefs.AtDock,
            told, #list().items)
        DockedScreen.show("Commodities")
        clickNews()
    elseif self.frames == 10 then
        self:picture("1-feed", "report")
    end
end

---The heard article with the most to say, on the test's page.
function NewsGameTest:on_report()
    local best, words = nil, 0
    for _, item in ipairs(list().items) do
        local article = list():article(item)
        local length = article and #table.concat(article.paras, " ") or 0
        if length > words then best, words = article, length end
    end
    if not self:check(best ~= nil, "a report can be read again") then return self:finish() end
    local blocks = {}
    for _, para in ipairs(best.paras) do blocks[#blocks + 1] = { text = para } end
    clickNews() -- closed again
    Log.Info("NewsGameTest: report: %s | %s | %s", best.paper, best.head, table.concat(best.paras, " / "))
    self:picture("2-report", "quiet", { kind = "a report, " .. best.paper, title = best.head, blocks = blocks, columns = 1 })
end

function NewsGameTest:on_quiet()
    if not self:looked() then return end
    if not archive().pieces[1] then
        -- What is big and new is heard, and then it is quiet for a while.
        while #News.System:hearAt(self.station) > 0 do end
        return self:pass(math.max(NewsDefs.LookS, NewsDefs.Documentary.quietS) + 1)
    end
    self:check(#archive().pieces == 1, "one documentary comes")
    local piece = archive():text(LiveHistory:model(), archive().pieces[1])
    local blocks = { { text = piece.open } }
    for _, chapter in ipairs(piece.chapters) do
        blocks[#blocks + 1] = { text = chapter.title, head = true }
        for _, para in ipairs(chapter.paras) do blocks[#blocks + 1] = { text = para } end
    end
    Log.Info("NewsGameTest: documentary: %s, %d words", piece.title, piece.words)
    self:picture("3-documentary", "full", { kind = "a documentary", title = piece.title, blocks = blocks, columns = 2 })
end

function NewsGameTest:on_full()
    local model = LiveHistory:model()
    if not self.tried then
        if not self:looked() then return end
        self.tried = true
        News.Desk.seen = math.max(0, #model.events - FILL_EVENTS)
        return self:pass(NewsDefs.LookS)
    end
    if not self:looked() then return end
    self:pass(NewsDefs.Reach * NewsDefs.JumpS)
    -- Most of them are heard, so their wordings are kept too; some wait for the docking after the load.
    for _ = 1, math.floor((#list().items - heard()) / NewsDefs.AtDock) - 1 do News.System:hearAt(self.station) end
    self:check(#list().items <= NewsDefs.Kept and self.most <= NewsDefs.Kept, "the list stays within %d (%d now, %d at most)",
        NewsDefs.Kept, #list().items, self.most)
    self:sizes()
    -- (The next look only comes some time after the load.)
    News.Desk.lookedAt = self.playTime
    self.contents, self.heard, self.reports = contents(), heard(), 0
    self:check(self:saveGame(SLOT, { now = true, quiet = true }), "the game saves with %d stories, %d heard",
        #list().items, self.heard)
    local ok, why = self:requestLoad(GameSave.path(SLOT))
    self:check(ok, "the save starts loading (%s)", tostring(why))
    self:go("loaded")
end

---What the news add to a save: the same world saved with them and without.
function NewsGameTest:sizes()
    -- (The first save or load declares the sections.)
    SaveGame.loadSchemas()
    local section = SaveGame.sections.news
    local save = section.save
    local opts = { seed = GameSave.seedText(self.seed), info = { name = SLOT_WITHOUT, scenario = self.scenario.id,
        playTime = self.playTime, credits = PlayerManager:credits() } }
    local with = SaveGame.save(GameSave.path(SLOT_WITHOUT), opts)
    section.save = function() end
    local ok, without = pcall(SaveGame.save, GameSave.path(SLOT_WITHOUT), opts)
    section.save = save
    if not self:check(ok, "a save without news is written (%s)", ok and "ok" or tostring(without)) then return end
    local raw = #SaveFile.encode(News.Desk:data())
    Log.Info("NewsGameTest: the save has %d bytes, %d without the news: they add %d (%d before packing)", with.fileBytes,
        without.fileBytes, with.fileBytes - without.fileBytes, raw)
    Log.Info("NewsGameTest: %d stories, %d documentaries of %d bytes each, %d older ones, %d wordings remembered",
        #list().items, #archive().pieces, #SaveFile.encode(archive().pieces[1]), #archive().older, count(list().memory))
end

function NewsGameTest:on_loaded()
    if self.frames < SETTLE_FRAMES or not News.System.indexed then return end
    if not self.tried then
        self.tried = true
        self:check(not self.loadError, "the save loads (%s)", tostring(self.loadError))
        local now, missing, first = {}, 0, nil
        for _, text in ipairs(contents()) do now[text] = true end
        for _, text in ipairs(self.contents) do
            if not now[text] then missing, first = missing + 1, first or text end
        end
        -- What the game reported since the load can only have taken the place of as many.
        self:check(missing <= self.reports, "every story and the documentary read the same (%d of %d, %d reports since; %s)",
            #self.contents - missing, #self.contents, self.reports, first or "none differs")
        self:check(heard() >= self.heard - self.reports, "what was heard stays heard (%d of %d)", heard(), self.heard)
        if PlayerDockingSystem:isDocked() then PlayerDockingSystem:undock() end
    end
    if PlayerDockingSystem:isInPort() then return end
    self.docks, self.heard = {}, heard()
    self:go("again")
end

function NewsGameTest:on_again() self:dockThen("feedAgain") end

function NewsGameTest:on_feedAgain()
    if self.frames == 5 then
        local told = heard() - self.heard
        self:check(told > 0 and told <= NewsDefs.AtDock, "the next docking tells what was not heard (%d)", told)
        DockedScreen.show("Commodities")
        clickNews()
    elseif self.frames == 10 then
        self:picture("4-feed-after-load", "old")
    end
end

function NewsGameTest:on_old()
    local ok, why = self:requestLoad(GameSave.path(SLOT_WITHOUT))
    self:check(ok, "a save without news starts loading (%s)", tostring(why))
    self:go("without")
end

function NewsGameTest:on_without()
    if self.frames < SETTLE_FRAMES or not News.System.indexed then return end
    self:check(not self.loadError and #list().items == 0 and #archive().pieces == 0,
        "a save without news loads and starts without any (%s, %d stories)", tostring(self.loadError), #list().items)
    self:check(News.Desk.seen == #LiveHistory:model().events, "and reads the history from there on (%s of %d)",
        tostring(News.Desk.seen), #LiveHistory:model().events)
    self:finish()
end

return NewsGameTest
