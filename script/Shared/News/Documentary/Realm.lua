local Past = require("Shared.News.Past")
local Words = require("Shared.News.Words")

-- Design: doc/script/news.md ("Documentaries")

---The rise and fall of a realm that is gone: its birth, its climb and the people who led it, its best year, the
---turn, the end, and what is left.
local Realm = {}

local whole, several = math.floor, Words.several

local FIELD_SHIPS = 25 -- wrecks: below it nothing is left to see
local RIVAL_WARS = 8 -- wars against one enemy from which on it is named

---What happened to the realm between two years.
local function span(story, from, to)
    local out = { won = 0, lost = 0, by = {}, most = 0, left = {}, coups = 0, murders = 0 }
    for _, e in ipairs(story.events) do
        if e.year >= from and e.year < to then
            local first, second = e.actors[1] == story.id, e.actors[2] == story.id
            if e.kind == "conquest" and first then out.won = out.won + 1 end
            if (e.kind == "conquest" or e.kind == "dominance") and second then
                local by = e.actors[1]
                out.lost = out.lost + 1
                out.by[by] = (out.by[by] or 0) + 1
                if out.by[by] > out.most then out.top, out.most = by, out.by[by] end
            end
            if e.kind == "schism" and second then out.left[#out.left + 1] = e.actors[1] end
            if e.kind == "coup" and first then out.coups = out.coups + 1 end
            if e.kind == "assassination" and first then out.murders = out.murders + 1 end
        end
    end
    return out
end

---@param model CivModel
---@param subject NewsSubject
---@param upTo integer
local function gather(model, subject, upTo)
    local id = subject.a
    local realm = model.factions[id]
    local story = { id = id, realm = realm, upTo = upTo, events = {}, kids = {} }
    for _, e in ipairs(Past.index(model).actor[id]) do
        if e.id > upTo then break end
        story.events[#story.events + 1] = e
    end
    local census = realm.census
    local top, last = census[1], census[#census]
    for _, count in ipairs(census) do
        if count.systems > top.systems then top = count end
        if count.year < realm.fell then last = count end
    end
    story.top, story.last = top, last
    story.sudden = last.systems >= top.systems * 0.6
    local birth = realm.foundingEvent and model.events[realm.foundingEvent]
    story.birth, story.split = birth, birth and birth.kind == "schism"
    story.rulers = Past.rulers(model, id, upTo)
    story.rank = Past.rank(model, id, top.year)
    -- The end first: the climb may already name who brings it.
    for _, e in ipairs(story.events) do
        if (e.kind == "collapse" or e.kind == "extinction") and e.actors[1] == id then story.ending = e end
        if e.kind == "conquest" and e.actors[2] == id and e.year >= realm.fell - 1.5 and e.year <= realm.fell + 0.5 then
            story.finalLoss = e
        end
    end
    for _, e in ipairs(story.events) do
        if e.kind == "schism" and e.actors[2] == id then
            local kid = e.actors[1]
            if model.factions[kid].alive then story.kids[#story.kids + 1] = kid end
            if story.finalLoss and story.finalLoss.actors[1] == kid then story.child = e end
        end
    end
    story.facts = {
        R = id, y0 = whole(realm.founded), y1 = whole(realm.fell), life = whole(realm.fell - realm.founded),
        peak = top.systems, py = top.year, title = Words.leader(realm.name),
    }
    story.heads = {
        S = Words.stem(realm.name), R = "the " .. Words.bare(realm.name), full = realm.name, last = last.systems,
        M = story.split and "the " .. Words.bare(model.factions[birth.actors[2]].name) or nil, peak = top.systems,
        py = top.year,
    }
    return story
end

---@param story table
---@return string
local function titleSlot(story)
    if story.child then return "realm.title.child" end
    return story.sudden and "realm.title.sudden" or "realm.title"
end

local function opening(t, story)
    local cold = t:cold(story.facts, true, "realm.cold")
    if cold then return cold end
    local open = t:para(story.facts)
    open:add(true, "realm.open")
    open:add(story.rank == 1, "realm.open.first")
    open:add(story.rank == 2, "realm.open.second")
    return open
end

local function beginning(t, story, chapters)
    local model, realm, birth = t.model, story.realm, story.birth
    local start, growth = t:para(story.facts), t:para(story.facts)
    if story.split then
        local mother = model.factions[birth.actors[2]]
        local more = {
            K = birth.figures[1], L = birth.figures[2], M = mother.id, X = birth.place, y = whole(birth.year),
            systems = several(math.max(1, whole(birth.magnitude + 0.5) - 1), "system", "systems"),
            held = Past.held(model, mother.id, birth.year),
        }
        start:add(true, "realm.birth.split", more)
        start:add(true, "realm.birth.why", more)
        if mother.fell and mother.fell < realm.fell then
            start:add(true, "realm.birth.parent", {
                M = mother.id, n = math.max(1, whole(mother.fell - birth.year)),
                k = several(whole(realm.fell - mother.fell), "year", "years"),
            })
        end
    elseif birth then
        start:add(true, "realm.birth", { K = birth.figures[1] })
    end
    local peakYear, founded = story.top.year, realm.founded
    local early, earlyYear = Past.held(model, story.id, founded + 50)
    local half, halfYear = Past.held(model, story.id, founded + (peakYear - founded) / 2)
    growth:add(early and earlyYear > founded, "realm.early",
        early and { after = whole(earlyYear - founded), hy = earlyYear, h = several(early, "system", "systems") })
    growth:add(half and early and peakYear - founded > 200 and half <= story.top.systems * 0.45, "realm.slow",
        half and { my = halfYear, mid = several(half, "system", "systems") })
    t.chapter(chapters, t:head(story.split and "realm.c1.split" or "realm.c1", story.heads), { start, growth })
end

---The commander who took the most for it, and whether that came after its best year.
local function commander(t, story, won)
    local para = t:para(story.facts)
    local best = Past.commanders(t.model, story.id, story.upTo)[1]
    if not best or best.took < 3 or best.took < 5 and best.took < won * 0.1 then return para, false end
    local life = Past.life(t.model, best.id, story.upTo)
    local first, last = life.took[1], life.took[#life.took]
    para:add(true, "realm.best", {
        K = best.id, took = best.took, years = whole(math.max(2, last.year - first.year)), ya = whole(first.year),
        yb = whole(last.year),
    })
    para:add(best.capitals >= 2, "realm.best.capitals", { caps = best.capitals })
    para:add(best.capitals == 1, "realm.best.capital")
    if life.rule and life.rule.how == "coup" then
        para:add(true, "realm.best.coup", { K = best.id, y = whole(life.rule.from) })
    end
    return para, first.year > story.top.year
end

---What it won and lost on the way up.
local function gains(t, story, up)
    local para, child = t:para(story.facts), story.child
    para:add(up.won >= 3, "realm.war", { won = up.won })
    para:add(up.won >= 3 and #up.left >= 2, "realm.leftearly", { n = #up.left })
    para:add(child and child.year < story.top.year, "realm.child",
        child and { X = child.place, y = whole(child.year), K = child.figures[1], N = child.actors[1] })
    return para
end

---The enemy it fought most.
local function rival(t, story)
    local para, foe, most = t:para(story.facts), nil, 0
    for _, quarrel in ipairs(Past.index(t.model).warsOf[story.id] or {}) do
        local other = quarrel.a == story.id and quarrel.b or quarrel.a
        if #quarrel.list > most or #quarrel.list == most and other < foe then foe, most = other, #quarrel.list end
    end
    if most < RIVAL_WARS then return para end
    local enemy = t.model.factions[foe]
    para:add(true, "realm.foe", { F = foe, n = most })
    para:add(not enemy.alive and enemy.fell < story.realm.fell, "realm.foe.gone",
        { F = foe, y = whole(enemy.fell or 0) })
    return para
end

---The family that led it longest without a break.
local function dynasty(t, story)
    local rulers, best, i = story.rulers, nil, 1
    while rulers[i] do
        local name, k = t.model.figures[rulers[i].id].family, i
        while rulers[k + 1] and t.model.figures[rulers[k + 1].id].family == name do k = k + 1 end
        local from, to = rulers[i].from, rulers[k].to or story.realm.fell
        if not best or to - from > best.to - best.from then best = { name = name, n = k - i + 1, from = from, to = to } end
        i = k + 1
    end
    return best
end

---All its wars together, and its longest family.
local function record(t, story)
    local id, index, para = story.id, Past.index(t.model), t:para(story.facts)
    local wars, began, ships = 0, 0, 0
    for _, quarrel in ipairs(index.warsOf[id] or {}) do
        for _, e in ipairs(quarrel.list) do
            if e.id <= story.upTo then
                wars = wars + 1
                if e.actors[1] == id then began = began + 1 end
            end
        end
    end
    for _, field in ipairs(index.fieldsOf[id] or {}) do
        ships = ships + (field.faction == id and field.lostA or field.lostB or 0)
    end
    para:add(wars >= 10, "realm.wars", { n = wars, k = began, ships = Words.about(ships) })
    local family = dynasty(t, story)
    if family and family.n >= 4 and family.to - family.from >= 100 then
        para:add(true, "realm.family",
            { fam = family.name, k = family.n, a = whole(family.from), b = whole(family.to) })
    end
    return para
end

local function climb(t, story, chapters)
    local up = span(story, story.realm.founded, story.top.year)
    local best, late = commander(t, story, up.won)
    local paras = { gains(t, story, up), rival(t, story), record(t, story) }
    -- A commander who came after the best years is told last.
    table.insert(paras, late and 4 or 1, best)
    t.chapter(chapters, t:head("realm.c2", story.heads), paras)
end

---Its largest year, and who led it then.
local function height(t, story, chapters)
    local top, para, at = story.top, t:para(story.facts), nil
    for i, rule in ipairs(story.rulers) do
        if rule.from <= top.year and (rule.to or story.realm.fell) > top.year then at = i end
    end
    para:add(top.stations and top.stations >= 20, "realm.top",
        { st = Words.about(top.stations or 0), pop = Words.people(top.pop or 0) })
    if at then
        local rule = story.rulers[at]
        para:add(true, "realm.top.ruler", { K = rule.id, nth = Words.ord(at) })
        para:add(rule.how == "coup", "realm.top.coup", { K = rule.id, y = whole(rule.from) })
        para:add(rule.how == "heir", "realm.top.heir", { K = rule.id })
    end
    t.chapter(chapters, t:head("realm.c25", story.heads), { para })
end

---The steepest fall between two counts after the best year. A fall over two counts must be clearly deeper.
local function steepest(story)
    local census, drop, from, to = story.realm.census, 0, nil, nil
    for i = 1, #census - 1 do
        for step = 1, 2 do
            local p, q = census[i], census[i + step]
            if q and p.year >= story.top.year and p.systems - q.systems > drop + (step - 1) * 2 then
                drop, from, to = p.systems - q.systems, p, q
            end
        end
    end
    return from, to
end

---The turn: slow, or none at all.
local function turn(t, story)
    local para = t:para(story.facts)
    if story.sudden then
        local last = story.last
        return para:add(true, "realm.sudden", {
            y = last.year, n = several(last.systems, "system", "systems"),
            k = Words.years(math.max(1, story.realm.fell - last.year)),
        })
    end
    local from, to = steepest(story)
    if not from then return para end
    local lost, wait = span(story, from.year, to.year), from.year - story.top.year
    para:add(wait >= 75, "realm.after", { w = wait })
    para:add(wait < 75, "realm.after.soon")
    para:add(true, "realm.turn", { a = from.year, b = to.year, p = from.systems, q = to.systems })
    para:add(#lost.left >= 2, "realm.turn.left", { left = #lost.left })
    para:add(#lost.left == 1, "realm.turn.left1", { N = lost.left[1] })
    para:add(lost.most >= 2, "realm.turn.top", { T = lost.top, byN = lost.most })
    para:add(lost.lost >= 1 and lost.most < 2, "realm.turn.lost", { n = several(lost.lost, "system", "systems") })
    local inside = {}
    if lost.coups > 0 then inside[1] = several(lost.coups, "coup", "coups") end
    if lost.murders > 0 then inside[#inside + 1] = several(lost.murders, "murdered leader", "murdered leaders") end
    para:add(#inside > 0, "realm.turn.inside", { what = table.concat(inside, " and ") })
    return para
end

---Who brought the end, and how.
local function finish(t, story)
    local para, loss, child, last = t:para(story.facts), story.finalLoss, story.child, story.last
    para:add(not story.sudden and last.systems > 0, "realm.late",
        { y = last.year, n = several(last.systems, "system", "systems") })
    if loss then
        local more = { K = loss.figures[1], X = loss.place, V = loss.actors[1] }
        if child then
            para:add(true, "realm.end.child", more)
            para:add(true, "realm.end.child2", { n = whole(loss.year - child.year) })
        else
            para:add(loss.outcome == "capital", "realm.end.capital", more)
            para:add(loss.outcome ~= "capital", "realm.end.system", more)
        end
    else
        local broke = story.ending and story.ending.kind == "collapse" and story.ending.outcome == nil
        para:add(broke, "realm.end.money")
        para:add(not broke, "realm.end.quiet")
    end
    return para
end

---Its last leader, and all the leaders before.
local function lastLeader(t, story)
    local rulers, para = story.rulers, t:para(story.facts)
    local last, coups = rulers[#rulers], 0
    for i = 1, #rulers - 1 do
        if rulers[i].how == "coup" then coups = coups + 1 end
    end
    para:add(last, "realm.end.ruler",
        last and { K = last.id, n = Words.years(math.max(1, story.realm.fell - last.from)) })
    para:add(#rulers >= 6, "realm.end.rulers", { n = #rulers - 1, cp = coups == 0 and "none" or coups })
    para:add(true, "realm.end.life")
    return para
end

---Where it all began: the place of its founding, or of its first colony.
local function firstPlace(story)
    if story.birth and story.birth.place then return story.birth.place end
    for _, e in ipairs(story.events) do
        if e.kind == "colony" and e.place then return e.place end
    end
    return story.realm.cradle
end

---What is left of it, in the galaxy of today.
local function today(t, story, chapters)
    local model, first = t.model, firstPlace(story)
    local rest, wreck = t:para(story.facts), t:para(story.facts)
    if first then
        local owner = model.systems[first].owner
        rest:add(owner, "realm.now.first", { X = first, O = owner })
        rest:add(not owner, "realm.now.empty", { X = first })
    end
    local largest, size = nil, -1
    for _, kid in ipairs(story.kids) do
        local n = Past.now(model, kid)
        if n > size then largest, size = kid, n end
    end
    local more = { k = #story.kids, N = largest, n = several(size, "system", "systems") }
    rest:add(#story.kids == 1, "realm.now.kid", more)
    rest:add(#story.kids >= 2, "realm.now.kids", more)
    local field = Past.largest(Past.index(model).fieldsOf[story.id])
    wreck:add(field and field.amount >= FIELD_SHIPS, "realm.field", field
        and { X = field.system, y = whole(model.events[field.cause].year), ships = Words.about(field.amount) })
    t.chapter(chapters, t:head("realm.c5", story.heads), { rest, wreck })
    return field and field.system or first
end

---@param t NewsTeller
---@param subject NewsSubject
---@param upTo integer
---@return NewsPiece
function Realm.tell(t, subject, upTo)
    local story, chapters = gather(t.model, subject, upTo), {}
    local title = t:head(titleSlot(story), story.heads)
    local open = opening(t, story)
    beginning(t, story, chapters)
    climb(t, story, chapters)
    height(t, story, chapters)
    local slot = story.sudden and "realm.c4.sudden" or "realm.c4"
    t.chapter(chapters, t:head(slot, story.heads), { turn(t, story), finish(t, story), lastLeader(t, story) })
    t.last = true
    local place = today(t, story, chapters)
    return { title = title, open = open:text(), chapters = chapters, place = place, realms = { story.id } }
end

return Realm
