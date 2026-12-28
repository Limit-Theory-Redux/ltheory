local QuickProfiler = require("Shared.Tools.QuickProfiler")
local WorldEvents = require("Shared.Helpers.WorldEvents")
local FrameScheduler = require("Shared.Tools.FrameScheduler")
local NewsDefs = require("Shared.Definitions.NewsDefs")
local Past = require("Shared.News.Past")
local Sheets = require("Shared.News.Sheets")
local NewsDesk = require("Modules.News.Managers.NewsDesk")
local NewsFacts = require("Modules.News.Managers.NewsFacts")

local function liveHistory() return require("Modules.Strategy.Systems.LiveHistorySystem") end

-- Design: doc/script/news.md

---Feeds the news: what happens around the player as it is reported (`WorldEvents`), and every
---`NewsDefs.LookS` seconds of play what the history wrote. On a quiet day it looks for the next documentary. Looks
---and searches are tasks spread over frames, one at a time.
---@class NewsSystem
---@overload fun(self: NewsSystem): NewsSystem class internal
---@overload fun(): NewsSystem class external
local NewsSystem = Class("NewsSystem", function(self)
    self.profiler = QuickProfiler("NewsSystem", false, false)
    self:forget()
    EventBus:subscribe(Event.PreSim, self, self.onPreSim)
    for event, factsOf in pairs(NewsFacts.of) do
        WorldEvents:subscribe(event, function(e) self:onEvent(e, factsOf) end)
    end
end)

---Forgets the work under way.
function NewsSystem:forget()
    ---@type FrameTask|nil
    self.task = nil
    ---@type CivModel|nil The history whose index (`Past.index`) is made
    self.indexed = nil
    ---@type { story: NewsLiveStory, at: number, here: integer }[] What happened before it was
    self.waiting = {}
end

---Seconds of play, the clock the history's entries are stamped with.
---@return number
local function played()
    local game = liveHistory().game
    return game and game.playTime or 0
end

---@param e table
---@param factsOf fun(e: table, live: LiveHistorySystem): NewsLiveStory|nil
function NewsSystem:onEvent(e, factsOf)
    local live = liveHistory()
    local model = live.system and live:model()
    if not model then return end
    self.profiler:start()
    local story = factsOf(e, live)
    if story and self.indexed == model then
        NewsDesk:tell(model, story, played(), live.system)
    elseif story then
        self.waiting[#self.waiting + 1] = { story = story, at = played(), here = live.system }
    end
    self.profiler:stop()
end

---How much a subject has to do with where the player is.
---@param model CivModel
---@param here integer
---@return fun(subject: NewsSubject): number
local function likingFor(model, here)
    local jumps, near = Sheets.jumps(model, here), {}
    for _, system in ipairs(model.systems) do
        if system.owner and jumps[system.id] and jumps[system.id] <= NewsDefs.Reach then near[system.owner] = true end
    end
    return function(subject)
        local close
        if subject.kind == "place" then
            close = jumps[subject.a] and jumps[subject.a] <= NewsDefs.Reach
        elseif subject.kind == "life" then
            close = near[model.figures[subject.a].faction]
        else
            close = near[subject.a] or subject.b and near[subject.b]
        end
        return close and NewsDefs.Documentary.near or 1
    end
end

function NewsSystem:onPreSim()
    if self.task then
        if not self.task:isDone() then return end
        self.task = nil
    end
    local live = liveHistory()
    local model, here = live.system and live:model(), live.system
    if not model then return end
    local now = played()
    NewsDesk:begin(model, now)
    -- A long history's index takes a while the first time: in slices, before anything needs it.
    if self.indexed ~= model then
        self.task = FrameScheduler:spawn("news index", function()
            Past.index(model, function() FrameScheduler:checkpoint() end)
            self.indexed = model
            for _, w in ipairs(self.waiting) do NewsDesk:tell(model, w.story, w.at, w.here) end
            self.waiting = {}
        end)
        return
    end
    -- (The history writes whole years: a look waits until one under way is done.)
    if now - NewsDesk.lookedAt < NewsDefs.LookS or live:yearUnderWay() then return end
    self.task = FrameScheduler:spawn("news", function()
        local function pause() FrameScheduler:checkpoint() end
        NewsDesk:look(model, now, here, pause)
        if NewsDesk.archive:due(now) and not NewsDesk.list:busy(now) then
            NewsDesk.archive:search(model, now, likingFor(model, here), pause)
        end
    end)
end

---What a station has to tell the player who docks at it (`NewsList:hear`).
---@param station Entity
---@return NewsArticle[]
function NewsSystem:hearAt(station)
    local live = liveHistory()
    local model = live.system and live:model()
    if not model then return {} end
    local realm = model.factions[live:historyFaction(station)]
    return NewsDesk.list:hear(played(), realm and realm.name, model.naming == nil)
end

---Forgets the game's news, and a look or search that is under way.
function NewsSystem:clear()
    self:forget()
    NewsDesk:clear()
end

return NewsSystem()
