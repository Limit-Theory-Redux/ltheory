local MapStyle = require("Modules.Map.MapStyle")
local NewsDefs = require("Shared.Definitions.NewsDefs")
local NewsFront = require("Shared.News.NewsFront")
local NewsPicture = require("Modules.Map.Screens.News.NewsPicture")
local NewsReader = require("Modules.Map.Screens.News.NewsReader")
local NewsRows = require("Modules.Map.Screens.News.NewsRows")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")
local Registry = require("Core.ECS.Registry")
local Sheets = require("Shared.News.Sheets")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("The page")

---The page News of the game menu's Universe screen (`UniverseScreen`): one story in the big place, under the map
---turned to where it happened, and the list of the others with the documentaries, the earlier stories and the
---player's messages. It shows what the player heard (`NewsList:heard`) and never tells them more. Articles are
---written while the page is open and only once.
---@class NewsPage
local NewsPage = {}

local C, F = MapStyle.Color, MapStyle.Font

---@type table<string, fun(jumps: integer|nil): boolean>
local PASSES = {
    all = function() return true end,
    galaxy = function(jumps) return not jumps or jumps > NewsDefs.Front.near end,
    near = function(jumps) return jumps ~= nil and jumps <= NewsDefs.Front.near end,
}
local FILTERS = { { "all", "All" }, { "galaxy", "Galaxy" }, { "near", "Near you" } }

-- The big place's share of the width, and the design pixels between it and the list.
local SHARE, BETWEEN = 0.625, 18
-- The list's row of filters.
local CHIPS = 46

---@class NewsPageState
---@field filter string Kept as the player left it
---@field front NewsFront|nil
---@field stamp string|nil What the front was laid out from
---@field shown NewsSubjectShown|nil
---@field picked boolean The player chose it
---@field since number|nil The map's time from which on it is shown
---@field fold "earlier"|"messages"|nil What is unfolded in the list's place
---@field articles table<table, table|false> What was written of a story or a documentary
---@field jumps table<integer, integer>
---@field rows NewsRow[]|nil
---@field below NewsRow[]|nil The headings of what is folded away
---@field rowsFor string|nil What they were made from
---@field text NewsText|nil
---@field textFor integer|nil The minute of play it was made in
---@field target NewsPictureTarget|nil
local state = { filter = "all", picked = false, articles = {}, jumps = {} }

local function live() return require("Modules.Strategy.Systems.LiveHistorySystem") end
local function desk() return require("Modules.News.Managers.NewsDesk") end

---How many stories the player heard and did not read.
---@return integer
function NewsPage.unread() return desk().list:unread() end

---Opens the page afresh: the day's first story, the folds closed, the filter as it was.
function NewsPage.enter()
    state.front, state.stamp, state.shown, state.picked, state.since = nil, nil, nil, false, nil
    state.fold = nil
    state.articles, state.rows, state.rowsFor, state.text, state.textFor = {}, nil, nil, nil, nil
    NewsRows.reset()
end

---The page is left: the map has its own view again.
function NewsPage.leave() NewsPicture.leave() end

---@param subject NewsSubjectShown|nil
---@return table|nil thing The story or the documentary itself
local function thingOf(subject) return subject and (subject.item or subject.piece) end

local function same(a, b) return thingOf(a) == thingOf(b) end

---Lays the front out when there is something new to it. What is read meanwhile stays where it is.
---@param model CivModel
---@param now number
---@param here integer
local function refresh(model, now, here)
    local list, archive = desk().list, desk().archive
    local last = archive.pieces[#archive.pieces]
    local stamp = string.format("%s|%d|%d|%d|%s|%d", tostring(list), list.lastId, #list:heard(), #archive.pieces,
        last and last.at or "", here)
    if stamp == state.stamp then return end
    state.stamp, state.rowsFor, state.textFor = stamp, nil, nil
    state.front, state.jumps = NewsFront.lay(list, archive, now), Sheets.jumps(model, here)
    local shown, still = thingOf(state.shown), false
    for _, group in ipairs({ state.front.top, state.front.earlier, archive.pieces }) do
        for _, thing in ipairs(group) do still = still or thing == shown end
    end
    if not still or not state.picked then
        if not same(state.shown, state.front.lead) then state.since = nil end
        state.shown, state.picked = state.front.lead, false
    end
end

---@param subject NewsSubjectShown
local function pick(subject)
    state.shown, state.picked, state.since = subject, true, nil
    local thing = thingOf(subject)
    thing.read = true
    state.rowsFor, state.textFor = nil, nil
end

---The article of a story or the text of a documentary.
---@param model CivModel
---@param subject NewsSubjectShown
---@return table|nil
local function written(model, subject)
    local thing = thingOf(subject)
    local text = state.articles[thing]
    if text == nil then
        text = subject.item and desk().list:article(subject.item) or subject.piece and desk().archive:text(model, subject.piece)
            or false
        state.articles[thing] = text
    end
    return text or nil
end

local function jumpsText(n) return n == 0 and "here" or n == 1 and "1 jump" or n .. " jumps" end

---Where a story happened and when: "Faezaek, 2 jumps · 9 min ago".
---@param model CivModel
---@param item NewsItem
---@param now number
---@return string
local function metaOf(model, item, now)
    local ago, system = Words.ago(now - item.at), item.place and model.systems[item.place]
    if not system then return ago end
    local jumps = state.jumps[item.place]
    return string.format("%s%s · %s", system.name, jumps and ", " .. jumpsText(jumps) or "", ago)
end

---Whom a documentary is about.
---@param model CivModel
---@param text table
---@return string
local function aboutOf(model, text)
    local names = {}
    for i, id in ipairs(text.realms) do names[i] = model.factions[id].name end
    if #names > 0 then return Words.list(names) end
    local system = text.place and model.systems[text.place]
    return system and system.name or ""
end

---Where a realm has its seat: its capital, or its largest system.
---@param model CivModel
---@param realm integer
---@return integer|nil system
local function seatOf(model, realm)
    local seat
    for _, s in ipairs(model.systems) do
        if s.owner == realm and (not seat or s.capital or not seat.capital and s.pop > seat.pop) then seat = s end
    end
    return seat and seat.id
end

---Where the map turns to for a subject, and the mark there; nil when it has no place.
---@param view MapView
---@param model CivModel
---@return NewsPictureTarget|nil
local function targetOf(view, model, subject)
    local item, text = subject and subject.item, subject and written(model, subject)
    local place = item and item.place or subject and subject.piece and text and text.place
    local color, realm = C.Cyan, nil
    if item then color = select(2, NewsRows.lookOf(item.sheet.event)) end
    if item and not place and item.sides then
        -- A war or a peace as a whole: the realm it came to, or the one that is left.
        for i = 2, 1, -1 do
            place = place or seatOf(model, item.sides[i])
            realm = realm or place and model.factions[item.sides[i]]
        end
    end
    local system = place and model.systems[place]
    if not system then return nil end
    local entry = item and place == view.here and NewsPicture.stationIn(view, item.sheet.station) or nil
    local name = entry and item.sheet.station or realm and Words.bare(realm.name) or system.name
    return { system = place, entry = entry, name = name, color = color }
end

---@param overlay MapOverlay
---@param target NewsPictureTarget
local function showOnMap(overlay, target)
    local view = overlay.view
    local what = target.entry and { entry = target.entry } or { system = target.system }
    NewsPicture.keep()
    require("Modules.Map.GameMenu").show("map")
    view:select(what)
    view:flyTo(what)
end

---What the player can do about it: look at the place, and fly there when there is a way they know.
---@param overlay MapOverlay
---@param target NewsPictureTarget|nil
---@return { title: string, look: table, action: fun() }[]
local function actionsFor(overlay, target)
    local view = overlay.view
    if not target then return {} end
    local out = { { title = "SHOW ON MAP", look = MapStyle.Button.Selected, action = function() showOnMap(overlay, target) end } }
    local GalaxyRoute = require("Modules.Travel.Managers.GalaxyRoute")
    local function fly(action)
        out[2] = { title = "FLY THERE", look = MapStyle.Button.Plain, action = function()
            action()
            state.textFor = nil
        end }
    end
    if target.entry then
        if view.pilot then fly(function() view.pilot.engage(target.entry.entity) end) end
    elseif target.system ~= view.here and view.pilot and view.data.graph then
        local path = GalaxyRoute.path
        local route = GalaxyRoute.journey(view.data.graph, view.here, target.system)
        if route and path and path[#path] == target.system then
            out[2] = { title = "ON YOUR WAY", look = MapStyle.Button.Off, action = function() end }
        elseif route then
            fly(function() GalaxyRoute:begin(route) end)
        end
    end
    return out
end

---What the big place says; its buttons are about `state.target`.
---@param overlay MapOverlay
---@param model CivModel
---@param now number
---@return NewsText
local function textOf(overlay, model, now)
    local subject, view = state.shown, overlay.view
    local text = subject and written(model, subject)
    if not text then
        return { key = "none", stamp = "", head = "No news yet", paper = "News", meta = "", actions = {},
            open = "News travels from station to station. Dock at one to hear what has happened.", paras = {} }
    end
    local target = state.target
    local stamp = tostring(math.floor(now / 60))
    if subject.piece then
        local jumps, place = text.place and state.jumps[text.place], text.place and model.systems[text.place]
        return {
            key = "piece" .. tostring(subject.piece), stamp = stamp, head = text.title, paper = "Looking back", meta = "",
            open = text.open, chapters = text.chapters, actions = actionsFor(overlay, target),
            forYou = jumps and (jumps == 0 and "You are in " .. place.name .. "."
                or string.format("%s is %s %s from here.", place.name, Words.num(jumps), jumps == 1 and "jump" or "jumps")),
        }
    end
    local item, before = subject.item, nil
    if item.chapters then
        before = {}
        for i = #item.chapters, 1, -1 do
            before[#before + 1] = { head = item.chapters[i].head, when = Words.ago(now - item.chapters[i].at) }
        end
        before[#before + 1] = { head = item.head, when = Words.ago(now - item.at) }
    end
    return {
        key = "item" .. item.id .. "@" .. item.at, stamp = stamp, head = text.head, paper = item.paper.name,
        meta = metaOf(model, item, now), open = text.paras[1], paras = { table.unpack(text.paras, 2) }, before = before,
        forYou = require("Modules.News.Managers.NewsForYou").line(item, view.here), actions = actionsFor(overlay, target),
    }
end

local function setFold(fold)
    state.fold = fold
    NewsRows.reset()
end

---The rows of the list, made again when what they say changed, and the headings under it. What is unfolded has the
---list's place, its heading on top.
---@param model CivModel|nil
---@param now number
---@param here integer
---@param w number
---@return NewsRow[] rows, NewsRow[] below
local function rowsOf(model, now, here, w)
    local messages = require("UI.HmGui.Views.Gameplay.Docked.DockedScreen").messages()
    local key = string.format("%d|%.3f|%s|%s|%d|%d|%s|%d", w, MapStyle.scale, state.filter, tostring(state.fold),
        math.floor(now / 60), #messages, messages[1] and messages[1].text or "", NewsPage.unread())
    if key == state.rowsFor then return state.rows, state.below end
    local rows, below = {}, {}
    local front = model and state.front or { top = {}, earlier = {}, pieces = {}, older = {} }
    local passes = PASSES[state.filter]
    local function add(row) rows[#rows + 1] = row end
    local function story(item, short)
        local article = not short and not item.read and written(model, { item = item })
        add(NewsRows.story({
            event = item.sheet.event, head = item.head, paper = item.paper.name, meta = metaOf(model, item, now),
            lead = article and article.paras[1], read = item.read == true,
            forYou = not short and require("Modules.News.Managers.NewsForYou").line(item, here) or nil,
        }, w, function() return thingOf(state.shown) == item end, function() pick({ item = item }) end))
    end
    local function lookingBack(pieces)
        if #pieces == 0 or state.filter ~= "all" then return end
        add(NewsRows.heading("LOOKING BACK", nil, require("UI.HmGui.Views.Gameplay.Docked.Style").Icon.Book))
        for _, piece in ipairs(pieces) do
            local text = written(model, { piece = piece })
            add(NewsRows.piece(text.title, aboutOf(model, text), piece.read, w,
                function() return thingOf(state.shown) == piece end, function() pick({ piece = piece }) end))
        end
    end
    -- A heading to unfold what is under it, or to go back to the day's news.
    local function fold(name, title, n)
        local open = state.fold == name
        local heading = NewsRows.heading(title, n, nil, open, function() setFold(not open and name or nil) end)
        if open then table.insert(rows, 1, heading) else below[#below + 1] = heading end
    end
    local earlier = {}
    for _, item in ipairs(front.earlier) do
        if passes(state.jumps[item.place]) then earlier[#earlier + 1] = item end
    end
    if state.fold == "earlier" then
        for _, item in ipairs(earlier) do story(item, true) end
        lookingBack(front.older)
    elseif state.fold == "messages" then
        for _, message in ipairs(messages) do add(NewsRows.message(message, w)) end
    elseif model then
        -- The first story has the big place until another one is opened.
        local lead = not state.picked and front.lead and front.lead.item
        for _, item in ipairs(front.top) do
            if item ~= lead and passes(state.jumps[item.place]) then story(item) end
        end
        add(NewsRows.note("That is all for now."))
        lookingBack(front.pieces)
    end
    local old = #earlier + (state.filter == "all" and #front.older or 0)
    if old > 0 or state.fold == "earlier" then fold("earlier", "EARLIER", old) end
    fold("messages", "YOUR MESSAGES", #messages)
    state.rows, state.below, state.rowsFor = rows, below, key
    return rows, below
end

---The filters, each with how much of it is unread.
---@param overlay MapOverlay
local function drawChips(overlay, x, y)
    local k = MapStyle.scale
    for _, filter in ipairs(FILTERS) do
        local key, name = filter[1], filter[2]
        local n = 0
        for _, item in ipairs(key ~= "all" and state.front and state.front.top or {}) do
            if not item.read and PASSES[key](state.jumps[item.place]) then n = n + 1 end
        end
        local font, count = MapStyle.font(F.Medium, 13), n > 0 and tostring(n) or ""
        local tw = font:getSize2(name).x
        local cw = n > 0 and MapStyle.font(F.Number, 14):getSize2(count).x + 6 * k or 0
        local w, h = math.floor(tw + cw + 20 * k), math.floor(26 * k)
        local on = state.filter == key
        ScreenKit.button(overlay, x, y, w, h, "", on and MapStyle.Button.Selected or MapStyle.Button.Plain, function()
            state.filter = key
            NewsRows.reset()
        end)
        MapStyle.text(name, 13, x + 10 * k, y, tw + 4, h, on and C.Cyan or C.Ink2, 1, F.Medium)
        if n > 0 then MapStyle.text(count, 14, x + 16 * k + tw, y, cw, h, C.Cyan, 1, F.Number) end
        x = x + w + 6 * k
    end
end

---The two panels' widths.
local function split(w)
    local left = math.floor(w * SHARE)
    return left, w - left - math.floor(BETWEEN * MapStyle.scale)
end

---Gets the page ready for this frame; returns where the map stays bright.
---@param overlay MapOverlay
---@return number x, number y, number w, number h
function NewsPage.window(overlay, x, y, w, h)
    local history, view = live(), overlay.view
    local model, here = history.system and history:model(), history.system
    if not model then return x, y, 0, 0 end
    local now = history.game and history.game.playTime or 0
    refresh(model, now, here)
    state.since = state.since or view.time
    local thing = thingOf(state.shown)
    if thing and not thing.read and view.time - state.since >= NewsDefs.Front.readS then thing.read = true end
    local minute = math.floor(now / 60)
    -- (A station can be lost while its story is open.)
    local entry = state.target and state.target.entry
    if state.textFor ~= minute or entry and not Registry:hasEntity(entry.entity) then
        state.target = targetOf(view, model, state.shown)
        state.text, state.textFor = textOf(overlay, model, now), minute
    end
    local left = split(w)
    local picture = NewsReader.layout(state.text, left, h).picture
    NewsPicture.aim(view, state.target or { system = here, name = "", color = C.Cyan }, x, y, left, picture)
    return x, y, left, picture
end

---@param overlay MapOverlay
function NewsPage.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    local left, right = split(w)
    local history = live()
    local model = history.system and history:model()
    local rx = x + w - right
    if model then
        local picture = NewsReader.layout(state.text, left, h).picture
        NewsPicture.draw(overlay.view, state.target, x, y, left, picture)
        NewsReader.draw(overlay, state.text, x, y, left, h)
    else
        local ix, iy, iw = ScreenKit.panel(x, y, left, h, "News", "no history")
        ScreenKit.empty(ix, iy, iw, "This game has no history, so nobody writes the news.")
    end
    MapStyle.panel(rx, y, right, h, 0.94)
    if model then drawChips(overlay, rx + 16 * k, y + 10 * k) end
    local ly = y + CHIPS * k
    local rows, below = rowsOf(model, history.game and history.game.playTime or 0, history.system, right)
    NewsRows.draw(overlay, rows, below, rx, ly, right, h - CHIPS * k - 1)
end

return NewsPage
