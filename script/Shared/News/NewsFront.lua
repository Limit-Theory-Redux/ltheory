local NewsDefs = require("Shared.Definitions.NewsDefs")
local NewsList = require("Shared.News.NewsList")

-- Design: doc/script/news.md ("The page")

---@class NewsSubjectShown What the big place can show: a story or a documentary
---@field item NewsItem|nil
---@field piece NewsPieceEntry|nil

---What stands where on the News page.
---@class NewsFront
---@field lead NewsSubjectShown|nil What the big place opens with
---@field top NewsItem[] The stories of the day, the most important first
---@field earlier NewsItem[] The other ones, the latest first
---@field pieces NewsPieceEntry[] The last documentaries, the latest first
---@field older NewsPieceEntry[] Those before them
local NewsFront = {}

---Lays out the page. A big story that was not read comes first of all; without one the day is quiet, and a
---documentary that waits takes the big place.
---@param list NewsList
---@param archive NewsArchive
---@param now number
---@return NewsFront
function NewsFront.lay(list, archive, now)
    local front = NewsDefs.Front
    local heard, score = list:heard(), {}
    for _, item in ipairs(heard) do score[item] = NewsList.score(item, now) end
    table.sort(heard, function(a, b)
        if score[a] ~= score[b] then return score[a] > score[b] end
        return a.id > b.id
    end)
    local top, earlier, pieces, older = {}, {}, {}, {}
    for _, item in ipairs(heard) do
        local stays = not item.read or #top < front.top and (item.open or now - item.heardAt < front.freshS)
        local side = stays and top or earlier
        side[#side + 1] = item
    end
    table.sort(earlier, function(a, b)
        if a.at ~= b.at then return a.at > b.at end
        return a.id > b.id
    end)
    for i = #archive.pieces, 1, -1 do
        local side = #pieces < front.pieces and pieces or older
        side[#side + 1] = archive.pieces[i]
    end
    return { lead = NewsFront.lead(top, pieces, earlier), top = top, earlier = earlier, pieces = pieces, older = older }
end

---@param top NewsItem[]
---@param pieces NewsPieceEntry[]
---@param earlier NewsItem[]
---@return NewsSubjectShown|nil
function NewsFront.lead(top, pieces, earlier)
    for _, item in ipairs(top) do
        if not item.read and item.worth >= NewsDefs.Big then return { item = item } end
    end
    for _, piece in ipairs(pieces) do
        if not piece.read then return { piece = piece } end
    end
    if top[1] then return { item = top[1] } end
    if pieces[1] then return { piece = pieces[1] } end
    return earlier[1] and { item = earlier[1] } or nil
end

return NewsFront
