local NewsDefs = require("Shared.Definitions.NewsDefs")
local Desks = require("Shared.News.Desks")
local Sheets = require("Shared.News.Sheets")

-- Design: doc/script/news.md ("From the history")

---The stories in what the history wrote since the last look.
local PastNews = {}

-- Entries of the running game that take more in as it goes on (`LiveEntries`).
local GROWS = { battle = true, stationLost = true, deed = true }
-- Events about who leads a realm: one story each realm.
local LEADS = { succession = true, coup = true, assassination = true, fallen = true }

---What an event is a part of: a war, what an event of the same look led to, a realm's leadership, or itself.
---@param model CivModel
---@param e CivEvent
---@param known table<string, any> The keys of this look
---@return string key, integer[]|nil sides The two realms of a war
local function keyOf(model, e, known)
    local a, b = e.actors[1], e.actors[2]
    if e.kind == "battle" or e.kind == "stationLost" then
        local war = Sheets.warNow(model, a, b)
        if war then return "war:" .. war, { a, b } end
        return string.format("%s:%d:%d:%d", e.kind, a, b or 0, e.place or 0)
    elseif e.kind == "deed" then
        return string.format("deed:%s:%d:%d", e.outcome or "ships", a or 0, e.place or 0)
    end
    local war = Sheets.warOf(model, e)
    if war then return "war:" .. war, { model.events[war].actors[1], model.events[war].actors[2] } end
    if e.cause and known["event:" .. e.cause] then return "event:" .. e.cause end
    if LEADS[e.kind] then return "leader:" .. a end
    return "event:" .. e.id
end

---Whether an event can be what a story is told of. A realm that joins another's war is told with that war.
---@param model CivModel
---@param e CivEvent
---@return boolean
local function tells(model, e)
    if NewsDefs.Silent[e.kind] or not Desks[e.kind] then return false end
    if e.kind == "allegiance" and e.outcome == "joined" then return false end
    local cause = e.cause and model.events[e.cause]
    return not (e.kind == "warDeclared" and cause and cause.kind == "warDeclared" and cause.year == e.year)
end

---The stories of the events after `from`, and of entries that grew since `since`, within reach of `here`.
---@param model CivModel
---@param from integer The last event known
---@param since number When the last look was (seconds of play)
---@param now number
---@param here integer The system the player is in
---@param pause fun()|nil Called between stories
---@return NewsStory[]
function PastNews.collect(model, from, since, now, here, pause)
    local groups, by, last = {}, {}, #model.events
    local function take(e)
        local key, sides = keyOf(model, e, by)
        local group = by[key]
        if not group then
            group = { key = key, sides = sides, events = {} }
            by[key], groups[#groups + 1] = group, group
        end
        group.events[#group.events + 1] = e
    end
    -- Entries grow for a year of the history (`LiveEntries.find`), so older ones need no look.
    local first, year = from + 1, math.floor(model.year)
    while first > 1 and math.floor(model.events[first - 1].year) >= year do first = first - 1 end
    for id = first, last do
        local e = model.events[id]
        if id > from or GROWS[e.kind] and e.grew and e.grew > since then take(e) end
    end
    if #groups == 0 then return {} end
    local jumps, stories = Sheets.jumps(model, here), {}
    for _, group in ipairs(groups) do
        if pause then pause() end
        local best, worth
        for _, e in ipairs(group.events) do
            local value = tells(model, e) and NewsDefs.worthOf(e.kind, e.outcome, e.magnitude)
            if value and (not best or value > worth) then best, worth = e, value end
        end
        local sheet = best and Sheets.event(model, best, group.events, model.year, jumps)
        local mine = best and best.who ~= nil or nil
        if sheet and (mine or sheet.dist and sheet.dist <= NewsDefs.Reach) then
            stories[#stories + 1] = {
                key = group.key, sheet = sheet, at = best.grew or best.played or now, worth = worth, dist = sheet.dist or 0,
                place = best.place or best.near, mine = mine, sides = group.sides,
                open = group.sides and model:atWar(group.sides[1], group.sides[2]) or nil,
            }
        end
    end
    return stories
end

return PastNews
