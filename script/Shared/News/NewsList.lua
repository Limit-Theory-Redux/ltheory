local NewsDefs = require("Shared.Definitions.NewsDefs")
local NameCulture = require("Shared.History.NameCulture")
local Writer = require("Shared.News.Writer")

-- Design: doc/script/news.md ("The list")

---@class NewsStory What a source hands to the list
---@field key string What the story is about, for good: a war, a station's shortage; its next event is a new chapter
---@field sheet NewsSheet
---@field at number When it happened (seconds of play)
---@field worth number
---@field dist integer Jumps away
---@field place integer|nil The system
---@field mine boolean|nil It is about the player
---@field open boolean|nil It goes on
---@field sides integer[]|nil The two realms of a war

---@class NewsItem: NewsStory
---@field id integer
---@field due number When it can be heard: news travels a while
---@field paper NewsPaper|nil Who wrote it; nil until it was heard
---@field head string|nil
---@field picks table|nil The article's wordings
---@field heardAt number|nil
---@field read boolean|nil
---@field chapters { at: number, head: string }[]|nil What the story told before, the latest first

---The stories the player can hear or has heard. One about something known is its next chapter and not another story.
---Beyond `NewsDefs.Kept` the one that matters least goes. Plain data, saved whole; the text of an article is made
---from its sheet and picks whenever it is shown.
---@class NewsList
---@overload fun(self: NewsList): NewsList class internal
---@overload fun(): NewsList class external
local NewsList = Class("NewsList", function(self)
    self:clear()
end)

-- Nobody's paper, for stories that are not about the realm whose station tells them.
local WIRE = "Long Lane Wire"

function NewsList:clear()
    ---@type NewsItem[] The latest added last
    self.items = {}
    self.lastId = 0
    ---@type table<string, number> When each wording was last used (`Writer`)
    self.memory = {}
end

---@param key string
---@return NewsItem|nil
function NewsList:find(key)
    for _, item in ipairs(self.items) do
        if item.key == key then return item end
    end
    return nil
end

---How much a story matters now.
---@param item NewsStory|NewsItem
---@param now number
---@return number
function NewsList.score(item, now)
    local rank = NewsDefs.Rank
    return item.worth / (1 + rank.PerJump * item.dist) * (item.mine and rank.Mine or 1) * (item.read and rank.Read or 1)
        * 0.5 ^ (math.max(0, now - item.at) / rank.HalfLifeS)
end

---The headline of a story nobody has heard yet, for its next chapter.
local function headOf(item)
    if item.head then return item.head end
    local article = Writer.write(item.sheet, { name = WIRE }, {})
    return article and article.head
end

---Takes a story in, as a new one or as the next chapter of one it has. A small one from far away is left out.
---@param story NewsStory
---@param now number
---@return NewsItem|nil
function NewsList:add(story, now)
    local item = self:find(story.key)
    if not item then
        if NewsList.score(story, story.at) < NewsDefs.Least then return nil end
        self.lastId = self.lastId + 1
        item = { id = self.lastId, key = story.key }
    else
        -- The same event again has only grown.
        local head = item.sheet.id ~= story.sheet.id and headOf(item)
        if head then
            item.chapters = item.chapters or {}
            table.insert(item.chapters, 1, { at = item.at, head = head })
            item.chapters[NewsDefs.Chapters + 1] = nil
        end
        for i, other in ipairs(self.items) do
            if other == item then
                table.remove(self.items, i)
                break
            end
        end
    end
    item.sheet, item.at, item.worth, item.dist = story.sheet, story.at, story.worth, story.dist
    item.place, item.mine, item.open, item.sides = story.place, story.mine, story.open, story.sides
    item.due = story.at + story.dist * NewsDefs.JumpS
    item.paper, item.head, item.picks, item.heardAt, item.read = nil, nil, nil, nil, nil
    self.items[#self.items + 1] = item
    self:clean(now)
    return item
end

---A story that goes on no more, without a new chapter.
---@param key string
function NewsList:close(key)
    local item = self:find(key)
    if item then item.open = nil end
end

---Lets go of the stories that matter least, down to `NewsDefs.Kept`. One that goes on stays, unless all do.
---@param now number
function NewsList:clean(now)
    while #self.items > NewsDefs.Kept do
        local worst, least, oldest
        for i, item in ipairs(self.items) do
            local score = NewsList.score(item, now)
            if not item.open and (not least or score < least) then worst, least = i, score end
            if not oldest or item.at < self.items[oldest].at then oldest = i end
        end
        table.remove(self.items, worst or oldest)
    end
end

---Whose paper tells a story at a station: its realm's own when the story is about that realm.
---@param sheet NewsSheet
---@param realm string|nil The realm the station belongs to
---@param isOld boolean|nil As `NameCulture.paperOf` has it
---@return NewsPaper
local function paperOf(sheet, realm, isOld)
    for _, side in ipairs({ "A", "B" }) do
        if realm and sheet[side] and sheet[side].name == realm then
            return { name = NameCulture.paperOf(realm, isOld), realm = realm }
        end
    end
    return { name = WIRE }
end

---What a station has to tell: the stories that have come this far and that the player has not heard, the most
---important first. They are written now, by the station's papers.
---@param now number
---@param realm string|nil The realm the station belongs to
---@param isOld boolean|nil Whether the history has the older names
---@return NewsArticle[]
function NewsList:hear(now, realm, isOld)
    local fresh, score = {}, {}
    for _, item in ipairs(self.items) do
        if not item.paper and item.due <= now then
            fresh[#fresh + 1] = item
            score[item] = NewsList.score(item, now)
        end
    end
    table.sort(fresh, function(a, b)
        if score[a] ~= score[b] then return score[a] > score[b] end
        return a.id > b.id
    end)
    local articles = {}
    for i = 1, math.min(NewsDefs.AtDock, #fresh) do
        local item = fresh[i]
        local paper = paperOf(item.sheet, realm, isOld)
        local article = Writer.write(item.sheet, paper, self.memory)
        -- One nobody can write about counts as heard, so it is not tried again.
        item.paper, item.heardAt = paper, now
        if article then
            item.head, item.picks = article.head, article.picks
            articles[#articles + 1] = article
        end
    end
    return articles
end

---The article of a story that was heard, the same words each time.
---@param item NewsItem
---@return NewsArticle|nil
function NewsList:article(item)
    if not item.picks then return nil end
    return Writer.write(item.sheet, item.paper, {}, item.picks)
end

---The stories the player heard that can be read, the latest added last.
---@return NewsItem[]
function NewsList:heard()
    local out = {}
    for _, item in ipairs(self.items) do
        if item.picks then out[#out + 1] = item end
    end
    return out
end

---How many of them were not read yet.
---@return integer
function NewsList:unread()
    local n = 0
    for _, item in ipairs(self.items) do
        if item.picks and not item.read then n = n + 1 end
    end
    return n
end

---Whether a big story waits to be heard, or was heard a short while ago.
---@param now number
---@return boolean
function NewsList:busy(now)
    for _, item in ipairs(self.items) do
        if item.worth >= NewsDefs.Big and (not item.heardAt or now - item.heardAt < NewsDefs.Documentary.quietS) then
            return true
        end
    end
    return false
end

---@return table data
function NewsList:data()
    return { items = self.items, lastId = self.lastId, memory = self.memory }
end

---@param data table|nil
function NewsList:load(data)
    self:clear()
    if not data then return end
    self.items, self.lastId, self.memory = data.items or {}, data.lastId or 0, data.memory or {}
end

return NewsList
