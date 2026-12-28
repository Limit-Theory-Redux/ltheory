local Archive = require("Shared.News.Archive")
local NewsDefs = require("Shared.Definitions.NewsDefs")
local NewsList = require("Shared.News.NewsList")
local PastNews = require("Shared.News.PastNews")
local Sheets = require("Shared.News.Sheets")

-- Design: doc/script/news.md ("The list")

---The news of the game: its stories, its documentaries, and how far it has read the history.
---@class NewsDesk
---@overload fun(self: NewsDesk): NewsDesk class internal
---@overload fun(): NewsDesk class external
local NewsDesk = Class("NewsDesk", function(self)
    self:clear()
end)

---Forgets everything (the game ended). A look or a search still under way writes into the lists it began with.
function NewsDesk:clear()
    self.list, self.archive = NewsList(), Archive()
    ---@type integer|nil The last event of the history that was looked at; nil before the first look of a game
    self.seen = nil
    ---@type number When (seconds of play)
    self.lookedAt = 0
end

---Begins to read the history: what it told before the game began is no news.
---@param model CivModel
---@param now number
function NewsDesk:begin(model, now)
    if self.seen and self.seen <= #model.events then return end
    self.seen, self.lookedAt = #model.events, now
end

---Takes in what the history wrote since the last look, and closes what is over.
---@param model CivModel
---@param now number
---@param here integer The system the player is in
---@param pause fun()|nil Called between stories
function NewsDesk:look(model, now, here, pause)
    local list, last = self.list, #model.events
    local stories = PastNews.collect(model, self.seen or last, self.lookedAt, now, here, pause)
    if self.list ~= list then return end
    self.seen, self.lookedAt = last, now
    for _, story in ipairs(stories) do list:add(story, now) end
    for _, item in ipairs(list.items) do
        if item.open and item.sides then
            item.open = model:atWar(item.sides[1], item.sides[2]) or nil
        elseif item.open and item.place ~= here then
            -- Nobody watches a station's stores once the player has left.
            item.open = nil
        end
    end
end

---Takes in something the history doesn't write down. During a war its realms' strikes are chapters of the war.
---@param model CivModel
---@param story NewsLiveStory
---@param now number
---@param here integer The system the player is in
---@return NewsItem|nil
function NewsDesk:tell(model, story, now, here)
    local facts, dist = story.facts, 0
    if facts.place and facts.place ~= here then
        dist = Sheets.jumps(model, here)[facts.place]
        if not story.mine and not (dist and dist <= NewsDefs.Reach) then return nil end
    end
    local key, open = story.key, story.open
    local war = story.sides and Sheets.warNow(model, story.sides[1], story.sides[2])
    if war then key, open = "war:" .. war, true end
    facts.id = string.format("%s@%d", key, now)
    return self.list:add({
        key = key, sheet = Sheets.live(model, facts, model.year), at = now,
        worth = story.worth or NewsDefs.worthOf(facts.event), dist = dist or NewsDefs.Reach, place = facts.place, mine = story.mine,
        open = open, sides = war and story.sides or nil,
    }, now)
end

---@return table data
function NewsDesk:data()
    return { list = self.list:data(), archive = self.archive:data(), seen = self.seen, lookedAt = self.lookedAt }
end

---@param data table|nil
function NewsDesk:load(data)
    self:clear()
    if not data then return end
    self.list:load(data.list)
    self.archive:load(data.archive)
    self.seen, self.lookedAt = data.seen, data.lookedAt or 0
end

return NewsDesk()
